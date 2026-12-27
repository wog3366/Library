import SwiftUI
import UIKit

/// The photos of a running slideshow: swiping left/right turns the page, swiping down ends it,
/// pinching zooms and a tap brings back the interval slider. A finger on the screen stops the
/// slideshow at once, also halfway through a cross-fade.
///
/// Built with UIKit and Core Animation rather than a SwiftUI gesture and `withAnimation`: a touch
/// catches a photo that is still moving where it is on screen, and the next swipe goes on from the
/// photo it was moving to. Quick swipes one after another therefore each turn a page, and a short
/// fast flick is enough. The clock's advance arrives through `update` and cross-fades.
///
/// A zoomed photo moves under one finger; dragged past its edge, the page turns. Photos left
/// behind go back to their normal size, and the clock waits while the photo is zoomed.
struct SlideshowPager: UIViewRepresentable {
    let session: SlideshowSession
    let preceding: PhotoRef
    let current: PhotoRef
    let upcoming: PhotoRef
    let maxPixel: Int
    let zoomTenths: Int?
    let reduceMotion: Bool
    let onTap: () -> Void
    let onExit: () -> Void

    func makeUIView(context: Context) -> SlideshowPagerView {
        SlideshowPagerView(session: session)
    }

    func updateUIView(_ view: SlideshowPagerView, context: Context) {
        view.onTap = onTap
        view.onExit = onExit
        view.reduceMotion = reduceMotion
        view.update(preceding: preceding, current: current, upcoming: upcoming, maxPixel: maxPixel, zoomTenths: zoomTenths)
    }
}

/// The arithmetic of swiping, apart from UIKit. Offsets are horizontal positions of the photos in
/// points: 0 shows the current photo, -pageWidth the upcoming one and +pageWidth the preceding one
/// (`pageWidth` is the screen width plus the gap between photos).
enum SlidePaging {
    static let gap: CGFloat = 24
    /// Lifting the finger faster than this (points per second) is a flick.
    static let flickSpeed: CGFloat = 300

    /// Where the photos go when the finger lifts.
    /// - Parameters:
    ///   - startOffset: where this swipe began. Not 0 when the swipe caught photos on their way:
    ///     the photo they were moving to is then already the current one.
    ///   - startPage: the photo this swipe began on, in photos from the current one (not 0 once
    ///     the swipe dragged past a whole photo).
    static func target(offset: CGFloat, startOffset: CGFloat, startPage: Int = 0, velocity: CGFloat,
                       pageWidth: CGFloat) -> CGFloat {
        guard pageWidth > 0 else { return 0 }
        // In photos, counted toward the upcoming one.
        let position = -offset / pageWidth
        let moved = (startOffset - offset) / pageWidth
        let start = CGFloat(startPage)
        let page: CGFloat
        if velocity < -flickSpeed {
            // A flick goes one photo on from the photo the swipe began on, unless the photos are
            // well past it already. After first dragging the other way, it only undoes that.
            page = moved >= 0 ? max(start + 1, (position - 0.25).rounded(.up)) : position.rounded(.up)
        } else if velocity > flickSpeed {
            page = moved <= 0 ? min(start - 1, (position + 0.25).rounded(.down)) : position.rounded(.down)
        } else if moved > 0.2 {
            page = position.rounded(.up)
        } else if moved < -0.2 {
            page = position.rounded(.down)
        } else {
            page = position.rounded()
        }
        return -min(max(page, -1), 1) * pageWidth
    }

    /// A touch stopped photos moving to `target` at `presented`: how many photos on (negative:
    /// back) the photo they were going to is, and the offset counted from that photo.
    static func caught(presented: CGFloat, target: CGFloat, pageWidth: CGFloat) -> (steps: Int, offset: CGFloat) {
        guard pageWidth > 0 else { return (0, presented) }
        let steps = Int((-target / pageWidth).rounded())
        return (steps, presented + CGFloat(steps) * pageWidth)
    }

    /// How many photos on (negative: back) to count from, so that the offset counted from that
    /// photo is at most `limit` either way.
    static func steps(offset: CGFloat, pageWidth: CGFloat, limit: CGFloat) -> Int {
        guard pageWidth > 0 else { return 0 }
        let limit = max(limit, pageWidth / 2)
        var offset = offset
        var steps = 0
        while offset < -limit {
            offset += pageWidth
            steps += 1
        }
        while offset > limit {
            offset -= pageWidth
            steps -= 1
        }
        return steps
    }

    /// Swiping down far enough, or fast enough, ends the slideshow. The speed counts for where a
    /// flick would come to rest, as a scroll view (and SwiftUI's predicted end) works it out.
    static func endsSlideshow(distance: CGFloat, velocity: CGFloat) -> Bool {
        // Flicked back up: the photo goes back.
        guard velocity > -flickSpeed else { return false }
        return distance > 110 || distance + velocity * 0.5 > 320
    }

    /// Whether a drag that just started goes sideways (otherwise up or down). The distance moved
    /// decides; when the finger has hardly moved yet, the direction it is moving in.
    static func isSideways(translation: CGPoint, velocity: CGPoint) -> Bool {
        let direction = hypot(translation.x, translation.y) >= 4 ? translation : velocity
        return abs(direction.x) >= abs(direction.y)
    }

    /// 0...1 as the photo is pulled down half the screen.
    static func dismissProgress(distance: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return min(max(distance / (height * 0.5), 0), 1)
    }
}

/// The arithmetic of zooming a slideshow photo, apart from UIKit. Points are measured from the
/// centre of the screen; `scale` is the photo's size relative to fitting the screen.
enum SlideZoom {
    /// How far a photo of `content` size can move from the centre and still cover `container`
    /// along the sides where it is larger.
    static func limit(content: CGSize, container: CGSize) -> CGSize {
        CGSize(width: max(0, (content.width - container.width) / 2),
               height: max(0, (content.height - container.height) / 2))
    }

    static func clamp(_ pan: CGPoint, to limit: CGSize) -> CGPoint {
        CGPoint(x: min(max(pan.x, -limit.width), limit.width), y: min(max(pan.y, -limit.height), limit.height))
    }

    /// A sideways move of a zoomed photo: the part within `limit` moves the photo, the rest
    /// (`overflow`) turns the page.
    static func split(_ x: CGFloat, limit: CGFloat) -> (pan: CGFloat, overflow: CGFloat) {
        let pan = min(max(x, -limit), limit)
        return (pan, x - pan)
    }

    /// The point of the photo (unscaled, from its centre) that is under `focus`.
    static func photoPoint(under focus: CGPoint, pan: CGPoint, scale: CGFloat) -> CGPoint {
        guard scale > 0 else { return .zero }
        return CGPoint(x: (focus.x - pan.x) / scale, y: (focus.y - pan.y) / scale)
    }

    /// The move that keeps `point` of the photo under `focus` at `scale`.
    static func pan(keeping point: CGPoint, under focus: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: focus.x - point.x * scale, y: focus.y - point.y * scale)
    }

    /// The zoom while the fingers are still pinching: below 1 and above `maximum` it gives less.
    static func rubberBand(_ zoom: CGFloat, maximum: CGFloat) -> CGFloat {
        if zoom < 1 { return max(1 - (1 - zoom) / 2, 0.5) }
        if zoom > maximum { return maximum + (zoom - maximum) / 4 }
        return zoom
    }

    /// The largest zoom, as in the viewer: at least 3×, more for photos with many pixels.
    static func maximum(pixelLongSide: CGFloat, fittedLongSide: CGFloat, base: CGFloat, screenScale: CGFloat) -> CGFloat {
        let shown = fittedLongSide * max(base, 1) * max(screenScale, 1)
        return max(3, min(pixelLongSide, 4096) / max(shown, 1) * 1.5)
    }

    /// Where a zoomed photo let go at `velocity` (points per second) comes to rest.
    static func glide(from pan: CGPoint, velocity: CGPoint, limit: CGSize) -> CGPoint {
        clamp(CGPoint(x: pan.x + velocity.x * 0.2, y: pan.y + velocity.y * 0.2), to: limit)
    }
}

final class SlideshowPagerView: UIView {
    /// Touches shorter than this that neither swipe nor pinch are taps; holding longer only stops
    /// the slideshow (0.5 seconds is where iOS starts a long press).
    static let tapDuration: CFTimeInterval = 0.5

    var onTap: (() -> Void)?
    var onExit: (() -> Void)?
    var reduceMotion = false

    private enum Drag {
        case none
        /// Sideways at normal size: turns the page.
        case paging
        /// Down at normal size: ends the slideshow.
        case pullingDown
        /// A zoomed photo moves under the finger; past its edge, the page turns.
        case panning
    }

    private weak var session: SlideshowSession?
    private let strip = UIView()
    /// The preceding, current and upcoming photo, from left to right.
    private var pages = [SlidePageView(), SlidePageView(), SlidePageView()]
    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private var activeTouches = Set<UITouch>()
    private var drag: Drag = .none
    /// Whether the touches on screen became a swipe.
    private var swiped = false
    /// Whether the touches on screen can still be a tap: one finger that did not stop anything moving.
    private var mayBeTap = false
    private var touchStart: CFTimeInterval = 0
    private var panStartOffset: CGFloat = 0
    private var panStartPage = 0
    /// Where a zoomed photo was when the finger began to move it.
    private var panStartPhoto: CGPoint = .zero
    private var pinchStartZoom: CGFloat = 1
    private var pinchFocus: CGPoint = .zero
    /// The point of the photo under the pinching fingers.
    private var pinchPoint: CGPoint = .zero
    private var offset: CGFloat = 0 {
        didSet { strip.transform = CGAffineTransform(translationX: offset, y: 0) }
    }
    private var settleAnimator: UIViewPropertyAnimator?
    private var settleTarget: CGFloat = 0
    /// `pageWidth` when the movement began (the screen may turn before it ends).
    private var settleWidth: CGFloat = 0
    private var restoreAnimator: UIViewPropertyAnimator?
    private var maxPixel = 0
    private var zoomTenths: Int?
    private var laidOutSize: CGSize = .zero
    private var isExiting = false

    private var pageWidth: CGFloat { bounds.width + SlidePaging.gap }

    init(session: SlideshowSession) {
        self.session = session
        super.init(frame: .zero)
        session.onPlaybackChange = { [weak self] in self?.updateAnimation() }
        backgroundColor = .black
        clipsToBounds = true
        addSubview(strip)
        for page in pages { strip.addSubview(page) }
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        // The touches still reach this view, which pauses the clock while a finger is down.
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)
        for page in pages {
            page.onLoaded = { [weak self, weak page] in
                guard let self, page === pages[1] else { return }
                self.session?.isLoading = false
            }
        }

        isAccessibilityElement = true
        accessibilityIdentifier = "slideshow.view"
        accessibilityHint = String(localized: "左右にスワイプで写真を移動、下にスワイプで終了します")
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "次の写真"), target: self, selector: #selector(showNext)),
            UIAccessibilityCustomAction(name: String(localized: "前の写真"), target: self, selector: #selector(showPrevious)),
            UIAccessibilityCustomAction(name: String(localized: "スライドショーを終了"), target: self, selector: #selector(endSlideshow)),
        ]
        updateZoomState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Layout and content

    override func layoutSubviews() {
        super.layoutSubviews()
        strip.bounds = CGRect(origin: .zero, size: bounds.size)
        strip.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if bounds.size != laidOutSize {
            // A new size (rotation): a gesture in progress is cancelled, any movement ends where
            // it was going, and the photos return to their normal size (SlidePageView).
            laidOutSize = bounds.size
            for recognizer in [pan, pinch] as [UIGestureRecognizer]
            where recognizer.state == .began || recognizer.state == .changed {
                #if DEBUG
                note("cancelled by a new size \(Int(bounds.width))x\(Int(bounds.height))")
                #endif
                recognizer.isEnabled = false
                recognizer.isEnabled = true
            }
            for page in pages { page.endFade() }
            finishSettle()
            offset = 0
        }
        layoutPages()
        updateZoomState()
    }

    private func layoutPages() {
        for (index, page) in pages.enumerated() {
            page.bounds = CGRect(origin: .zero, size: bounds.size)
            page.center = CGPoint(x: bounds.width / 2 + CGFloat(index - 1) * pageWidth, y: bounds.height / 2)
        }
    }

    func update(preceding: PhotoRef, current: PhotoRef, upcoming: PhotoRef, maxPixel: Int, zoomTenths: Int?) {
        self.maxPixel = maxPixel
        self.zoomTenths = zoomTenths
        follow(preceding: preceding, current: current, upcoming: upcoming)
    }

    /// Shows these photos. When the current photo changed elsewhere (the clock), the upcoming
    /// photo cross-fades in over the time the session asks for; any other change is immediate.
    private func follow(preceding: PhotoRef, current: PhotoRef, upcoming: PhotoRef) {
        let isFirst = pages[1].ref == nil
        var changed = false
        if let shown = pages[1].ref, shown.id != current.id {
            changed = true
            let fade = session?.takePendingFade() ?? 0
            stopSettle()
            offset = 0
            if pages[2].ref?.id == current.id {
                let outgoing = fade > 0 && !reduceMotion && window != nil
                    ? pages[1].copyToFade(showing: shown.kind == .video ? session?.video.freeze() : nil) : nil
                rotate(forward: true)
                if let outgoing { pages[1].fade(from: outgoing, duration: fade) }
            } else if pages[0].ref?.id == current.id {
                rotate(forward: false)
            }
        }
        for (page, ref) in zip(pages, [preceding, current, upcoming]) {
            page.show(ref, maxPixel: maxPixel, zoomTenths: zoomTenths)
        }
        accessibilityLabel = current.accessibilityDescription
        if changed { didSettle() }
        if changed || isFirst { updatePlayback() }
    }

    /// Plays the current photo when it is a video or a GIF, and stops the one shown before.
    private func updatePlayback() {
        let page = pages[1]
        for other in pages where other !== page {
            other.imageView.stopFrames()
            if let video = session?.video, let id = other.ref?.id, video.photoID == id,
               other.convert(other.bounds, to: self).intersects(bounds) {
                other.imageView.holdFrame(video.freeze())
            }
        }
        session?.isLoading = page.isLoading
        guard window != nil, let session, let ref = page.ref else {
            page.imageView.stopFrames()
            session?.video.stop()
            return
        }
        if ref.kind == .video {
            session.video.start(ref, in: page.imageView.playerLayer)
            if session.pausesMedia { session.video.pause() }
        } else {
            session.video.stop()
            updateAnimation()
        }
    }

    private func updateAnimation() {
        let image = pages[1].imageView
        if window == nil || session?.pausesMedia != false {
            image.stopFrames()
        } else {
            image.startFrames(maxPixel: maxPixel)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePlayback()
    }

    private func rotate(forward: Bool) {
        pages = forward ? [pages[1], pages[2], pages[0]] : [pages[2], pages[0], pages[1]]
        layoutPages()
    }

    /// Moves the session `steps` photos on (negative: back) and the pages with it. Nothing moves
    /// on screen. Returns the steps taken.
    @discardableResult
    private func shift(by steps: Int) -> Int {
        guard steps != 0, let session, session.photos.count > 1 else { return 0 }
        for _ in 0..<abs(steps) {
            if steps > 0 { session.moveForward() } else { session.moveBackward() }
            rotate(forward: steps > 0)
            offset += steps > 0 ? pageWidth : -pageWidth
        }
        for (page, ref) in zip(pages, [session.preceding, session.current, session.upcoming]) {
            page.show(ref, maxPixel: maxPixel, zoomTenths: zoomTenths)
        }
        accessibilityLabel = session.current.accessibilityDescription
        updateZoomState()
        updatePlayback()
        return steps
    }

    /// The photos are at rest on the current one: those off screen go back to their normal size.
    private func didSettle() {
        pages[0].resetZoom()
        pages[2].resetZoom()
        updateZoomState()
    }

    /// The clock waits while the current photo is zoomed.
    private func updateZoomState() {
        session?.isZoomed = pages[1].isZoomed
        #if DEBUG
        if DebugSeeder.isRequested { accessibilityValue = String(format: "%.2f", pages[1].zoom) }
        #endif
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouches.isEmpty {
            swiped = false
            mayBeTap = true
            touchStart = CACurrentMediaTime()
        }
        activeTouches.formUnion(touches)
        if activeTouches.count > 1 { mayBeTap = false }
        guard let session else { return }
        // The slideshow stops at once, and after letting go the photo stays for a whole interval.
        session.isTouching = true
        // A change of photo SwiftUI has not passed on yet comes first.
        follow(preceding: session.preceding, current: session.current, upcoming: session.upcoming)
        stopFade()
        if catchMovingPage() { mayBeTap = false }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if DEBUG
        note("touches cancelled")
        #endif
        endTouches(touches, cancelled: true)
    }

    private func endTouches(_ touches: Set<UITouch>, cancelled: Bool) {
        activeTouches.subtract(touches)
        if cancelled { mayBeTap = false }
        guard activeTouches.isEmpty else { return }
        session?.isTouching = false
        // A touch that did not swipe lets a caught photo go on to where it was going.
        if !swiped, !isExiting, settleAnimator == nil {
            settle(to: 0, velocity: 0)
        }
        // A short touch brings back the interval slider; holding the photo only stops the slideshow.
        if mayBeTap, !swiped, !isExiting, CACurrentMediaTime() - touchStart < Self.tapDuration {
            onTap?()
        }
        mayBeTap = false
    }

    /// A touch during the clock's cross-fade ends it at once on the photo that shows more: the
    /// photo fading out comes back while it still covers more than half.
    private func stopFade() {
        let page = pages[1]
        guard page.isFading else { return }
        let back = page.outgoingShowsMore
        page.endFade()
        guard back, abs(offset) < 0.5 else { return }
        shift(by: -1)
        offset = 0
    }

    /// Stops photos that are still moving where they are on screen, and makes the photo they were
    /// going to the current one, so that the next swipe goes on from there. True when something moved.
    @discardableResult
    private func catchMovingPage() -> Bool {
        var caughtMovement = false
        if let restore = restoreAnimator {
            restoreAnimator = nil
            restore.stopAnimation(false)
            restore.finishAnimation(at: .end)
            caughtMovement = true
        }
        if pages[1].stopZoomAnimation() { caughtMovement = true }
        guard let target = stopSettle() else { return caughtMovement }
        let caught = SlidePaging.caught(presented: offset, target: target, pageWidth: pageWidth)
        shift(by: caught.steps)
        return true
    }

    /// Stops a movement where it is on screen; returns where it was going.
    @discardableResult
    private func stopSettle() -> CGFloat? {
        guard let animator = settleAnimator else { return nil }
        settleAnimator = nil
        let presented = strip.layer.presentation()?.affineTransform().tx ?? offset
        animator.stopAnimation(true)
        offset = presented
        if !isExiting { session?.isTransitioning = false }
        return settleTarget
    }

    /// Ends a movement at once at its destination.
    private func finishSettle() {
        guard let target = stopSettle() else { return }
        // Counted in photos, so that it still holds when the screen turned meanwhile.
        let steps = settleWidth > 0 ? Int((-target / settleWidth).rounded()) : 0
        offset = -CGFloat(steps) * pageWidth
        shift(by: steps)
        offset = 0
        didSettle()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinch {
            // Only on a photo at rest, not while a finger drags or the photos move sideways.
            return !isExiting && drag == .none && abs(offset) <= 1 && settleAnimator == nil
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let session, !isExiting else { return }
        switch recognizer.state {
        case .began:
            swiped = true
            let translation = recognizer.translation(in: self)
            let velocity = recognizer.velocity(in: self)
            if pages[1].isZoomed, abs(offset) <= 1 {
                drag = .panning
                pages[1].stopZoomAnimation()
                panStartPhoto = pages[1].pan
            } else if abs(offset) > 1 || SlidePaging.isSideways(translation: translation, velocity: velocity) {
                // Photos caught on their way can only go on sideways.
                drag = .paging
            } else if (abs(translation.y) >= 1 ? translation.y : velocity.y) > 0 {
                drag = .pullingDown
            } else {
                drag = .none
            }
            #if DEBUG
            note("began t=\(Int(translation.x)),\(Int(translation.y)) v=\(Int(velocity.x)),\(Int(velocity.y)) offset=\(Int(offset)) drag=\(drag)")
            #endif
            session.dragAxis = switch drag {
            case .none: .none
            case .pullingDown: .vertical
            case .paging, .panning: .horizontal
            }
            if drag == .pullingDown {
                // The photo comes under the finger, and the whole distance counts towards ending.
                pullDown(translation.y)
            } else {
                // Counted from here, so the photo does not jump by the distance it took to start.
                recognizer.setTranslation(.zero, in: self)
            }
            panStartOffset = offset
            panStartPage = 0
        case .changed:
            let translation = recognizer.translation(in: self)
            switch drag {
            case .paging:
                // With one photo there is nowhere to go: it only gives a little.
                offset = panStartOffset + (session.photos.count > 1 ? translation.x : translation.x * 0.3)
                // Three photos are laid out; past a whole photo, count from the next one.
                let before = offset
                let steps = shift(by: SlidePaging.steps(offset: offset, pageWidth: pageWidth, limit: pageWidth))
                panStartOffset += offset - before
                panStartPage -= steps
            case .panning:
                let page = pages[1]
                let limit = page.panLimit(at: page.zoom)
                let x = SlideZoom.split(panStartPhoto.x + translation.x, limit: limit.width)
                let y = min(max(panStartPhoto.y + translation.y, -limit.height), limit.height)
                page.setZoom(page.zoom, pan: CGPoint(x: x.pan, y: y))
                // Past the photo's edge, the page turns.
                let overflow = session.photos.count > 1 ? x.overflow : x.overflow * 0.3
                offset = panStartOffset + min(max(overflow, -pageWidth), pageWidth)
            case .pullingDown:
                pullDown(translation.y)
            case .none:
                break
            }
        case .ended, .cancelled, .failed:
            let ended = drag
            drag = .none
            session.dragAxis = .none
            let translation = recognizer.translation(in: self)
            let velocity = recognizer.state == .ended ? recognizer.velocity(in: self) : .zero
            #if DEBUG
            note("end state=\(recognizer.state.rawValue) t=\(Int(translation.x)),\(Int(translation.y)) v=\(Int(velocity.x)),\(Int(velocity.y)) drag=\(ended)")
            #endif
            switch ended {
            case .paging:
                turnPage(velocity: velocity.x)
            case .panning:
                if abs(offset - panStartOffset) > 0.5 {
                    turnPage(velocity: velocity.x)
                } else {
                    let page = pages[1]
                    let rest = SlideZoom.glide(from: page.pan, velocity: velocity, limit: page.panLimit(at: page.zoom))
                    page.animateZoom(to: page.zoom, pan: rest, gliding: true, reduceMotion: reduceMotion)
                }
            case .pullingDown:
                if recognizer.state == .ended, SlidePaging.endsSlideshow(distance: translation.y, velocity: velocity.y) {
                    exit()
                } else {
                    restoreFromPullDown()
                }
            case .none:
                settle(to: 0, velocity: 0)
            }
        default:
            break
        }
    }

    /// The finger lifted after moving the photos sideways.
    private func turnPage(velocity: CGFloat) {
        let target = (session?.photos.count ?? 0) > 1
            ? SlidePaging.target(offset: offset, startOffset: panStartOffset, startPage: panStartPage,
                                 velocity: velocity, pageWidth: pageWidth)
            : 0
        settle(to: target, velocity: velocity)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        let page = pages[1]
        switch recognizer.state {
        case .began:
            page.endFade()
            page.stopZoomAnimation()
            pinchFocus = focus(of: recognizer, in: page)
            pinchStartZoom = page.zoom
            pinchPoint = SlideZoom.photoPoint(under: pinchFocus, pan: page.pan, scale: page.baseScale * page.zoom)
            session?.isZoomed = true
        case .changed:
            // With one finger lifted the centre would jump to the other one.
            guard recognizer.numberOfTouches >= 2 else { return }
            pinchFocus = focus(of: recognizer, in: page)
            let zoom = SlideZoom.rubberBand(pinchStartZoom * recognizer.scale, maximum: page.maximumZoom)
            page.setZoom(zoom, pan: SlideZoom.pan(keeping: pinchPoint, under: pinchFocus, scale: page.baseScale * zoom))
        case .ended, .cancelled, .failed:
            let zoom = min(max(page.zoom, 1), page.maximumZoom)
            if zoom > 1.01 {
                let pan = SlideZoom.pan(keeping: pinchPoint, under: pinchFocus, scale: page.baseScale * zoom)
                page.animateZoom(to: zoom, pan: SlideZoom.clamp(pan, to: page.panLimit(at: zoom)), reduceMotion: reduceMotion)
            } else {
                page.animateZoom(to: 1, pan: .zero, reduceMotion: reduceMotion)
            }
            updateZoomState()
        default:
            break
        }
    }

    /// The centre of the fingers on `page`, from the page's centre.
    private func focus(of recognizer: UIGestureRecognizer, in page: UIView) -> CGPoint {
        let location = recognizer.location(in: page)
        return CGPoint(x: location.x - page.bounds.midX, y: location.y - page.bounds.midY)
    }

    /// Moves the photos to `target`, keeping the finger's speed, then makes that photo the current one.
    private func settle(to target: CGFloat, velocity: CGFloat) {
        let distance = target - offset
        guard abs(distance) > 0.5, !reduceMotion, window != nil else {
            offset = target
            shift(by: SlidePaging.steps(offset: offset, pageWidth: pageWidth, limit: pageWidth / 2))
            didSettle()
            return
        }
        // The spring's starting speed in distances per second, only in the direction it goes.
        let relative = min(max(velocity / distance, 0), 30)
        let animator = UIViewPropertyAnimator(
            duration: 0.35,
            timingParameters: UISpringTimingParameters(dampingRatio: 1, initialVelocity: CGVector(dx: relative, dy: 0)))
        animator.addAnimations { [weak self] in
            self?.offset = target
        }
        animator.addCompletion { [weak self, weak animator] _ in
            guard let self, let animator, settleAnimator === animator else { return }
            settleAnimator = nil
            shift(by: SlidePaging.steps(offset: offset, pageWidth: pageWidth, limit: pageWidth / 2))
            if !isExiting { session?.isTransitioning = false }
            didSettle()
        }
        settleAnimator = animator
        settleTarget = target
        settleWidth = pageWidth
        session?.isTransitioning = true
        animator.startAnimation()
    }

    // MARK: - Swiping down

    private func pullDown(_ distance: CGFloat) {
        let progress = SlidePaging.dismissProgress(distance: distance, height: bounds.height)
        let scale = 1 - 0.25 * progress
        pages[1].transform = CGAffineTransform(translationX: 0, y: max(0, distance)).scaledBy(x: scale, y: scale)
        backgroundColor = UIColor.black.withAlphaComponent(1 - 0.85 * progress)
    }

    private func restoreFromPullDown() {
        let page = pages[1]
        guard !reduceMotion, window != nil else {
            page.transform = .identity
            backgroundColor = .black
            return
        }
        let animator = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 0.85) { [weak self] in
            page.transform = .identity
            self?.backgroundColor = .black
        }
        animator.addCompletion { [weak self, weak animator] _ in
            guard let self, let animator, restoreAnimator === animator else { return }
            restoreAnimator = nil
        }
        restoreAnimator = animator
        animator.startAnimation()
    }

    // MARK: - Accessibility

    @objc private func showNext() -> Bool {
        step(forward: true)
    }

    @objc private func showPrevious() -> Bool {
        step(forward: false)
    }

    @objc private func endSlideshow() -> Bool {
        exit()
    }

    override func accessibilityPerformEscape() -> Bool {
        exit()
    }

    /// VoiceOver's double tap does what a tap does: it shows or hides the buttons.
    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }

    /// Turns the page at once.
    private func step(forward: Bool) -> Bool {
        guard let session, session.photos.count > 1, !isExiting else { return false }
        catchMovingPage()
        shift(by: forward ? 1 : -1)
        offset = 0
        didSettle()
        UIAccessibility.post(notification: .layoutChanged, argument: self)
        return true
    }

    @discardableResult
    private func exit() -> Bool {
        guard !isExiting else { return false }
        isExiting = true
        onExit?()
        return true
    }

    #if DEBUG
    /// Keeps the last few gesture events for the UI tests (only with the test data).
    private func note(_ event: String) {
        guard DebugSeeder.isRequested, let session else { return }
        session.debugGesture = String((session.debugGesture + " | " + event).suffix(600))
    }
    #endif
}

/// One photo fitted to the screen. With `zoomTenths` ("自動で写真を拡大する") it is enlarged until it
/// covers that share of the screen, and the parts beyond the screen are cut off. Pinching zooms
/// further (`zoom`, 1 is the size the slideshow shows), and a zoomed photo can be moved (`pan`).
final class SlidePageView: UIView {
    private(set) var ref: PhotoRef?
    private(set) var zoom: CGFloat = 1
    /// How far the photo's centre is moved from the page's centre.
    private(set) var pan: CGPoint = .zero
    let imageView = MediaImageView()
    /// A photo of the Photos app that is not there yet; `onLoaded` is called once it is, or cannot be read.
    private(set) var isLoading = false
    var onLoaded: (() -> Void)?
    private var maxPixel = 0
    private var zoomTenths: Int?
    private var loading: Task<Void, Never>?
    private var detailLoading: Task<Void, Never>?
    /// The sharper decode was asked for, and is shown.
    private var detailRequested = false
    private var hasDetail = false
    private var zoomAnimator: UIViewPropertyAnimator?
    private var laidOutSize: CGSize = .zero
    /// The photo shown before this one, fading out over it.
    private var outgoing: UIView?
    /// When the photo fading out and this one show equally (the fade eases in and out evenly).
    private var fadeMidpoint: CFTimeInterval = 0

    var isZoomed: Bool { zoom > 1.01 }
    var isFading: Bool { outgoing != nil }
    /// The photo fading out still shows more than this one.
    var outgoingShowsMore: Bool { outgoing != nil && CACurrentMediaTime() < fadeMidpoint }

    /// The scale "自動で写真を拡大する" gives the photo.
    var baseScale: CGFloat {
        guard let ref, let zoomTenths else { return 1 }
        return SlideshowZoom.scale(imageSize: CGSize(width: ref.aspectRatio(shownIn: imageView.image), height: 1),
                                   containerSize: bounds.size, tenths: zoomTenths)
    }

    var maximumZoom: CGFloat {
        guard let ref else { return 3 }
        let fitted = fittedSize
        return SlideZoom.maximum(pixelLongSide: CGFloat(max(ref.pixelWidth, ref.pixelHeight)),
                                 fittedLongSide: max(fitted.width, fitted.height), base: baseScale,
                                 screenScale: traitCollection.displayScale)
    }

    /// The photo fitted to the page, before any enlarging.
    private var fittedSize: CGSize {
        guard let ref else { return bounds.size }
        return ViewerGeometry.fitRect(aspect: ref.aspectRatio(shownIn: imageView.image),
                                      in: CGRect(origin: .zero, size: bounds.size)).size
    }

    /// How far the photo can be moved at `zoom` and still cover the page where it is larger.
    func panLimit(at zoom: CGFloat) -> CGSize {
        let scale = baseScale * zoom
        let fitted = fittedSize
        return SlideZoom.limit(content: CGSize(width: fitted.width * scale, height: fitted.height * scale),
                               container: bounds.size)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(_ ref: PhotoRef, maxPixel: Int, zoomTenths: Int?) {
        if zoomTenths != self.zoomTenths {
            self.zoomTenths = zoomTenths
            setNeedsLayout()
        }
        guard ref != self.ref || maxPixel != self.maxPixel else { return }
        if ref.cacheKey != self.ref?.cacheKey {
            // Another photo: at its normal size, without the sharper decode of the last one.
            endFade()
            stopZoomAnimation()
            zoom = 1
            pan = .zero
            detailLoading?.cancel()
            detailRequested = false
            hasDetail = false
            imageView.show(ref)
            imageView.image = ImagePipeline.shared.bestCachedImage(for: ref)
        }
        self.ref = ref
        self.maxPixel = maxPixel
        setNeedsLayout()
        loading?.cancel()
        isLoading = ref.isOnDevice
        loading = Task { [weak self] in
            let image = await ImagePipeline.shared.displayImage(for: ref, maxPixel: maxPixel)
            guard let self, !Task.isCancelled, self.ref == ref, self.maxPixel == maxPixel else { return }
            isLoading = false
            onLoaded?()
            guard let image, !hasDetail, !imageView.showsFrames else { return }
            imageView.image = image
            // The shape of a photo in the Photos app is only certain now.
            if ref.isOnDevice { setNeedsLayout() }
        }
    }

    /// What is on screen, to fade out over the next photo. A video is not part of a snapshot: `frame` is
    /// the one it shows.
    func copyToFade(showing frame: UIImage?) -> UIView? {
        // A UIKit snapshot can include the old poster under a player, or the just-recycled neighbour.
        guard let frame = frame ?? imageView.image else { return nil }
        let copy = UIView(frame: bounds)
        copy.backgroundColor = .black
        copy.clipsToBounds = true
        let picture = UIImageView(image: frame)
        picture.contentMode = imageView.contentMode
        picture.frame = copy.bounds
        picture.transform = imageView.transform
        copy.addSubview(picture)
        return copy
    }

    // MARK: - Zoom

    func setZoom(_ zoom: CGFloat, pan: CGPoint) {
        self.zoom = zoom
        self.pan = pan
        applyZoom()
        if zoom > 1.3 { loadDetailIfNeeded() }
    }

    private func applyZoom() {
        let scale = baseScale * zoom
        imageView.transform = CGAffineTransform(translationX: pan.x, y: pan.y).scaledBy(x: scale, y: scale)
    }

    /// Moves to `zoom` and `pan` with a spring or, `gliding`, slowing down like a photo let go.
    func animateZoom(to zoom: CGFloat, pan: CGPoint, gliding: Bool = false, reduceMotion: Bool) {
        stopZoomAnimation()
        guard !reduceMotion, window != nil, zoom != self.zoom || pan != self.pan else {
            setZoom(zoom, pan: pan)
            return
        }
        let timing: UITimingCurveProvider = gliding
            ? UICubicTimingParameters(controlPoint1: CGPoint(x: 0.2, y: 0.9), controlPoint2: CGPoint(x: 0.4, y: 1))
            : UISpringTimingParameters(dampingRatio: 0.9, initialVelocity: .zero)
        let animator = UIViewPropertyAnimator(duration: gliding ? 0.5 : 0.3, timingParameters: timing)
        animator.addAnimations { [weak self] in
            self?.setZoom(zoom, pan: pan)
        }
        animator.addCompletion { [weak self, weak animator] _ in
            guard let self, let animator, zoomAnimator === animator else { return }
            zoomAnimator = nil
        }
        zoomAnimator = animator
        animator.startAnimation()
    }

    /// Stops a zoom movement where it is on screen; true when one was running.
    @discardableResult
    func stopZoomAnimation() -> Bool {
        guard let animator = zoomAnimator else { return false }
        zoomAnimator = nil
        let shown = imageView.layer.presentation()?.affineTransform() ?? imageView.transform
        animator.stopAnimation(true)
        let base = baseScale
        zoom = base > 0 ? shown.a / base : 1
        pan = CGPoint(x: shown.tx, y: shown.ty)
        applyZoom()
        return true
    }

    func resetZoom() {
        stopZoomAnimation()
        guard zoom != 1 || pan != .zero else { return }
        setZoom(1, pan: .zero)
    }

    /// Loads a sharper decode the first time the photo is zoomed in, as the viewer does.
    private func loadDetailIfNeeded() {
        guard !detailRequested, let ref, ref.kind == .image else { return }
        detailRequested = true
        let longSide = max(ref.pixelWidth, ref.pixelHeight)
        guard longSide > maxPixel else { return }
        let detailPixel = min(longSide, 4096)
        detailLoading = Task { [weak self] in
            let image = await ImagePipeline.shared.displayImage(for: ref, maxPixel: detailPixel)
            guard let self, !Task.isCancelled, let image, self.ref == ref else { return }
            hasDetail = true
            imageView.image = image
        }
    }

    // MARK: - Cross-fade

    /// Lays `snapshot` (the photo shown before) over this photo and fades it out.
    func fade(from snapshot: UIView, duration: Double) {
        endFade()
        snapshot.frame = bounds
        addSubview(snapshot)
        outgoing = snapshot
        fadeMidpoint = CACurrentMediaTime() + duration / 2
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut]) {
            snapshot.alpha = 0
        } completion: { [weak self] _ in
            snapshot.removeFromSuperview()
            if self?.outgoing === snapshot { self?.outgoing = nil }
        }
    }

    func endFade() {
        guard let snapshot = outgoing else { return }
        outgoing = nil
        snapshot.layer.removeAllAnimations()
        snapshot.removeFromSuperview()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        outgoing?.frame = bounds
        if bounds.size != laidOutSize {
            // A new size (rotation): back to the normal size.
            laidOutSize = bounds.size
            stopZoomAnimation()
            zoom = 1
            pan = .zero
        }
        guard zoomAnimator == nil else { return }
        imageView.transform = .identity
        imageView.frame = bounds
        applyZoom()
    }
}
