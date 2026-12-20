import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Facts about an image file, read without decoding its pixels.
struct ImageFileInfo: Sendable, Equatable {
    /// Size as displayed (EXIF orientation applied).
    let pixelWidth: Int
    let pixelHeight: Int
    let typeIdentifier: String
    let captureDate: Date?

    var preferredExtension: String { ImageFile.fileExtension(for: typeIdentifier) }
}

enum ImageFile {
    /// Returns nil when the file is not an image ImageIO can read.
    static func inspect(_ url: URL) -> ImageFileInfo? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return inspect(source)
    }

    static func inspect(_ source: CGImageSource) -> ImageFileInfo? {
        guard CGImageSourceGetCount(source) > 0,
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
            captureDate: captureDate(from: properties)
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
