import Foundation
import ImageIO

/// Folder in the App Group where the share extension leaves images for the app.
///
/// The extension never touches the library database: it only drops validated image files here,
/// written under a hidden temporary name and renamed when complete. The app imports them into
/// the "未分類" folder the next time it becomes active.
enum SharedInbox {
    static let maxFileSize = 200 * 1024 * 1024
    static let temporaryPrefix = ".tmp-"

    static var directoryURL: URL? {
        AppGroup.containerURL?.appendingPathComponent("Library/Inbox", isDirectory: true)
    }

    enum StoreError: LocalizedError, Equatable {
        case unavailable
        case tooLarge
        case notAnImage

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return String(localized: "保存先を開けませんでした。SideStore でアプリを入れ直してください。", bundle: AppLanguage.bundle)
            case .tooLarge:
                return String(localized: "画像が大きすぎます（1枚 200MB・1億5000万画素まで）。", bundle: AppLanguage.bundle)
            case .notAnImage:
                return String(localized: "画像として読み込めませんでした。", bundle: AppLanguage.bundle)
            }
        }
    }

    /// Copies an image file into the inbox and returns its final location.
    @discardableResult
    static func store(copyOf source: URL) throws -> URL {
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxFileSize else { throw StoreError.tooLarge }
        guard let info = ImageFile.inspect(source) else { throw StoreError.notAnImage }
        guard !info.isTooLarge else { throw StoreError.tooLarge }
        let directory = try prepareDirectory()
        let name = UUID().uuidString + "." + info.preferredExtension
        let temporary = directory.appendingPathComponent(temporaryPrefix + name)
        try FileManager.default.copyItem(at: source, to: temporary)
        return try finish(temporary, as: name, in: directory)
    }

    /// Writes encoded image data into the inbox and returns its final location.
    @discardableResult
    static func store(data: Data) throws -> URL {
        guard data.count <= maxFileSize else { throw StoreError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = ImageFile.inspect(source) else {
            throw StoreError.notAnImage
        }
        guard !info.isTooLarge else { throw StoreError.tooLarge }
        let directory = try prepareDirectory()
        let name = UUID().uuidString + "." + info.preferredExtension
        let temporary = directory.appendingPathComponent(temporaryPrefix + name)
        try data.write(to: temporary, options: [.withoutOverwriting, .completeFileProtection])
        return try finish(temporary, as: name, in: directory)
    }

    private static func finish(_ temporary: URL, as name: String, in directory: URL) throws -> URL {
        let destination = directory.appendingPathComponent(name)
        do {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                   ofItemAtPath: temporary.path)
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        return destination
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
