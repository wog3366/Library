import Foundation

/// The part of a backup that is not photo files: folders, photos (with their order and edits) and
/// custom slideshows. A backup is a ZIP file holding `manifest.json`, `Originals/` and `Edited/`,
/// so the photos can also be opened without Library (Files, Finder, Windows Explorer).
struct BackupManifest: Codable, Sendable {
    static let formatName = "io.github.wog3366.library.backup"
    static let currentVersion = 1
    static let entryName = "manifest.json"

    struct FolderRecord: Codable, Sendable {
        var id: UUID
        var name: String
        var createdAt: Date
        var lastAddedAt: Date?
        var isSystemInbox: Bool
        var photoSort: String
        /// The folder order "カスタム" (1.0.5 and later).
        var sortIndex: Double?
        /// The photo chosen as the thumbnail (1.0.6 and later).
        var coverPhotoID: UUID?
        /// Which kinds it shows (1.1.0 and later).
        var showsImages: Bool?
        var showsVideos: Bool?
    }

    struct PhotoRecord: Codable, Sendable {
        var id: UUID
        var folderID: UUID
        /// File names in Library's storage, and below `Originals/` and `Edited/` in the ZIP file.
        var fileName: String
        var editedFileName: String?
        var editRecipe: Data?
        var addedAt: Date
        var takenAt: Date
        var pixelWidth: Int
        var pixelHeight: Int
        var fileSize: Int
        var revision: Int
        var sortIndex: Double
        /// Position in the "ランダム" order; missing in backups made before version 1.0.4.
        var shuffleIndex: Double?
        /// What it is in the Photos app it was saved from (1.1.0 and later).
        var sourceKey: String?
    }

    struct PresetRecord: Codable, Sendable {
        var id: UUID
        var name: String
        var folderIDs: [UUID]
        var shuffle: Bool
        var createdAt: Date
        /// The order of the custom slideshows (1.0.5 and later).
        var sortIndex: Double?
        /// Whether it goes back to where it was started when it ends (1.0.6 and later).
        var returnsToStart: Bool?
        var verticalScroll: Bool?
    }

    var format = BackupManifest.formatName
    var version = BackupManifest.currentVersion
    var createdAt: Date
    var appVersion: String
    var folders: [FolderRecord]
    var photos: [PhotoRecord]
    var presets: [PresetRecord]
}

enum BackupError: LocalizedError, Equatable {
    case notEnoughSpace(missing: Int64)
    case notABackup
    case newerVersion
    case damaged
    case cannotWrite
    /// The free version cannot keep them all.
    case noRoom(photos: Int, room: Int)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let missing):
            let amount = ByteCountFormatter.string(fromByteCount: missing, countStyle: .file)
            return String(localized: "iPhone の空き容量が足りません。あと \(amount) 空けてから、もう一度お試しください。")
        case .notABackup:
            return String(localized: "Library のバックアップのファイルではありません。")
        case .newerVersion:
            return String(localized: "新しいバージョンの Library で作ったバックアップです。Library を更新してから戻してください。")
        case .damaged:
            return String(localized: "バックアップのファイルが壊れているため、読み込めませんでした。")
        case .cannotWrite:
            return String(localized: "写真を保存できなくなったため、中止しました。画面をロックせずに、もう一度お試しください。")
        case .noRoom(let photos, let room):
            return String(localized: "戻す写真は\(photos)枚ありますが、無料版であと保存できるのは\(room)枚です。Library Pro では、枚数の制限なく保存できます。")
        case .cancelled:
            return String(localized: "キャンセルしました。")
        }
    }
}

/// Writes and reads backup files. It runs off the main thread and never touches the database:
/// `LibraryStore.backupManifest` provides what to write and `LibraryStore.applyRestore` records
/// what was read.
enum BackupService {
    /// A photo copied out of a backup into Library's folders under new file names.
    struct RestoredPhoto: Sendable {
        var record: BackupManifest.PhotoRecord
        var fileName: String
        var editedFileName: String?
        /// The size of the photo as shown, read from its file (the edit when it was restored,
        /// otherwise the original) rather than taken from the manifest.
        var pixelWidth: Int
        var pixelHeight: Int
        /// Read from the displayed file, including edited movies and animations.
        var kind = MediaKind.image
        var duration: Double = 0
    }

    struct Restored: Sendable {
        var manifest: BackupManifest
        var photos: [RestoredPhoto]
        /// Photos left out because their file was missing or damaged.
        var failed: Int
    }

    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Library-Backup-\(formatter.string(from: date)).zip"
    }

    static func originalEntry(_ fileName: String) -> String { "Originals/" + fileName }
    static func editedEntry(_ fileName: String) -> String { "Edited/" + fileName }

    // MARK: - Writing

    /// Writes the photo files and then the manifest to `url`. A photo whose file is missing is
    /// left out; an edit whose file is missing is dropped. `report` gets the share done (0...1).
    static func write(_ manifest: BackupManifest, to url: URL, forceZip64: Bool = false,
                      report: @escaping (Double) -> Void) throws {
        struct Item {
            let entry: String
            let url: URL
            let size: Int64
            let modified: Date
        }
        var items: [Item] = []
        var included: [BackupManifest.PhotoRecord] = []
        for var photo in manifest.photos {
            let original = PhotoFiles.originalURL(photo.fileName)
            guard isSafeName(photo.fileName), let size = fileSize(original) else { continue }
            items.append(Item(entry: originalEntry(photo.fileName), url: original, size: size, modified: photo.takenAt))
            if let edited = photo.editedFileName {
                let editedURL = PhotoFiles.editedURL(edited)
                if isSafeName(edited), let editedSize = fileSize(editedURL) {
                    items.append(Item(entry: editedEntry(edited), url: editedURL, size: editedSize, modified: photo.takenAt))
                } else {
                    photo.editedFileName = nil
                    photo.editRecipe = nil
                }
            }
            included.append(photo)
        }
        var written = manifest
        written.photos = included
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(written)

        let total = items.reduce(Int64(manifestData.count)) { $0 + $1.size }
        try ensureSpace(total + (16 << 20), in: url.deletingLastPathComponent())
        var progress = CopyProgress(total: total, report: report)
        do {
            let writer = try ZipWriter(url: url, forceZip64: forceZip64)
            for item in items {
                try writer.add(name: item.entry, contentsOf: item.url, modified: item.modified) { count in
                    try progress.advance(by: count)
                }
            }
            try writer.add(name: BackupManifest.entryName, data: manifestData, modified: manifest.createdAt)
            try writer.finish()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        report(1)
    }

    // MARK: - Reading

    /// Reads a backup the person picked (a security-scoped URL), waiting for iCloud Drive to
    /// download it if needed.
    static func read(picked url: URL, skipping existing: Set<UUID>, room: Int,
                     report: @escaping (Double) -> Void) throws -> Restored {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var outcome: Result<Restored, Error> = .failure(BackupError.notABackup)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readable in
            outcome = Result { try read(at: readable, skipping: existing, room: room, report: report) }
        }
        if let coordinationError { throw coordinationError }
        return try outcome.get()
    }

    /// Copies the photos whose IDs are not in `existing` into Library's folders under new names.
    /// The caller records them with `LibraryStore.applyRestore`, which also removes them again
    /// if they cannot be recorded. If this throws, it has removed every file it copied.
    static func read(at url: URL, skipping existing: Set<UUID>, room: Int = .max,
                     report: @escaping (Double) -> Void) throws -> Restored {
        let reader: ZipReader
        do {
            reader = try ZipReader(url: url)
        } catch ZipError.damaged {
            throw BackupError.damaged
        } catch {
            throw BackupError.notABackup
        }
        guard let manifestEntry = reader.entries[BackupManifest.entryName] else { throw BackupError.notABackup }
        let manifest: BackupManifest
        do {
            let data = try reader.data(of: manifestEntry, limit: 256 << 20)
            manifest = try JSONDecoder().decode(BackupManifest.self, from: data)
        } catch ZipError.damaged {
            throw BackupError.damaged
        } catch {
            throw BackupError.notABackup
        }
        guard manifest.format == BackupManifest.formatName else { throw BackupError.notABackup }
        guard manifest.version <= BackupManifest.currentVersion else { throw BackupError.newerVersion }

        struct Item {
            let record: BackupManifest.PhotoRecord
            let original: ZipReader.Entry?
            let edited: ZipReader.Entry?
        }
        var seen = existing
        var items: [Item] = []
        var total: Int64 = 0
        for record in manifest.photos where seen.insert(record.id).inserted {
            let original = isSafeName(record.fileName) ? reader.entries[originalEntry(record.fileName)] : nil
            let edited = record.editedFileName.flatMap { isSafeName($0) ? reader.entries[editedEntry($0)] : nil }
            // The stored sizes, which the reader has checked to lie within the file.
            total += Int64(clamping: original?.compressedSize ?? 0) + Int64(clamping: edited?.compressedSize ?? 0)
            items.append(Item(record: record, original: original, edited: edited))
        }
        guard items.count <= room else { throw BackupError.noRoom(photos: items.count, room: room) }
        try ensureSpace(total + (64 << 20), in: LibraryPaths.originals)

        var progress = CopyProgress(total: total, report: report)
        let advance: (Int) throws -> Void = { try progress.advance(by: $0) }
        var restored: [RestoredPhoto] = []
        var failed = 0
        do {
            for item in items {
                let record = item.record
                guard let originalEntry = item.original else {
                    failed += 1
                    continue
                }
                let fileName = UUID().uuidString + "." + safeExtension(of: record.fileName, fallback: "jpg")
                let original = PhotoFiles.originalURL(fileName)
                do {
                    try reader.extract(originalEntry, to: original, protection: .complete, didCopy: advance)
                } catch BackupError.cancelled {
                    throw BackupError.cancelled
                } catch {
                    try checkWritable()
                    failed += 1
                    continue
                }
                guard let info = MediaFile.inspectNow(original), !info.isTooLarge else {
                    try? FileManager.default.removeItem(at: original)
                    try checkWritable()
                    failed += 1
                    continue
                }
                var photo = RestoredPhoto(record: record, fileName: fileName, editedFileName: nil,
                                          pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight,
                                          kind: info.kind, duration: info.duration)
                // From here on the photo is kept, so its files are removed if a later one is cancelled.
                restored.append(photo)
                if let editedEntry = item.edited {
                    let suffix = UUID().uuidString.prefix(8)
                    let ext = safeExtension(of: record.editedFileName ?? "", fallback: "heic")
                    let editedName = "\(record.id.uuidString)-r\(max(0, record.revision))-\(suffix).\(ext)"
                    do {
                        let editedURL = PhotoFiles.editedURL(editedName)
                        try reader.extract(editedEntry, to: editedURL, protection: .complete, didCopy: advance)
                        if let editedInfo = MediaFile.inspectNow(editedURL), !editedInfo.isTooLarge,
                               editedInfo.kind == info.kind || (info.kind == .animation && editedInfo.kind == .image) {
                            photo.editedFileName = editedName
                            photo.pixelWidth = editedInfo.pixelWidth
                            photo.pixelHeight = editedInfo.pixelHeight
                            photo.kind = editedInfo.kind
                            photo.duration = editedInfo.duration
                            restored[restored.count - 1] = photo
                        } else {
                            // Restore the original on its own if the edit is unusable.
                            try? FileManager.default.removeItem(at: editedURL)
                            try checkWritable()
                        }
                    } catch let error as BackupError {
                        throw error
                    } catch {
                        // The original is safe; the photo comes back without its edit.
                        try checkWritable()
                    }
                }
            }
        } catch {
            for photo in restored {
                PhotoFiles.remove(fileName: photo.fileName, editedFileName: photo.editedFileName)
            }
            throw error
        }
        report(1)
        return Restored(manifest: manifest, photos: restored, failed: failed)
    }

    // MARK: - Helpers

    /// Stops the restore when it is Library's folder that cannot be written, as while the iPhone is
    /// locked: every photo from then on would be counted as damaged in a backup that is fine.
    private static func checkWritable() throws {
        let probe = LibraryPaths.originals.appendingPathComponent(".probe-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: probe) }
        do {
            try Data([1]).write(to: probe, options: .completeFileProtection)
        } catch {
            throw BackupError.cannotWrite
        }
    }

    /// Counts the bytes copied, reports the share done now and then, and stops when cancelled.
    private struct CopyProgress {
        let total: Int64
        let report: (Double) -> Void
        private var done: Int64 = 0
        private var reported = -1.0

        init(total: Int64, report: @escaping (Double) -> Void) {
            self.total = total
            self.report = report
        }

        mutating func advance(by count: Int) throws {
            if Task.isCancelled { throw BackupError.cancelled }
            done += Int64(count)
            let share = total > 0 ? min(1, Double(done) / Double(total)) : 1
            if share - reported >= 0.005 {
                reported = share
                report(share)
            }
        }
    }

    /// A plain file name: no folders, nothing hidden.
    static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 200 && !name.hasPrefix(".")
            && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// The lower-case extension if it is short letters and digits, otherwise `fallback`.
    static func safeExtension(of name: String, fallback: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        let valid = (1...5).contains(ext.count) && ext.unicodeScalars.allSatisfy {
            CharacterSet.lowercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0)
        } && ext.allSatisfy(\.isASCII)
        return valid ? ext : fallback
    }

    private static func fileSize(_ url: URL) -> Int64? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return Int64(size)
    }

    private static func ensureSpace(_ needed: Int64, in directory: URL) throws {
        let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
        guard let available = try? directory.resourceValues(forKeys: [key]).volumeAvailableCapacityForImportantUsage,
              available > 0 else { return }
        if needed > available { throw BackupError.notEnoughSpace(missing: needed - available) }
    }
}
