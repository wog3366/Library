import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Facts about an image (or, from `MediaFile`, a video) file, read without decoding its pixels.
struct ImageFileInfo: Sendable, Equatable {
    /// Size as displayed (EXIF orientation applied).
    let pixelWidth: Int
    let pixelHeight: Int
    let typeIdentifier: String
    let captureDate: Date?
    var kind = MediaKind.image
    /// Length of a video in seconds; 0 for pictures.
    var duration: Double = 0

    var preferredExtension: String { ImageFile.fileExtension(for: typeIdentifier) }

    /// Whether the image is too large to keep (see `ImageFile.maxPixelCount`).
    var isTooLarge: Bool { Double(pixelWidth) * Double(pixelHeight) > Double(ImageFile.maxPixelCount) }
}

enum ImageFile {
    /// Images with more pixels are refused when they come in (picked, shared or restored): some
    /// formats are decoded whole even for a small thumbnail, and a photo whose thumbnail runs out of
    /// memory would end the app every time its folder is shown.
    static let maxPixelCount = 150_000_000

    /// Types whose several pictures are the frames of an animation. (A HEIC with several holds
    /// separate pictures.)
    private static let animatedTypes: Set<String> = [
        UTType.gif.identifier, UTType.png.identifier, UTType.webP.identifier, "public.heics"
    ]

    /// Returns nil when the file is not an image ImageIO can read.
    static func inspect(_ url: URL) -> ImageFileInfo? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return inspect(source)
    }

    static func inspect(_ source: CGImageSource) -> ImageFileInfo? {
        let count = CGImageSourceGetCount(source)
        guard count > 0,
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else {
            return nil
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapsSides = (5...8).contains(orientation)
        return ImageFileInfo(
            pixelWidth: swapsSides ? height : width,
            pixelHeight: swapsSides ? width : height,
            typeIdentifier: type,
            captureDate: captureDate(from: properties),
            kind: count > 1 && animatedTypes.contains(type) ? .animation : .image
        )
    }

    static func captureDate(from properties: [CFString: Any]) -> Date? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let raw = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? (exif?[kCGImagePropertyExifDateTimeDigitized] as? String)
            ?? (tiff?[kCGImagePropertyTIFFDateTime] as? String)
        guard let raw else { return nil }
        let offset = exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String
        return parseExifDate(raw, offset: offset)
    }

    /// EXIF dates look like `2026:12:21 18:04:05`, optionally with an offset such as `+09:00`.
    static func parseExifDate(_ value: String, offset: String?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        if let offset, offset.count == 6 {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let date = formatter.date(from: value + offset) { return date }
        }
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: value)
    }

    static func fileExtension(for typeIdentifier: String) -> String {
        if let ext = UTType(typeIdentifier)?.preferredFilenameExtension, !ext.isEmpty {
            return ext.lowercased()
        }
        return "img"
    }
}
