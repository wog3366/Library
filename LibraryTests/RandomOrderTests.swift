import SwiftData
import XCTest
@testable import Library

/// The "ランダム" order: a new order each time it is chosen; photos added or moved in later come
/// first, newest first, and the others keep their places.
@MainActor
final class RandomOrderTests: XCTestCase {
    private func makeStore() throws -> LibraryStore {
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
    }

    /// Records photos the way an import does (no files are needed for the records).
    private func addPhotos(_ count: Int, to folderID: UUID, store: LibraryStore, start: TimeInterval) -> [UUID] {
        let base = Date(timeIntervalSinceReferenceDate: start)
        let items = (0..<count).map { offset in
            PhotoFiles.Stored(fileName: "\(start)-\(offset).heic",
                              info: ImageFileInfo(pixelWidth: 4, pixelHeight: 3, typeIdentifier: "public.heic", captureDate: nil),
                              fileSize: 1, addedAt: base.addingTimeInterval(Double(offset)))
        }
        XCTAssertTrue(store.addPhotos(items, to: folderID))
        let names = Set(items.map(\.fileName))
        return ((try? LibraryStore.backupManifest(of: store.container, appVersion: ""))?.photos ?? [])
            .filter { names.contains($0.fileName) }
            .sorted { $0.addedAt < $1.addedAt }
            .map(\.id)
    }

    func testChoosingRandomDealsANewOrderEveryTime() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = addPhotos(12, to: folder, store: store, start: 1_000_000)

        store.setPhotoSort(.random, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.photoSort, .random)
        let first = store.photos(in: folder).map(\.id)
        XCTAssertEqual(Set(first), Set(photos), "every photo is still there once")
        XCTAssertEqual(store.photos(in: folder).map(\.id), first, "the order stays until ランダム is chosen again")
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, first.first, "the cover follows the order")

        // Chosen again while it is already the folder's order: a new order (12! orders, so
        // getting the same one twice in a row is out of the question in practice).
        store.setPhotoSort(.random, for: folder)
        let second = store.photos(in: folder).map(\.id)
        XCTAssertEqual(Set(second), Set(photos))
        XCTAssertNotEqual(second, first)
        XCTAssertNotEqual(second, photos.reversed(), "not simply newest first")
    }

    func testPhotosAddedOrMovedInComeFirst() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let other = try XCTUnwrap(store.createFolder(named: "B"))
        _ = addPhotos(6, to: folder, store: store, start: 1_000_000)
        let elsewhere = addPhotos(2, to: other, store: store, start: 3_000_000)
        store.setPhotoSort(.random, for: folder)
        let dealt = store.photos(in: folder).map(\.id)

        let added = addPhotos(3, to: folder, store: store, start: 2_000_000)
        XCTAssertEqual(store.photos(in: folder).map(\.id), added.reversed() + dealt,
                       "new photos first, newest first; the others keep their order")

        store.movePhotos(Set(elsewhere), to: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), elsewhere.reversed() + added.reversed() + dealt)

        // Removing photos leaves the others in place.
        store.deletePhotos([dealt[2]])
        XCTAssertEqual(store.photos(in: folder).map(\.id),
                       elsewhere.reversed() + added.reversed() + dealt.filter { $0 != dealt[2] })
    }

    /// The positions "ランダム" deals do not leak into the other orders.
    func testOtherOrdersIgnoreTheRandomPositions() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = addPhotos(5, to: folder, store: store, start: 1_000_000)
        store.setPhotoSort(.random, for: folder)

        store.setPhotoSort(.addedOldest, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), photos)
        store.setPhotoSort(.addedNewest, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), photos.reversed())
        // "カスタム" starts from the order shown until then: newest first here, not the random one.
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), photos.reversed())
    }

    func testBackupKeepsTheRandomOrder() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        _ = addPhotos(6, to: folder, store: store, start: 1_000_000)
        store.setPhotoSort(.random, for: folder)
        let manifest = try LibraryStore.backupManifest(of: store.container, appVersion: "test")
        XCTAssertEqual(manifest.folders.first { $0.id == folder }?.photoSort, PhotoSort.random.rawValue)

        // A backup made before version 1.0.4 has no "ランダム" positions; it still reads.
        let encoded = try JSONEncoder().encode(manifest)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var photos = try XCTUnwrap(json["photos"] as? [[String: Any]])
        XCTAssertNotNil(photos.first?["shuffleIndex"])
        for index in photos.indices { photos[index].removeValue(forKey: "shuffleIndex") }
        json["photos"] = photos
        let old = try JSONDecoder().decode(BackupManifest.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.photos.count, 6)
        XCTAssertTrue(old.photos.allSatisfy { $0.shuffleIndex == nil })
    }
}
