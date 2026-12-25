import Photos
import SwiftData
import XCTest
@testable import Library

/// The folders that show the Photos app, without the Photos app.
@MainActor
final class DeviceFolderTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// A higher `number` came in later.
    private func photo(_ number: Int, taken: Int? = nil, kind: MediaKind = .image, in folderID: UUID) -> DevicePhoto {
        let identifier = String(format: "%08X-0000-4000-8000-000000000000/L0/001", number)
        return DevicePhoto(id: DevicePhoto.id(of: identifier, in: folderID), key: DevicePhoto.keyPrefix + identifier,
                           addedAt: start + Double(number), takenAt: start + Double(taken ?? number),
                           pixelWidth: 40, pixelHeight: 30, kind: kind, duration: kind == .video ? 5 : 0, revision: 0)
    }

    private func numbers(_ photos: [PhotoRef]) -> [Int] {
        photos.compactMap { $0.device.flatMap { Int(DevicePhoto.identifier(in: $0.key).prefix(8), radix: 16) } }
    }

    /// A folder of the Photos app with the photos `numbers`, the last one added first.
    private func fill(_ source: DeviceSource = .everything, name: String? = nil, of store: LibraryStore,
                      with numbers: [Int]) throws -> UUID {
        store.setDeviceAccess(true)
        store.addDeviceFolder(source, name: name)
        let folder = try XCTUnwrap(store.deviceFolder(source)).id
        store.setDevicePhotos(numbers.map { photo($0, in: folder) }, title: name, in: folder)
        return folder
    }

    private func file(_ name: String) -> PhotoFiles.Stored {
        PhotoFiles.Stored(fileName: name, info: ImageFileInfo(pixelWidth: 40, pixelHeight: 30, typeIdentifier: "public.jpeg",
                                                              captureDate: nil), fileSize: 1, addedAt: .now)
    }

    func testTheFolderShowsThePhotosApp() throws {
        let store = try makeMemoryStore()
        store.setDeviceAccess(true)
        store.addDeviceFolder(.everything)
        store.addDeviceFolder(.everything)
        XCTAssertEqual(store.folders.filter { $0.source != nil }.count, 1)
        var folder = try XCTUnwrap(store.deviceFolder(.everything))
        XCTAssertTrue(folder.isReading, "nothing is known yet")
        XCTAssertTrue(folder.isShownOnHome)
        XCTAssertEqual(folder.name, "写真")
        XCTAssertEqual(folder.markSymbol, "photo.fill")
        XCTAssertFalse(folder.photoSorts.contains(.custom), "photos of the Photos app are not arranged here")

        _ = try fill(of: store, with: [3, 2, 1])
        folder = try XCTUnwrap(store.folder(id: folder.id))
        XCTAssertFalse(folder.isReading)
        XCTAssertEqual(folder.count, 3)
        XCTAssertEqual(numbers(store.photos(in: folder.id)), [3, 2, 1])
        XCTAssertEqual(folder.cover?.id, store.photos(in: folder.id).first?.id)
        XCTAssertFalse(try XCTUnwrap(folder.cover).canBeEdited)
        XCTAssertTrue(store.allPhotoIDs().isEmpty, "none of them is recorded")

        // It follows what is in the Photos app now.
        _ = try fill(of: store, with: [4, 3, 1])
        XCTAssertEqual(numbers(store.photos(in: folder.id)), [4, 3, 1])
        _ = try fill(of: store, with: [])
        XCTAssertEqual(store.folder(id: folder.id)?.count, 0)
        XCTAssertEqual(store.folder(id: folder.id)?.isReading, false)
        XCTAssertEqual(store.folder(id: folder.id)?.isShownOnHome, true, "also while there is nothing in it")
    }

    func testTheOrders() throws {
        let store = try makeMemoryStore()
        let folder = try fill(of: store, with: [])
        // Added 5, 4, 3, 2, 1; taken 2, 5, 1, 1, 3.
        store.setDevicePhotos([photo(5, taken: 2, in: folder), photo(4, taken: 5, in: folder), photo(3, taken: 1, in: folder),
                               photo(2, taken: 1, in: folder), photo(1, taken: 3, in: folder)], title: nil, in: folder)
        for (sort, expected) in [(PhotoSort.addedNewest, [5, 4, 3, 2, 1]), (.addedOldest, [1, 2, 3, 4, 5]),
                                 (.takenNewest, [4, 1, 5, 3, 2]), (.takenOldest, [2, 3, 5, 1, 4])] {
            store.setPhotoSort(sort, for: folder)
            XCTAssertEqual(numbers(store.photos(in: folder)), expected, "\(sort)")
            XCTAssertEqual(store.folder(id: folder)?.cover?.id, store.photos(in: folder).first?.id, "\(sort)")
            XCTAssertEqual(numbers(store.photos(in: folder, sort: .addedNewest)), [5, 4, 3, 2, 1], "in another order, for once")
        }
        store.setPhotoSort(.custom, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.photoSort, .takenOldest, "there is no order by hand")
    }

    func testTheRandomOrderStays() throws {
        let store = try makeMemoryStore()
        let folder = try fill(of: store, with: Array((1...60).reversed()))
        store.setPhotoSort(.random, for: folder)
        let shuffled = numbers(store.photos(in: folder))
        XCTAssertNotEqual(shuffled, Array((1...60).reversed()))
        XCTAssertEqual(shuffled.sorted(), Array(1...60))
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, store.photos(in: folder).first?.id)

        // After a new start it is the same, only without the one that is gone.
        store.setDeviceAccess(false)
        _ = try fill(of: store, with: (1...60).reversed().filter { $0 != 30 })
        XCTAssertEqual(numbers(store.photos(in: folder)), shuffled.filter { $0 != 30 })

        // Photos that came in after it was shuffled come first, the latest in front.
        let late = [2, 1].map { number in
            DevicePhoto(id: UUID(), key: DevicePhoto.keyPrefix + String(format: "%08X", 100 + number), addedAt: .now + Double(number),
                        takenAt: .now, pixelWidth: 4, pixelHeight: 3, kind: .image, duration: 0, revision: 0)
        }
        store.setDevicePhotos(late + (1...60).reversed().map { photo($0, in: folder) }, title: nil, in: folder)
        XCTAssertEqual(numbers(store.photos(in: folder)), [102, 101] + shuffled)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, late[0].id)

        store.setPhotoSort(.random, for: folder)
        XCTAssertNotEqual(numbers(store.photos(in: folder)).filter { $0 <= 60 }, shuffled, "chosen again, it is another one")
    }

    func testHiddenPhotosComeBackWithTheNextUpdate() throws {
        let store = try makeMemoryStore()
        let folder = try fill(of: store, with: [5, 4, 3, 2, 1])
        let photos = store.photos(in: folder)
        store.setCover(photos[1].id, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[1].id)
        store.deletePhotos([photos[0].id, photos[1].id])
        XCTAssertEqual(numbers(store.photos(in: folder)), [3, 2, 1])
        XCTAssertEqual(store.folder(id: folder)?.count, 3)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[2].id, "a hidden photo is no thumbnail")

        // Also after a new start, until the folder is updated.
        store.setDeviceAccess(false)
        _ = try fill(of: store, with: [6, 5, 4, 3, 2, 1])
        XCTAssertEqual(numbers(store.photos(in: folder)), [6, 3, 2, 1])
        store.showHiddenDevicePhotos(in: folder)
        XCTAssertEqual(numbers(store.photos(in: folder)), [6, 5, 4, 3, 2, 1])
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, photos[1].id)
        XCTAssertTrue(store.allPhotoIDs().isEmpty)
    }

    /// What is saved in Library is not shown twice; deleted there, it is shown in the Photos app's folders again.
    func testSavedPhotosAreShownWhereTheyAreSaved() throws {
        let store = try makeMemoryStore()
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        let everything = try fill(of: store, with: [3, 2, 1])
        let favorites = try fill(.favorites, of: store, with: [2, 1])
        XCTAssertNotEqual(store.photos(in: everything)[1].id, store.photos(in: favorites)[0].id, "each folder has its own")

        let moved = store.photos(in: favorites)[0]
        XCTAssertTrue(store.keepDevicePhotos([(id: moved.id, file: file("moved.jpg"))], in: album))
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 1])
        XCTAssertEqual(numbers(store.photos(in: favorites)), [1])
        let saved = store.photos(in: album)
        XCTAssertEqual(saved.map(\.takenAt), [moved.takenAt])
        XCTAssertFalse(saved[0].isOnDevice)
        // Saved already: it is not saved twice.
        XCTAssertTrue(store.keepDevicePhotos([(id: moved.id, file: file("again.jpg"))], in: album))
        XCTAssertEqual(store.photos(in: album).count, 1)

        store.deletePhotos([saved[0].id])
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 2, 1])
        XCTAssertEqual(numbers(store.photos(in: favorites)), [2, 1])

        store.removeDeviceFolder(.favorites)
        XCTAssertNil(store.deviceFolder(.favorites))
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 2, 1])
    }

    /// What is in the Photos app is not Library's own: it is not moved, renamed or backed up, and takes nothing in.
    func testAFolderOfThePhotosAppIsNoPlaceForPhotos() throws {
        let store = try makeMemoryStore()
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        let folder = try fill(of: store, with: [2, 1])
        XCTAssertTrue(store.addPhotos([file("own.jpg")], to: album))
        let own = store.photos(in: album)[0].id

        store.movePhotos([own], to: folder)
        XCTAssertEqual(store.photos(in: album).map(\.id), [own])
        store.movePhotos(Set(store.photos(in: folder).map(\.id)), to: album)
        XCTAssertEqual(numbers(store.photos(in: folder)), [2, 1], "that takes copies of the files (`DeviceLibrary.save`)")
        store.renameFolder(folder, to: "名前")
        store.deleteFolder(folder)
        XCTAssertEqual(store.folder(id: folder)?.name, "写真")
        UserDefaults.standard.set(folder.uuidString, forKey: SettingsKeys.shareDestination)
        defer { UserDefaults.standard.removeObject(forKey: SettingsKeys.shareDestination) }
        XCTAssertNil(store.shareDestination)

        store.deletePhotos([store.photos(in: folder)[0].id])
        let manifest = try LibraryStore.backupManifest(of: store.container, appVersion: "1.3.0")
        XCTAssertEqual(manifest.photos.map(\.id), [own], "nor what is hidden there")
        XCTAssertFalse(manifest.folders.contains { $0.id == folder })
    }

    func testOnlyWithFullAccess() throws {
        let store = try makeMemoryStore()
        let album = DeviceSource(album: "ABC/L0/040")
        let folder = try fill(album, name: "旅", of: store, with: [2, 1])
        store.setPhotoSort(.addedOldest, for: folder)
        XCTAssertEqual(store.folder(id: folder)?.name, "旅")

        store.setDeviceAccess(false)
        XCTAssertEqual(store.folder(id: folder)?.isShownOnHome, false)
        XCTAssertTrue(store.photos(in: folder).isEmpty)
        store.setDeviceAccess(true)
        XCTAssertEqual(store.folder(id: folder)?.isShownOnHome, true)
        XCTAssertFalse(store.hasReadDevice(folder), "it is read again")
        _ = try fill(album, name: "旅", of: store, with: [2, 1])
        XCTAssertEqual(numbers(store.photos(in: folder)), [1, 2], "in the order it had")

        // Deleted in the Photos app, and there again, called something else now.
        store.setDeviceAlbumMissing(folder)
        XCTAssertEqual(store.folder(id: folder)?.isShownOnHome, false)
        XCTAssertEqual(store.folder(id: folder)?.isReading, false)
        _ = try fill(album, name: "旅行", of: store, with: [2, 1])
        XCTAssertEqual(store.folder(id: folder)?.isShownOnHome, true)
        XCTAssertEqual(store.folder(id: folder)?.name, "旅行")
        XCTAssertEqual(store.folder(id: folder)?.count, 2)
    }

    func testTheKindsChosen() throws {
        let store = try makeMemoryStore()
        let folder = try fill(of: store, with: [])
        store.setDevicePhotos([photo(3, kind: .video, in: folder), photo(2, in: folder), photo(1, kind: .animation, in: folder)],
                              title: nil, in: folder)
        store.setShownKinds(images: true, videos: false, for: folder)
        XCTAssertEqual(numbers(store.photos(in: folder)), [2])
        XCTAssertEqual(store.folder(id: folder)?.count, 1)
        XCTAssertEqual(store.folder(id: folder)?.totalCount, 3)
        store.setShownKinds(images: false, videos: true, for: folder)
        XCTAssertEqual(numbers(store.photos(in: folder)), [3, 1], "a GIF moves: it goes with the videos")
        XCTAssertEqual(store.folder(id: folder)?.cover?.kind, .video)
        store.setShownKinds(images: false, videos: false, for: folder)
        XCTAssertTrue(store.photos(in: folder).isEmpty)
        XCTAssertNil(store.folder(id: folder)?.cover)

        // The same in a folder of Library.
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        for kind in MediaKind.allCases {
            let photo = Photo(folderID: album, fileName: "\(kind)", addedAt: .now, takenAt: .now, pixelWidth: 4, pixelHeight: 3, fileSize: 1)
            photo.kindRaw = kind.rawValue
            store.context.insert(photo)
        }
        try store.context.save()
        store.setShownKinds(images: false, videos: true, for: album)
        XCTAssertEqual(Set(store.photos(in: album).map(\.kind)), [.animation, .video])
        XCTAssertEqual(store.folder(id: album)?.count, 2)
        store.setShownKinds(images: true, videos: false, for: album)
        XCTAssertEqual(store.photos(in: album).map(\.kind), [.image])
        XCTAssertEqual(store.folder(id: album)?.totalCount, 3)
    }

    func testAPhotoIsTheSameAtEveryStart() {
        let (folder, other) = (UUID(), UUID())
        for identifier in ["9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001", "not a UUID"] {
            let id = DevicePhoto.id(of: identifier, in: folder)
            XCTAssertEqual(DevicePhoto.id(of: identifier, in: folder), id)
            XCTAssertNotEqual(DevicePhoto.id(of: identifier, in: other), id)
        }
        XCTAssertNotEqual(DevicePhoto.id(of: "one", in: folder), DevicePhoto.id(of: "two", in: folder))
    }

    /// The folders are recorded with it.
    func testSourcesAreReadAsTheyWereWritten() {
        for source in [DeviceSource.everything, .favorites, DeviceSource(album: "A:B/L0/040")] {
            XCTAssertEqual(DeviceSource(rawValue: source.rawValue), source)
        }
        // As 1.2.0 wrote them.
        XCTAssertEqual(DeviceSource(rawValue: "device"), .everything)
        XCTAssertEqual(DeviceSource(rawValue: "device:favorites"), .favorites)
        XCTAssertNil(DeviceSource(rawValue: ""))
        XCTAssertNil(DeviceSource(rawValue: "google.drive"))
        XCTAssertNil(DeviceSource(album: "A").title, "an album is called what it is called in the Photos app")
    }
}

/// The copies of files in the Photos app, which are kept for a while. The files are made up here.
final class DeviceFilesTests: XCTestCase {
    private let directory = LibraryPaths.device

    override func setUp() async throws {
        try? FileManager.default.removeItem(at: directory)
        try LibraryPaths.prepare()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Which files were copied, in their order.
    private actor Log {
        private(set) var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }

    private func copy(_ name: String, from files: DeviceFiles, log: Log, delay: Duration = .zero) async throws -> URL {
        try await files.file(named: name) { file in
            await log.add(name)
            try await Task.sleep(for: delay)
            try Data(count: 4000).write(to: file)
        }
    }

    func testAFileIsCopiedOnceForEverybodyWaiting() async throws {
        let (files, log) = (DeviceFiles(), Log())
        let copies = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<4 { group.addTask { try await self.copy("a.gif", from: files, log: log, delay: .milliseconds(300)) } }
            return try await group.reduce(into: Set<URL>()) { $0.insert($1) }
        }
        XCTAssertEqual(copies.map(\.lastPathComponent), ["a.gif"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)).count, 4000)
        _ = try await copy("a.gif", from: files, log: log)
        let names = await log.names
        XCTAssertEqual(names, ["a.gif"], "it is still there")
    }

    func testAFileThatCannotBeCopied() async throws {
        let (files, log) = (DeviceFiles(), Log())
        do {
            _ = try await files.file(named: "a.gif") { _ in throw CocoaError(.fileReadUnknown) }
            XCTFail("it says why")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadUnknown)
        }
        _ = try await copy("a.gif", from: files, log: log)
        let names = await log.names
        XCTAssertEqual(names, ["a.gif"], "it is tried again")
    }

    func testWhatWasUsedLastIsKept() async throws {
        // Room for two; making room for a third leaves three quarters of it.
        let (files, log) = (DeviceFiles(limit: 11_000), Log())
        for name in ["a", "b", "a", "c"] {
            _ = try await copy(name, from: files, log: log)
            try await Task.sleep(for: .milliseconds(30))
        }
        // The third did not fit: the one that was not looked at again made room.
        for name in ["a", "c"] { _ = try await copy(name, from: files, log: log) }
        var names = await log.names
        XCTAssertEqual(names, ["a", "b", "c"])
        _ = try await copy("b", from: files, log: log)
        names = await log.names
        XCTAssertEqual(names, ["a", "b", "c", "b"])
    }

    /// Scrolled away: a file nobody waits for any more is not copied to its end, but one of two waiting may go.
    func testCopyingStopsWhenNobodyWaits() async throws {
        let (files, log) = (DeviceFiles(), Log())
        let stopped = expectation(description: "the copy is given up")
        let only = Task {
            try await files.file(named: "a.gif") { file in
                try Data(count: 10).write(to: file)
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    stopped.fulfill()
                    throw error
                }
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        only.cancel()
        await fulfillment(of: [stopped], timeout: 10)
        do {
            _ = try await only.value
            XCTFail("it was given up")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("a.gif").path))

        let first = Task { try await self.copy("b.gif", from: files, log: log, delay: .milliseconds(500)) }
        try await Task.sleep(for: .milliseconds(100))
        let second = Task { try await self.copy("b.gif", from: files, log: log) }
        try await Task.sleep(for: .milliseconds(100))
        first.cancel()
        let copy = try await second.value
        XCTAssertEqual(try Data(contentsOf: copy).count, 4000)
        let names = await log.names
        XCTAssertEqual(names, ["b.gif"])
    }

    func testOnlySoManyWorkAtATime() async throws {
        let turns = Turns(1)
        let first = Task { try await turns.during { try await Task.sleep(for: .seconds(1)) } }
        try await Task.sleep(for: .milliseconds(100))
        let second = Task { try await turns.during { XCTFail("it was given up") } }
        try await Task.sleep(for: .milliseconds(100))
        second.cancel()
        do {
            try await second.value
            XCTFail("it was given up")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        try await first.value
        let third = try await turns.during { 3 }
        XCTAssertEqual(third, 3)
    }
}

/// Reading the Photos app itself. CI allows it beforehand (`simctl privacy`).
final class DeviceMediaTests: XCTestCase {
    private let folder = UUID()

    override func setUp() async throws {
        try XCTSkipUnless(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, "Library may not read the Photos app here")
        try LibraryPaths.prepare()
    }

    /// Puts a picture, a GIF and a video into a new album of the Photos app, and returns the album.
    private func makeAlbum(_ title: String, gif: Data) async throws -> DeviceAlbum {
        let video = try SampleMedia.video(size: CGSize(width: 320, height: 180), seconds: 2, hue: 0.4)
        let picture = SampleMedia.jpeg(SampleMedia.frame(0, of: 4, size: CGSize(width: 900, height: 1200), hue: 0.1))
        try await PHPhotoLibrary.shared().performChanges {
            let requests = (0..<3).map { _ in PHAssetCreationRequest.forAsset() }
            requests[0].addResource(with: .photo, data: picture, options: nil)
            requests[1].addResource(with: .photo, data: gif, options: nil)
            requests[2].addResource(with: .video, fileURL: video, options: nil)
            for (index, request) in requests.enumerated() {
                request.creationDate = Date(timeIntervalSince1970: 1_600_000_000 + Double(index))
            }
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .addAssets(requests.compactMap(\.placeholderForCreatedAsset) as NSArray)
        }
        return try XCTUnwrap(DeviceReader.albums().first { $0.title == title })
    }

    /// The folder with everything is there by itself, and follows what comes into the Photos app.
    @MainActor
    func testTheFolderFollowsThePhotosApp() async throws {
        UserDefaults.standard.removeObject(forKey: SettingsKeys.devicePhotosOff)
        let library = try makeMemoryStore()
        let device = DeviceLibrary(library: library)
        XCTAssertNil(library.deviceFolder(.everything))
        device.refresh()
        let folder = try XCTUnwrap(library.deviceFolder(.everything)).id
        await waitUntil("the photos there are") { library.hasReadDevice(folder) }
        let before = library.photos(in: folder)

        let gif = SampleMedia.gif(size: CGSize(width: 60, height: 40), frames: 5, hue: 0.2)
        let album = try await makeAlbum("検査 \(UUID().uuidString.prefix(8))", gif: gif)
        await waitUntil("the new photos") { library.photos(in: folder).count == before.count + 3 }
        XCTAssertEqual(library.folder(id: folder)?.totalCount, before.count + 3)

        let source = DeviceSource(album: album.id)
        device.setShown(true, for: source, name: album.title)
        let shown = try XCTUnwrap(library.deviceFolder(source)).id
        await waitUntil("the album") { library.photos(in: shown).count == 3 }
        device.setShown(false, for: source)
        XCTAssertNil(library.deviceFolder(source))
    }

    /// Moved into a folder of Library, photos of the Photos app are stored there, and shown only there while they are.
    @MainActor
    func testSavingPhotosOfThePhotosApp() async throws {
        UserDefaults.standard.set(true, forKey: SettingsKeys.devicePhotosOff)
        defer { UserDefaults.standard.removeObject(forKey: SettingsKeys.devicePhotosOff) }
        let gif = SampleMedia.gif(size: CGSize(width: 60, height: 40), frames: 5, hue: 0.9)
        let album = try await makeAlbum("検査 \(UUID().uuidString.prefix(8))", gif: gif)
        let library = try makeMemoryStore()
        let device = DeviceLibrary(library: library)
        device.refresh()
        XCTAssertTrue(library.folders.allSatisfy { $0.source == nil }, "everything was turned off")
        let source = DeviceSource(album: album.id)
        device.setShown(true, for: source, name: album.title)
        let shown = try XCTUnwrap(library.deviceFolder(source)).id
        await waitUntil("the album") { library.photos(in: shown).count == 3 }
        let photos = library.photos(in: shown)

        // The free version, with room for two: all of them, or none. Those on their way have their place already.
        let target = try XCTUnwrap(library.createFolder(named: "アルバム"))
        library.photoLimit = 2
        device.save(Set(photos.map(\.id)), to: target)
        XCTAssertNil(library.importProgress)
        XCTAssertEqual(library.alert?.leadsToPro, true)
        XCTAssertTrue(library.photos(in: target).isEmpty)
        library.alert = nil
        device.save([photos[1].id, photos[2].id], to: target)
        XCTAssertNil(library.alert)
        XCTAssertEqual(library.room, 0)
        device.save([photos[0].id], to: target)
        XCTAssertEqual(library.alert?.leadsToPro, true)
        await waitUntil("two are saved") { library.photos(in: target).count == 2 && library.importProgress == nil }
        XCTAssertEqual(library.room, 0)
        library.alert = nil
        library.photoLimit = nil
        device.save([photos[0].id], to: target)
        await waitUntil("saved") { library.photos(in: target).count == 3 && library.importProgress == nil }
        XCTAssertNil(library.alert)
        let saved = library.photos(in: target)
        XCTAssertEqual(saved.map(\.kind), photos.map(\.kind), "in the order they had")
        XCTAssertEqual(saved.map(\.takenAt), photos.map(\.takenAt))
        XCTAssertTrue(saved.allSatisfy { !$0.isOnDevice && FileManager.default.fileExists(atPath: $0.fileURL.path) })
        XCTAssertEqual(try Data(contentsOf: saved[1].fileURL), gif)
        XCTAssertTrue(library.photos(in: shown).isEmpty)

        device.update(source)
        await waitUntil("updated") { !device.isUpdating(source) }
        XCTAssertTrue(library.photos(in: shown).isEmpty, "what is saved does not come back")
        library.deletePhotos(Set(saved.map(\.id)))
        XCTAssertEqual(library.photos(in: shown).map(\.id), photos.map(\.id), "deleted here, it is shown there again")
    }

    /// iOS tells that something changed; which folders were read before that is in the history of the Photos app.
    @MainActor
    func testTheFoldersToReadAgain() async throws {
        let folder = self.folder, other = UUID()
        let told = expectation(description: "iOS tells that something changed")
        told.assertForOverFulfill = false
        let changes = DeviceChanges { told.fulfill() }
        _ = DeviceReader.contents(of: nil, for: folder, watchedBy: changes)
        _ = try await makeAlbum("検査 \(UUID().uuidString.prefix(8))", gif: SampleMedia.gif(size: CGSize(width: 60, height: 40), frames: 5, hue: 0.5))
        XCTAssertEqual(changes.changedFolders(), [folder])
        await fulfillment(of: [told], timeout: 20)

        // Read after it, a folder is up to date, as soon as the Photos app is done with what came in.
        await waitUntil("only the first one is out of date") {
            _ = DeviceReader.contents(of: nil, for: other, watchedBy: changes)
            return changes.changedFolders() == [folder]
        }
        // The other one may be out of date again by now: the Photos app goes on with what came in.
        changes.forget(folder)
        XCTAssertFalse(changes.changedFolders().contains(folder))
    }

    func testAnAlbumOfThePhotosApp() async throws {
        let gif = SampleMedia.gif(size: CGSize(width: 60, height: 40), frames: 5, hue: 0.7)
        let title = "検査 \(UUID().uuidString.prefix(8))"
        let album = try await makeAlbum(title, gif: gif)

        let folder = self.folder
        let changes = DeviceChanges {}
        let contents = try XCTUnwrap(DeviceReader.contents(of: album.id, for: folder, watchedBy: changes))
        XCTAssertEqual(contents.title, title)
        XCTAssertEqual(contents.photos.map(\.kind), [.video, .animation, .image], "the last one first")
        XCTAssertEqual(contents.photos.map(\.takenAt.timeIntervalSince1970), [1_600_000_002, 1_600_000_001, 1_600_000_000])
        XCTAssertEqual(contents.photos.map(\.pixelWidth), [320, 60, 900])
        XCTAssertEqual(contents.photos[0].duration, 2, accuracy: 0.2)
        for photo in contents.photos { XCTAssertLessThan(abs(photo.addedAt.timeIntervalSinceNow), 600, "when it came in, not when it was taken") }
        let everything = try XCTUnwrap(DeviceReader.contents(of: nil, for: folder, watchedBy: DeviceChanges {}))
        XCTAssertTrue(Set(everything.photos.map(\.id)).isSuperset(of: contents.photos.map(\.id)))
        XCTAssertNil(DeviceReader.contents(of: "gone/L0/040", for: folder, watchedBy: changes))
        XCTAssertNotNil(DeviceReader.contents(of: DeviceAlbum.favorites, for: UUID(), watchedBy: DeviceChanges {}))

        let refs = contents.photos.map { PhotoRef($0, folderID: folder, updatedAt: nil) }
        let device = DeviceMedia.shared
        for ref in refs {
            let thumbnail = await Task.detached { device.localThumbnail(of: ref, side: 30) }.value
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(thumbnail).size.width, 30, "\(ref.kind)")
            let other = await device.thumbnail(of: ref, side: 30)
            XCTAssertEqual(other?.isRough, false)
        }
        // As large as asked for, but never larger than it is.
        for (longSide, expected) in [(600, 600.0), (5000, 1200)] {
            let picture = await device.picture(of: refs[2], longSide: longSide)
            XCTAssertEqual(Double(try XCTUnwrap(picture).size.height), expected, accuracy: 2)
        }
        let first = await device.picture(of: refs[0], longSide: 320)
        XCTAssertNotNil(first, "a video is shown by its first moment")

        let video = await device.video(of: refs[0])
        let duration = try await XCTUnwrap(video).load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.2)

        // The files, as they are shared, saved, and played in the case of a GIF.
        let files = DeviceFiles()
        let copies = try await [files.file(for: refs[0]), files.file(for: refs[1]), files.file(for: refs[2])]
        XCTAssertEqual(try Data(contentsOf: copies[1]), gif)
        XCTAssertEqual(copies.map(\.pathExtension), ["mp4", "gif", "jpeg"])
        for copy in copies { try? FileManager.default.removeItem(at: copy) }

        let collection = try XCTUnwrap(PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album.id], options: nil).firstObject)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: collection)?.title = title + "（変更）"
        }
        XCTAssertEqual(changes.changedFolders(), [folder])
        XCTAssertEqual(DeviceReader.contents(of: album.id, for: folder, watchedBy: changes)?.title, title + "（変更）")
    }
}
