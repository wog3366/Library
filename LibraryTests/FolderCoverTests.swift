import SwiftData
import XCTest
@testable import Library

/// "サムネイルに設定": a photo chosen as its folder's thumbnail, until it is released or leaves the
/// folder; and the custom slideshow's "終了したとき".
@MainActor
final class FolderCoverTests: XCTestCase {
    private func makeStore() throws -> LibraryStore {
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
    }

    private func insertPhotos(_ count: Int, in folderID: UUID, store: LibraryStore, start: TimeInterval) throws -> [Photo] {
        let base = Date(timeIntervalSinceReferenceDate: start)
        let photos = (0..<count).map { offset in
            Photo(folderID: folderID, fileName: "\(start)-\(offset).heic", addedAt: base.addingTimeInterval(Double(offset)),
                  takenAt: base, pixelWidth: 4, pixelHeight: 3, fileSize: 1)
        }
        photos.forEach { store.container.mainContext.insert($0) }
        try store.container.mainContext.save()
        return photos
    }

    func testPinnedPhotoIsTheCoverUntilReleased() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = try insertPhotos(3, in: folder, store: store, start: 1_000_000)
        store.setCover(photos[0].id, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[0].id, "the pinned photo is the thumbnail")
        XCTAssertEqual(store.folder(id: folder)?.hasPinnedCover, true)

        store.setCover(nil, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.hasPinnedCover, false)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[2].id, "then the first photo (newest) again")
    }

    func testPhotoOfAnotherFolderIsNotPinned() throws {
        let store = try makeStore()
        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        let inB = try insertPhotos(1, in: b, store: store, start: 1_000_000)
        store.setCover(inB[0].id, for: a)
        XCTAssertEqual(store.folder(id: a)?.hasPinnedCover, false)
    }

    func testMovingOrDeletingThePinnedPhotoReleasesIt() throws {
        let store = try makeStore()
        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        let photos = try insertPhotos(3, in: a, store: store, start: 1_000_000)
        store.setCover(photos[0].id, for: a)
        store.movePhotos([photos[0].id], to: b)
        XCTAssertEqual(store.folder(id: a)?.hasPinnedCover, false, "a photo moved away is no longer the thumbnail")
        XCTAssertEqual(store.folder(id: b)?.hasPinnedCover, false, "nor that of the folder it went to")

        store.setCover(photos[1].id, for: a)
        store.deletePhotos([photos[1].id])
        XCTAssertEqual(store.folder(id: a)?.hasPinnedCover, false)
        XCTAssertEqual(store.folder(id: a)?.cover?.id, photos[2].id)
    }

    /// The pinned photo and "元の画面に戻る" are in the backup; a backup without them still restores.
    func testBackupKeepsThePinnedCoverAndTheSlideshowEnding() throws {
        let source = try makeStore()
        let a = try XCTUnwrap(source.createFolder(named: "A"))
        let photos = try insertPhotos(2, in: a, store: source, start: 1_000_000)
        source.setCover(photos[0].id, for: a)
        source.createPreset(name: "1", folderIDs: [a], shuffle: false, returnsToStart: true, verticalScroll: true)
        let preset = try XCTUnwrap(source.presets.first)
        XCTAssertTrue(preset.returnsToStart)
        XCTAssertTrue(preset.verticalScroll)
        let manifest = try LibraryStore.backupManifest(of: source.container, appVersion: "test")
        XCTAssertEqual(manifest.folders.first { $0.id == a }?.coverPhotoID, photos[0].id)
        XCTAssertEqual(manifest.presets.first?.returnsToStart, true)
        XCTAssertEqual(manifest.presets.first?.verticalScroll, true)

        let target = try makeStore()
        XCTAssertNotNil(target.applyRestore(BackupService.Restored(manifest: manifest, photos: [], failed: 0)))
        let folders = try target.container.mainContext.fetch(FetchDescriptor<Folder>())
        XCTAssertEqual(folders.first { $0.id == a }?.coverPhotoID, photos[0].id)
        XCTAssertEqual(target.presets.first?.returnsToStart, true)
        XCTAssertEqual(target.presets.first?.verticalScroll, true)

        // A backup from before 1.0.6 has neither.
        let json = try JSONEncoder().encode(manifest)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        object["folders"] = (object["folders"] as? [[String: Any]])?.map { $0.filter { $0.key != "coverPhotoID" } }
        object["presets"] = (object["presets"] as? [[String: Any]])?.map { $0.filter { $0.key != "returnsToStart" && $0.key != "verticalScroll" } }
        let old = try JSONDecoder().decode(BackupManifest.self, from: JSONSerialization.data(withJSONObject: object))
        let fresh = try makeStore()
        XCTAssertNotNil(fresh.applyRestore(BackupService.Restored(manifest: old, photos: [], failed: 0)))
        XCTAssertEqual(fresh.presets.first?.returnsToStart, false)
        XCTAssertEqual(fresh.presets.first?.verticalScroll, false)

        // Editing the slideshow changes it.
        source.updatePreset(preset.id, name: "1", folderIDs: [a], shuffle: false, returnsToStart: false, verticalScroll: false)
        XCTAssertEqual(source.presets.first?.returnsToStart, false)
        XCTAssertEqual(source.presets.first?.verticalScroll, false)
    }
}
