import SwiftData
import XCTest
@testable import Library

/// How long everyday actions take with many photos in one folder, on a store kept on disk as in
/// the app. The times are attached as "scale-timings" (CI prints them); the limit only catches
/// something going badly wrong. 40,000 photos is also more values than one query can hold, which
/// moving or deleting all of them needs.
@MainActor
final class LibraryScaleTests: XCTestCase {
    private static let count = 40_000
    private var timings: [String] = []

    func testEverydayActionsWithManyPhotos() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("scale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: directory.appendingPathComponent("Scale.store"))
        let store = LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
        let folder = try XCTUnwrap(store.createFolder(named: "多い"))
        let other = try XCTUnwrap(store.createFolder(named: "別"))

        let base = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let items = (0..<Self.count).map { offset in
            PhotoFiles.Stored(fileName: "scale-\(offset).heic",
                              info: ImageFileInfo(pixelWidth: 4032, pixelHeight: 3024, typeIdentifier: "public.heic",
                                                  captureDate: nil),
                              fileSize: 1, addedAt: base.addingTimeInterval(Double(offset)))
        }
        XCTAssertTrue(time("add all") { store.addPhotos(items, to: folder) })

        let photos = time("open the folder (新しい順)") { store.photos(in: folder) }
        XCTAssertEqual(photos.count, Self.count)
        time("choose ランダム") { store.setPhotoSort(.random, for: folder) }
        let shuffled = time("open the folder (ランダム)") { store.photos(in: folder) }
        time("choose カスタム") { store.setPhotoSort(.custom, for: folder) }
        XCTAssertEqual(time("open the folder (カスタム)") { store.photos(in: folder) }.map(\.id), shuffled.map(\.id),
                       "カスタム starts from the order shown before")
        time("delete one photo") { store.deletePhotos([photos[0].id]) }
        time("move all the others") { store.movePhotos(Set(photos.dropFirst().map(\.id)), to: other) }
        XCTAssertEqual(store.photos(in: other).count, Self.count - 1)
        XCTAssertEqual(store.folder(id: folder)?.count, 0)
        time("delete all") { store.deletePhotos(Set(photos.dropFirst().map(\.id))) }
        XCTAssertEqual(store.folder(id: other)?.count, 0)

        // As many in the Photos app, some of them hidden, and saved in Library before.
        store.setDeviceAccess(true)
        store.addOnlineFolder(.device(album: nil))
        let device = try XCTUnwrap(store.onlineFolder(.device(album: nil))).id
        let found = (0..<Self.count).reversed().map { offset in
            DevicePhoto(id: UUID(), key: "device:\(offset)", addedAt: base + Double(offset), takenAt: base + Double(offset * 7919 % 100_003),
                        pixelWidth: 4032, pixelHeight: 3024, kind: .image, duration: 0, revision: 0)
        }
        time("show the Photos app") { store.setDevicePhotos(found, title: nil, in: device) }
        XCTAssertEqual(time("open it (新しい順)") { store.photos(in: device) }.count, Self.count)
        time("hide one of its photos") { store.deletePhotos([found[0].id]) }
        time("choose 撮影日順 there") { store.setPhotoSort(.takenNewest, for: device) }
        XCTAssertEqual(time("open it (撮影日順)") { store.photos(in: device) }.count, Self.count - 1)
        time("choose ランダム there") { store.setPhotoSort(.random, for: device) }
        XCTAssertEqual(time("open it (ランダム)") { store.photos(in: device) }.count, Self.count - 1)

        let attachment = XCTAttachment(data: Data(timings.joined(separator: "\n").utf8),
                                       uniformTypeIdentifier: "public.plain-text")
        attachment.name = "scale-timings"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func time<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try work()
        let seconds = ProcessInfo.processInfo.systemUptime - start
        let line = String(format: "%@ (%d photos): %.2f s", label, Self.count, seconds)
        timings.append(line)
        print("SCALE " + line)
        XCTAssertLessThan(seconds, 60, label)
        return result
    }
}
