import ImageIO
import UIKit
import UniformTypeIdentifiers

extension SharedInbox {
    /// Try the file representations before asking the host app to decode an image.
    static func save(_ provider: NSItemProvider) async throws {
        var types = MediaFile.shareTypes(from: provider)
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            types.append(UTType.fileURL.identifier)
        }
        for asFile in [true, false] {
            for type in types {
                try Task.checkCancellation()
                if asFile && type == UTType.fileURL.identifier { continue }
                do {
                    let copy = try await attachment(provider, type: type, asFile: asFile)
                    try await keep(copy, requested: UTType(type))
                    return
                } catch let failure as StoreError where failure != .unreadable {
                    throw failure
                } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                    throw error
                } catch {
                    continue
                }
            }
        }
        throw StoreError.unreadable
    }

    /// A provider may remove its temporary file as soon as its completion handler returns.
    private static func attachment(_ provider: NSItemProvider, type: String, asFile: Bool) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let finish: @Sendable (NSSecureCoding?, Error?) -> Void = { item, error in
                continuation.resume(with: Result<URL, any Error> {
                    if let error { throw error }
                    switch item {
                    case let url as URL where url.isFileURL:
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                            throw StoreError.unreadable
                        }
                        let ext = url.pathExtension.lowercased()
                        let hint = MediaFile.movieExtensions.contains(ext) ? ext : UTType(type)?.preferredFilenameExtension
                        return try copy(url, extension: hint)
                    case let data as Data:
                        return try copy(data)
                    case let image as UIImage:
                        if let frames = image.images, frames.count > 1 {
                            return try animatedCopy(frames, duration: image.duration)
                        }
                        guard UTType(type)?.conforms(to: .image) == true, type != UTType.gif.identifier,
                              let data = image.heicData() ?? image.jpegData(compressionQuality: 0.92) else {
                            throw StoreError.unreadable
                        }
                        return try copy(data)
                    default:
                        throw StoreError.unreadable
                    }
                })
            }
            if asFile {
                _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    finish(url as NSURL?, error)
                }
            } else {
                provider.loadItem(forTypeIdentifier: type, options: nil, completionHandler: finish)
            }
        }
    }

    private static func animatedCopy(_ frames: [UIImage], duration: Double) throws -> URL {
        let url = try temporaryURL(extension: "gif")
        do {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                                    frames.count, nil) else { throw StoreError.unreadable }
            CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            let delay = max(0.02, duration / Double(frames.count))
            for frame in frames {
                guard let image = frame.cgImage else { throw StoreError.unreadable }
                CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay
                ]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(destination) else { throw StoreError.unreadable }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
