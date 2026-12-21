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

    /// From the default order (newest first), "カスタム" starts newest first.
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

    /// Switching to "カスタム" keeps the order shown until then, whichever it was, so that only
    /// the photos moved by hand change place.
    func testCustomOrderStartsFromTheOrderShownBefore() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = try insertPhotos(6, in: folder, store: store, start: 3_000_000)

        store.setPhotoSort(.addedOldest, for: folder)
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), photos.map(\.id), "oldest first, as shown before")

        store.setPhotoSort(.random, for: folder)
        let dealt = store.photos(in: folder).map(\.id)
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), dealt, "the random order, as shown before")

        // Chosen again while it is the order: the hand-made order stays.
        let order = Array(dealt.reversed())
        store.setCustomOrder(order, in: folder)
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), order)
    }

    /// Moving one photo writes only the photos whose place changed, also after photos came in in front.
    func testMovingAPhotoKeepsTheOthersPositions() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let photos = try insertPhotos(6, in: folder, store: store, start: 4_000_000)
        store.setPhotoSort(.addedOldest, for: folder)
        store.setPhotoSort(.custom, for: folder)
        photos[0].sortIndex = -3
        try store.container.mainContext.save()
        store.reload()

        let ids = photos.map(\.id)
        let order = [ids[0], ids[1], ids[3], ids[2], ids[4], ids[5]]
        store.setCustomOrder(order, in: folder)
        XCTAssertEqual(store.photos(in: folder).map(\.id), order)
        XCTAssertEqual(photos.map(\.sortIndex), [-3, 1, 3, 2, 4, 5])
    }

    /// Changing the number of columns keeps the photo under the fingers in place, but never scrolls
    /// past either end of the grid.
    func testColumnsNeverScrollPastTheEnds() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        _ = try insertPhotos(200, in: folder, store: store, start: 5_000_000)
        store.reload()
        let model = FolderPhotosModel(folderID: folder)
        model.reload(from: store)
        model.gridFrame = CGRect(x: 0, y: 0, width: 400, height: 5000)
        model.viewportFrame = CGRect(x: 0, y: 0, width: 400, height: 800)
        func anchor(_ index: Int, columns: Int) -> FolderPhotosModel.RevealAnchor? {
            model.columnsAnchor(for: model.photos[index].id, columns: columns, at: 0.5)
        }
        XCTAssertEqual(anchor(8, columns: 6), .top)
        XCTAssertEqual(anchor(100, columns: 4), .center)
        XCTAssertEqual(anchor(199, columns: 4), .bottom)
        XCTAssertNil(model.columnsAnchor(for: UUID(), columns: 4, at: 0.5))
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
