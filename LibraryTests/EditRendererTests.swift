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
}
