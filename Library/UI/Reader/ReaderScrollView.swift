import UIKit

/// The photos of the vertical scroll, one under the other in a single scroll view, so that zooming takes
/// them all along like the pictures of a page in a browser. There are pages only for the photos on the
/// screen and up to a screen away from it.
final class ReaderScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// The photos as wide as the screen. Pinched smaller they follow the fingers a little, and spring back.
    static let smallestZoom: CGFloat = 1
    static let largestZoom: CGFloat = 5
    private static let doubleTapZoom: CGFloat = 2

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
    /// The room of a bar that went while the photos moved. It is kept until they have left it or lie still: taken away
    /// under a finger, they would jump.
    private var roomOfBar: CGFloat = 0
    private let swipeBack = SwipeBack()

    /// One video plays at a time, silently and over and over: the one nearest the middle of the screen.
    let video = VideoPlayback(isSlideshow: true)
    private var chosenVideo: UUID?
    private var startingVideo: Task<Void, Never>?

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
        swipeBack.mayBegin = { [weak self] in self?.isAtLeftEdge ?? false }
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
                page.show(photos[index])
                if chosenVideo == id { chosenVideo = nil }
            }
            page.index = index
            page.accessibilityIdentifier = "reader.photo.\(index)"
        }
        arrangedSize = .zero
        setNeedsLayout()
    }

    /// Stops what moves; the view is not used again.
    func close() {
        startingVideo?.cancel()
        video.stop()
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
        swipeBack.follow(self)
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
        updatePages()
        updatePlace()
        updateEdgeEffect()
        chooseVideo()
    }

    /// Over dark photos iOS darkens all there is under the bar, in landscape also the white page beside them. It does so
    /// for the status bar, which is not shown there.
    private func updateEdgeEffect() {
        let hides = traitCollection.verticalSizeClass == .compact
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

    /// The bar came or went. The photos stay where they are, except at the very top: there they follow it.
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
        guard layout.count > 0, layout.width == columnWidth, bounds.size == arrangedSize else { return }
        if startID != nil {
            contentInset = insets(at: zoomScale)
            goToStart()
        } else if isMoving {
            roomOfBar = contentInset.top
            contentInset = insets(at: zoomScale)
        } else {
            followBar()
        }
    }

    private var isMoving: Bool { isDragging || isDecelerating || isZooming || isZoomBouncing }

    private func followBar() {
        let wasAtTop = contentOffset.y <= -contentInset.top + 1
        roomOfBar = 0
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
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
            page.layoutIfNeeded()
            strip.addSubview(page)
        }
        page.accessibilityIdentifier = "reader.photo.\(index)"
        #if DEBUG
        // Lets UI tests follow a photo when the order changes (sample library only).
        if DebugSeeder.isRequested { page.accessibilityValue = ref.id.uuidString }
        #endif
        page.onShape = { [weak self] id, shape in self?.found(shape, of: id) }
        pages[ref.id] = page
        return page
    }

    private func recycle(_ page: ReaderPage) {
        if let id = page.ref?.id {
            pages[id] = nil
            if video.photoID == id { video.stop() }
            if chosenVideo == id { chosenVideo = nil }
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

    // MARK: - Videos

    /// Picks the video nearest the middle of the screen, of those that are at least half in view. It starts
    /// once it has been there for a moment, not while it rushes past.
    private func chooseVideo() {
        let zoom = zoomScale
        let (top, bottom, middle) = (bounds.minY / zoom, bounds.maxY / zoom, bounds.midY / zoom)
        var nearest: (id: UUID, distance: CGFloat)?
        for page in pages.values where page.isOnScreen {
            guard let ref = page.ref, ref.kind == .video else { continue }
            let frame = layout.frame(at: page.index)
            guard min(frame.maxY, bottom) - max(frame.minY, top) >= min(frame.height, bottom - top) / 2 else { continue }
            let distance = abs(frame.midY - middle)
            if distance < nearest?.distance ?? .infinity { nearest = (ref.id, distance) }
        }
        guard nearest?.id != chosenVideo else { return }
        chosenVideo = nearest?.id
        startingVideo?.cancel()
        startingVideo = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.playChosenVideo()
        }
    }

    private func playChosenVideo() {
        if let id = video.photoID, id != chosenVideo {
            pages[id]?.endVideo(at: video.freeze())
            video.stop()
        }
        if let chosenVideo, let page = pages[chosenVideo], let ref = page.ref {
            video.start(ref, in: page.imageView.playerLayer)
        }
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
        setNeedsLayout()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        setNeedsLayout()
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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        swipeBack.follow(self)
        DiagLog.shared.follow(window == nil ? nil : self)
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
