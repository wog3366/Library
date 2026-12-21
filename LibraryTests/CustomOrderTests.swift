import SwiftData
import XCTest
@testable import Library

@MainActor
final class CustomOrderTests: XCTestCase {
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

    func testCustomOrderStartsNewestFirstAndKeepsTheChosenOrder() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = try insertPhotos(4, in: folder, store: store, start: 1_000_000)
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), photos.reversed().map(\.id))

        let order = [photos[1].id, photos[3].id, photos[0].id, photos[2].id]
        store.setCustomOrder(order, in: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), order)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[1].id, "the cover follows the custom order")
    }

    func testMovedPhotosComeFirst() throws {
        let store = try makeStore()
        let target = try XCTUnwrap(store.createFolder(named: "A"))
        let source = try XCTUnwrap(store.createFolder(named: "B"))
        let existing = try insertPhotos(3, in: target, store: store, start: 2_000_000)
        let moving = try insertPhotos(2, in: source, store: store, start: 1_000)
        store.setPhotoSort(.custom, for: target)
        let order = existing.map(\.id)
        store.setCustomOrder(order, in: target)

        store.movePhotos(Set(moving.map(\.id)), to: target)
        // Newest of the moved photos first, then the order chosen before.
        XCTAssertEqual(store.photos(in: target).map(\.id), [moving[1].id, moving[0].id] + order)
    }
}
