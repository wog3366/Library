import SwiftData
import XCTest
@testable import Library

/// Reading pictures and files of the account, and keeping them for a while.
final class OnlineMediaTests: XCTestCase {
    override func setUp() async throws {
        try LibraryPaths.prepare()
        await OnlineMedia(api: .stub { _ in .json("{}") }).removeEverything()
        PhotosChoice.current = nil
    }

    override func tearDown() async throws {
        await OnlineMedia(api: .stub { _ in .json("{}") }).removeEverything()
        PhotosChoice.current = nil
    }

    private func ref(_ key: String, _ source: OnlineSource = .drive, kind: MediaKind = .image) -> PhotoRef {
        let file = PhotoFiles.onlineURL(UUID().uuidString + (kind == .video ? ".mp4" : ".jpg"))
        return PhotoRef(id: UUID(), folderID: UUID(), fileURL: file, originalURL: file, revision: 0, pixelWidth: 400, pixelHeight: 300,
                        addedAt: .now, takenAt: .now, hasEdit: false, kind: kind,
                        online: OnlineOrigin(source: source, key: key, updatedAt: nil))
    }

    private func item(_ key: String, link: String) -> OnlineItem {
        OnlineItem(key: key, kind: .image, fileExtension: "jpg", link: "https://lh3.googleusercontent.com/" + link)
    }

    /// What was read, without the key being asked for.
    private var read: [String] { StubServer.requests.filter { $0.host != "oauth2.googleapis.com" }.map(\.path) }

    func testAPictureIsReadOnceForEverybodyWaiting() async throws {
        let media = OnlineMedia(api: .stub { _ in .picture(delay: 0.3) })
        let photo = ref("drive:a")
        await media.remember([item("drive:a", link: "a=s220")], from: .drive)
        let files = await withTaskGroup(of: URL?.self) { group in
            for size in [290, 300, 310, 320] { group.addTask { await media.picture(for: photo, size: size) } }
            return await group.reduce(into: Set<URL?>()) { $0.insert($1) }
        }
        XCTAssertEqual(files.count, 1)
        XCTAssertNotNil(files.first ?? nil)
        XCTAssertEqual(read, ["/a=s320"])
    }

    func testALargerPictureServesForSmallerSizes() async throws {
        let media = OnlineMedia(api: .stub { _ in .picture() })
        let photo = ref("drive:a")
        await media.remember([item("drive:a", link: "a=s220")], from: .drive)
        let large = await media.picture(for: photo, size: 1000)
        let small = await media.picture(for: photo, size: 200)
        XCTAssertNotNil(large)
        XCTAssertEqual(large?.lastPathComponent, small?.lastPathComponent)
        XCTAssertEqual(read, ["/a=s1440"])
        // Closer than Google Drive's pictures go, it is the file itself.
        let file = await media.picture(for: photo, size: 5000)
        XCTAssertEqual(file?.lastPathComponent, photo.fileURL.lastPathComponent)
        XCTAssertEqual(read, ["/a=s1440", "/drive/v3/files/a"])
        // And that then serves for everything.
        OnlineMedia.removeFiles(named: photo.fileURL.lastPathComponent)
        let gone = FileManager.default.fileExists(atPath: photo.fileURL.path)
        XCTAssertFalse(gone)
    }

    func testAnOldLinkIsReplaced() async throws {
        let media = OnlineMedia(api: .stub { request in
            if request.path == "/drive/v3/files/a" {
                return .json(#"{"id": "a", "mimeType": "image/jpeg", "thumbnailLink": "https://lh3.googleusercontent.com/new=s220"}"#)
            }
            return request.path.hasPrefix("/old") ? .json("", status: 403) : .picture()
        })
        // Read a while ago, it is tried, and replaced when it no longer works.
        await media.remember([item("drive:a", link: "old=s220")], from: .drive, readAt: .now - 120)
        var file = await media.picture(for: ref("drive:a"), size: 640)
        XCTAssertNotNil(file)
        XCTAssertEqual(read, ["/old=s640", "/drive/v3/files/a", "/new=s640"])

        // Too old to work, it is not even tried.
        await media.remember([item("drive:a", link: "old=s220")], from: .drive, readAt: .now - 55 * 60)
        file = await media.picture(for: ref("drive:a"), size: 640)
        XCTAssertNotNil(file)
        XCTAssertEqual(read.suffix(2), ["/drive/v3/files/a", "/new=s640"])
        XCTAssertEqual(read.count, 5)
    }

    /// A file Google Drive has no picture of is read itself.
    func testAFileWithoutAPicture() async throws {
        let media = OnlineMedia(api: .stub { request in
            if request.query["alt"] == "media" { return .picture() }
            return .json(#"{"id": "a", "mimeType": "image/x-adobe-dng"}"#)
        })
        let photo = ref("drive:a")
        let file = await media.picture(for: photo, size: 640)
        XCTAssertEqual(file?.lastPathComponent, photo.fileURL.lastPathComponent)
        // A video is not read whole just to be shown in the grid.
        let clip = await media.picture(for: ref("drive:a", kind: .video), size: 640)
        XCTAssertNil(clip)
    }

    /// After a new start there are no links: the choice is listed again, only as far as needed.
    func testLinksOfChosenPhotosAreListedAgain() async throws {
        let media = OnlineMedia(api: .stub { request in
            guard request.path == "/v1/mediaItems" else { return .picture() }
            let page = request.query["pageToken"] ?? "1"
            let next = ["1": #""nextPageToken": "2","#, "2": #""nextPageToken": "3","#][page] ?? ""
            return .json(#"""
                {\#(next) "mediaItems": [{"id": "p\#(page)", "type": "PHOTO", "mediaFile": {
                    "baseUrl": "https://lh3.googleusercontent.com/p\#(page)", "mimeType": "image/jpeg"}}]}
                """#)
        })
        var file = await media.picture(for: ref("photos:p2", .photos), size: 640)
        XCTAssertNil(file, "nothing was chosen")
        PhotosChoice.current = PhotosChoice(session: "s", expires: .now + 60)
        file = await media.picture(for: ref("photos:p2", .photos), size: 640)
        XCTAssertNotNil(file)
        XCTAssertEqual(read, ["/v1/mediaItems", "/v1/mediaItems", "/p2=w640-h640"])
        file = await media.picture(for: ref("photos:p1", .photos), size: 640)
        XCTAssertNotNil(file)
        XCTAssertEqual(read.count, 4, "its link came along with the other's")
        file = await media.picture(for: ref("photos:gone", .photos), size: 640)
        XCTAssertNil(file)
        // The file of a video, as Google plays it.
        let clip = ref("photos:p3", .photos, kind: .video)
        let video = try await media.file(for: clip)
        XCTAssertEqual(video.lastPathComponent, clip.fileURL.lastPathComponent)
        XCTAssertEqual(read.last, "/p3=dv")

        PhotosChoice.current = PhotosChoice(session: "s", expires: .now - 1)
        XCTAssertNil(PhotosChoice.current, "Google has let go of it")
    }

    func testWhatWasUsedLastIsKept() async throws {
        // Room for two; making room for a third leaves three quarters of it.
        let media = OnlineMedia(api: .stub { _ in .picture(bytes: 4000) }, limit: 11_000)
        let photos = ["a", "b", "c"].map { ref("drive:" + $0) }
        await media.remember(["a", "b", "c"].map { item("drive:" + $0, link: $0 + "=s220") }, from: .drive)
        for photo in photos.prefix(2) {
            _ = await media.picture(for: photo, size: 320)
            try await Task.sleep(for: .milliseconds(30))
        }
        _ = await media.picture(for: photos[0], size: 320)
        try await Task.sleep(for: .milliseconds(30))
        _ = await media.picture(for: photos[2], size: 320)
        XCTAssertEqual(read, ["/a=s320", "/b=s320", "/c=s320"])
        // The third did not fit: the one that was not looked at again made room.
        _ = await media.picture(for: photos[0], size: 320)
        _ = await media.picture(for: photos[2], size: 320)
        XCTAssertEqual(read.count, 3)
        _ = await media.picture(for: photos[1], size: 320)
        XCTAssertEqual(read.last, "/b=s320")
        XCTAssertEqual(read.count, 4)
    }

    /// Scrolled away, a picture nobody waits for any more is not read.
    func testReadingStopsWhenNobodyWaits() async throws {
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

/// The records of online folders, without the network.
@MainActor
final class OnlineFolderTests: XCTestCase {
    private func item(_ name: String, daysAgo: Double, kind: MediaKind = .image, size: Int = 1) -> OnlineItem {
        OnlineItem(key: "drive:" + name, kind: kind, fileExtension: kind == .video ? "mp4" : "jpg", pixelWidth: 40, pixelHeight: 30,
                   duration: kind == .video ? 5 : 0, addedAt: Date(timeIntervalSince1970: 1_700_000_000 - daysAgo * 86_400), fileSize: size)
    }

    private func names(_ store: LibraryStore) throws -> [String] {
        try store.photos(in: XCTUnwrap(store.onlineFolder(.drive)).id).compactMap { $0.online.map { OnlineItem.name(in: $0.key) } }
    }

    func testAFolderShowsWhatIsInTheAccount() async throws {
        let store = try makeMemoryStore()
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        store.setFolderOrder(store.folders.map(\.id))
        store.addOnlineFolder(.drive)
        store.addOnlineFolder(.drive)
        XCTAssertEqual(store.folders.filter { $0.source != nil }.count, 1)
        let folder = try XCTUnwrap(store.onlineFolder(.drive))
        XCTAssertEqual(folder.name, "Googleドライブ")
        XCTAssertTrue(folder.isShownOnHome, "also while it is empty")
        XCTAssertLessThan(folder.sortIndex, try XCTUnwrap(store.folder(id: album)).sortIndex, "a new folder comes first")

        await store.applyOnline([item("a", daysAgo: 1), item("b", daysAgo: 2, kind: .video), item("c", daysAgo: 3), item("a", daysAgo: 1)],
                                from: .drive)
        XCTAssertEqual(try names(store), ["a", "b", "c"])
        let before = store.photos(in: folder.id)
        XCTAssertEqual(before.map(\.kind), [.image, .video, .image])
        XCTAssertEqual(before[1].duration, 5)
        XCTAssertFalse(before[0].canBeEdited)
        store.setPhotoSort(.custom, for: folder.id)
        XCTAssertEqual(try names(store), ["a", "b", "c"])

        // Updated: one is new, one is gone, one was replaced by another picture.
        store.setPhotoSort(.addedNewest, for: folder.id)
        await store.applyOnline([item("d", daysAgo: 0), item("a", daysAgo: 1, size: 2), item("b", daysAgo: 2, kind: .video)], from: .drive)
        XCTAssertEqual(try names(store), ["d", "a", "b"])
        let after = store.photos(in: folder.id)
        XCTAssertEqual(after[1].id, before[0].id, "it is still the same photo")
        XCTAssertEqual(after[1].revision, before[0].revision + 1, "but its thumbnail is read again")
        XCTAssertEqual(after[2].revision, before[1].revision)

        store.removeOnlineFolder(.drive)
        XCTAssertNil(store.onlineFolder(.drive))
        XCTAssertTrue(store.allPhotoIDs().isEmpty)
    }

    func testHiddenPhotosComeBackWithTheNextUpdate() async throws {
        let store = try makeMemoryStore()
        store.addOnlineFolder(.drive)
        let folder = try XCTUnwrap(store.onlineFolder(.drive)).id
        let items = (0..<5).map { item("\($0)", daysAgo: Double($0)) }
        await store.applyOnline(items, from: .drive)
        store.setCover(store.photos(in: folder)[1].id, for: folder)
        let hidden = Set(store.photos(in: folder).prefix(2).map(\.id))
        store.deletePhotos(hidden)
        XCTAssertEqual(try names(store), ["2", "3", "4"])
        XCTAssertEqual(store.folder(id: folder)?.count, 3)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, store.photos(in: folder).first?.id, "a hidden photo is no thumbnail")
        store.reload()
        XCTAssertEqual(try names(store), ["2", "3", "4"])

        await store.applyOnline(items, from: .drive)
        XCTAssertEqual(try names(store), ["0", "1", "2", "3", "4"])
        XCTAssertEqual(Set(store.photos(in: folder).prefix(2).map(\.id)), hidden)
    }

    func testAManyThousandItemsAreAppliedInSlices() async throws {
        let store = try makeMemoryStore()
        store.addOnlineFolder(.drive)
        let items = (0..<1234).map { item("\($0)", daysAgo: Double($0)) }
        await store.applyOnline(items, from: .drive)
        XCTAssertEqual(try names(store), items.map { OnlineItem.name(in: $0.key) })
        await store.applyOnline(Array(items.dropFirst(700)), from: .drive)
        XCTAssertEqual(try names(store).count, 534)
        await store.applyOnline([], from: .drive)
        XCTAssertEqual(try names(store), [])
    }

    /// Photos of the account are not Library's own: they are not moved, not backed up, and take in nothing.
    func testAnOnlineFolderIsNoPlaceForPhotos() async throws {
        let store = try makeMemoryStore()
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        store.addOnlineFolder(.drive)
        let folder = try XCTUnwrap(store.onlineFolder(.drive)).id
        await store.applyOnline([item("a", daysAgo: 1)], from: .drive)
        let own = Photo(folderID: album, fileName: "own.heic", addedAt: .now, takenAt: .now, pixelWidth: 4, pixelHeight: 3, fileSize: 1)
        store.container.mainContext.insert(own)
        try store.container.mainContext.save()
        store.reload()

        store.movePhotos([own.id], to: folder)
        XCTAssertEqual(store.photos(in: album).map(\.id), [own.id])
        store.movePhotos(Set(store.photos(in: folder).map(\.id)), to: album)
        XCTAssertEqual(try names(store), ["a"], "saving it needs its file (`OnlineLibrary.save`)")
        store.renameFolder(folder, to: "名前")
        XCTAssertEqual(store.folder(id: folder)?.name, "Googleドライブ")
        UserDefaults.standard.set(folder.uuidString, forKey: SettingsKeys.shareDestination)
        defer { UserDefaults.standard.removeObject(forKey: SettingsKeys.shareDestination) }
        XCTAssertNil(store.shareDestination)

        let manifest = try LibraryStore.backupManifest(of: store.container, appVersion: "1.1.0")
        XCTAssertEqual(manifest.photos.map(\.id), [own.id])
        XCTAssertFalse(manifest.folders.contains { $0.id == folder })
    }

    func testAFolderShowsTheKindsChosen() async throws {
        let store = try makeMemoryStore()
        store.addOnlineFolder(.drive)
        let folder = try XCTUnwrap(store.onlineFolder(.drive)).id
        await store.applyOnline([item("clip", daysAgo: 1, kind: .video), item("photo", daysAgo: 2), item("gif", daysAgo: 3, kind: .animation)],
                                from: .drive)
        store.setShownKinds(images: true, videos: false, for: folder)
        XCTAssertEqual(try names(store), ["photo"])
        XCTAssertEqual(store.folder(id: folder)?.count, 1)
        XCTAssertEqual(store.folder(id: folder)?.totalCount, 3)
        XCTAssertEqual(store.folder(id: folder)?.cover?.id, store.photos(in: folder).first?.id)
        store.setShownKinds(images: false, videos: true, for: folder)
        XCTAssertEqual(try names(store), ["clip", "gif"], "a GIF moves: it goes with the videos")
        store.setShownKinds(images: false, videos: false, for: folder)
        XCTAssertEqual(try names(store), [])
        XCTAssertNil(store.folder(id: folder)?.cover)
        store.setShownKinds(images: true, videos: true, for: folder)
        XCTAssertEqual(try names(store), ["clip", "photo", "gif"])

        // The same in a folder of Library's own.
        let album = try XCTUnwrap(store.createFolder(named: "アルバム"))
        for kind in MediaKind.allCases {
            let photo = Photo(folderID: album, fileName: "\(kind)", addedAt: .now, takenAt: .now, pixelWidth: 4, pixelHeight: 3, fileSize: 1)
            photo.kindRaw = kind.rawValue
            store.container.mainContext.insert(photo)
        }
        try store.container.mainContext.save()
        store.setShownKinds(images: false, videos: true, for: album)
        XCTAssertEqual(Set(store.photos(in: album).map(\.kind)), [.animation, .video])
    }
}

/// The whole way, with the Google of the UI tests: connecting, showing, hiding, updating, saving, disconnecting.
@MainActor
final class OnlineLibraryTests: XCTestCase {
    private func names(_ library: LibraryStore, _ source: OnlineSource) -> [String] {
        library.onlineFolder(source).map { library.photos(in: $0.id).compactMap { $0.online.map { OnlineItem.name(in: $0.key) } } } ?? []
    }

    func testTheWholeWay() async throws {
        try LibraryPaths.prepare()
        UserDefaults.standard.removeObject(forKey: SettingsKeys.onlineSpan)
        PhotosChoice.current = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeGoogle.self]
        let session = URLSession(configuration: configuration)
        let key = MemoryStore()
        let api = GoogleAPI(account: GoogleAccount(store: key, session: session), session: session)
        let media = OnlineMedia(api: api)
        let library = try makeMemoryStore()
        let online = OnlineLibrary(library: library, api: api, media: media, web: FakePages())

        online.connect(clientID: "not a client ID")
        await waitUntil("the alert") { library.alert != nil }
        XCTAssertEqual(library.alert?.message, OnlineError.badClientID.errorDescription)
        library.alert = nil
        online.connect(clientID: "1-a.apps.googleusercontent.com")
        await waitUntil("connected") { online.scopes != nil && !online.isConnecting }
        XCTAssertNil(library.alert)
        XCTAssertNotNil(key.read())

        // Google Drive.
        online.setShown(true, for: .drive)
        XCTAssertTrue(online.isUpdating(.drive))
        await waitUntil("the drive") { !online.isUpdating(.drive) }
        XCTAssertEqual(names(library, .drive), FakeGoogle.drive.map(\.id), "the latest first")
        online.setShown(true, for: .driveStarred)
        await waitUntil("the starred files") { !online.isUpdating(.driveStarred) }
        XCTAssertEqual(names(library, .driveStarred), ["file1", "file2", "file4", "file7"])

        // "さかのぼる期間": one month.
        UserDefaults.standard.set(OnlineSpan.month.rawValue, forKey: SettingsKeys.onlineSpan)
        defer { UserDefaults.standard.removeObject(forKey: SettingsKeys.onlineSpan) }
        online.spanChanged()
        await waitUntil("a month") { !online.isUpdating(.drive) && !online.isUpdating(.driveStarred) }
        XCTAssertEqual(names(library, .drive), (1...7).map { "file\($0)" })

        // Hidden until the next update.
        let drive = try XCTUnwrap(library.onlineFolder(.drive)).id
        library.deletePhotos(Set(library.photos(in: drive).prefix(2).map(\.id)))
        XCTAssertEqual(names(library, .drive), (3...7).map { "file\($0)" })
        online.update(.drive)
        await waitUntil("updated") { !online.isUpdating(.drive) }
        XCTAssertEqual(names(library, .drive), (1...7).map { "file\($0)" })

        // Moved into a folder of Library, they are stored: a photo, a video and a GIF.
        let album = try XCTUnwrap(library.createFolder(named: "アルバム"))
        let moving = library.photos(in: drive).filter { ["file1", "file2", "file4"].contains(OnlineItem.name(in: $0.online?.key ?? "")) }
        XCTAssertEqual(moving.count, 3)
        // The free version, with room for two: all of them, or none.
        library.photoLimit = 2
        online.save(Set(moving.map(\.id)), to: album)
        XCTAssertNil(library.importProgress)
        await waitUntil("the limit is told") { library.alert != nil }
        XCTAssertEqual(library.alert?.leadsToPro, true)
        XCTAssertTrue(library.photos(in: album).isEmpty)
        library.alert = nil
        library.photoLimit = nil
        online.save(Set(moving.map(\.id)), to: album)
        await waitUntil("saved") { library.photos(in: album).count == 3 && library.importProgress == nil }
        let saved = library.photos(in: album)
        XCTAssertEqual(Set(saved.map(\.id)), Set(moving.map(\.id)))
        XCTAssertEqual(saved.map(\.kind), [.image, .video, .animation], "in the order they had")
        XCTAssertTrue(saved.allSatisfy { $0.online == nil && FileManager.default.fileExists(atPath: $0.fileURL.path) })
        XCTAssertEqual(try XCTUnwrap(saved.first { $0.kind == .video }).duration, 4, accuracy: 0.2)
        XCTAssertEqual(names(library, .drive), ["file3", "file5", "file6", "file7"])
        online.update(.drive)
        await waitUntil("updated again") { !online.isUpdating(.drive) }
        XCTAssertEqual(names(library, .drive), ["file3", "file5", "file6", "file7"], "what is saved does not come back")
        library.deletePhotos([try XCTUnwrap(saved.first).id])
        online.update(.drive)
        await waitUntil("updated after deleting") { !online.isUpdating(.drive) }
        XCTAssertEqual(names(library, .drive), ["file1", "file3", "file5", "file6", "file7"], "deleted here, it is online again")

        // Google Photos: what is chosen last is shown.
        online.setShown(true, for: .photos)
        await waitUntil("photos chosen") { !online.isUpdating(.photos) }
        let first = names(library, .photos)
        XCTAssertFalse(first.isEmpty)
        XCTAssertNotNil(PhotosChoice.current)
        online.update(.photos)
        await waitUntil("photos chosen again") { !online.isUpdating(.photos) }
        XCTAssertEqual(names(library, .photos), FakeGoogle.photos.suffix(3).map(\.id))
        XCTAssertNil(library.alert)

        // Disconnected, only what was saved is left.
        online.disconnect()
        XCTAssertNil(online.scopes)
        XCTAssertTrue(library.folders.allSatisfy { $0.source == nil })
        XCTAssertEqual(library.photos(in: album).count, 2)
        XCTAssertNil(PhotosChoice.current)
        await waitUntil("forgotten") { key.read() == nil }
        library.deletePhotos(Set(library.photos(in: album).map(\.id)))
    }
}
