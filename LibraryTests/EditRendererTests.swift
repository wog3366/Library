import CoreImage
import UIKit
import XCTest
@testable import Library

/// The editor previews rotation through `UIImage.Orientation` but saves with Core Image;
/// these tests make sure both produce exactly the same pixels.
final class EditRendererTests: XCTestCase {
    private let colors: [(UInt8, UInt8, UInt8)] = [
        (255, 0, 0), (0, 255, 0), (0, 0, 255),
        (255, 255, 0), (0, 255, 255), (255, 0, 255),
    ]
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// 3 × 2 pixels, every pixel a different colour, rows stored top to bottom.
    private func makePattern() throws -> CGImage {
        var bytes = [UInt8]()
        for color in colors { bytes += [color.0, color.1, color.2, 255] }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private struct Pixels: Equatable {
        let width: Int
        let height: Int
        let rgba: [UInt8]
    }

    private func pixels(of image: CGImage) throws -> Pixels {
        let width = image.width
        let height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn)
        return Pixels(width: width, height: height, rgba: buffer)
    }

    private func drawOriented(_ image: CGImage, orientation: UIImage.Orientation) throws -> CGImage {
        let uiImage = UIImage(cgImage: image, scale: 1, orientation: orientation)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: uiImage.size, format: format).image { _ in
            uiImage.draw(at: .zero)
        }
        return try XCTUnwrap(rendered.cgImage)
    }

    /// A grayscale photo has no colour space the preview can be drawn in as it is.
    func testGrayscalePhotoIsPreviewed() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(UIImage(cgImage: XCTUnwrap(context.makeImage())).pngData()).write(to: url)

        let source = try XCTUnwrap(EditRenderer.loadSource(from: url))
        var recipe = EditRecipe()
        recipe.exposure = 0.5
        let preview = try XCTUnwrap(EditRenderer.renderPreview(source, recipe: recipe, vignette: nil))
        let before = try pixels(of: source.preview).rgba[0]
        XCTAssertGreaterThan(try pixels(of: preview.image).rgba[0], before, "brighter")
    }

    func testCoreImageGeometryMatchesPreviewOrientation() throws {
        let pattern = try makePattern()
        for turns in 0..<4 {
            for flipped in [false, true] {
                var recipe = EditRecipe()
                recipe.quarterTurns = turns
                recipe.flipped = flipped
                let output = EditRenderer.geometry(CIImage(cgImage: pattern), recipe: recipe)
                let saved = try XCTUnwrap(ciContext.createCGImage(output, from: output.extent))
                let preview = try drawOriented(pattern, orientation: recipe.imageOrientation)
                XCTAssertEqual(try pixels(of: saved), try pixels(of: preview), "turns \(turns), flipped \(flipped)")
            }
        }
    }

    func testRoundingAtTheRightEdgeKeepsTheRequestedPixelCount() {
        let image = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let crop = CGRect(x: 0.125, y: 0, width: 0.875, height: 1)
        XCTAssertEqual(EditRenderer.crop(image, to: crop).extent, CGRect(x: 0, y: 0, width: 88, height: 100))
    }

    func testCropUsesTopLeftOrigin() throws {
        let pattern = try makePattern()
        let output = EditRenderer.crop(CIImage(cgImage: pattern), to: CGRect(x: 1.0 / 3.0, y: 0, width: 2.0 / 3.0, height: 0.5))
        let cropped = try pixels(of: XCTUnwrap(ciContext.createCGImage(output, from: output.extent)))
        XCTAssertEqual(cropped.width, 2)
        XCTAssertEqual(cropped.height, 1)
        XCTAssertEqual(Array(cropped.rgba[0..<3]), [0, 255, 0], "second pixel of the top row")
        XCTAssertEqual(Array(cropped.rgba[4..<7]), [0, 0, 255], "third pixel of the top row")
    }

    func testFullRenderWritesHEIC() throws {
        let pattern = try makePattern()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).image { context in
            context.cgContext.interpolationQuality = .none
            context.cgContext.draw(pattern, in: CGRect(x: 0, y: 0, width: 64, height: 48))
        }.pngData())
        let sourceURL = URL.temporaryDirectory.appendingPathComponent("render-source-\(UUID().uuidString).png")
        try large.write(to: sourceURL)
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        try FileManager.default.createDirectory(at: LibraryPaths.edited, withIntermediateDirectories: true)

        var recipe = EditRecipe()
        recipe.rotateCounterclockwise()
        recipe.crop = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        recipe.brightness = 0.1
        let name = "test-\(UUID().uuidString).heic"
        let rendered = try EditRenderer.renderFull(originalURL: sourceURL, recipe: recipe, fileName: name)
        let url = PhotoFiles.editedURL(name)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(rendered.pixelWidth, 48)
        XCTAssertEqual(rendered.pixelHeight, 32)
        let info = try XCTUnwrap(ImageFile.inspect(url))
        XCTAssertEqual(info.pixelWidth, 48)
        XCTAssertEqual(info.pixelHeight, 32)
        XCTAssertEqual(info.typeIdentifier, "public.heic")
    }

    /// A solid image of one grey (0…1 as seen), 40 × 30 pixels.
    private func solid(_ grey: CGFloat, width: Int = 40, height: Int = 30) -> CIImage {
        CIImage(color: CIColor(red: grey, green: grey, blue: grey, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// The colour (0…255 as seen) of the pixel at x, y (from the top left) of a rendered image.
    private func color(of image: CIImage, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int, a: Int) {
        let context = CIContext()
        let cgImage = try XCTUnwrap(context.createCGImage(image, from: image.extent, format: .RGBA8,
                                                          colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        let rendered = try pixels(of: cgImage)
        let i = (y * rendered.width + x) * 4
        return (Int(rendered.rgba[i]), Int(rendered.rgba[i + 1]), Int(rendered.rgba[i + 2]), Int(rendered.rgba[i + 3]))
    }

    /// Straightened and cropped to the largest frame, the saved photo is the frame's size and has no
    /// transparent corners.
    func testStraightenedRenderFillsTheCrop() throws {
        var recipe = EditRecipe()
        recipe.angle = 12
        let space = recipe.cropSpace(for: CGSize(width: 400, height: 300))
        recipe.crop = space.largest(ratio: 4.0 / 3.0, around: EditRecipe.fullCrop)
        let output = EditRenderer.apply(recipe, to: solid(0.5, width: 400, height: 300))
        let canvas = space.canvasSize
        XCTAssertEqual(output.extent.width, (recipe.crop.width * canvas.width).rounded(), accuracy: 1)
        XCTAssertEqual(output.extent.height, (recipe.crop.height * canvas.height).rounded(), accuracy: 1)
        let width = Int(output.extent.width)
        let height = Int(output.extent.height)
        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            XCTAssertEqual(try color(of: output, x: x, y: y).a, 255, "corner \(x), \(y) is on the photo")
        }
    }

    /// Each adjustment moves the colours the way its name says.
    func testAdjustmentsGoTheRightWay() throws {
        func render(_ grey: CGFloat = 0.5, _ change: (inout EditRecipe) -> Void) throws -> (r: Int, g: Int, b: Int, a: Int) {
            var recipe = EditRecipe()
            change(&recipe)
            return try color(of: EditRenderer.apply(recipe, to: solid(grey)), x: 20, y: 15)
        }
        let plain = try render { _ in }
        XCTAssertGreaterThan(try render { $0.exposure = 1 }.g, plain.g + 20, "exposure up brightens")
        XCTAssertLessThan(try render { $0.exposure = -1 }.g, plain.g - 20)
        let warm = try render { $0.warmth = 1 }
        XCTAssertGreaterThan(warm.r, warm.b + 10, "warmth up is redder")
        let magenta = try render { $0.tint = 1 }
        XCTAssertLessThan(magenta.g, magenta.r - 5, "tint up is more magenta")
        let darkPlain = try render(0.2) { _ in }
        XCTAssertGreaterThan(try render(0.2) { $0.shadows = 1 }.g, darkPlain.g + 5, "shadows up lighten dark greys")
        XCTAssertLessThan(try render(0.2) { $0.blackPoint = 1 }.g, darkPlain.g - 5, "black point up darkens them")
        let lightPlain = try render(0.8) { _ in }
        XCTAssertLessThan(try render(0.8) { $0.highlights = -1 }.g, lightPlain.g - 5, "highlights down darken light greys")

        // The vignette darkens the corners, not the middle.
        var recipe = EditRecipe()
        recipe.vignette = 1
        let vignetted = EditRenderer.apply(recipe, to: solid(0.6))
        XCTAssertLessThan(try color(of: vignetted, x: 0, y: 0).g, try color(of: vignetted, x: 20, y: 15).g - 10)
    }

    /// On the preview, the vignette falls on the middle of the crop and darkens toward its corners,
    /// at the preview's real size.
    func testPreviewVignetteDarkensTowardTheCropCorners() throws {
        let preview = try XCTUnwrap(CIContext().createCGImage(solid(0.6, width: 1600, height: 1200),
                                                              from: CGRect(x: 0, y: 0, width: 1600, height: 1200)))
        let source = EditSource(preview: preview, fullSize: CGSize(width: 3200, height: 2400))
        var recipe = EditRecipe()
        recipe.angle = 8
        recipe.crop = recipe.cropSpace(for: source.fullSize).largest(ratio: 4.0 / 3.0, around: EditRecipe.fullCrop)
        recipe.vignette = 1
        let placement = try XCTUnwrap(EditRenderer.previewVignette(for: recipe, source: source))
        XCTAssertEqual(placement.center.x, 800, accuracy: 1, "a centred crop's middle is the preview's middle")
        XCTAssertEqual(placement.center.y, 600, accuracy: 1)
        let rendered = try XCTUnwrap(EditRenderer.renderPreview(source, recipe: recipe, vignette: placement))
        let image = CIImage(cgImage: rendered.image)
        // Nine tenths of the way from the middle toward a corner of the crop (4:3, so along 0.8, 0.6).
        let reach = placement.radius / 0.6 * 0.9
        let corner = try color(of: image, x: 800 - Int(reach * 0.8), y: 600 - Int(reach * 0.6))
        let middle = try color(of: image, x: 800, y: 600)
        XCTAssertLessThan(corner.g, middle.g - 10, "the corners of the crop are darker (\(corner.g) vs \(middle.g))")
    }
}
