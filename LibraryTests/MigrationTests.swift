import SwiftData
import XCTest
@testable import Library

/// A library saved by an earlier version must still open after the update: SwiftData adds the
/// new `Photo` attributes (`sortIndex` in 1.0.2, `shuffleIndex` in 1.0.4) with their default
/// values (lightweight migration).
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
