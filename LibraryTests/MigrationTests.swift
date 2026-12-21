import SwiftData
import XCTest
@testable import Library

/// A library saved before the "カスタム" order existed must still open after the update:
/// SwiftData adds `Photo.sortIndex` with its default value (lightweight migration).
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

    func testLibraryFromBeforeCustomOrderOpens() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Library.store")
        let folderID = UUID()

        do {
            let schema = Schema([Legacy.Photo.self])
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(Legacy.Photo(folderID: folderID, fileName: "old.heic", addedAt: .now))
            try context.save()
        }

        let schema = Schema([Folder.self, Library.Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let photos = try ModelContext(container).fetch(FetchDescriptor<Library.Photo>())
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.first?.folderID, folderID)
        XCTAssertEqual(photos.first?.fileName, "old.heic")
        XCTAssertEqual(photos.first?.sortIndex, 0)
    }
}
