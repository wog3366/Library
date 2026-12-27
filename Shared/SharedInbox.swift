import Foundation
import UniformTypeIdentifiers

/// Folder in the App Group where the share extension leaves images and videos for the app.
///
/// The extension never touches the library database: it only leaves files here, copied under a hidden
/// temporary name and renamed once they are known to be images or videos. The app imports them into
/// the "未分類" folder the next time it becomes active.
enum SharedInbox {
    /// For an image. A video may be larger: it is copied without being read into memory.
    static let maxFileSize = 200 * 1024 * 1024
    static let temporaryPrefix = ".tmp-"

    static var directoryURL: URL? {
        AppGroup.containerURL?.appendingPathComponent("Library/Inbox", isDirectory: true)
    }

    enum StoreError: LocalizedError, Equatable {
        case unavailable
        case tooLarge
        case unreadable

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return String(localized: "保存先を開けませんでした。SideStore でアプリを入れ直してください。", bundle: AppLanguage.bundle)
            case .tooLarge:
                return String(localized: "画像が大きすぎます（1枚 200MB・1億5000万画素まで）。", bundle: AppLanguage.bundle)
            case .unreadable:
                return String(localized: "画像や動画として読み込めませんでした。", bundle: AppLanguage.bundle)
            }
        }
    }

    /// Copies an image or video into the inbox under a hidden name, which the app leaves alone until
    /// `keep`. A shared file is only there for a moment, and looking into a video can take longer.
    static func copy(_ source: URL, extension fileExtension: String? = nil) throws -> URL {
        let copy = try temporaryURL(extension: (fileExtension ?? source.pathExtension).lowercased())
        do {
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
        // The app takes this date as the one it was added on; a copy has the date of its original.
        try? FileManager.default.setAttributes([.creationDate: Date.now, .protectionKey: FileProtectionType.complete],
                                               ofItemAtPath: copy.path)
        return copy
    }

    /// `copy` for encoded image data.
    static func copy(_ data: Data) throws -> URL {
        let copy = try temporaryURL(extension: "")
        try data.write(to: copy, options: [.withoutOverwriting, .completeFileProtection])
        return copy
    }

    /// Hands a copy to the app when it is an image or a video, and removes it when it is not.
    @discardableResult
    static func keep(_ copy: URL, requested: UTType? = nil) async throws -> URL {
        do {
            guard let info = await MediaFile.inspect(copy) else { throw StoreError.unreadable }
            if let requested, (requested.conforms(to: .movie) || requested.conforms(to: .video)), info.kind != .video {
                throw StoreError.unreadable
            }
            if requested == .gif, info.kind == .image, info.typeIdentifier != UTType.gif.identifier {
                throw StoreError.unreadable
            }
            let size = (try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard info.kind == .video || (size <= maxFileSize && !info.isTooLarge) else { throw StoreError.tooLarge }
            let destination = copy.deletingLastPathComponent()
                .appendingPathComponent(UUID().uuidString + "." + info.preferredExtension)
            try FileManager.default.moveItem(at: copy, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// Images are told by what is in them, but a video only opens under the name of one.
    static func temporaryURL(extension fileExtension: String) throws -> URL {
        let isKnown = MediaFile.movieExtensions.contains(fileExtension)
            || UTType(filenameExtension: fileExtension)?.conforms(to: .image) == true
        return try prepareDirectory()
            .appendingPathComponent(temporaryPrefix + UUID().uuidString + "." + (isKnown ? fileExtension : "mp4"))
    }

    private static func prepareDirectory() throws -> URL {
        guard let directory = directoryURL else { throw StoreError.unavailable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Completed files waiting to be imported, oldest first.
    static func pendingFiles() -> [URL] {
        guard let directory = directoryURL,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        let files = urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        return files.sorted { creationDate(of: $0) < creationDate(of: $1) }
    }

    static func creationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// Removes temporary files left behind by an interrupted share (older than one day).
    static func removeStaleTemporaryFiles(now: Date = .now) {
        guard let directory = directoryURL,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.creationDateKey], options: []
              ) else {
            return
        }
        for url in urls where url.lastPathComponent.hasPrefix(temporaryPrefix) {
            if now.timeIntervalSince(creationDate(of: url)) > 86_400 {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
