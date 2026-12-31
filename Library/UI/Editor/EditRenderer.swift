import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// The original photo prepared for editing: a downsampled upright copy for the preview and the
/// full-resolution size used for crop ratios.
struct EditSource: @unchecked Sendable {
    let preview: CGImage
    let fullSize: CGSize
}

/// A rendered preview bitmap (colour applied, geometry not applied).
struct EditPreview: @unchecked Sendable {
    let image: CGImage
}

/// Where the vignette of the cropped photo falls on the upright preview (Core Image coordinates).
struct VignettePlacement: Equatable, Sendable {
    let center: CGPoint
    let radius: CGFloat
}

/// Applies an `EditRecipe` with Core Image. The preview and the saved file use the same steps:
/// rotation, mirroring, straightening, crop, then colour and the vignette. Colour is applied per
/// pixel (sharpening by a radius that follows the photo's size), so it does not depend on geometry,
/// and the preview shows rotation through the image orientation and straightening by turning the
/// view. The vignette is round, so on the preview it is placed where the crop's middle falls.
enum EditRenderer {
    static let previewMaxPixel = 1600

    private static let previewContext = CIContext()
    private static let fullContext = CIContext(options: [.cacheIntermediates: false])
    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    struct Rendered: Sendable {
        let fileName: String
        let pixelWidth: Int
        let pixelHeight: Int
    }

    enum RenderError: LocalizedError {
        case unreadable
        case emptyResult

        var errorDescription: String? {
            switch self {
            case .unreadable: return String(localized: "元の写真を読み込めませんでした。")
            case .emptyResult: return String(localized: "編集結果が空になりました。")
            }
        }
    }

    // MARK: - Loading

    static func loadSource(from url: URL) -> EditSource? {
        guard let info = ImageFile.inspect(url),
              let preview = ImagePipeline.downsample(url, maxPixel: previewMaxPixel) else { return nil }
        return EditSource(preview: preview, fullSize: CGSize(width: info.pixelWidth, height: info.pixelHeight))
    }

    // MARK: - Steps

    /// Rotates clockwise by `quarterTurns` quarter turns, mirrors left to right, then turns by the
    /// straightening angle inside the bounding box (the crop's canvas).
    static func geometry(_ image: CIImage, recipe: EditRecipe) -> CIImage {
        var result = image.translatedToOrigin()
        let turns = ((recipe.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns {
            // Core Image's y axis points up, so a clockwise turn is a negative angle.
            result = result.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2)).translatedToOrigin()
        }
        if recipe.flipped {
            result = result.transformed(by: CGAffineTransform(scaleX: -1, y: 1)).translatedToOrigin()
        }
        guard recipe.hasStraightening else { return result }
        let size = result.extent.size
        let canvas = CropSpace(imageSize: size, angle: recipe.angle).canvasSize
        let turn = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: -CGFloat(recipe.angle * .pi / 180)))
            .concatenating(CGAffineTransform(translationX: canvas.width / 2, y: canvas.height / 2))
        // The edge pixels repeat outward, so that a crop on the turned photo never shows a
        // transparent fringe along its edge.
        return result.clampedToExtent().transformed(by: turn).cropped(to: CGRect(origin: .zero, size: canvas))
    }

    /// Crops to a normalised rectangle whose origin is the top-left corner.
    static func crop(_ image: CIImage, to normalized: CGRect) -> CIImage {
        let extent = image.extent
        let rect = CGRect(x: extent.minX + normalized.minX * extent.width,
                          y: extent.minY + (1 - normalized.maxY) * extent.height,
                          width: normalized.width * extent.width,
                          height: normalized.height * extent.height)
        // Rounding the origin and width independently can lose a pixel at the far
        // edge and make the GIF renderer stretch the remaining pixels back out.
        let width = min(extent.width, max(rect.width.rounded(), 1))
        let height = min(extent.height, max(rect.height.rounded(), 1))
        let pixelRect = CGRect(x: min(rect.minX.rounded(), extent.maxX - width),
                               y: min(rect.minY.rounded(), extent.maxY - height),
                               width: width, height: height)
        return image.cropped(to: pixelRect.intersection(extent)).translatedToOrigin()
    }

    /// The sharpening radius for a photo whose longer side is `longSide` pixels (1 on the preview).
    static func sharpenRadius(longSide: CGFloat) -> CGFloat {
        max(1, longSide / CGFloat(previewMaxPixel))
    }

    /// The colour adjustments, per pixel. Exposure and warmth work on light (Core Image's linear
    /// working space); the tone curve and the black point on the values as seen (sRGB).
    static func color(_ image: CIImage, recipe: EditRecipe, sharpenRadius: CGFloat = 1) -> CIImage {
        guard recipe.hasColorChange else { return image }
        let extent = image.extent
        var result = image
        func changed(_ value: Double, from neutral: Double = 0) -> Bool { abs(value - neutral) > 0.0005 }
        if changed(recipe.exposure) {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = result
            filter.ev = Float(recipe.exposure * 1.5)
            result = filter.outputImage ?? result
        }
        if changed(recipe.warmth) || changed(recipe.tint) {
            // Warmth: red up and blue down; tint: green down (magenta) or up (green).
            let warmth = CGFloat(recipe.warmth) * 0.2
            let green = 1 - CGFloat(recipe.tint) * 0.2
            let filter = CIFilter.colorMatrix()
            filter.inputImage = result
            filter.rVector = CIVector(x: 1 + warmth, y: 0, z: 0, w: 0)
            filter.gVector = CIVector(x: 0, y: green, z: 0, w: 0)
            filter.bVector = CIVector(x: 0, y: 0, z: 1 - warmth, w: 0)
            filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            filter.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            result = filter.outputImage ?? result
        }
        if changed(recipe.highlights) || changed(recipe.shadows) || changed(recipe.blackPoint) {
            let toSeen = CIFilter.linearToSRGBToneCurve()
            toSeen.inputImage = result
            result = toSeen.outputImage ?? result
            if changed(recipe.highlights) || changed(recipe.shadows) {
                let h = CGFloat(recipe.highlights)
                let s = CGFloat(recipe.shadows)
                let curve = CIFilter.toneCurve()
                curve.inputImage = result
                curve.point0 = CGPoint(x: 0, y: 0)
                curve.point1 = CGPoint(x: 0.25, y: 0.25 + 0.12 * s)
                curve.point2 = CGPoint(x: 0.5, y: 0.5 + 0.04 * (s + h))
                curve.point3 = CGPoint(x: 0.75, y: 0.75 + 0.12 * h)
                curve.point4 = CGPoint(x: 1, y: 1 + 0.06 * min(h, 0))
                result = curve.outputImage ?? result
            }
            if changed(recipe.blackPoint) {
                // Up: the darkest tenth goes to black; down: black fades to dark grey.
                let t = CGFloat(recipe.blackPoint) * 0.1
                let scale = t >= 0 ? 1 / (1 - t) : 1 + t
                let bias = t >= 0 ? -t / (1 - t) : -t
                let filter = CIFilter.colorMatrix()
                filter.inputImage = result
                filter.rVector = CIVector(x: scale, y: 0, z: 0, w: 0)
                filter.gVector = CIVector(x: 0, y: scale, z: 0, w: 0)
                filter.bVector = CIVector(x: 0, y: 0, z: scale, w: 0)
                filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
                filter.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
                result = filter.outputImage ?? result
            }
            let toLight = CIFilter.sRGBToneCurveToLinear()
            toLight.inputImage = result
            result = toLight.outputImage ?? result
        }
        if changed(recipe.brightness) || changed(recipe.contrast, from: 1) || changed(recipe.saturation, from: 1) {
            let filter = CIFilter.colorControls()
            filter.inputImage = result
            filter.brightness = Float(recipe.brightness)
            filter.contrast = Float(recipe.contrast)
            filter.saturation = Float(recipe.saturation)
            result = filter.outputImage ?? result
        }
        if changed(recipe.vibrance) {
            let filter = CIFilter.vibrance()
            filter.inputImage = result
            filter.amount = Float(recipe.vibrance)
            result = filter.outputImage ?? result
        }
        if changed(recipe.sharpness) {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = result
            filter.sharpness = Float(recipe.sharpness * 1.2)
            filter.radius = Float(sharpenRadius)
            result = filter.outputImage ?? result
        }
        return result.cropped(to: extent)
    }

    /// The vignette's radius for a (cropped) photo of this size.
    static func vignetteRadius(for size: CGSize) -> CGFloat {
        hypot(size.width, size.height) / 2 * 0.6
    }

    /// Darkens (or, below 0, lightens) the edges around `center`.
    static func vignette(_ image: CIImage, recipe: EditRecipe, center: CGPoint, radius: CGFloat) -> CIImage {
        guard abs(recipe.vignette) > 0.0005, radius > 0 else { return image }
        let filter = CIFilter.vignetteEffect()
        filter.inputImage = image
        filter.center = center
        filter.radius = Float(radius)
        filter.intensity = Float(recipe.vignette)
        filter.falloff = 0.6
        return filter.outputImage?.cropped(to: image.extent) ?? image
    }

    static func apply(_ recipe: EditRecipe, to image: CIImage) -> CIImage {
        let upright = image.translatedToOrigin()
        var result = geometry(upright, recipe: recipe)
        if recipe.hasCrop || recipe.hasStraightening {
            // A crop that is not on the turned photo (it never should be) is put on it.
            let space = recipe.cropSpace(for: upright.extent.size)
            result = crop(result, to: space.isValid(recipe.crop) ? recipe.crop : space.fitted(recipe.crop))
        }
        let longSide = max(upright.extent.width, upright.extent.height)
        result = color(result, recipe: recipe, sharpenRadius: sharpenRadius(longSide: longSide))
        return vignette(result, recipe: recipe, center: CGPoint(x: result.extent.midX, y: result.extent.midY),
                        radius: vignetteRadius(for: result.extent.size))
    }

    /// Where the vignette of the cropped photo falls on the upright preview of `source`, or nil
    /// without a vignette.
    static func previewVignette(for recipe: EditRecipe, source: EditSource) -> VignettePlacement? {
        guard abs(recipe.vignette) > 0.0005, source.fullSize.width > 0 else { return nil }
        let space = recipe.cropSpace(for: source.fullSize)
        let canvas = space.canvasSize
        let crop = recipe.crop
        // The crop's middle from the photo's centre, in pixels of the full-size photo after the
        // quarter turns and mirroring: the straightening undone first,
        let x = (crop.midX - 0.5) * canvas.width
        let y = (crop.midY - 0.5) * canvas.height
        let back = CGFloat(-recipe.angle * .pi / 180)
        var u = x * cos(back) - y * sin(back)
        var v = x * sin(back) + y * cos(back)
        // then the mirroring and the clockwise quarter turns.
        if recipe.flipped { u = -u }
        for _ in 0..<(((recipe.quarterTurns % 4) + 4) % 4) { (u, v) = (v, -u) }
        let scale = CGFloat(source.preview.width) / source.fullSize.width
        let center = CGPoint(x: CGFloat(source.preview.width) / 2 + u * scale,
                             y: CGFloat(source.preview.height) / 2 - v * scale)
        let cropPixels = CGSize(width: crop.width * canvas.width, height: crop.height * canvas.height)
        return VignettePlacement(center: center, radius: vignetteRadius(for: cropPixels) * scale)
    }

    // MARK: - Rendering

    /// The photo's own colours; a grayscale or CMYK photo is rendered in Display P3.
    private static func rgbSpace(_ space: CGColorSpace?) -> CGColorSpace {
        guard let space, space.model == .rgb else { return displayP3 }
        return space
    }

    /// The preview with colour applied. Geometry is shown through `EditRecipe.imageOrientation` and by
    /// turning the view; the vignette only where `vignette` places it.
    static func renderPreview(_ source: EditSource, recipe: EditRecipe, vignette placement: VignettePlacement?) -> EditPreview? {
        guard recipe.hasColorChange else { return EditPreview(image: source.preview) }
        let input = CIImage(cgImage: source.preview)
        var output = color(input, recipe: recipe)
        if let placement {
            output = vignette(output, recipe: recipe, center: placement.center, radius: placement.radius)
        }
        guard let image = previewContext.createCGImage(output, from: output.extent, format: .RGBA8,
                                                        colorSpace: rgbSpace(source.preview.colorSpace)) else {
            return nil
        }
        return EditPreview(image: image)
    }

    /// Renders the edit at full resolution into the Edited folder as HEIC.
    static func renderFull(originalURL: URL, recipe: EditRecipe, fileName: String) throws -> Rendered {
        guard let source = CIImage(contentsOf: originalURL, options: [.applyOrientationProperty: true]) else {
            throw RenderError.unreadable
        }
        let output = apply(recipe, to: source)
        guard output.extent.width >= 1, output.extent.height >= 1, !output.extent.isInfinite else {
            throw RenderError.emptyResult
        }
        let colorSpace = rgbSpace(source.colorSpace)
        let destination = PhotoFiles.editedURL(fileName)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        do {
            try fullContext.writeHEIFRepresentation(of: output, to: destination, format: .RGBA8,
                                                    colorSpace: colorSpace, options: [quality: recipe.hasCrop ? 0.97 : 0.9])
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        PhotoFiles.protect(destination)
        return Rendered(fileName: fileName,
                        pixelWidth: Int(output.extent.width.rounded()),
                        pixelHeight: Int(output.extent.height.rounded()))
    }
}

extension CIImage {
    func translatedToOrigin() -> CIImage {
        let extent = self.extent
        guard extent.minX != 0 || extent.minY != 0 else { return self }
        return transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }
}

extension EditRecipe {
    /// The UIKit orientation that displays an upright image with this recipe's rotation and
    /// mirroring (same result as `EditRenderer.geometry`).
    var imageOrientation: UIImage.Orientation {
        let turns = ((quarterTurns % 4) + 4) % 4
        switch (turns, flipped) {
        case (0, false): return .up
        case (1, false): return .right
        case (2, false): return .down
        case (3, false): return .left
        case (0, true): return .upMirrored
        case (1, true): return .leftMirrored
        case (2, true): return .downMirrored
        default: return .rightMirrored
        }
    }
}

/// Where the editor draws the photo: the crop frame fitted to the area, the canvas (the turned
/// photo's bounding box) around it, and the photo before straightening in the canvas's middle.
struct EditorLayout: Equatable {
    let frame: CGRect
    let canvas: CGRect
    /// Drawn turned by the recipe's angle about its centre.
    let image: CGRect

    /// The crop as large as the area allows.
    static func make(area: CGRect, space: CropSpace, crop: CGRect) -> EditorLayout {
        let canvasSize = space.canvasSize
        guard area.width > 0, area.height > 0, canvasSize.width > 0, canvasSize.height > 0,
              crop.width > 0, crop.height > 0 else {
            return EditorLayout(frame: area, canvas: area, image: area)
        }
        let cropPixels = CGSize(width: crop.width * canvasSize.width, height: crop.height * canvasSize.height)
        let frame = ViewerGeometry.fitRect(aspect: cropPixels.width / cropPixels.height, in: area)
        let scale = frame.width / cropPixels.width
        let canvas = CGRect(x: frame.minX - crop.minX * canvasSize.width * scale,
                            y: frame.minY - crop.minY * canvasSize.height * scale,
                            width: canvasSize.width * scale, height: canvasSize.height * scale)
        return EditorLayout(frame: frame, canvas: canvas, image: photoRect(in: canvas, space: space))
    }

    /// While a side or corner is dragged the photo stays where it is (`canvas`) and the frame follows
    /// the crop.
    static func make(canvas: CGRect, space: CropSpace, crop: CGRect) -> EditorLayout {
        let frame = CGRect(x: canvas.minX + crop.minX * canvas.width, y: canvas.minY + crop.minY * canvas.height,
                           width: crop.width * canvas.width, height: crop.height * canvas.height)
        return EditorLayout(frame: frame, canvas: canvas, image: photoRect(in: canvas, space: space))
    }

    private static func photoRect(in canvas: CGRect, space: CropSpace) -> CGRect {
        let scale = canvas.width / max(space.canvasSize.width, 1)
        let size = CGSize(width: space.imageSize.width * scale, height: space.imageSize.height * scale)
        return CGRect(x: canvas.midX - size.width / 2, y: canvas.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}
