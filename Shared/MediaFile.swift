import AVFoundation
import Foundation
import os
import UniformTypeIdentifiers

/// What a file in the library shows. The raw values are stored in the database and in backups.
enum MediaKind: Int, Codable, Sendable, CaseIterable {
    case image = 0
    /// Moves by itself, over and over: a GIF, or another picture made of several frames.
    case animation = 1
    case video = 2
}

/// Pictures and videos, told apart by what is in the file.
enum MediaFile {
    /// File name extensions AVFoundation plays (a video's file keeps one of them, or it would not open).
    static let movieExtensions: Set<String> = ["mp4", "m4v", "mov", "qt", "3gp", "3g2"]

    /// Keep the Photos picker's preferred format. A Live Photo is imported as a still.
    static func type(from provider: NSItemProvider) -> String? {
        mediaTypes(from: provider).first
    }

    private static func mediaTypes(from provider: NSItemProvider) -> [String] {
        let types = provider.registeredTypeIdentifiers
        let live = types.contains { $0.hasPrefix(UTType.livePhoto.identifier) }
        return types.filter {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .image) || (!live && (type.conforms(to: .movie) || type.conforms(to: .video)))
        }
    }

    /// A share may offer a JPEG poster before the actual movie or animation.
    static func shareTypes(from provider: NSItemProvider) -> [String] {
        let types = mediaTypes(from: provider)
        let motion = types.filter { name in
            guard let type = UTType(name) else { return false }
            return type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .gif)
        }
        return motion.isEmpty ? types : motion
    }

    /// Facts about a picture or a video. Nil when the file is neither, or cannot be played here.
    static func inspect(_ url: URL) async -> ImageFileInfo? {
        if let picture = ImageFile.inspect(url) { return picture }
        return await inspectVideo(url)
    }

    /// `inspect` for code that cannot `await` (a backup is read inside a file coordinator). It waits, so
    /// never call it on the main thread.
    static func inspectNow(_ url: URL) -> ImageFileInfo? {
        if let picture = ImageFile.inspect(url) { return picture }
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock<ImageFileInfo?>(initialState: nil)
        Task.detached(priority: .userInitiated) {
            let info = await inspectVideo(url)
            result.withLock { $0 = info }
            done.signal()
        }
        done.wait()
        return result.withLock { $0 }
    }

    static func inspectVideo(_ url: URL) async -> ImageFileInfo? {
        let asset = AVURLAsset(url: url)
        guard let (duration, isPlayable) = try? await asset.load(.duration, .isPlayable), isPlayable,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let shown = CGRect(origin: .zero, size: size).applying(transform).standardized
        guard shown.width.isFinite, shown.height.isFinite, shown.width >= 1, shown.height >= 1 else { return nil }
        let seconds = duration.seconds
        let fileExtension = url.pathExtension.lowercased()
        let type = movieExtensions.contains(fileExtension) ? UTType(filenameExtension: fileExtension, conformingTo: .movie) : nil
        return ImageFileInfo(
            pixelWidth: Int(shown.width.rounded()),
            pixelHeight: Int(shown.height.rounded()),
            typeIdentifier: (type ?? .mpeg4Movie).identifier,
            captureDate: await creationDate(of: asset),
            kind: .video,
            duration: seconds.isFinite ? max(0, seconds) : 0
        )
    }

    private static func creationDate(of asset: AVURLAsset) async -> Date? {
        guard let item = try? await asset.load(.creationDate) else { return nil }
        return try? await item.load(.dateValue)
    }
}
