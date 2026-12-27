import SwiftData
import XCTest
@testable import Library

/// A library saved by an earlier version must still open after the update: SwiftData adds the
/// new attributes (`Photo.sortIndex` in 1.0.2, `Photo.shuffleIndex` in 1.0.4, `Folder.sortIndex`
/// and `SlideshowPreset.sortIndex` in 1.0.5, the kinds and what a folder shows in 1.1.0, the random order
/// of folders of the Photos app in 1.2.0) with their default values (lightweight migration).
final class MigrationTests: XCTestCase {
    /// `Photo` exactly as it was stored up to version 1.0.1.
    enum Legacy {
        @Model
        final class Photo {
            #Index<Photo>([\.folderID, \.addedAt], [\.folderID, \.takenAt])

            @Attribute(.unique) var id: UUID
            var folderID: UUID
            var fileName: String
            var editedFileName: String?
            var editRecipe: Data?
            var addedAt: Date
            var takenAt: Date
            var pixelWidth: Int
            var pixelHeight: Int
            var fileSize: Int
            var revision: Int

            init(folderID: UUID, fileName: String, addedAt: Date) {
                self.id = UUID()
                self.folderID = folderID
                self.fileName = fileName
                self.editedFileName = nil
                self.editRecipe = nil
                self.addedAt = addedAt
                self.takenAt = addedAt
                self.pixelWidth = 40
                self.pixelHeight = 30
                self.fileSize = 1
                self.revision = 0
            }
        }
    }

    /// `Photo` exactly as it was stored in versions 1.0.2 and 1.0.3.
    enum Legacy103 {
        @Model
        final class Photo {
            #Index<Photo>([\.folderID, \.addedAt], [\.folderID, \.takenAt])

            @Attribute(.unique) var id: UUID
            var folderID: UUID
            var fileName: String
            var editedFileName: String?
            var editRecipe: Data?
            var addedAt: Date
            var takenAt: Date
            var pixelWidth: Int
            var pixelHeight: Int
            var fileSize: Int
            var revision: Int
            var sortIndex: Double = 0

            init(folderID: UUID, fileName: String, addedAt: Date, sortIndex: Double) {
                self.id = UUID()
                self.folderID = folderID
                self.fileName = fileName
                self.editedFileName = nil
                self.editRecipe = nil
                self.addedAt = addedAt
                self.takenAt = addedAt
                self.pixelWidth = 40
                self.pixelHeight = 30
                self.fileSize = 1
                self.revision = 0
                self.sortIndex = sortIndex
            }
        }
    }

    /// `Folder` and `SlideshowPreset` exactly as they were stored up to version 1.0.4.
    enum Legacy104 {
        @Model
        final class Folder {
            @Attribute(.unique) var id: UUID
            var name: String
            var createdAt: Date
            var lastAddedAt: Date?
            var isSystemInbox: Bool
            var photoSortRaw: String

            init(name: String) {
                self.id = UUID()
                self.name = name
                self.createdAt = .now
                self.lastAddedAt = nil
                self.isSystemInbox = false
                self.photoSortRaw = PhotoSort.addedNewest.rawValue
            }
        }

        @Model
        final class SlideshowPreset {
            @Attribute(.unique) var id: UUID
            var name: String
            var folderIDs: [UUID]
            var shuffle: Bool
            var createdAt: Date

            init(name: String, folderIDs: [UUID]) {
                self.id = UUID()
                self.name = name
                self.folderIDs = folderIDs
                self.shuffle = true
                self.createdAt = .now
            }
        }
    }

    /// `Folder` and `Photo` exactly as they were stored in versions 1.0.6 and 1.0.7.
    enum Legacy107 {
        @Model
        final class Folder {
            @Attribute(.unique) var id: UUID
            var name: String
            var createdAt: Date
            var lastAddedAt: Date?
            var isSystemInbox: Bool
            var photoSortRaw: String
            var sortIndex: Double = 0
            var coverPhotoID: UUID?

            init(name: String) {
                self.id = UUID()
                self.name = name
                self.createdAt = .now
                self.lastAddedAt = .now
                self.isSystemInbox = false
                self.photoSortRaw = PhotoSort.custom.rawValue
            }
        }

        @Model
        final class Photo {
            #Index<Photo>([\.folderID, \.addedAt], [\.folderID, \.takenAt], [\.folderID, \.sortIndex], [\.folderID, \.shuffleIndex])

            @Attribute(.unique) var id: UUID
            var folderID: UUID
            var fileName: String
            var editedFileName: String?
            var editRecipe: Data?
            var addedAt: Date
            var takenAt: Date
            var pixelWidth: Int
            var pixelHeight: Int
            var fileSize: Int
            var revision: Int
            var sortIndex: Double = 0
            var shuffleIndex: Double = 0

            init(folderID: UUID, fileName: String, sortIndex: Double) {
                self.id = UUID()
                self.folderID = folderID
                self.fileName = fileName
                self.editedFileName = nil
                self.editRecipe = nil
                self.addedAt = .now
                self.takenAt = .now
                self.pixelWidth = 40
                self.pixelHeight = 30
                self.fileSize = 1
                self.revision = 0
                self.sortIndex = sortIndex
            }
        }
    }

    @MainActor
    func testLibraryFromBeforeVideosOpens() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Library.store")

        let folderID: UUID
        let photoIDs: [UUID]
        do {
            let schema = Schema([Legacy107.Folder.self, Legacy107.Photo.self, SlideshowPreset.self])
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
            let folder = Legacy107.Folder(name: "旅行")
            let photos = (0..<3).map { Legacy107.Photo(folderID: folder.id, fileName: "\($0).heic", sortIndex: Double($0)) }
            folder.coverPhotoID = photos[1].id
            folderID = folder.id
            photoIDs = photos.map(\.id)
            context.insert(folder)
            photos.forEach { context.insert($0) }
            try context.save()
        }

        let schema = Schema([Folder.self, Library.Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let store = LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
        let folder = try XCTUnwrap(store.folder(id: folderID))
        XCTAssertEqual(folder.name, "旅行")
        XCTAssertTrue(folder.showsImages && folder.showsVideos)
        XCTAssertNil(folder.source)
        XCTAssertEqual(folder.count, 3)
        XCTAssertEqual(folder.cover?.id, photoIDs[1])
        XCTAssertEqual(store.photos(in: folderID).map(\.id), photoIDs, "all are shown, in their order")
        XCTAssertTrue(store.photos(in: folderID).allSatisfy { $0.kind == .image && !$0.isOnDevice })
        let model = try XCTUnwrap(store.container.mainContext.fetch(FetchDescriptor<Folder>()).first { $0.id == folderID })
        XCTAssertEqual(model.shuffleSeed, 0)
        XCTAssertNil(model.shuffledAt)
    }

    func testFoldersAndSlideshowsFromBeforeTheirOrderOpen() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Library.store")

        let folderID: UUID
        do {
            let schema = Schema([Legacy104.Folder.self, Legacy104.SlideshowPreset.self])
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            let folder = Legacy104.Folder(name: "旅行")
            folderID = folder.id
            context.insert(folder)
            context.insert(Legacy104.SlideshowPreset(name: "旅行の写真", folderIDs: [folder.id]))
            try context.save()
        }

        let schema = Schema([Folder.self, Library.Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let context = ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
        let folders = try context.fetch(FetchDescriptor<Folder>())
        XCTAssertEqual(folders.map(\.name), ["旅行"])
        XCTAssertEqual(folders.first?.sortIndex, 0)
        let presets = try context.fetch(FetchDescriptor<SlideshowPreset>())
        XCTAssertEqual(presets.map(\.name), ["旅行の写真"])
        XCTAssertEqual(presets.first?.folderIDs, [folderID])
        XCTAssertEqual(presets.first?.sortIndex, 0)
        XCTAssertEqual(presets.first?.verticalScroll, false)
    }

    /// 1.1.0 and 1.2.0 could show a Google account. Its folders are gone; what was saved from them stays.
    @MainActor
    func testTheFoldersOfAGoogleAccountAreGone() throws {
        let schema = Schema([Folder.self, Library.Photo.self, SlideshowPreset.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let album = Folder(name: "旅行"), drive = Folder(name: "Googleドライブ"), device = Folder(name: "")
        drive.sourceRaw = "google.drive"
        device.sourceRaw = "device"
        [album, drive, device].forEach { context.insert($0) }
        func photo(_ key: String, in folder: Folder, isOnline: Bool, isHidden: Bool = false) -> UUID {
            let photo = Library.Photo(folderID: folder.id, fileName: key + ".jpg", addedAt: .now, takenAt: .now,
                                      pixelWidth: 4, pixelHeight: 3, fileSize: 1)
            photo.sourceKey = key
            photo.isOnline = isOnline
            photo.isHidden = isHidden
            context.insert(photo)
            return photo.id
        }
        _ = photo("drive:a", in: drive, isOnline: true)
        _ = photo("drive:b", in: drive, isOnline: true, isHidden: true)
        let hidden = photo("device:c", in: device, isOnline: true, isHidden: true)
        let saved = photo("drive:d", in: album, isOnline: false)
        context.insert(SlideshowPreset(name: "ぜんぶ", folderIDs: [drive.id, album.id], shuffle: false))
        try context.save()

        let store = LibraryStore(container: container)
        XCTAssertNil(store.folder(id: drive.id))
        XCTAssertEqual(store.allPhotoIDs(), [saved, hidden])
        XCTAssertEqual(store.photos(in: album.id).map(\.id), [saved])
        XCTAssertEqual(store.presets.first?.folderIDs, [album.id])
        XCTAssertEqual(store.deviceFolder(.everything)?.id, device.id, "the Photos app is still shown")
    }

    /// So are the key to the account, its settings and what was read from it.
    @MainActor
    func testTheGoogleAccountIsForgotten() throws {
        let key = KeychainEntry(name: "google")
        try key.write(Data("key".utf8))
        UserDefaults.standard.set("1-a.apps.googleusercontent.com", forKey: "googleClientID")
        let directory = URL.cachesDirectory.appendingPathComponent("Online", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        LibraryStore.forgetGoogleAccount()
        XCTAssertNil(try key.load())
        XCTAssertNil(UserDefaults.standard.object(forKey: "googleClientID"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        LibraryStore.forgetGoogleAccount()
    }

    /// Saves one photo with an old `Photo`, then opens the store with today's models.
    private func reopen<Old: PersistentModel>(_ old: Old.Type, saving photo: () -> Old) throws -> [Library.Photo] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Library.store")

        do {
            let schema = Schema([old])
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(photo())
            try context.save()
        }

        let schema = Schema([Folder.self, Library.Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return try ModelContext(container).fetch(FetchDescriptor<Library.Photo>())
    }

    func testLibraryFromBeforeCustomOrderOpens() throws {
        let folderID = UUID()
        let photos = try reopen(Legacy.Photo.self) { Legacy.Photo(folderID: folderID, fileName: "old.heic", addedAt: .now) }
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.first?.folderID, folderID)
        XCTAssertEqual(photos.first?.fileName, "old.heic")
        XCTAssertEqual(photos.first?.sortIndex, 0)
        XCTAssertEqual(photos.first?.shuffleIndex, 0)
    }

    func testLibraryFromBeforeRandomOrderOpens() throws {
        let folderID = UUID()
        let photos = try reopen(Legacy103.Photo.self) {
            Legacy103.Photo(folderID: folderID, fileName: "custom.heic", addedAt: .now, sortIndex: -7)
        }
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.first?.folderID, folderID)
        XCTAssertEqual(photos.first?.fileName, "custom.heic")
        XCTAssertEqual(photos.first?.sortIndex, -7, "the custom order is kept")
        XCTAssertEqual(photos.first?.shuffleIndex, 0)
    }
}
