import Foundation

/// Where the library lives. Everything is inside the app's own container, separate from the
/// Photos app, and never leaves the device (no network code exists in the app).
enum LibraryPaths {
    static let root = URL.applicationSupportDirectory.appendingPathComponent("Library", isDirectory: true)
    static let originals = root.appendingPathComponent("Originals", isDirectory: true)
    static let edited = root.appendingPathComponent("Edited", isDirectory: true)
    static let store = root.appendingPathComponent("Library.store")
    static let thumbnails = URL.cachesDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
    static let exports = URL.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)

    /// Photo files get complete data protection: unreadable while the device is locked.
    /// The database keeps the system default so it stays consistent if the device locks mid-save.
    static func prepare() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for directory in [originals, edited, thumbnails] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
        }
        try? fileManager.removeItem(at: exports)
    }
}

enum PhotoFiles {
    struct Stored: Sendable {
        let fileName: String
        let info: ImageFileInfo
        let fileSize: Int
        var addedAt: Date?
    }

    static func originalURL(_ fileName: String) -> URL {
        LibraryPaths.originals.appendingPathComponent(fileName, isDirectory: false)
    }

    static func editedURL(_ fileName: String) -> URL {
        LibraryPaths.edited.appendingPathComponent(fileName, isDirectory: false)
    }

    /// Validates an image and copies (or moves) it into the originals folder under a new name.
    /// The name is generated here, so nothing from the source can choose where the file goes.
    static func adopt(_ source: URL, move: Bool) throws -> Stored {
        guard let info = ImageFile.inspect(source) else { throw LibraryError.unreadableImage }
        guard !info.isTooLarge else { throw LibraryError.tooLarge }
        let name = UUID().uuidString + "." + info.preferredExtension
        let destination = originalURL(name)
        if move {
            try FileManager.default.moveItem(at: source, to: destination)
        } else {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        protect(destination)
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Stored(fileName: name, info: info, fileSize: size, addedAt: nil)
    }

    static func protect(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    static func remove(fileName: String, editedFileName: String?) {
        try? FileManager.default.removeItem(at: originalURL(fileName))
        if let editedFileName {
            try? FileManager.default.removeItem(at: editedURL(editedFileName))
        }
    }
}
