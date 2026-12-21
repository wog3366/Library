import SwiftData
import XCTest
@testable import Library

/// The folder order "カスタム" (folders dragged on the home screen) and the order of the custom
/// slideshows (Settings).
@MainActor
final class FolderAndPresetOrderTests: XCTestCase {
    private func makeStore() throws -> LibraryStore {
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
    }

    func testDraggedFolderOrderIsKept() throws {
        let store = try makeStore()
        let inbox = try XCTUnwrap(store.inboxFolderID)
        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        let c = try XCTUnwrap(store.createFolder(named: "C"))

        // "未分類" can be moved too.
        store.setFolderOrder([a, inbox, c, b])
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [a, inbox, c, b])
        // The other orders still start with "未分類".
        XCTAssertEqual(FolderSort.name.sorted(store.folders).map(\.id), [inbox, a, b, c])

        // A new folder comes first, like a new photo.
        let d = try XCTUnwrap(store.createFolder(named: "D"))
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [d, a, inbox, c, b])
    }

    func testFoldersNotListedFollowInTheirOrder() throws {
        let store = try makeStore()
        let inbox = try XCTUnwrap(store.inboxFolderID)
        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        store.setFolderOrder([inbox, a, b])
        store.setFolderOrder([b])
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [b, inbox, a])
        // An unknown ID and a repeated one change nothing else.
        store.setFolderOrder([UUID(), a, a])
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [a, b, inbox])
    }

    /// An empty "未分類" is not on the home screen; folders dragged there leave it in its place.
    func testEmptyInboxIsHiddenAndKeepsItsPlace() throws {
        let store = try makeStore()
        let inbox = try XCTUnwrap(store.inboxFolderID)
        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        store.setFolderOrder([a, inbox, b])
        let all = FolderSort.custom.sorted(store.folders)
        XCTAssertEqual(all.filter(\.isShownOnHome).map(\.id), [a, b], "an empty 未分類 is hidden")

        store.setFolderOrder(FolderSummary.homeOrder([b, a], keepingHiddenOf: all))
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [b, inbox, a])
        // Last in the order, it stays last.
        store.setFolderOrder([a, b, inbox])
        store.setFolderOrder(FolderSummary.homeOrder([b, a], keepingHiddenOf: FolderSort.custom.sorted(store.folders)))
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).map(\.id), [b, a, inbox])

        // With a photo it is shown again; other folders are shown even when empty.
        let base = Date(timeIntervalSinceReferenceDate: 1_000_000)
        store.container.mainContext.insert(Photo(folderID: inbox, fileName: "1.heic", addedAt: base, takenAt: base,
                                                 pixelWidth: 4, pixelHeight: 3, fileSize: 1))
        try store.container.mainContext.save()
        store.reload()
        XCTAssertEqual(FolderSort.custom.sorted(store.folders).filter(\.isShownOnHome).map(\.id), [b, a, inbox])
    }

    func testPresetsMoveAndNewOnesComeLast() throws {
        let store = try makeStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        for name in ["1", "2", "3"] {
            store.createPreset(name: name, folderIDs: [folder], shuffle: false)
        }
        XCTAssertEqual(store.presets.map(\.name), ["1", "2", "3"])

        // As \`onMove\` reports it: the last one to the top, then the first one to the end.
        store.movePresets(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(store.presets.map(\.name), ["3", "1", "2"])
        store.movePresets(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(store.presets.map(\.name), ["1", "2", "3"])
        store.movePresets(fromOffsets: IndexSet([0, 1]), toOffset: 3)
        XCTAssertEqual(store.presets.map(\.name), ["3", "1", "2"])

        store.createPreset(name: "4", folderIDs: [folder], shuffle: false)
        XCTAssertEqual(store.presets.map(\.name), ["3", "1", "2", "4"])
    }

    /// A backup keeps both orders; a backup from before 1.0.5 (no order) still restores.
    func testBackupKeepsTheOrders() throws {
        let source = try makeStore()
        let inbox = try XCTUnwrap(source.inboxFolderID)
        let a = try XCTUnwrap(source.createFolder(named: "A"))
        let b = try XCTUnwrap(source.createFolder(named: "B"))
        source.setFolderOrder([b, inbox, a])
        source.createPreset(name: "1", folderIDs: [a], shuffle: false)
        source.createPreset(name: "2", folderIDs: [b], shuffle: false)
        source.movePresets(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        let manifest = try LibraryStore.backupManifest(of: source.container, appVersion: "test")

        let target = try makeStore()
        let restored = BackupService.Restored(manifest: manifest, photos: [], failed: 0)
        XCTAssertEqual(target.applyRestore(restored), LibraryStore.RestoreSummary(photos: 0, folders: 2, presets: 2))
        let targetInbox = try XCTUnwrap(target.inboxFolderID)
        let restoredOrder = FolderSort.custom.sorted(target.folders).map(\.id).filter { $0 != targetInbox }
        XCTAssertEqual(restoredOrder, [b, a])
        XCTAssertEqual(target.presets.map(\.name), ["2", "1"])

        // The manifest of an older version has no order: it is read, and the folders come back.
        let json = try JSONEncoder().encode(manifest)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        object["folders"] = (object["folders"] as? [[String: Any]])?.map { $0.filter { $0.key != "sortIndex" } }
        object["presets"] = (object["presets"] as? [[String: Any]])?.map { $0.filter { $0.key != "sortIndex" } }
        let old = try JSONDecoder().decode(BackupManifest.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.folders.first?.sortIndex)
        let fresh = try makeStore()
        XCTAssertEqual(fresh.applyRestore(BackupService.Restored(manifest: old, photos: [], failed: 0))?.folders, 2)
        XCTAssertEqual(Set(fresh.presets.map(\.name)), ["1", "2"])
    }
}
