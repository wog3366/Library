import SwiftData
import UIKit
import XCTest
@testable import Library

/// The ZIP writer and reader, and a backup written from one library and restored into another.
/// The ZIP files are attached to the result, and CI checks them with unzip, Python and ditto.
final class BackupTests: XCTestCase {
    override func setUpWithError() throws {
        try LibraryPaths.prepare()
    }

    // MARK: - ZIP

    func testCRC32MatchesTheReference() {
        var check = CRC32()
        check.update(Data("123456789".utf8))
        XCTAssertEqual(check.value, 0xCBF4_3926)

        var state: UInt32 = 1
        let bytes = (0..<10_007).map { _ -> UInt8 in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
        var reference: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            reference ^= UInt32(byte)
            for _ in 0..<8 {
                reference = reference & 1 == 1 ? 0xEDB8_8320 ^ (reference >> 1) : reference >> 1
            }
        }
        reference = ~reference
        var whole = CRC32()
        whole.update(Data(bytes))
        XCTAssertEqual(whole.value, reference)
        var pieces = CRC32()
        pieces.update(Data(bytes[0..<3]))
        pieces.update(Data(bytes[3..<5_000]))
        pieces.update(Data(bytes[5_000...]))
        XCTAssertEqual(pieces.value, reference)
    }

    func testZipRoundTrip() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Larger than one copy step, so the file is written and read in pieces.
        var state: UInt32 = 7
        let large = Data((0..<(3 << 20) + 123).map { _ -> UInt8 in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        })
        let largeURL = directory.appendingPathComponent("large.bin")
        try large.write(to: largeURL)
        let note = Data("こんにちは".utf8)

        for forceZip64 in [false, true] {
            let zipURL = directory.appendingPathComponent(forceZip64 ? "zip64.zip" : "plain.zip")
            let writer = try ZipWriter(url: zipURL, forceZip64: forceZip64)
            var written = 0
            try writer.add(name: "写真/large.bin", contentsOf: largeURL,
                           modified: Date(timeIntervalSince1970: 1_700_000_000)) { written += $0 }
            try writer.add(name: "note.txt", data: note, modified: .now)
            try writer.add(name: "empty.txt", data: Data(), modified: .now)
            try writer.finish()
            XCTAssertEqual(written, large.count)

            let reader = try ZipReader(url: zipURL)
            XCTAssertEqual(Set(reader.entries.keys), ["写真/large.bin", "note.txt", "empty.txt"])
            XCTAssertEqual(try reader.data(of: try XCTUnwrap(reader.entries["note.txt"]), limit: 1 << 20), note)
            XCTAssertEqual(try reader.data(of: try XCTUnwrap(reader.entries["empty.txt"]), limit: 1), Data())
            let copy = directory.appendingPathComponent("copy.bin")
            var read = 0
            try reader.extract(try XCTUnwrap(reader.entries["写真/large.bin"]), to: copy) { read += $0 }
            XCTAssertEqual(read, large.count)
            XCTAssertEqual(try Data(contentsOf: copy), large)
            try FileManager.default.removeItem(at: copy)
            attach(zipURL, name: forceZip64 ? "zip-zip64" : "zip-plain")
        }
    }

    func testDamagedOrForeignFilesAreRefused() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let zipURL = directory.appendingPathComponent("a.zip")
        let writer = try ZipWriter(url: zipURL)
        try writer.add(name: "a.txt", data: Data(repeating: 65, count: 100), modified: .now)
        try writer.finish()
        var bytes = try Data(contentsOf: zipURL)
        bytes[30 + 5 + 10] ^= 0xFF // a byte of a.txt (after the 30-byte header and its name)
        try bytes.write(to: zipURL)

        let reader = try ZipReader(url: zipURL)
        let entry = try XCTUnwrap(reader.entries["a.txt"])
        XCTAssertThrowsError(try reader.data(of: entry, limit: 1_000)) { error in
            XCTAssertEqual(error as? ZipError, .damaged)
        }
        let copy = directory.appendingPathComponent("copy.txt")
        XCTAssertThrowsError(try reader.extract(entry, to: copy) { _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "a damaged copy is not left behind")

        let text = directory.appendingPathComponent("text.zip")
        try Data("not a zip file".utf8).write(to: text)
        XCTAssertThrowsError(try ZipReader(url: text)) { error in
            XCTAssertEqual(error as? ZipError, .notAZip)
        }
        XCTAssertThrowsError(try BackupService.read(at: text, skipping: []) { _ in }) { error in
            XCTAssertEqual(error as? BackupError, .notABackup)
        }
        // A ZIP file, but not a backup.
        let other = directory.appendingPathComponent("other.zip")
        let otherWriter = try ZipWriter(url: other)
        try otherWriter.add(name: "hello.txt", data: Data("hello".utf8), modified: .now)
        try otherWriter.finish()
        XCTAssertThrowsError(try BackupService.read(at: other, skipping: []) { _ in }) { error in
            XCTAssertEqual(error as? BackupError, .notABackup)
        }
    }

    // MARK: - Backup

    @MainActor
    func testBackupRestoresFoldersPhotosOrderEditsAndSlideshows() throws {
        let directory = try makeDirectory()
        let source = try makeStore()
        let target = try makeStore()
        defer {
            removeFiles(of: source)
            removeFiles(of: target)
            try? FileManager.default.removeItem(at: directory)
        }

        let folder = try XCTUnwrap(source.createFolder(named: "旅行"))
        let sourceInbox = try XCTUnwrap(source.inboxFolderID)
        XCTAssertTrue(source.addPhotos(try (0..<4).map { try storeImage($0, in: directory) }, to: folder))
        XCTAssertTrue(source.addPhotos([try storeImage(9, in: directory)], to: sourceInbox))
        source.setPhotoSort(.custom, for: folder)
        let added = source.photos(in: folder).map(\.id)
        let order = [added[2], added[0], added[3], added[1]]
        source.setCustomOrder(order, in: folder)

        let editedID = order[1]
        let editedName = "\(editedID.uuidString)-r1.heic"
        try jpeg(hue: 0.5, size: CGSize(width: 30, height: 20)).write(to: PhotoFiles.editedURL(editedName))
        var recipe = EditRecipe()
        recipe.flipHorizontally()
        source.applyEdit(photoID: editedID, renderedFileName: editedName, recipe: recipe, pixelWidth: 30, pixelHeight: 20)
        source.createPreset(name: "旅行と未分類", folderIDs: [folder, sourceInbox], shuffle: true)

        let backup = directory.appendingPathComponent(BackupService.fileName(for: .now))
        var shares: [Double] = []
        try BackupService.write(LibraryStore.backupManifest(of: source.container, appVersion: "test"), to: backup) { shares.append($0) }
        XCTAssertEqual(shares.last, 1)
        attach(backup, name: "backup-sample")

        let restored = try BackupService.read(at: backup, skipping: target.allPhotoIDs()) { _ in }
        XCTAssertEqual(restored.failed, 0)
        XCTAssertEqual(target.applyRestore(restored), LibraryStore.RestoreSummary(photos: 5, folders: 1, presets: 1))

        let restoredFolder = try XCTUnwrap(target.folder(id: folder))
        XCTAssertEqual(restoredFolder.name, "旅行")
        XCTAssertEqual(restoredFolder.photoSort, .custom)
        XCTAssertEqual(target.photos(in: folder).map(\.id), order, "the custom order is kept")
        let targetInbox = try XCTUnwrap(target.inboxFolderID)
        XCTAssertEqual(target.photos(in: targetInbox).count, 1, "photos of 未分類 go into this library's 未分類")
        XCTAssertEqual(target.presets.first?.name, "旅行と未分類")
        XCTAssertEqual(target.presets.first?.folderIDs, [folder, targetInbox])
        XCTAssertEqual(target.presets.first?.shuffle, true)

        XCTAssertEqual(target.editRecipe(for: editedID), recipe)
        for original in source.photos(in: folder) {
            let copy = try XCTUnwrap(target.photos(in: folder).first { $0.id == original.id })
            XCTAssertNotEqual(copy.originalURL, original.originalURL, "restored files get new names")
            XCTAssertEqual(try Data(contentsOf: copy.originalURL), try Data(contentsOf: original.originalURL))
            XCTAssertEqual(try Data(contentsOf: copy.fileURL), try Data(contentsOf: original.fileURL))
            XCTAssertEqual(copy.hasEdit, original.hasEdit)
            XCTAssertEqual(copy.revision, original.revision)
            XCTAssertEqual(copy.pixelWidth, original.pixelWidth)
        }

        // Restoring again adds nothing; a photo deleted since comes back in its place.
        let again = try BackupService.read(at: backup, skipping: target.allPhotoIDs()) { _ in }
        XCTAssertTrue(again.photos.isEmpty)
        XCTAssertEqual(target.applyRestore(again), LibraryStore.RestoreSummary(photos: 0, folders: 0, presets: 0))
        target.deletePhotos([order[0]])
        let deleted = try BackupService.read(at: backup, skipping: target.allPhotoIDs()) { _ in }
        XCTAssertEqual(deleted.photos.map(\.record.id), [order[0]])
        XCTAssertEqual(target.applyRestore(deleted)?.photos, 1)
        XCTAssertEqual(target.photos(in: folder).map(\.id), order)
    }

    @MainActor
    func testMissingFilesAreLeftOut() throws {
        let directory = try makeDirectory()
        let source = try makeStore()
        defer {
            removeFiles(of: source)
            try? FileManager.default.removeItem(at: directory)
        }
        let inbox = try XCTUnwrap(source.inboxFolderID)
        XCTAssertTrue(source.addPhotos(try (0..<2).map { try storeImage($0, in: directory) }, to: inbox))
        let photos = source.photos(in: inbox)
        try FileManager.default.removeItem(at: photos[0].originalURL)

        let backup = directory.appendingPathComponent("backup.zip")
        try BackupService.write(LibraryStore.backupManifest(of: source.container, appVersion: "test"), to: backup) { _ in }
        let reader = try ZipReader(url: backup)
        XCTAssertEqual(reader.entries.count, 2, "the photo that is left and the manifest")
        let target = try makeStore()
        defer { removeFiles(of: target) }
        let restored = try BackupService.read(at: backup, skipping: []) { _ in }
        XCTAssertEqual(restored.photos.map(\.record.id), [photos[1].id])
        XCTAssertEqual(target.applyRestore(restored)?.photos, 1)
    }

    /// Files left by an import or a restore that never finished go at the next launch; files with a
    /// record, and files put there since the launch, stay.
    @MainActor
    func testFilesWithoutARecordAreRemoved() throws {
        let directory = try makeDirectory()
        let store = try makeStore()
        defer {
            removeFiles(of: store)
            try? FileManager.default.removeItem(at: directory)
        }
        let inbox = try XCTUnwrap(store.inboxFolderID)
        let left = try storeImage(1, in: directory)
        let leftURL = PhotoFiles.originalURL(left.fileName)
        defer { try? FileManager.default.removeItem(at: leftURL) }

        LibraryStore.removeUnrecordedFiles(of: store.container, addedBefore: .distantFuture)
        XCTAssertTrue(FileManager.default.fileExists(atPath: leftURL.path), "without any record nothing is removed")

        XCTAssertTrue(store.addPhotos([try storeImage(0, in: directory)], to: inbox))
        let photo = try XCTUnwrap(store.photos(in: inbox).first)
        let editedName = "\(photo.id.uuidString)-r1.heic"
        try jpeg(hue: 0.5).write(to: PhotoFiles.editedURL(editedName))
        store.applyEdit(photoID: photo.id, renderedFileName: editedName, recipe: EditRecipe(), pixelWidth: 40, pixelHeight: 30)

        LibraryStore.removeUnrecordedFiles(of: store.container, addedBefore: .now.addingTimeInterval(-3600))
        XCTAssertTrue(FileManager.default.fileExists(atPath: leftURL.path), "put there since the launch")
        LibraryStore.removeUnrecordedFiles(of: store.container, addedBefore: .now.addingTimeInterval(3600))
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftURL.path), "no photo uses it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.originalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: PhotoFiles.editedURL(editedName).path))
    }

    /// A manifest claiming a size and an edit number no photo has (a damaged or made-up backup):
    /// the size is read from the file, and the edit number is kept within bounds.
    @MainActor
    func testRestoreGoesByTheFilesNotTheManifest() async throws {
        let directory = try makeDirectory()
        let source = try makeStore()
        let target = try makeStore()
        defer {
            removeFiles(of: source)
            removeFiles(of: target)
            try? FileManager.default.removeItem(at: directory)
        }
        let folder = try XCTUnwrap(source.createFolder(named: "旅行"))
        XCTAssertTrue(source.addPhotos([try storeImage(1, in: directory)], to: folder))
        var manifest = try LibraryStore.backupManifest(of: source.container, appVersion: "test")
        manifest.photos[0].pixelWidth = 1_000_000_000_000_000_000
        manifest.photos[0].pixelHeight = 1
        manifest.photos[0].revision = .max
        let backup = directory.appendingPathComponent("made-up.zip")
        try BackupService.write(manifest, to: backup) { _ in }

        let restored = try BackupService.read(at: backup, skipping: []) { _ in }
        XCTAssertEqual(target.applyRestore(restored)?.photos, 1)
        let photo = try XCTUnwrap(target.photos(in: folder).first)
        XCTAssertEqual(photo.pixelWidth, 40, "the file is 40×30")
        XCTAssertEqual(photo.pixelHeight, 30)
        XCTAssertEqual(photo.revision, LibraryStore.maxRevision)

        // Even a recorded size that large only gives a thumbnail (it used to overflow and end the app).
        let huge = PhotoRef(id: UUID(), folderID: folder, fileURL: photo.fileURL, originalURL: photo.originalURL,
                            revision: 0, pixelWidth: 1_000_000_000_000_000_000, pixelHeight: 1,
                            addedAt: .now, takenAt: .now, hasEdit: false)
        let thumbnail = await ImagePipeline.shared.thumbnail(for: huge, pixelSide: 1000)
        XCTAssertNotNil(thumbnail)
    }

    // MARK: - Removing photos from the grid

    func testRemovedIndexes() {
        let refs = (0..<5).map { _ in
            PhotoRef(id: UUID(), folderID: UUID(), fileURL: URL(fileURLWithPath: "/a"), originalURL: URL(fileURLWithPath: "/a"),
                     revision: 0, pixelWidth: 1, pixelHeight: 1, addedAt: .now, takenAt: .now, hasEdit: false)
        }
        XCTAssertEqual(FolderPhotosModel.removedIndexes(from: refs, to: [refs[0], refs[2], refs[4]]), [1, 3])
        XCTAssertEqual(FolderPhotosModel.removedIndexes(from: refs, to: Array(refs.dropLast())), [4])
        XCTAssertEqual(FolderPhotosModel.removedIndexes(from: refs, to: []), [0, 1, 2, 3, 4])
        XCTAssertNil(FolderPhotosModel.removedIndexes(from: refs, to: refs), "nothing removed")
        XCTAssertNil(FolderPhotosModel.removedIndexes(from: refs, to: [refs[1], refs[0]]), "the order changed")
        XCTAssertNil(FolderPhotosModel.removedIndexes(from: Array(refs.prefix(2)), to: refs), "photos were added")
    }

    // MARK: - Helpers

    @MainActor
    private func makeStore() throws -> LibraryStore {
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func jpeg(hue: CGFloat, size: CGSize = CGSize(width: 40, height: 30)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor(hue: hue, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// An image put into Library's originals folder, as the import does.
    private func storeImage(_ index: Int, in directory: URL) throws -> PhotoFiles.Stored {
        let url = directory.appendingPathComponent("\(index).jpg")
        try jpeg(hue: CGFloat(index) / 10).write(to: url)
        return try PhotoFiles.adopt(url, move: false)
    }

    @MainActor
    private func removeFiles(of store: LibraryStore) {
        for photo in (try? LibraryStore.backupManifest(of: store.container, appVersion: ""))?.photos ?? [] {
            PhotoFiles.remove(fileName: photo.fileName, editedFileName: photo.editedFileName)
        }
    }

    private func attach(_ url: URL, name: String) {
        guard let data = try? Data(contentsOf: url) else { return XCTFail("\(name) could not be read") }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.zip-archive")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
