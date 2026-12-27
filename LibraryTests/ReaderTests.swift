import XCTest
@testable import Library

/// The vertical scroll: where its photos lie, how sharp they are read, its own order, and what it shows
/// while it is scrolled, zoomed and turned.
final class ReaderTests: XCTestCase {
    // MARK: - Layout

    func testPhotosLieUnderOneAnother() {
        let layout = ReaderLayout(shapes: [0.5, 2, 1], width: 400)
        XCTAssertEqual(layout.count, 3)
        XCTAssertEqual(layout.frame(at: 0), CGRect(x: 0, y: 0, width: 400, height: 800))
        XCTAssertEqual(layout.frame(at: 1), CGRect(x: 0, y: 808, width: 400, height: 200))
        XCTAssertEqual(layout.frame(at: 2), CGRect(x: 0, y: 1016, width: 400, height: 400))
        XCTAssertEqual(layout.height, 1416)

        XCTAssertEqual(layout.index(at: -50), 0, "above the first photo it is the nearest")
        XCTAssertEqual(layout.index(at: 799), 0)
        XCTAssertEqual(layout.index(at: 804), 0, "the gap belongs to the photo above")
        XCTAssertEqual(layout.index(at: 808), 1)
        XCTAssertEqual(layout.index(at: 1016), 2)
        XCTAssertEqual(layout.index(at: 9000), 2)

        XCTAssertEqual(layout.indexes(from: 0, to: 700), 0..<1)
        XCTAssertEqual(layout.indexes(from: 700, to: 1100), 0..<3)
        XCTAssertEqual(layout.indexes(from: 900, to: 950), 1..<2)
        XCTAssertEqual(layout.indexes(from: 900, to: 900), 0..<0)
    }

    func testOddShapesAndNoPhotos() {
        let none = ReaderLayout(shapes: [], width: 400)
        XCTAssertEqual(none.count, 0)
        XCTAssertEqual(none.height, 0)
        XCTAssertNil(none.index(at: 0))
        XCTAssertEqual(none.indexes(from: 0, to: 800), 0..<0)

        let odd = ReaderLayout(shapes: [0, .nan, .infinity, 100_000], width: 400)
        XCTAssertEqual((0..<3).map { odd.frame(at: $0).height }, [400, 400, 400], "a square when it is not known")
        XCTAssertEqual(odd.frame(at: 3).height, 1, "never without any height")
        XCTAssertEqual(ReaderLayout(shapes: [1], width: -20).width, 0)
    }

    func testPicturesAreReadAsSharpAsTheyShow() {
        // The width counts: a tall picture needs a longer side.
        XCTAssertEqual(ReaderPicture.longSide(shape: 1.5, width: 1206, available: 6000), 1536)
        XCTAssertEqual(ReaderPicture.longSide(shape: 0.75, width: 1206, available: 6000), 2048)
        XCTAssertEqual(ReaderPicture.longSide(shape: 0.1, width: 1206, available: 0), 12_288)
        // Never larger than the photo is, nor than fits in memory.
        XCTAssertEqual(ReaderPicture.longSide(shape: 0.75, width: 1206, available: 1280), 1280)
        let zoomed = ReaderPicture.longSide(shape: 0.75, width: 6030, available: 0)
        XCTAssertEqual(Double(zoomed * zoomed) * 0.75, 24_000_000, accuracy: 10_000)
        // The next step only when it is needed.
        XCTAssertEqual(ReaderPicture.longSide(shape: 1, width: 1024, available: 0), 1024)
        XCTAssertEqual(ReaderPicture.longSide(shape: 1, width: 1025, available: 0), 1536)
    }

    // MARK: - The order

    @MainActor
    private func makeFolder(_ count: Int) throws -> (LibraryStore, UUID) {
        let store = try makeMemoryStore()
        let folder = try XCTUnwrap(store.createFolder(named: "A"))
        add(count, to: folder, store: store, from: 1_000_000)
        return (store, folder)
    }

    @MainActor
    private func add(_ count: Int, to folder: UUID, store: LibraryStore, from start: TimeInterval) {
        store.addPhotos((0..<count).map { offset in
            PhotoFiles.Stored(fileName: "\(start)-\(offset).heic",
                              info: ImageFileInfo(pixelWidth: 4, pixelHeight: 3, typeIdentifier: "public.heic", captureDate: nil),
                              fileSize: 1, addedAt: Date(timeIntervalSinceReferenceDate: start + Double(offset)))
        }, to: folder)
    }

    /// The order chosen in the vertical scroll is only its own.
    @MainActor
    func testTheOrderIsItsOwn() throws {
        let (store, folder) = try makeFolder(20)
        let grid = FolderPhotosModel(folderID: folder)
        grid.reload(from: store)
        let newest = grid.photos.map(\.id)
        let reader = ReaderModel(grid: grid, sort: .addedNewest)
        XCTAssertEqual(reader.photos.map(\.id), newest)

        reader.arrange(by: .addedOldest, from: store)
        XCTAssertEqual(reader.photos.map(\.id), newest.reversed())
        XCTAssertEqual(reader.sort, .addedOldest)
        reader.shuffle()
        XCTAssertNil(reader.sort)
        XCTAssertEqual(Set(reader.photos.map(\.id)), Set(newest))
        XCTAssertNotEqual(reader.photos.map(\.id), newest.reversed())
        XCTAssertEqual(reader.arrangements, 2)

        XCTAssertEqual(store.folder(id: folder)?.photoSort, .addedNewest)
        XCTAssertEqual(store.photos(in: folder).map(\.id), newest)
    }

    /// Photos that come and go meanwhile leave a shuffled order as it is.
    @MainActor
    func testPhotosComeAndGoMeanwhile() throws {
        let (store, folder) = try makeFolder(20)
        let grid = FolderPhotosModel(folderID: folder)
        grid.reload(from: store)
        let reader = ReaderModel(grid: grid, sort: .addedNewest)
        reader.reload(from: store)
        XCTAssertEqual(reader.version, 0, "nothing has changed")

        reader.shuffle()
        let shuffled = reader.photos.map(\.id)
        store.deletePhotos([shuffled[3], shuffled[7]])
        add(2, to: folder, store: store, from: 2_000_000)
        reader.reload(from: store)
        let left = shuffled.filter { $0 != shuffled[3] && $0 != shuffled[7] }
        XCTAssertEqual(Array(reader.photos.map(\.id).prefix(18)), left)
        XCTAssertEqual(reader.photos.count, 20)
        XCTAssertEqual(reader.arrangements, 1, "what is on the screen stays there")

        reader.arrange(by: .addedNewest, from: store)
        XCTAssertEqual(reader.photos.map(\.id), store.photos(in: folder).map(\.id))
    }

    @MainActor
    func testVerticalPresetKeepsAllItsFoldersWhenEditingAndShuffling() throws {
        let (store, a) = try makeFolder(8)
        let b = try XCTUnwrap(store.createFolder(named: "B"))
        add(4, to: b, store: store, from: 2_000_000)
        store.createPreset(name: "AB", folderIDs: [a, b], shuffle: false)
        let presetID = try XCTUnwrap(store.presets.first?.id)
        store.updatePreset(presetID, name: "AB", folderIDs: [a, b], shuffle: false, verticalScroll: true)
        let preset = try XCTUnwrap(store.presets.first)
        XCTAssertTrue(preset.verticalScroll)
        let photos = store.photos(inFolders: preset.folderIDs)
        let reader = ReaderModel(preset: preset, photos: photos)
        let viewer = FolderPhotosModel(reader: reader)
        XCTAssertEqual(reader.photos, store.photos(in: a) + store.photos(in: b))
        XCTAssertEqual(viewer.photos, photos)
        add(1, to: a, store: store, from: 3_000_000)
        viewer.reload(from: store)
        XCTAssertEqual(viewer.photos, store.photos(in: a) + store.photos(in: b))
        reader.arrange(by: .addedOldest, from: store)
        XCTAssertEqual(reader.photos, store.photos(in: a, sort: .addedOldest) + store.photos(in: b, sort: .addedOldest))

        reader.shuffle()
        let shuffled = reader.photos.map(\.id)
        let opened = FolderPhotosModel(reader: reader)
        store.deletePhotos([shuffled[2]])
        opened.reload(from: store)
        XCTAssertEqual(opened.photos.map(\.id), shuffled.filter { $0 != shuffled[2] })
        XCTAssertEqual(opened.photos, reader.photos)
        XCTAssertEqual(store.folder(id: b)?.photoSort, .addedNewest)
    }

    /// It begins at the first photo that shows below the bar of the grid.
    @MainActor
    func testItBeginsWhereTheGridIs() throws {
        let (store, folder) = try makeFolder(40)
        let grid = FolderPhotosModel(folderID: folder)
        XCTAssertNil(grid.firstVisibleID)
        grid.reload(from: store)
        grid.columns = 4
        grid.gridFrame = CGRect(x: 0, y: 116, width: 402, height: 1010)
        XCTAssertEqual(grid.firstVisibleID, grid.photos[0].id)
        // Rows are 101 points apart: with less than half of the second one hidden it is still the first.
        grid.scrolledAway = 140
        XCTAssertEqual(grid.firstVisibleID, grid.photos[4].id)
        grid.scrolledAway = 160
        XCTAssertEqual(grid.firstVisibleID, grid.photos[8].id)
        grid.scrolledAway = 5000
        XCTAssertEqual(grid.firstVisibleID, grid.photos[39].id)
    }

    // MARK: - The view

    private func refs(_ count: Int, width: Int = 900, height: Int = 1200) -> [PhotoRef] {
        (0..<count).map { index in
            let file = URL.temporaryDirectory.appendingPathComponent("missing-\(index).jpg")
            return PhotoRef(id: UUID(), folderID: UUID(), fileURL: file, originalURL: file, revision: 0, pixelWidth: width,
                            pixelHeight: height, addedAt: .now, takenAt: .now, hasEdit: false)
        }
    }

    /// The vertical scroll on screen, 402 points wide.
    @MainActor
    private func makeReader(_ photos: [PhotoRef], from start: Int = 0) throws -> (ReaderScrollView, UIWindow) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        window.rootViewController = controller
        window.isHidden = false
        let reader = ReaderScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        controller.view.addSubview(reader)
        reader.show(photos, from: photos[start].id)
        reader.layoutIfNeeded()
        return (reader, window)
    }

    @MainActor
    private func pages(of reader: ReaderScrollView) -> [ReaderPage] {
        reader.subviews.flatMap(\.subviews).compactMap { $0 as? ReaderPage }.sorted { $0.index < $1.index }
    }

    @MainActor
    func testClosingTheViewerCanLandOnThePageItReached() throws {
        let photos = refs(24)
        let (reader, window) = try makeReader(photos)
        defer { window.isHidden = true }
        let first = try XCTUnwrap(reader.pageFrame(for: photos[0].id))
        reader.viewerID = photos[0].id
        reader.layoutIfNeeded()
        XCTAssertEqual(reader.pageFrame(for: photos[0].id), first)
        XCTAssertTrue(try XCTUnwrap(pages(of: reader).first).imageView.isHidden)
        reader.viewerID = photos[17].id
        reader.layoutIfNeeded()
        let frame = try XCTUnwrap(reader.pageFrame(for: photos[17].id))
        XCTAssertEqual(frame.midY, reader.convert(reader.bounds, to: window).midY, accuracy: 1)
        XCTAssertNil(reader.pageFrame(for: photos[0].id))
        let destination = try XCTUnwrap(pages(of: reader).first { $0.index == 17 })
        XCTAssertTrue(destination.imageView.isHidden)
        reader.viewerID = nil
        XCTAssertFalse(destination.imageView.isHidden)
        XCTAssertEqual(reader.pageFrame(for: photos[17].id), frame)
        reader.close()
    }

    /// The photo in the middle of the screen.
    @MainActor
    private func middle(of reader: ReaderScrollView) -> Int? {
        reader.layout.index(at: reader.bounds.midY / reader.zoomScale)
    }

    @MainActor
    func testOnlyWhatIsNearHasAPage() throws {
        let photos = refs(500)
        let (reader, window) = try makeReader(photos, from: 200)
        defer { window.isHidden = true }
        XCTAssertEqual(reader.contentOffset.y, 200 * 544 - reader.contentInset.top, accuracy: 1, "it begins at that photo")
        for start in [200, 230, 499, 0] {
            reader.show(photos, from: photos[start].id)
            reader.layoutIfNeeded()
            let shown = pages(of: reader)
            XCTAssertTrue(shown.map(\.index).contains(start))
            XCTAssertLessThan(shown.count, 9)
            for page in shown {
                XCTAssertEqual(page.ref, photos[page.index])
                XCTAssertEqual(page.frame, reader.layout.frame(at: page.index))
                XCTAssertEqual(page.isOnScreen, page.frame.intersects(reader.bounds))
            }
        }
    }

    /// Smaller than the screen is wide, the photos are only while two fingers hold them there.
    @MainActor
    func testTheNormalSizeIsTheSmallest() throws {
        let (reader, window) = try makeReader(refs(50), from: 20)
        defer { window.isHidden = true }
        XCTAssertTrue(reader.bouncesZoom)
        for (zoom, expected) in [(0.4, 1.0), (3, 3), (0.99, 1), (20, ReaderScrollView.largestZoom)] {
            reader.zoomScale = zoom
            reader.layoutIfNeeded()
            XCTAssertEqual(reader.zoomScale, expected, accuracy: 0.001, "\(zoom)")
            XCTAssertEqual(reader.contentSize.width, 402 * expected, accuracy: 0.5, "\(zoom)")
            XCTAssertEqual(reader.contentInset.left, 0, "\(zoom)")
        }
    }

    // MARK: - The buttons

    func testWhichWayAFingerScrolls() {
        var direction = ScrollDirection()
        XCTAssertNil(direction.move(to: -12))
        XCTAssertNil(direction.move(to: 5), "a little to and fro")
        XCTAssertNil(direction.move(to: -14))
        XCTAssertEqual(direction.move(to: -15), false, "20 points up from the lowest: down the photos")
        XCTAssertNil(direction.move(to: -30))
        XCTAssertEqual(direction.move(to: -200), false)
        // It turns around, wherever it is by then.
        XCTAssertNil(direction.move(to: -181))
        XCTAssertEqual(direction.move(to: -180), true)
        XCTAssertEqual(direction.move(to: 0), true)
        XCTAssertEqual(direction.move(to: -20), false)

        XCTAssertEqual(ScrollDirection.flick(CGPoint(x: 0, y: -900)), false)
        XCTAssertEqual(ScrollDirection.flick(CGPoint(x: 100, y: 400)), true)
        XCTAssertNil(ScrollDirection.flick(CGPoint(x: 0, y: 100)), "slowly")
        XCTAssertNil(ScrollDirection.flick(CGPoint(x: 900, y: 400)), "sideways")
    }

    /// When the screen is turned, or photos above it come, go or change, it stays where it is.
    @MainActor
    func testItStaysWhereItIs() throws {
        let photos = refs(100)
        var current: [UUID] = []
        let (reader, window) = try makeReader(photos)
        defer { window.isHidden = true }
        reader.onCurrent = { current.append($0) }
        reader.scrollViewWillBeginDragging(reader)
        reader.contentOffset.y = 50 * 544
        reader.layoutIfNeeded()
        XCTAssertEqual(middle(of: reader), 50)
        XCTAssertEqual(current.last, photos[50].id)

        reader.frame.size = CGSize(width: 874, height: 402)
        reader.layoutIfNeeded()
        XCTAssertEqual(middle(of: reader), 50)
        XCTAssertEqual(reader.layout.width, 874 - reader.safeAreaInsets.left - reader.safeAreaInsets.right)
        reader.frame.size = CGSize(width: 402, height: 874)
        reader.layoutIfNeeded()
        XCTAssertEqual(reader.contentOffset.y, 50 * 544, accuracy: 2, "turned back, it is as before")

        // Ten photos fewer above it, five more below, and then it goes itself.
        let extra = refs(5)
        reader.show(Array(photos[10...]) + extra, from: nil)
        reader.layoutIfNeeded()
        XCTAssertEqual(middle(of: reader), 40)
        XCTAssertEqual(reader.contentOffset.y, 40 * 544, accuracy: 2)
        reader.show(Array(photos[10..<50]) + Array(photos[51...]), from: nil)
        reader.layoutIfNeeded()
        XCTAssertEqual(middle(of: reader), 40)
        XCTAssertEqual(current.last, photos[51].id, "the next photo has taken its place")
        reader.show([], from: nil)
        reader.layoutIfNeeded()
        XCTAssertTrue(pages(of: reader).isEmpty)
    }

    /// The first sizes a screen gets while it is pushed are not its last.
    @MainActor
    func testTheFirstPhotoStaysAtTheTopUntilItIsTouched() throws {
        let photos = refs(100)
        let (reader, window) = try makeReader(photos, from: 30)
        defer { window.isHidden = true }
        for size in [CGSize(width: 320, height: 480), CGSize(width: 402, height: 874)] {
            reader.frame.size = size
            reader.layoutIfNeeded()
            XCTAssertEqual(reader.contentOffset.y, reader.layout.frame(at: 30).minY - reader.contentInset.top, accuracy: 1)
        }
        // Another order chosen before that begins at its own first photo.
        reader.show(photos.reversed(), from: photos[99].id)
        reader.layoutIfNeeded()
        XCTAssertEqual(reader.contentOffset.y, -reader.contentInset.top, accuracy: 1)
    }

    /// Far down among 40,000 photos, each one is drawn where it should be, also between two pixels' steps.
    @MainActor
    func testFarDownPhotosAreDrawnExactly() throws {
        let photos = refs(40_000)
        let (reader, window) = try makeReader(photos, from: 39_000)
        defer { window.isHidden = true }
        let scale = reader.traitCollection.displayScale
        reader.scrollViewWillBeginDragging(reader)
        for zoom in [1.0, 2.5] {
            reader.zoomScale = zoom
            for step in 0..<5 {
                // The upper edge of photo 39,001 is 300 points and `step` pixels below the top of the screen.
                let edge = reader.layout.frame(at: 39_001).minY * zoom
                reader.contentOffset = CGPoint(x: 0, y: edge - 300 - CGFloat(step) / scale)
                reader.layoutIfNeeded()
                pages(of: reader).forEach { $0.backgroundColor = $0.index == 39_001 ? .black : .white }
                let found = try XCTUnwrap(firstDarkRow(of: window, scale: scale))
                XCTAssertEqual(CGFloat(found), 300 * scale + CGFloat(step), accuracy: 0.51, "zoom \(zoom), step \(step)")
            }
        }
    }

    /// The first row of pixels, from the top, that is dark in the middle of the window.
    @MainActor
    private func firstDarkRow(of window: UIWindow, scale: CGFloat) throws -> Int? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let picture = try XCTUnwrap(image.cgImage)
        let height = picture.height
        var column = [UInt8](repeating: 255, count: height)
        column.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 1,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(picture, in: CGRect(x: -picture.width / 2, y: 0, width: picture.width, height: height))
        }
        return column.firstIndex { $0 < 128 }
    }

    func testPlaybackPositionsEvictTheFarthestItem() {
        var positions = ReaderPositions()
        let photos = refs(ReaderPositions.limit + 1)
        for (index, ref) in photos.enumerated() {
            positions.save(ref, index: index, seconds: Double(index + 1), frame: .init(index: index))
        }
        XCTAssertEqual(positions.take(photos[0]).seconds, 0)
        XCTAssertEqual(positions.take(photos[1]).seconds, 2)
        XCTAssertEqual(positions.take(photos[2]).frame.index, 2)
    }

    /// At the top the first animation wins. Farther down only the nearest movie or GIF runs.
    @MainActor
    func testWhatMovesMovesOnTheScreen() async throws {
        let gif = URL.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gif")
        try SampleMedia.gif(size: CGSize(width: 480, height: 480), hue: 0.5).write(to: gif)
        let movies = try [0.2, 0.7].map { try SampleMedia.video(size: CGSize(width: 640, height: 360), seconds: 3, hue: $0) }
        func ref(_ file: URL, _ kind: MediaKind, _ width: Int, _ height: Int) -> PhotoRef {
            PhotoRef(id: UUID(), folderID: UUID(), fileURL: file, originalURL: file, revision: 0, pixelWidth: width,
                     pixelHeight: height, addedAt: .now, takenAt: .now, hasEdit: false, kind: kind)
        }
        defer { for file in [gif] + movies { try? FileManager.default.removeItem(at: file) } }
        let photos = [ref(gif, .animation, 480, 480), ref(movies[0], .video, 640, 360), ref(movies[1], .video, 640, 360)] + refs(20)
        let (reader, window) = try makeReader(photos)
        defer { window.isHidden = true }
        await waitUntil("the GIF runs") { pages(of: reader).first?.imageView.showsFrames == true }
        XCTAssertTrue(reader.videos.isEmpty)
        reader.scrollViewWillBeginDragging(reader)
        reader.contentOffset.y = 100
        reader.layoutIfNeeded()
        await waitUntil("a video plays") { (reader.videos[photos[1].id]?.time ?? 0) > 0.4 }
        XCTAssertFalse(pages(of: reader)[0].imageView.runsFrames)
        let stopped = try XCTUnwrap(reader.videos[photos[1].id]).time
        XCTAssertEqual(reader.videos.count, 1)

        reader.contentOffset.y = 400
        reader.layoutIfNeeded()
        await waitUntil("the other video plays") { (reader.videos[photos[2].id]?.time ?? 0) > 0 }
        XCTAssertNotNil(pages(of: reader)[1].imageView.image, "the one before is left on a frame")

        reader.contentOffset.y = 8000
        reader.layoutIfNeeded()
        await waitUntil("nothing plays") { reader.videos.isEmpty }
        XCTAssertFalse(pages(of: reader).contains { $0.imageView.runsFrames })
        reader.contentOffset.y = 100
        reader.layoutIfNeeded()
        await waitUntil("the recycled movie resumes") { (reader.videos[photos[1].id]?.time ?? 0) > 0.01 }
        XCTAssertGreaterThanOrEqual(reader.videos[photos[1].id]?.time ?? 0, stopped - 0.08)
        reader.show([photos[1], photos[2], photos[0]] + refs(5), from: photos[1].id)
        reader.layoutIfNeeded()
        await waitUntil("plays the first item even if the second is closer") { reader.videos[photos[1].id] != nil }
        let last = refs(5) + Array(photos.prefix(3))
        reader.show(last, from: photos[2].id)
        reader.layoutIfNeeded()
        await waitUntil("plays the last video at the bottom") { (reader.videos[photos[2].id]?.time ?? 0) > 0 }
        XCTAssertEqual(reader.videos.count, 1)

        let kept = reader.videos[photos[2].id]
        reader.playAll = true
        reader.layoutIfNeeded()
        await waitUntil("both videos and the partly visible GIF run") {
            reader.videos.count == 2 && reader.videos.values.allSatisfy { $0.time > 0 && $0.isMuted }
                && self.pages(of: reader).contains { $0.index == 5 && $0.imageView.runsFrames }
        }
        XCTAssertTrue(kept === reader.videos[photos[2].id])
        let middleMovie = reader.videos[photos[1].id]
        reader.scrollViewWillBeginDragging(reader)
        reader.contentOffset.y = reader.layout.frame(at: 7).minY - reader.bounds.height
        reader.layoutIfNeeded()
        XCTAssertNil(reader.videos[photos[2].id], "even a page in the preload area must stop")
        XCTAssertTrue(middleMovie === reader.videos[photos[1].id])
        reader.playAll = false
        reader.show(refs(5) + [photos[1], photos[2], photos[0]], from: photos[0].id)
        reader.layoutIfNeeded()
        await waitUntil("plays a GIF at the bottom") {
            self.pages(of: reader).contains { $0.index == 7 && $0.imageView.runsFrames }
        }
        XCTAssertTrue(reader.videos.isEmpty)
        reader.close()
    }
}
