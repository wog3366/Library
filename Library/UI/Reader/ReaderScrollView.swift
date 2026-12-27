import UIKit

/// The photos of the vertical scroll, one under the other in a single scroll view, so that zooming takes
/// them all along like the pictures of a page in a browser. There are pages only for the photos on the
/// screen and up to a screen away from it.
final class ReaderScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// The photos as wide as the screen. Pinched smaller they follow the fingers a little, and spring back.
    static let smallestZoom: CGFloat = 1
    static let largestZoom: CGFloat = 5
    private static let doubleTapZoom: CGFloat = 2

    var menu: (PhotoRef) -> [GridMenuItem] = { _ in [] }
    var open: (PhotoRef) -> Void = { _ in }
    var onTap: () -> Void = {}
    /// A finger scrolls up the photos (true), or down.
    var onScroll: (Bool) -> Void = { _ in }
    /// The photo in the middle of the screen, each time it is another one.
    var onCurrent: (UUID) -> Void = { _ in }

    /// What is in the middle of the screen: a photo and how far down it, and how far across the column.
    private struct Place {
        let id: UUID
        let index: Int
        let down: CGFloat
        let across: CGFloat
    }

    /// Everything that zooms.
    private let strip = UIView()
    private(set) var photos: [PhotoRef] = []
    private(set) var layout = ReaderLayout(shapes: [], width: 0)
    /// What photos of the Photos app turned out to look like, where it had said otherwise.
    private var shapes: [UUID: CGFloat] = [:]
    private var pages: [UUID: ReaderPage] = [:]
    private var sparePages: [ReaderPage] = []
    /// Kept at the top of the screen until the photos are touched: the first sizes a screen is given while
    /// it is pushed are not its last.
    private var startID: UUID?
    private var place: Place?
    /// The photo `onCurrent` was told last.
    private var currentID: UUID?
    private var arrangedSize = CGSize.zero
    private var isZoomingByTap = false
    /// The shape of a photo came to light while zooming: room is made for it afterwards.
    private var hasNewShapes = false
    /// When the photos moved last: a tap that only stops them is not one for the buttons.
    private var movedAt: CFTimeInterval = 0
    /// Which way the finger goes. Nil once there is a second one: they zoom.
    private var direction: ScrollDirection?
    /// The buttons are there (`ReaderController`).
    var showsBar = true {
        didSet { updateEdgeEffect() }
    }
    /// Even fading the bar changes the safe area. Moving the upper limit under the finger makes the photos jump.
    private var roomOfBar: CGFloat = 0

    /// Each visible movie has its own silent player. No player is retained with a saved position.
    private(set) var videos: [UUID: VideoPlayback] = [:]
    private var positions = ReaderPositions()
    private var selected = Set<UUID>()
    private var startingMedia: [UUID: Task<Void, Never>] = [:]
    var playAll = false {
        didSet { if playAll != oldValue { setNeedsLayout() } }
    }
    var playsMedia = true {
        didSet {
            guard playsMedia != oldValue else { return }
            if playsMedia { setNeedsLayout() }
            else { for id in Array(selected) { stopMedia(id) } }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        minimumZoomScale = Self.smallestZoom
        maximumZoomScale = Self.largestZoom
        alwaysBounceVertical = true
        showsHorizontalScrollIndicator = false
        addSubview(strip)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.require(toFail: doubleTap)
        for tap in [singleTap, doubleTap] {
            tap.delegate = self
            addGestureRecognizer(tap)
        }
        panGestureRecognizer.addTarget(self, action: #selector(followFinger))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - What is shown

    /// Shows `photos`, with `startID` at the top of the screen; without one, what is on the screen stays.
    func show(_ photos: [PhotoRef], from startID: UUID?) {
        let start = startID ?? self.startID
        self.startID = start.flatMap { id in photos.contains { $0.id == id } ? id : nil }
        place = survivor(of: place, in: photos)
        self.photos = photos
        var indexes: [UUID: Int] = [:]
        for (index, ref) in photos.enumerated() where pages[ref.id] != nil {
            indexes[ref.id] = index
        }
        for (id, page) in pages {
            guard let index = indexes[id] else {
                recycle(page)
                continue
            }
            if page.ref != photos[index] {
                stopMedia(id, leaving: true)
                page.show(photos[index])
            }
            page.index = index
            page.accessibilityIdentifier = "reader.photo.\(index)"
        }
        arrangedSize = .zero
        setNeedsLayout()
    }

    /// The viewer owns this picture until its closing animation lands back on the page.
    var viewerID: UUID? {
        didSet {
            guard viewerID != oldValue else { return }
            if let oldValue { pages[oldValue]?.imageView.isHidden = false }
            if let viewerID { pages[viewerID]?.imageView.isHidden = true }
            if oldValue != nil { revealID = viewerID }
            setNeedsLayout()
        }
    }
    private var revealID: UUID?

    func pageFrame(for id: UUID) -> CGRect? {
        guard let page = pages[id], page.isOnScreen, let window else { return nil }
        return page.convert(page.bounds, to: window)
    }

    /// Follow horizontal paging behind the viewer. Leave an already visible photo where it was.
    private func followViewer() {
        guard let id = revealID else { return }
        revealID = nil
        guard let index = photos.firstIndex(where: { $0.id == id }), index < layout.count else { return }
        let middle = layout.frame(at: index).midY * zoomScale
        guard middle < bounds.minY + contentInset.top || middle > bounds.maxY - contentInset.bottom else { return }
        startID = nil
        contentOffset = clamped(CGPoint(x: contentOffset.x, y: middle - bounds.height / 2), at: zoomScale)
    }

    /// Stops what moves; the view is not used again.
    func close() {
        playsMedia = false
        positions = ReaderPositions()
        pages.values.forEach { $0.isOnScreen = false }
    }

    /// The photo in the middle of the screen in a new list, or if it is gone the next one that is not.
    private func survivor(of place: Place?, in fresh: [PhotoRef]) -> Place? {
        guard let place, place.index < photos.count else { return nil }
        let indexes = Dictionary(fresh.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let index = indexes[place.id] {
            return Place(id: place.id, index: index, down: place.down, across: place.across)
        }
        let next = photos[place.index...].first { indexes[$0.id] != nil } ?? photos[..<place.index].last { indexes[$0.id] != nil }
        guard let next, let index = indexes[next.id] else { return nil }
        return Place(id: next.id, index: index, down: 0.5, across: place.across)
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if hasNewShapes, !isZooming, !isZoomBouncing, !isZoomingByTap {
            hasNewShapes = false
            arrangedSize = .zero
        }
        if arrangedSize == .zero {
            UIView.performWithoutAnimation { arrange() }
        } else if bounds.size != arrangedSize || layout.width != columnWidth {
            // Turned, the photos move along with the screen.
            arrange()
        }
        if roomOfBar > 0 {
            if contentOffset.y >= -safeAreaInsets.top {
                roomOfBar = 0
                contentInset = insets(at: zoomScale)
            } else if !isMoving {
                followBar()
            }
        }
        followViewer()
        updatePages()
        updatePlace()
        updateEdgeEffect()
        chooseMedia()
    }

    /// Over dark photos iOS darkens all there is under the bar, in landscape also the white page beside them. It does so
    /// for the status bar, which is not shown there, nor without the buttons.
    private func updateEdgeEffect() {
        let hides = !showsBar || traitCollection.verticalSizeClass == .compact
        if topEdgeEffect.isHidden != hides { topEdgeEffect.isHidden = hides }
    }

    private var columnWidth: CGFloat {
        max(bounds.width - safeAreaInsets.left - safeAreaInsets.right, 0)
    }

    /// Lays the photos out for the size of the screen, with what was in the middle of it there again.
    private func arrange() {
        arrangedSize = bounds.size
        roomOfBar = 0
        layout = ReaderLayout(shapes: photos.map { shapes[$0.id] ?? $0.aspectRatio }, width: columnWidth)
        let zoom = zoomScale
        let size = CGSize(width: layout.width, height: layout.height)
        strip.bounds = CGRect(origin: .zero, size: size)
        strip.center = CGPoint(x: size.width * zoom / 2, y: size.height * zoom / 2)
        contentSize = CGSize(width: size.width * zoom, height: size.height * zoom)
        contentInset = insets(at: zoom)
        for page in pages.values where page.index < layout.count {
            page.frame = layout.frame(at: page.index)
        }
        if startID != nil {
            goToStart()
        } else if let place, place.index < layout.count {
            let frame = layout.frame(at: place.index)
            contentOffset = clamped(CGPoint(x: place.across * layout.width * zoom - bounds.width / 2,
                                            y: (frame.minY + place.down * frame.height) * zoom - bounds.height / 2), at: zoom)
        }
    }

    private func goToStart() {
        guard let startID, let index = photos.firstIndex(where: { $0.id == startID }), index < layout.count else { return }
        let top = layout.frame(at: index).minY * zoomScale - contentInset.top
        contentOffset = clamped(CGPoint(x: -contentInset.left, y: top), at: zoomScale)
    }

    /// Clear of the bar, the status bar and the home indicator; and in the middle while pinched narrower than the screen.
    private func insets(at zoom: CGFloat) -> UIEdgeInsets {
        let safe = safeAreaInsets
        let side = max(0, (columnWidth - layout.width * zoom) / 2)
        return UIEdgeInsets(top: max(safe.top, roomOfBar), left: safe.left + side,
                            bottom: safe.bottom + ReaderLayout.gap, right: safe.right + side)
    }

    /// The nearest offset that shows nothing beyond the edges.
    private func clamped(_ offset: CGPoint, at zoom: CGFloat) -> CGPoint {
        let insets = insets(at: zoom)
        let right = layout.width * zoom + insets.right - bounds.width
        let bottom = layout.height * zoom + insets.bottom - bounds.height
        return CGPoint(x: max(min(offset.x, right), -insets.left), y: max(min(offset.y, bottom), -insets.top))
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
        guard layout.count > 0, layout.width == columnWidth, bounds.size == arrangedSize else { return }
        if startID != nil {
            contentInset = insets(at: zoomScale)
            goToStart()
        } else if isMoving {
            roomOfBar = contentOffset.y < -safeAreaInsets.top ? contentInset.top : 0
            contentInset = insets(at: zoomScale)
        } else {
            followBar()
        }
    }

    private var isMoving: Bool { isDragging || isDecelerating || isZooming || isZoomBouncing }

    /// At rest the first photo can follow the bar. Further down the page the photos stay in place.
    private func followBar() {
        let wasAtTop = contentOffset.y <= -contentInset.top + 1
        roomOfBar = 0
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.contentInset = self.insets(at: self.zoomScale)
            var target = self.clamped(self.contentOffset, at: self.zoomScale)
            if wasAtTop { target.y = -self.contentInset.top }
            if target != self.contentOffset { self.contentOffset = target }
        }
    }

    // MARK: - Pages

    private func updatePages() {
        let zoom = zoomScale
        let top = bounds.minY / zoom
        let screen = bounds.height / zoom
        let shown = layout.indexes(from: top, to: top + screen)
        let near = layout.indexes(from: top - screen, to: top + screen * 2)
        // Zooming in by a double tap ends on less than was shown when it began.
        if !isZoomingByTap {
            for page in pages.values where !near.contains(page.index) { recycle(page) }
        }
        let isPinching = isZooming || isZoomBouncing
        let screenWidth = layout.width * max(traitCollection.displayScale, 1)
        for index in Array(shown) + near.filter({ !shown.contains($0) }) {
            let ref = photos[index]
            let page = pages[ref.id] ?? addPage(for: ref, at: index)
            page.isOnScreen = shown.contains(index)
            // What is only near is read for the normal size; what is on the screen, as sharp as it shows.
            let width = screenWidth * (page.isOnScreen ? max(zoom, 1) : 1)
            if !isPinching || page.pictureSize == 0 {
                page.load(size: ReaderPicture.longSide(shape: ref.aspectRatio, width: width,
                                                       available: max(ref.pixelWidth, ref.pixelHeight)))
            }
        }
    }

    private func addPage(for ref: PhotoRef, at index: Int) -> ReaderPage {
        let page = sparePages.popLast() ?? ReaderPage()
        // It may be added while the zoom is animated, but takes its place at once.
        UIView.performWithoutAnimation {
            page.index = index
            page.frame = layout.frame(at: index)
            page.show(ref)
            page.imageView.isHidden = ref.id == viewerID
            page.layoutIfNeeded()
            strip.addSubview(page)
        }
        page.accessibilityIdentifier = "reader.photo.\(index)"
        #if DEBUG
        // Lets UI tests follow a photo when the order changes (sample library only).
        if DebugSeeder.isRequested { page.accessibilityValue = ref.id.uuidString }
        #endif
        page.menu = { [weak self] in self?.menu($0) ?? [] }
        page.open = { [weak self] in self?.open($0) }
        page.onShape = { [weak self] id, shape in self?.found(shape, of: id) }
        pages[ref.id] = page
        return page
    }

    private func recycle(_ page: ReaderPage) {
        if let id = page.ref?.id {
            stopMedia(id, leaving: true)
            pages[id] = nil
        }
        page.show(nil)
        page.removeFromSuperview()
        sparePages.append(page)
    }

    /// A photo of the Photos app has come and is not of the shape it was said to be: the others make room.
    private func found(_ shape: CGFloat, of id: UUID) {
        guard shape.isFinite, shape > 0, let page = pages[id], page.index < layout.count else { return }
        let height = layout.frame(at: page.index).height
        guard abs(layout.width / shape - height) > max(2, height * 0.02) else { return }
        shapes[id] = shape
        hasNewShapes = true
        setNeedsLayout()
    }

    private func updatePlace() {
        let zoom = zoomScale
        let middle = bounds.midY / zoom
        guard let index = layout.index(at: middle), layout.width > 0 else {
            place = nil
            return
        }
        let id = photos[index].id
        let frame = layout.frame(at: index)
        place = Place(id: id, index: index, down: min(max((middle - frame.minY) / frame.height, 0), 1),
                      across: bounds.midX / (layout.width * zoom))
        guard id != currentID else { return }
        currentID = id
        onCurrent(id)
    }

    // MARK: - Playback

    private func chooseMedia() {
        guard playsMedia else { return }
        let top = bounds.minY / zoomScale
        let bottom = bounds.maxY / zoomScale
        let middle = (top + bottom) / 2
        let atTop = contentOffset.y <= -contentInset.top + 1
        let atBottom = bounds.maxY >= contentSize.height + contentInset.bottom - 1
        let preferFirst = atTop && photos.first?.kind != .image
        var needed = Set<UUID>()
        var nearest: (id: UUID, distance: CGFloat)?
        for page in pages.values where page.isOnScreen {
            guard let ref = page.ref, ref.kind != .image else { continue }
            let frame = layout.frame(at: page.index)
            let visible = min(frame.maxY, bottom) - max(frame.minY, top)
            guard visible > 0 else { continue }
            if playAll {
                needed.insert(ref.id)
                continue
            }
            if (preferFirst && page.index == 0) || (!preferFirst && atBottom && page.index == photos.count - 1) {
                nearest = (ref.id, 0)
                break
            }
            guard visible >= min(frame.height, bottom - top) / 2 else { continue }
            let distance = abs(frame.midY - middle)
            if distance < nearest?.distance ?? .infinity { nearest = (ref.id, distance) }
        }
        if let nearest { needed.insert(nearest.id) }
        guard needed != selected else { return }
        for id in selected.subtracting(needed) { stopMedia(id) }
        for id in needed.subtracting(selected) { startMedia(id) }
    }

    private func startMedia(_ id: UUID) {
        selected.insert(id)
        // Ignore fleeting pages during a fast fling. Adding a neighbour never restarts a running page.
        let delay = isMoving ? 120 : 0
        startingMedia[id] = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, let self, let page = pages[id], let ref = page.ref else { return }
            startingMedia[id] = nil
            let position = positions.take(ref)
            if ref.kind == .video {
                let video = VideoPlayback(isSlideshow: true)
                videos[id] = video
                video.start(ref, in: page.imageView.playerLayer, at: position.seconds)
            } else {
                page.startAnimation(from: position.frame)
            }
        }
    }

    private func stopMedia(_ id: UUID, leaving: Bool = false) {
        guard selected.remove(id) != nil else { return }
        if let pending = startingMedia.removeValue(forKey: id) {
            pending.cancel()
            return
        }
        let video = videos.removeValue(forKey: id)
        defer { video?.stop() }
        guard let page = pages[id], let ref = page.ref else { return }
        page.imageView.stopFrames()
        positions.save(ref, index: page.index, seconds: video?.resumeTime ?? 0, frame: page.imageView.framePosition)
        if let video, !leaving { page.endVideo(at: page.isOnScreen ? video.freeze() : nil) }
    }

    // MARK: - Scrolling and zooming

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { strip }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        movedAt = CACurrentMediaTime()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        startID = nil
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if roomOfBar > 0 { setNeedsLayout() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if roomOfBar > 0 { setNeedsLayout() }
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        startID = nil
        onScroll(true)
        return true
    }

    /// By the finger, not by where the photos are: they also move back by themselves, at the ends and after a pinch.
    @objc private func followFinger(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed:
            if pan.state == .began { direction = ScrollDirection() }
            if pan.numberOfTouches > 1 { direction = nil }
            if let isUp = direction?.move(to: pan.translation(in: superview).y) { onScroll(isUp) }
        case .ended:
            if direction != nil, let isUp = ScrollDirection.flick(pan.velocity(in: superview)) { onScroll(isUp) }
            direction = nil
        default:
            direction = nil
        }
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        startID = nil
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let insets = insets(at: zoomScale)
        if insets != contentInset { contentInset = insets }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        setNeedsLayout()
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        startID = nil
        onTap()
    }

    /// Twice the size around the place tapped, which stays under the finger; from any other size back to
    /// the normal one.
    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        startID = nil
        let zoom = abs(zoomScale - 1) < 0.01 ? Self.doubleTapZoom : 1
        let tapped = recognizer.location(in: strip)
        let onScreen = recognizer.location(in: self)
        let offset = clamped(CGPoint(x: tapped.x * zoom - (onScreen.x - bounds.minX),
                                     y: tapped.y * zoom - (onScreen.y - bounds.minY)), at: zoom)
        isZoomingByTap = true
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.zoomScale = zoom
            self.contentInset = self.insets(at: zoom)
            self.contentOffset = offset
        } completion: { _ in
            self.isZoomingByTap = false
            self.setNeedsLayout()
        }
    }

    // MARK: - Swiping back

    /// Where a swipe to the right does not scroll: always, unless zoomed in.
    private var isAtLeftEdge: Bool {
        !isZooming && contentOffset.x <= -contentInset.left + 1
    }

    /// At the left edge a swipe to the right goes back to the grid instead of pulling at the photos.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, panGestureRecognizer.numberOfTouches < 2, isAtLeftEdge {
            var moved = panGestureRecognizer.translation(in: self)
            if moved == .zero { moved = panGestureRecognizer.velocity(in: self) }
            if moved.x > abs(moved.y) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(gestureRecognizer is UITapGestureRecognizer) || CACurrentMediaTime() - movedAt > 0.1
    }
}

/// Nearby pages keep a timestamp or GIF frame, even if their view has already been recycled.
struct ReaderPositions {
    struct Position {
        var index = 0
        var seconds: Double = 0
        var frame = FrameAnimator.Position()
    }

    static let limit = 12
    private var saved: [String: Position] = [:]

    mutating func save(_ ref: PhotoRef, index: Int, seconds: Double, frame: FrameAnimator.Position) {
        saved[ref.cacheKey] = Position(index: index, seconds: seconds, frame: frame)
        if saved.count > Self.limit,
           let farthest = saved.max(by: { abs($0.value.index - index) < abs($1.value.index - index) }) {
            saved[farthest.key] = nil
        }
    }

    mutating func take(_ ref: PhotoRef) -> Position {
        saved.removeValue(forKey: ref.cacheKey) ?? Position()
    }
}
