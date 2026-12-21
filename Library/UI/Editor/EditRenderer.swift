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

/// Applies an `EditRecipe` with Core Image. The preview and the saved file use the same steps:
/// rotation, mirroring, crop, then colour. Colour is applied per pixel, so it does not depend on
/// geometry, and the preview can show rotation instantly through the image orientation.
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

    /// Rotates clockwise by `quarterTurns` quarter turns, then mirrors left to right.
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
        return result
    }

    /// Crops to a normalised rectangle whose origin is the top-left corner.
    static func crop(_ image: CIImage, to normalized: CGRect) -> CIImage {
        let extent = image.extent
        let rect = CGRect(x: extent.minX + normalized.minX * extent.width,
                          y: extent.minY + (1 - normalized.maxY) * extent.height,
                          width: normalized.width * extent.width,
                          height: normalized.height * extent.height)
        let pixelRect = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(),
                               width: max(rect.width.rounded(), 1), height: max(rect.height.rounded(), 1))
        return image.cropped(to: pixelRect.intersection(extent)).translatedToOrigin()
    }

    static func color(_ image: CIImage, recipe: EditRecipe) -> CIImage {
        guard recipe.hasColorChange else { return image }
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.brightness = Float(recipe.brightness)
        filter.contrast = Float(recipe.contrast)
        filter.saturation = Float(recipe.saturation)
        return filter.outputImage?.cropped(to: image.extent) ?? image
    }

    static func apply(_ recipe: EditRecipe, to image: CIImage) -> CIImage {
        var result = geometry(image, recipe: recipe)
        if recipe.hasCrop { result = crop(result, to: recipe.crop) }
        return color(result, recipe: recipe)
    }

    // MARK: - Rendering

    /// The preview with colour applied. Geometry is shown through `EditRecipe.imageOrientation`.
    static func renderPreview(_ source: EditSource, recipe: EditRecipe) -> EditPreview? {
        guard recipe.hasColorChange else { return EditPreview(image: source.preview) }
        let input = CIImage(cgImage: source.preview)
        let output = color(input, recipe: recipe)
        guard let image = previewContext.createCGImage(output, from: output.extent, format: .RGBA8,
                                                        colorSpace: source.preview.colorSpace ?? displayP3) else {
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
        let colorSpace: CGColorSpace
        if let sourceSpace = source.colorSpace, sourceSpace.model == .rgb {
            colorSpace = sourceSpace
        } else {
            colorSpace = displayP3
        }
        let destination = PhotoFiles.editedURL(fileName)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        do {
            try fullContext.writeHEIFRepresentation(of: output, to: destination, format: .RGBA8,
                                                    colorSpace: colorSpace, options: [quality: 0.9])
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

/// Where the editor draws the photo: the whole (rotated) image, and the part of it that is visible.
struct EditorLayout: Equatable {
    let image: CGRect
    let visible: CGRect

    /// - Parameters:
    ///   - imageSize: pixel size after rotation.
    ///   - showingWhole: true while cropping (the whole image is shown under the crop frame).
    static func make(area: CGRect, imageSize: CGSize, crop: CGRect, showingWhole: Bool) -> EditorLayout {
        guard imageSize.width > 0, imageSize.height > 0, crop.width > 0, crop.height > 0 else {
            return EditorLayout(image: area, visible: area)
        }
        if showingWhole {
            let image = ViewerGeometry.fitRect(aspect: imageSize.width / imageSize.height, in: area)
            return EditorLayout(image: image, visible: image)
        }
        let cropAspect = (crop.width * imageSize.width) / (crop.height * imageSize.height)
        let visible = ViewerGeometry.fitRect(aspect: cropAspect, in: area)
        let width = visible.width / crop.width
        let height = visible.height / crop.height
        let image = CGRect(x: visible.minX - crop.minX * width, y: visible.minY - crop.minY * height,
                           width: width, height: height)
        return EditorLayout(image: image, visible: visible)
    }
}
