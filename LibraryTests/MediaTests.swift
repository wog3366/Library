import AVFoundation
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Library

/// GIFs and videos: told apart from photos, brought in, shown in the grid, and played.
final class MediaTests: XCTestCase {
    /// How a phone held upright stores a video: lying down, with this to turn it.
    private static let upright = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
    private var files: [URL] = []

    override func setUp() async throws {
        try LibraryPaths.prepare()
    }

    override func tearDown() async throws {
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        files = []
    }

    private func file(_ data: Data, _ fileExtension: String) throws -> URL {
        let url = URL.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url)
        files.append(url)
        return url
    }

    private func gif(frames: Int = 6, delay: Double = 0.08) throws -> URL {
        try file(SampleMedia.gif(size: CGSize(width: 300, height: 200), frames: frames, delay: delay, hue: 0.3), "gif")
    }

    /// 320 × 180, unless it is turned.
    private func video(seconds: Double, transform: CGAffineTransform = .identity, sound: Bool = true) async throws -> URL {
        let url = try await Task.detached {
            try SampleMedia.video(size: CGSize(width: 320, height: 180), seconds: seconds, hue: 0.6, transform: transform, sound: sound)
        }.value
        files.append(url)
        return url
    }

    private func ref(_ url: URL, _ kind: MediaKind, duration: Double = 0) -> PhotoRef {
        PhotoRef(id: UUID(), folderID: UUID(), fileURL: url, originalURL: url, revision: 0, pixelWidth: 320, pixelHeight: 180,
                 addedAt: .now, takenAt: .now, hasEdit: false, kind: kind, duration: duration)
    }

    /// How bright `image` is around a point given as shares of its sides.
    private func brightness(of image: UIImage, x: CGFloat, y: CGFloat) -> CGFloat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let side = image.size.width / 20
        let part = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { context in
            context.cgContext.interpolationQuality = .high
            context.cgContext.scaleBy(x: 1 / side, y: 1 / side)
            image.draw(at: CGPoint(x: -image.size.width * x + side / 2, y: -image.size.height * y + side / 2))
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(part.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(pixel[0]) + CGFloat(pixel[1]) + CGFloat(pixel[2])) / 765
    }

    /// The samples are light in the upper left corner and dark in the lower right one.
    private func assertUpright(_ image: UIImage, _ what: String, line: UInt = #line) {
        XCTAssertEqual(image.size.width / image.size.height, 180.0 / 320, accuracy: 0.02, what, line: line)
        XCTAssertGreaterThan(brightness(of: image, x: 0.95, y: 0.03), brightness(of: image, x: 0.05, y: 0.97) + 0.1, what, line: line)
    }

    // MARK: - What a file is

    func testFilesAreToldApart() async throws {
        let animation = await MediaFile.inspect(try gif())
        XCTAssertEqual(animation?.kind, .animation)
        XCTAssertEqual(animation?.pixelWidth, 300)
        XCTAssertEqual(animation?.preferredExtension, "gif")
        let still = await MediaFile.inspect(try gif(frames: 1))
        XCTAssertEqual(still?.kind, .image, "a GIF of one picture does not move")

        let movie = try await video(seconds: 2)
        let flat = await MediaFile.inspect(movie)
        XCTAssertEqual(flat?.kind, .video)
        XCTAssertEqual(flat?.preferredExtension, "mp4")
        XCTAssertEqual(flat?.duration ?? 0, 2, accuracy: 0.1)
        XCTAssertEqual([flat?.pixelWidth, flat?.pixelHeight], [320, 180])
        XCTAssertEqual(MediaFile.inspectNow(movie)?.kind, .video)
        let turned = await MediaFile.inspect(try await video(seconds: 1, transform: Self.upright))
        XCTAssertEqual([turned?.pixelWidth, turned?.pixelHeight], [180, 320])

        let text = await MediaFile.inspect(try file(Data("no picture".utf8), "mp4"))
        XCTAssertNil(text)
    }

    func testVideosAndGIFsPickedInPhotosAreStored() async throws {
        for (url, kind) in [(try await video(seconds: 1), MediaKind.video), (try gif(), .animation)] {
            let provider = try XCTUnwrap(NSItemProvider(contentsOf: url))
            let stored = try await PhotoImport.load(provider)
            defer { PhotoFiles.remove(fileName: stored.fileName, editedFileName: nil) }
            XCTAssertEqual(stored.info.kind, kind)
            XCTAssertEqual(PhotoFiles.originalURL(stored.fileName).pathExtension, url.pathExtension)
            XCTAssertEqual(try Data(contentsOf: PhotoFiles.originalURL(stored.fileName)), try Data(contentsOf: url))
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: LibraryPaths.incoming.path)
        XCTAssertEqual(left, [])
    }

    /// Apps offer one thing in several forms, the best one first.
    func testTheFirstPictureOrVideoIsTaken() {
        func offer(_ types: String...) -> NSItemProvider {
            let provider = NSItemProvider()
            for type in types {
                provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                    completion(nil, nil)
                    return nil
                }
            }
            return provider
        }
        let (mp4, mov) = (UTType.mpeg4Movie.identifier, UTType.quickTimeMovie.identifier)
        let (jpeg, heic) = (UTType.jpeg.identifier, UTType.heic.identifier)
        XCTAssertEqual(MediaFile.type(from: offer(UTType.url.identifier, mp4, jpeg)), mp4, "a video and its thumbnail")
        XCTAssertEqual(MediaFile.type(from: offer(jpeg, mp4)), jpeg)
        XCTAssertEqual(MediaFile.shareTypes(from: offer(jpeg, mp4)), [mp4])
        XCTAssertEqual(MediaFile.shareTypes(from: offer(jpeg, UTType.gif.identifier)), [UTType.gif.identifier])
        XCTAssertEqual(MediaFile.shareTypes(from: offer(UTType.livePhoto.identifier, mov, heic)), [heic])
        XCTAssertEqual(MediaFile.type(from: offer(UTType.gif.identifier)), UTType.gif.identifier)
        XCTAssertEqual(MediaFile.type(from: offer(UTType.livePhoto.identifier, mov, heic)), heic, "a Live Photo is a picture")
        XCTAssertEqual(MediaFile.type(from: offer("com.apple.live-photo-bundle", mov, jpeg)), jpeg)
        XCTAssertNil(MediaFile.type(from: offer(UTType.url.identifier, UTType.plainText.identifier)), "only a link")
    }

    /// What the share extension leaves is in "未分類" the next time Library comes to the front: added now,
    /// not when it was filmed, so that it is the first one there.
    @MainActor
    func testShareKeepsTheMovieOrGIFInsteadOfThePoster() async throws {
        let poster = SampleMedia.jpeg(SampleMedia.frame(0, of: 1, size: CGSize(width: 60, height: 40), hue: 0.2))
        for file in [try gif(), try await video(seconds: 1)] {
            let provider = NSItemProvider()
            let type = try XCTUnwrap(UTType(filenameExtension: file.pathExtension))
            let data = try Data(contentsOf: file)
            for (kind, bytes) in [(UTType.jpeg, poster), (type, data)] {
                provider.registerDataRepresentation(forTypeIdentifier: kind.identifier, visibility: .all) { reply in
                    reply(bytes, nil)
                    return nil
                }
            }
            let before = Set(SharedInbox.pendingFiles())
            try await SharedInbox.save(provider)
            let added = Set(SharedInbox.pendingFiles()).subtracting(before)
            defer { for copy in added { try? FileManager.default.removeItem(at: copy) } }
            XCTAssertEqual(added.count, 1)
            let copy = try XCTUnwrap(added.first)
            XCTAssertEqual(try Data(contentsOf: copy), data)
        }
    }

    @MainActor
    func testSharedVideosReachTheLibrary() async throws {
        let store = try makeMemoryStore()
        let inbox = try XCTUnwrap(store.inboxFolderID)
        SharedInbox.pendingFiles().forEach { try? FileManager.default.removeItem(at: $0) }
        let start = Date.now
        let movie = try await video(seconds: 1)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: movie.path)
        // The name says nothing about it, as with some apps.
        let unnamed = try file(try Data(contentsOf: movie), "")
        let picture = SampleMedia.jpeg(SampleMedia.frame(0, of: 1, size: CGSize(width: 60, height: 40), hue: 0.2))
        try await SharedInbox.keep(try SharedInbox.copy(movie))
        try await SharedInbox.keep(try SharedInbox.copy(unnamed))
        try await SharedInbox.keep(try SharedInbox.copy(try gif()))
        try await SharedInbox.keep(try SharedInbox.copy(picture))
        XCTAssertEqual(SharedInbox.pendingFiles().map(\.pathExtension), ["mp4", "mp4", "gif", "jpeg"])

        store.importSharedInbox()
        await waitUntil("the shared files are stored") { store.folder(id: inbox)?.count == 4 }
        let refs = store.photos(in: inbox)
        XCTAssertEqual(refs.map(\.kind), [.image, .animation, .video, .video])
        XCTAssertTrue(refs.allSatisfy { $0.addedAt >= start }, "\(refs.map(\.addedAt))")
        await waitUntil("the inbox is empty") { SharedInbox.pendingFiles().isEmpty }
        refs.forEach { PhotoFiles.remove(fileName: $0.fileURL.lastPathComponent, editedFileName: nil) }
    }

    func testWhatCannotBeReadIsNotKept() async throws {
        let copy = try SharedInbox.copy(try file(Data("no video".utf8), "mp4"))
        do {
            try await SharedInbox.keep(copy)
            XCTFail("it is no video")
        } catch {
            XCTAssertEqual(error as? SharedInbox.StoreError, .unreadable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    /// GIFs brought in before version 1.1.0 were recorded as pictures.
    @MainActor
    func testOlderGIFsAreFound() async throws {
        let store = try makeMemoryStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        let jpeg = try file(SampleMedia.jpeg(SampleMedia.frame(0, of: 1, size: CGSize(width: 40, height: 30), hue: 0.2)), "jpg")
        var names: [String] = []
        for url in [try gif(), try gif(frames: 1), jpeg] {
            let stored = try PhotoFiles.adopt(url, move: false)
            names.append(stored.fileName)
            store.container.mainContext.insert(Photo(folderID: folder, fileName: stored.fileName, addedAt: .now, takenAt: .now,
                                                     pixelWidth: 4, pixelHeight: 3, fileSize: 1))
        }
        defer { names.forEach { PhotoFiles.remove(fileName: $0, editedFileName: nil) } }
        try store.container.mainContext.save()
        let found = try LibraryStore.olderAnimations(in: store.container)
        let photos = try store.container.mainContext.fetch(FetchDescriptor<Photo>())
        XCTAssertEqual(photos.filter { found.contains($0.id) }.map(\.fileName), [names[0]])
    }

    @MainActor
    func testABackupKeepsVideosAndGIFs() async throws {
        let source = try makeMemoryStore()
        let target = try makeMemoryStore()
        let backup = URL.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString).zip")
        files.append(backup)
        let folder = try XCTUnwrap(source.createFolder(named: "動画"))
        let stored = [try await PhotoFiles.adoptMedia(try await video(seconds: 2), move: false), try await PhotoFiles.adoptMedia(try gif(), move: false)]
        XCTAssertTrue(source.addPhotos(stored, to: folder))
        source.setShownKinds(images: false, videos: true, for: folder)
        let manifest = try LibraryStore.backupManifest(of: source.container, appVersion: "test")
        let restored = try await Task.detached {
            try BackupService.write(manifest, to: backup) { _ in }
            return try BackupService.read(at: backup, skipping: []) { _ in }
        }.value
        XCTAssertEqual(restored.failed, 0)
        XCTAssertEqual(target.applyRestore(restored)?.photos, 2)
        XCTAssertEqual(target.folder(id: folder)?.showsImages, false)
        let photos = target.photos(in: folder)
        XCTAssertEqual(photos.map(\.kind), source.photos(in: folder).map(\.kind))
        XCTAssertEqual(Set(photos.map(\.kind)), [.video, .animation])
        XCTAssertEqual(photos.first { $0.kind == .video }?.duration ?? 0, 2, accuracy: 0.1)
        source.deletePhotos(source.allPhotoIDs())
        target.deletePhotos(target.allPhotoIDs())
    }

    // MARK: - Pictures of them

    @MainActor
    func testMoviePreviewLoopsAndFollowsBothHandlesWithoutPausing() async throws {
        let url = try await video(seconds: 3)
        let preview = MotionPreview(url: url, timeline: MotionTimeline(duration: 3))
        defer { preview.stop() }
        let player = try XCTUnwrap(preview.player)
        var recipe = EditRecipe()
        recipe.trimStart = 0.4
        recipe.trimEnd = 1.2
        preview.play(recipe)
        await waitUntil("movie runs through the selection") { (0.8..<1.2).contains(player.currentTime().seconds) }
        await waitUntil("movie loops to the selected start") { (0.39..<0.7).contains(player.currentTime().seconds) }
        recipe.trimEnd = 2.8
        preview.show(recipe, end: true)
        recipe.trimStart = 1.5
        preview.show(recipe)
        XCTAssertTrue(preview.playing)
        await waitUntil("movie reaches the new end") { (2.1..<2.8).contains(player.currentTime().seconds) }
        recipe.trimEnd = 1.95
        preview.show(recipe, end: true)
        XCTAssertTrue(preview.playing)
        await waitUntil("the new shorter clip plays") { (1.6..<1.94).contains(player.currentTime().seconds) }
        let limit = try XCTUnwrap(player.currentItem).forwardPlaybackEndTime
        XCTAssertEqual(limit.seconds, 1.95, accuracy: 0.001)
        preview.stop()
        recipe.trimStart = 0.6
        preview.show(recipe)
        await waitUntil("the paused movie shows the handle") { abs(player.currentTime().seconds - 0.6) < 0.04 }
        XCTAssertFalse(preview.playing)
        XCTAssertEqual(player.rate, 0)
    }

    @MainActor
    func testGIFPreviewLoopsAndFollowsTheSelection() async throws {
        let url = try gif(frames: 8, delay: 0.16)
        let (_, timeline) = try await MotionRenderer.source(at: url)
        let preview = MotionPreview(url: url, timeline: timeline)
        defer { preview.stop() }
        var recipe = EditRecipe()
        recipe.trimStart = timeline.boundaries[1]
        recipe.trimEnd = timeline.boundaries[4]
        preview.play(recipe)
        await waitUntil("third frame") { preview.frameIndex == 3 }
        await waitUntil("back to the first selected frame") { preview.frameIndex == 1 }
        recipe.trimEnd = timeline.boundaries[7]
        preview.show(recipe, end: true)
        recipe.trimStart = timeline.boundaries[4]
        preview.show(recipe)
        XCTAssertTrue(preview.playing)
        await waitUntil("new last frame") { preview.frameIndex == 6 }
        recipe.trimEnd = timeline.boundaries[6]
        preview.show(recipe, end: true)
        await waitUntil("new first frame") { preview.frameIndex == 4 }
        await waitUntil("still playing") { preview.frameIndex == 5 }
        preview.stop()
        preview.show(recipe)
        await waitUntil("the paused GIF shows the handle") { preview.frameIndex == 4 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(preview.frameIndex, 4)
        XCTAssertFalse(preview.playing)
    }

    func testFractionalVideoCropsKeepSourcePixels() {
        let source = CGSize(width: 1920, height: 1080)
        let timeline = MotionTimeline(duration: 1)
        for turns in 0..<4 {
            var recipe = EditRecipe()
            recipe.quarterTurns = turns
            recipe.flipped = turns % 2 == 1
            recipe.crop = CGRect(x: 0.1237, y: 0.2153, width: 0.8763, height: 0.7847)
            let size = timeline.outputSize(source, recipe: recipe)
            let transform = MotionRenderer.transform(from: source, orientation: .identity, recipe: recipe, to: size)
            let pixels = CGRect(origin: .zero, size: size).applying(transform.inverted())
            XCTAssertEqual(pixels.minX, pixels.minX.rounded(), accuracy: 0.00001)
            XCTAssertEqual(pixels.minY, pixels.minY.rounded(), accuracy: 0.00001)
            XCTAssertEqual(pixels.width, turns % 2 == 0 ? size.width : size.height, accuracy: 0.00001)
            XCTAssertEqual(pixels.height, turns % 2 == 0 ? size.height : size.width, accuracy: 0.00001)
            XCTAssertTrue(CGRect(origin: .zero, size: source).insetBy(dx: -0.001, dy: -0.001).contains(pixels))
        }
    }

    @MainActor
    func testEditedMotionSurvivesBackupAndRevertsToTheUntouchedOriginal() async throws {
        let source = try makeMemoryStore()
        let target = try makeMemoryStore()
        defer {
            source.deletePhotos(source.allPhotoIDs())
            target.deletePhotos(target.allPhotoIDs())
        }
        let folder = try XCTUnwrap(source.createFolder(named: "編集"))
        let videoURL = try await video(seconds: 2, transform: Self.upright)
        let gifURL = try gif(frames: 6, delay: 0.2)
        let stored = [try await PhotoFiles.adoptMedia(videoURL, move: false),
                      try await PhotoFiles.adoptMedia(gifURL, move: false)]
        XCTAssertTrue(source.addPhotos(stored, to: folder))
        for original in source.photos(in: folder) {
            XCTAssertTrue(original.canBeEdited)
            let before = try Data(contentsOf: original.originalURL)
            let (input, timeline) = try await MotionRenderer.source(at: original.originalURL)
            var recipe = EditRecipe()
            recipe.trimStart = timeline.isMovie ? 0.5 : timeline.boundaries[1]
            recipe.trimEnd = timeline.isMovie ? 1.5 : timeline.boundaries[5]
            recipe.outputScale = 0.5
            if !timeline.isMovie { recipe.rotateCounterclockwise() }
            let (name, info) = try await MotionRenderer.render(original, recipe: recipe, timeline: timeline, originalSize: input.fullSize)
            XCTAssertTrue(source.applyEdit(photoID: original.id, renderedFileName: name, recipe: recipe,
                                           pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight, media: info))
            let shown = try XCTUnwrap(source.photos(in: folder).first { $0.id == original.id })
            XCTAssertEqual(shown.kind, original.kind)
            XCTAssertNotEqual(shown.fileURL, shown.originalURL)
            XCTAssertEqual(before, try Data(contentsOf: shown.originalURL))
            XCTAssertEqual(source.editRecipe(for: shown.id), recipe)
            if timeline.isMovie {
                XCTAssertEqual(shown.duration, 1, accuracy: 0.12)
                XCTAssertEqual([shown.pixelWidth, shown.pixelHeight], [90, 160])
                let audio = try await AVURLAsset(url: shown.fileURL).loadTracks(withMediaType: .audio)
                XCTAssertFalse(audio.isEmpty)
                let image = await ImagePipeline.shared.displayImage(for: shown, maxPixel: 160)
                assertUpright(try XCTUnwrap(image), "edited portrait movie")
            } else {
                XCTAssertEqual([shown.pixelWidth, shown.pixelHeight], [100, 150])
                let animation = try XCTUnwrap(AnimatedFrames(url: shown.fileURL, maxPixel: 300))
                XCTAssertEqual(animation.count, 4)
                let frame = await animation.frame(at: 2)
                XCTAssertEqual(frame?.duration ?? 0, 0.2, accuracy: 0.01)
            }
        }
        let manifest = try LibraryStore.backupManifest(of: source.container, appVersion: "test")
        let backup = URL.temporaryDirectory.appendingPathComponent("edited-\(UUID().uuidString).zip")
        files.append(backup)
        let restored = try await Task.detached {
            try BackupService.write(manifest, to: backup) { _ in }
            return try BackupService.read(at: backup, skipping: []) { _ in }
        }.value
        XCTAssertEqual(target.applyRestore(restored)?.photos, 2)
        for edited in target.photos(in: folder) {
            XCTAssertTrue(edited.hasEdit)
            XCTAssertEqual(target.editRecipe(for: edited.id), source.editRecipe(for: edited.id))
            let originalInfo = await MediaFile.inspect(edited.originalURL)
            let info = try XCTUnwrap(originalInfo)
            XCTAssertEqual(edited.kind, info.kind)
            XCTAssertTrue(target.applyEdit(photoID: edited.id, renderedFileName: nil, recipe: nil,
                                           pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight, media: info))
            let reverted = try XCTUnwrap(target.photos(in: folder).first { $0.id == edited.id })
            XCTAssertFalse(reverted.hasEdit)
            XCTAssertEqual(reverted.kind, info.kind)
            XCTAssertEqual(reverted.duration, info.duration, accuracy: 0.1)
            XCTAssertEqual(reverted.pixelWidth, info.pixelWidth)
            XCTAssertEqual(reverted.fileURL, edited.originalURL)
        }
    }

    func testTheGridShowsTheirFirstFrame() async throws {
        let turned = ref(try await video(seconds: 1, transform: Self.upright), .video, duration: 1)
        let moving = ref(try gif(), .animation)
        defer { [turned, moving].forEach { ImagePipeline.shared.removeDiskThumbnails(for: $0.id, upToRevision: 0) } }
        let thumbnail = await ImagePipeline.shared.thumbnail(for: turned, pixelSide: 128)
        assertUpright(try XCTUnwrap(thumbnail), "thumbnail of a video")
        let large = await ImagePipeline.shared.displayImage(for: turned, maxPixel: 1000)
        assertUpright(try XCTUnwrap(large), "a video before it plays")
        let first = await ImagePipeline.shared.thumbnail(for: moving, pixelSide: 128)
        XCTAssertNotNil(first)
    }

    func testFramesOfAGIF() async throws {
        let frames = try XCTUnwrap(AnimatedFrames(url: try gif(frames: 5, delay: 0.25), maxPixel: 150))
        XCTAssertEqual(frames.count, 5)
        let last = await frames.frame(at: 4)
        XCTAssertEqual(last?.duration ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(last?.image.size, CGSize(width: 150, height: 100))
        XCTAssertNil(AnimatedFrames(url: try gif(frames: 1), maxPixel: 150))

        func duration(_ delay: Double) -> Double {
            AnimatedFrames.duration(from: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]])
        }
        XCTAssertEqual(duration(0), 0.1)
        XCTAssertEqual(duration(0.01), 0.1)
        XCTAssertEqual(duration(0.02), 0.02)
        XCTAssertEqual(AnimatedFrames.duration(from: [:]), 0.1)
    }

    // MARK: - Moving

    /// A view on screen for something to move in.
    @MainActor
    private func makeView(_ ref: PhotoRef) throws -> (MediaImageView, UIWindow) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        let view = MediaImageView(frame: CGRect(x: 20, y: 100, width: 180, height: 320))
        view.contentMode = .scaleAspectFit
        controller.view.addSubview(view)
        view.show(ref)
        return (view, window)
    }

    @MainActor
    func testAGIFRunsUntilItIsStopped() async throws {
        let (view, window) = try makeView(ref(try gif(delay: 0.05), .animation))
        defer { window.isHidden = true }
        view.startFrames(maxPixel: 300)
        await waitUntil("the first frame") { view.showsFrames }
        let first = view.image
        await waitUntil("the next one") { view.image !== first }
        view.stopFrames()
        try await Task.sleep(for: .milliseconds(200))
        let last = view.image
        let position = view.framePosition
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(view.image === last)
        XCTAssertNotNil(position.remaining)
        view.startFrames(maxPixel: 300)
        await waitUntil("the animation resumes") { view.image !== last }
        view.stopFrames()

        view.show(ref(try gif(), .image))
        view.startFrames(maxPixel: 300)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(view.showsFrames, "a picture does not move")
    }

    /// The pages of the viewer, on screen.
    @MainActor
    private func makePager(_ photos: [PhotoRef], video: VideoPlayback? = nil) throws -> (PhotoPagerView, UIWindow) {
        let (view, window) = try makeView(photos[0])
        let pager = PhotoPagerView(video: video ?? VideoPlayback())
        pager.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        view.superview?.addSubview(pager)
        pager.update(photos: photos, version: 1, currentID: photos[0].id)
        pager.layoutIfNeeded()
        pager.playsMedia = true
        return (pager, window)
    }

    @MainActor
    private func page(of ref: PhotoRef, in pager: PhotoPagerView) -> ZoomCell? {
        pager.subviews.compactMap { $0 as? UICollectionView }.flatMap(\.visibleCells)
            .compactMap { $0 as? ZoomCell }.first { $0.photoID == ref.id }
    }

    /// Swiped away in the viewer, a GIF does not run on unseen, nor when what showed it is gone.
    @MainActor
    func testAGIFStopsOffScreen() async throws {
        let photos = [ref(try gif(delay: 0.03), .animation), ref(try gif(delay: 0.03), .animation)]
        let (pager, window) = try makePager(photos)
        defer { window.isHidden = true }
        await waitUntil("the first GIF runs") { page(of: photos[0], in: pager)?.imageView.showsFrames == true }
        let first = try XCTUnwrap(page(of: photos[0], in: pager))
        pager.update(photos: photos, version: 1, currentID: photos[1].id)
        await waitUntil("the second GIF runs") { page(of: photos[1], in: pager)?.imageView.showsFrames == true }
        XCTAssertFalse(first.photoID == photos[0].id && first.imageView.runsFrames, "the first one has stopped")
        pager.playsMedia = false
        XCTAssertEqual(page(of: photos[1], in: pager)?.imageView.runsFrames, false)

        var shown = 0
        var animator: FrameAnimator? = FrameAnimator()
        animator?.start(photos[0], maxPixel: 300) { _ in shown += 1 }
        await waitUntil("frames are shown") { shown > 2 }
        animator = nil
        let before = shown
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertLessThanOrEqual(shown, before + 1, "nothing asks for frames any more")
    }

    /// When the screen is turned, the photo shown may get another page: what moves goes on in it.
    @MainActor
    func testWhatMovesGoesOnWhenTheScreenTurns() async throws {
        let still = try gif()
        let animation = ref(try gif(delay: 0.03), .animation)
        let movie = ref(try await video(seconds: 8), .video, duration: 8)
        let photos = [ref(still, .image), ref(still, .image), ref(still, .image), animation, movie]
        let playback = VideoPlayback()
        let (pager, window) = try makePager(photos, video: playback)
        defer { window.isHidden = true }

        pager.update(photos: photos, version: 1, currentID: animation.id)
        await waitUntil("the GIF runs") { page(of: animation, in: pager)?.imageView.showsFrames == true }
        pager.frame.size = CGSize(width: 600, height: 300)
        pager.layoutIfNeeded()
        XCTAssertEqual(page(of: animation, in: pager)?.imageView.runsFrames, true)

        pager.update(photos: photos, version: 1, currentID: movie.id)
        await waitUntil("the video plays") { playback.time > 0.5 }
        let time = playback.time
        pager.frame.size = CGSize(width: 300, height: 600)
        pager.layoutIfNeeded()
        XCTAssertTrue(playback.isPlaying)
        XCTAssertGreaterThanOrEqual(playback.time, time, "from where it was")
        let layer = try XCTUnwrap(page(of: movie, in: pager)?.imageView.playerLayer)
        XCTAssertNotNil(layer.player)
        await waitUntil("a frame in its page") { layer.isReadyForDisplay }

        pager.playsMedia = false
        XCTAssertNil(playback.photoID)
    }

    @MainActor
    func testAVideoPlaysToItsEndAndAgain() async throws {
        let movie = ref(try await video(seconds: 2, transform: Self.upright), .video, duration: 2)
        let (view, window) = try makeView(movie)
        defer { window.isHidden = true }
        let playback = VideoPlayback()
        playback.start(movie, in: view.playerLayer)
        XCTAssertTrue(playback.isPlaying)
        XCTAssertTrue(playback.isMuted)
        await waitUntil("it plays") { playback.time > 0.3 }
        XCTAssertFalse(playback.isWaiting)

        // The picture that shrinks back into the grid.
        let frozen = playback.freeze()
        assertUpright(try XCTUnwrap(frozen), "the frame on screen")
        await waitUntil("it stands") { !playback.isPlaying }

        playback.scrub(to: 1)
        XCTAssertEqual(playback.time, 1)
        playback.scrub(to: 99)
        XCTAssertEqual(playback.time, playback.duration)
        XCTAssertEqual(playback.duration, 2, accuracy: 0.1)
        playback.scrub(to: 1)
        playback.endScrub()
        XCTAssertFalse(playback.isPlaying, "it stood before")

        playback.togglePlay()
        await waitUntil("the end") { playback.isThrough }
        XCTAssertTrue(playback.hasSound)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(playback.time, playback.duration)
        playback.togglePlay()
        XCTAssertLessThan(playback.time, 1, "from the start again")
        await waitUntil("it plays again") { playback.time > 0.1 && playback.time < 1.5 }

        playback.suspend()
        XCTAssertFalse(playback.isPlaying)
        playback.start(movie, in: view.playerLayer)
        XCTAssertTrue(playback.isPlaying, "swiped back, it goes on")
        playback.stop()
        XCTAssertNil(playback.photoID)
        XCTAssertNil(view.playerLayer.player)
    }

    /// The GIFs of X are short videos without sound: they go round as GIFs do.
    @MainActor
    func testAShortVideoWithoutSoundGoesRound() async throws {
        let movie = ref(try await video(seconds: 1, sound: false), .video, duration: 1)
        let (view, window) = try makeView(movie)
        defer { window.isHidden = true }
        let playback = VideoPlayback()
        playback.start(movie, in: view.playerLayer)
        await waitUntil("it has no sound") { !playback.hasSound }
        for _ in 0..<2 {
            await waitUntil("near the end") { playback.time > 0.7 }
            await waitUntil("the start") { playback.time < 0.5 }
        }
        XCTAssertTrue(playback.isThrough)
        XCTAssertTrue(playback.isPlaying)
        playback.togglePlay()
        XCTAssertFalse(playback.isPlaying, "it can still be stopped")
        playback.stop()
    }

    @MainActor
    func testMixedSlideshowPausesAtTheCurrentFrame() async throws {
        let movie = ref(try await video(seconds: 6), .video, duration: 6)
        let animation = ref(try gif(frames: 15, delay: 0.12), .animation)
        let still = ref(try file(SampleMedia.jpeg(SampleMedia.frame(0, of: 1, size: CGSize(width: 200, height: 100), hue: 0.2)),
                                 "jpeg"), .image)
        let session = SlideshowSession(photos: [movie, still, animation], startIndex: 0, shuffle: false, intervalIndex: 0,
                                       origin: .preset(returnsToStart: false))
        let (holder, window) = try makeView(movie)
        let pager = SlideshowPagerView(session: session)
        pager.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        holder.superview?.addSubview(pager)
        defer {
            pager.removeFromSuperview()
            window.isHidden = true
        }
        @MainActor func showCurrent() {
            pager.update(preceding: session.preceding, current: session.current, upcoming: session.upcoming,
                         maxPixel: 480, zoomTenths: nil)
            pager.layoutIfNeeded()
        }
        showCurrent()
        await waitUntil("the video plays") { session.video.time > 0.5 }
        XCTAssertFalse(session.tick(0.6))
        session.isTouching = true
        XCTAssertFalse(session.video.isPlaying)
        try await Task.sleep(for: .milliseconds(150))
        let stopped = session.video.time
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(session.video.time, stopped, accuracy: 0.07)
        XCTAssertFalse(session.tick(5))
        session.isTouching = false
        XCTAssertEqual(session.elapsed, 0.6, accuracy: 0.001)
        await waitUntil("the same movie resumes") { session.video.time > stopped + 0.1 }
        session.advance(fade: 0.2)
        showCurrent()
        XCTAssertNil(session.video.photoID)
        let pages = pager.subviews.flatMap(\.subviews).compactMap { $0 as? SlidePageView }
        let photo = try XCTUnwrap(pages.first { $0.ref?.id == still.id })
        XCTAssertTrue(photo.isFading)
        await waitUntil("only the photograph remains") { !photo.isFading && photo.imageView.image != nil }
        session.moveForward()
        showCurrent()
        let gif = try XCTUnwrap(pages.first { $0.ref?.id == animation.id })
        await waitUntil("GIF appears") { gif.imageView.showsFrames }
        session.isTouching = true
        let paused = gif.imageView.image
        XCTAssertFalse(gif.imageView.runsFrames)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(paused === gif.imageView.image)
        session.isTouching = false
        await waitUntil("GIF continues") { gif.imageView.runsFrames && gif.imageView.image !== paused }
        session.moveForward()
        showCurrent()
        XCTAssertFalse(gif.imageView.runsFrames)
        XCTAssertEqual(session.video.photoID, movie.id)
    }

    @MainActor
    func testAVideoInASlideshowGoesOnFromTheStart() async throws {
        let movie = ref(try await video(seconds: 1), .video, duration: 1)
        let (view, window) = try makeView(movie)
        defer { window.isHidden = true }
        let playback = VideoPlayback(isSlideshow: true)
        playback.start(movie, in: view.playerLayer)
        await waitUntil("the end") { playback.isThrough }
        await waitUntil("the start") { playback.time < 0.7 }
        XCTAssertTrue(playback.isPlaying)

        // The next photo is due: the last frame stays for it.
        var asked = false
        playback.staysAtEnd = { asked = true; return true }
        await waitUntil("the end again") { asked }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(playback.time, 0.8)
        playback.stop()
    }

    @MainActor
    func testAVideoThatCannotBePlayed() async throws {
        let broken = ref(try file(Data(count: 5000), "mp4"), .video)
        let (view, window) = try makeView(broken)
        defer { window.isHidden = true }
        let playback = VideoPlayback()
        playback.start(broken, in: view.playerLayer)
        await waitUntil("it fails") { playback.hasFailed }
        XCTAssertFalse(playback.isPlaying)
        XCTAssertTrue(playback.isThrough, "a slideshow goes on")
        playback.retry()
        XCTAssertFalse(playback.hasFailed)
        await waitUntil("it fails again") { playback.hasFailed }
        playback.stop()
    }
}
