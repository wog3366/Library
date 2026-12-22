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
        return DevicePhoto(id: DevicePhoto.id(of: identifier, in: folderID), key: OnlineItem.devicePrefix + identifier,
                           addedAt: start + Double(number), takenAt: start + Double(taken ?? number),
                           pixelWidth: 40, pixelHeight: 30, kind: kind, duration: kind == .video ? 5 : 0, revision: 0)
    }

    private func numbers(_ photos: [PhotoRef]) -> [Int] {
        photos.compactMap { $0.online.flatMap { Int(OnlineItem.name(in: $0.key).prefix(8), radix: 16) } }
    }

    /// A folder of the Photos app with the photos `numbers`, the last one added first.
    private func fill(_ source: OnlineSource = .device(album: nil), name: String? = nil, of store: LibraryStore,
                      with numbers: [Int]) throws -> UUID {
        store.setDeviceAccess(true)
        store.addOnlineFolder(source, name: name)
        let folder = try XCTUnwrap(store.onlineFolder(source)).id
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
        store.addOnlineFolder(.device(album: nil))
        var folder = try XCTUnwrap(store.onlineFolder(.device(album: nil)))
        XCTAssertTrue(folder.isReading, "nothing is known yet")
        XCTAssertTrue(folder.isShownOnHome)
        XCTAssertEqual(folder.name, "写真アプリ")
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
            DevicePhoto(id: UUID(), key: OnlineItem.devicePrefix + String(format: "%08X", 100 + number), addedAt: .now + Double(number),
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
        let favorites = try fill(.device(album: DeviceAlbum.favorites), of: store, with: [2, 1])
        XCTAssertNotEqual(store.photos(in: everything)[1].id, store.photos(in: favorites)[0].id, "each folder has its own")

        let moved = store.photos(in: favorites)[0]
        XCTAssertTrue(store.keepOnline([(id: moved.id, file: file("moved.jpg"))], in: album))
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 1])
        XCTAssertEqual(numbers(store.photos(in: favorites)), [1])
        let saved = store.photos(in: album)
        XCTAssertEqual(saved.map(\.takenAt), [moved.takenAt])
        XCTAssertNil(saved[0].online)
        // Saved already: it is not saved twice.
        XCTAssertTrue(store.keepOnline([(id: moved.id, file: file("again.jpg"))], in: album))
        XCTAssertEqual(store.photos(in: album).count, 1)

        store.deletePhotos([saved[0].id])
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 2, 1])
        XCTAssertEqual(numbers(store.photos(in: favorites)), [2, 1])

        // Folders of the Photos app take nothing in.
        store.movePhotos([store.photos(in: everything)[0].id], to: favorites)
        XCTAssertEqual(numbers(store.photos(in: favorites)), [2, 1])
        store.removeOnlineFolder(.device(album: DeviceAlbum.favorites))
        XCTAssertNil(store.onlineFolder(.device(album: DeviceAlbum.favorites)))
        XCTAssertEqual(numbers(store.photos(in: everything)), [3, 2, 1])
    }

    func testOnlyWithFullAccess() throws {
        let store = try makeMemoryStore()
        let album = OnlineSource.device(album: "ABC/L0/040")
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
        XCTAssertEqual(numbers(store.photos(in: folder)), [3, 1])
        XCTAssertEqual(store.folder(id: folder)?.cover?.kind, .video)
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
        let sources = OnlineSource.google + [.device(album: nil), .device(album: DeviceAlbum.favorites), .device(album: "A:B/L0/040")]
        for source in sources { XCTAssertEqual(OnlineSource(rawValue: source.rawValue), source) }
        XCTAssertEqual(OnlineSource(rawValue: "device"), .device(album: nil))
        XCTAssertNil(OnlineSource(rawValue: ""))
        XCTAssertNil(OnlineSource(rawValue: "x.bookmarks"))
        XCTAssertNil(OnlineSource.device(album: "A").title, "an album is called what it is called in the Photos app")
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
        XCTAssertNil(library.onlineFolder(.device(album: nil)))
        device.refresh()
        let folder = try XCTUnwrap(library.onlineFolder(.device(album: nil))).id
        await waitUntil("the photos there are") { library.hasReadDevice(folder) }
        let before = library.photos(in: folder)

        let gif = SampleMedia.gif(size: CGSize(width: 60, height: 40), frames: 5, hue: 0.2)
        let album = try await makeAlbum("検査 \(UUID().uuidString.prefix(8))", gif: gif)
        await waitUntil("the new photos") { library.photos(in: folder).count == before.count + 3 }
        XCTAssertEqual(library.folder(id: folder)?.totalCount, before.count + 3)

        device.setShown(true, for: .device(album: album.id), name: album.title)
        let shown = try XCTUnwrap(library.onlineFolder(.device(album: album.id))).id
        await waitUntil("the album") { library.photos(in: shown).count == 3 }
        device.setShown(false, for: .device(album: album.id))
        XCTAssertNil(library.onlineFolder(.device(album: album.id)))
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
        changes.forget(folder)
        XCTAssertEqual(changes.changedFolders(), [])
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

        let refs = contents.photos.map { PhotoRef($0, folderID: folder, source: .device(album: album.id), updatedAt: nil) }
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
        let media = OnlineMedia(api: .stub { _ in .json("", status: 500) })
        let copies = try await [media.file(for: refs[0]), media.file(for: refs[1]), media.file(for: refs[2])]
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
