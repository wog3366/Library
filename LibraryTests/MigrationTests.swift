import SwiftData
import XCTest
@testable import Library

/// A library saved by an earlier version must still open after the update: SwiftData adds the
/// new attributes (`Photo.sortIndex` in 1.0.2, `Photo.shuffleIndex` in 1.0.4, `Folder.sortIndex`
/// and `SlideshowPreset.sortIndex` in 1.0.5) with their default values (lightweight migration).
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
