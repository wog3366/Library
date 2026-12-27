import Observation
import SwiftUI

/// State of a running slideshow. The interval chosen here lasts only for this slideshow.
@MainActor
@Observable
final class SlideshowSession {
    enum Origin {
        case viewer(FolderPhotosModel)
        case grid(FolderPhotosModel)
        /// A custom slideshow from the home screen: when it ends it goes back there
        /// (`returnsToStart`) or opens the photo it ended on.
        case preset(returnsToStart: Bool)
    }

    enum DragAxis {
        case none
        case horizontal
        case vertical
    }

    /// How long a photo or video that still comes from iCloud keeps the slideshow waiting.
    static let longestWait: Double = 15

    private(set) var photos: [PhotoRef]
    let origin: Origin
    /// Plays the video shown, to its end before the next photo is due.
    let video = VideoPlayback(isSlideshow: true)
    private(set) var currentIndex: Int
    private(set) var upcomingIndex: Int
    private(set) var precedingIndex: Int
    /// Shuffled (the shuffle button) or in order (the play button).
    private(set) var shuffle: Bool
    var intervalIndex: Int
    /// The pause button: the photos stay until play is pressed again (swiping still works).
    private(set) var isPaused = false
    /// The share sheet or the delete confirmation is open: the photo stays meanwhile, without
    /// pausing the slideshow.
    private(set) var isHeld = false
    // Set by the pager, read by the clock.
    @ObservationIgnored var isTouching = false {
        didSet { if isTouching != oldValue { syncPlayback() } }
    }
    @ObservationIgnored var onPlaybackChange: (() -> Void)?
    var pausesMedia: Bool { isTouching || isPaused || isHeld }

    private func syncPlayback() {
        if pausesMedia { video.pause() } else { video.play() }
        onPlaybackChange?()
    }
    #if DEBUG
    /// What the last swipes did, shown to the UI tests (`debug.gesture`) when a swipe goes wrong.
    var debugGesture = ""
    #endif
    @ObservationIgnored var isTransitioning = false
    @ObservationIgnored var dragAxis: DragAxis = .none
    /// The current photo is pinched larger: the clock waits until it is back at its normal size
    /// or another photo is shown.
    @ObservationIgnored var isZoomed = false
    /// False while the app is not in front (the app switcher, Control Center): the clock waits.
    @ObservationIgnored var isAppActive = true
    /// The photo shown is one of the Photos app that is not there yet: the clock waits a while for it.
    @ObservationIgnored var isLoading = false
    @ObservationIgnored private var waited: Double = 0
    /// The buttons over the photo, as in the viewer: hidden at the start, shown and hidden by a tap,
    /// and hidden again 2 seconds after they were last used.
    var chromeVisible = false
    var sliderInteracting = false
    /// "スライドショー中にUIを表示する": off, a tap shows no buttons.
    let showsChrome: Bool
    @ObservationIgnored var elapsed: Double = 0
    @ObservationIgnored private var sequence: SlideshowSequence
    @ObservationIgnored private var chromeHideTask: Task<Void, Never>?
    /// The cross-fade asked for by the clock's last advance.
    @ObservationIgnored private var pendingFade: Double = 0

    init(photos: [PhotoRef], startIndex: Int?, shuffle: Bool, intervalIndex: Int, showsChrome: Bool = true, origin: Origin) {
        var sequence = SlideshowSequence(count: photos.count, shuffle: shuffle, start: startIndex)
        sequence.prepareNeighbours()
        self.photos = photos
        self.origin = origin
        self.shuffle = shuffle
        self.intervalIndex = SlideshowInterval.clamped(intervalIndex)
        self.showsChrome = showsChrome
        self.sequence = sequence
        self.currentIndex = sequence.current
        self.upcomingIndex = sequence.upcoming
        self.precedingIndex = sequence.preceding
        video.staysAtEnd = { [weak self] in self?.isNextDue(within: 0.3) ?? false }
    }

    var current: PhotoRef { photos[currentIndex] }
    var upcoming: PhotoRef { photos[upcomingIndex] }
    var preceding: PhotoRef { photos[precedingIndex] }

    func moveForward() {
        sequence.next()
        refreshIndices()
    }

    func moveBackward() {
        sequence.previous()
        refreshIndices()
    }

    /// Moves on to the next photo on the clock; the change cross-fades over `fade` seconds.
    func advance(fade: Double) {
        pendingFade = fade
        moveForward()
    }

    /// The cross-fade asked for by the last `advance(fade:)`, once.
    func takePendingFade() -> Double {
        defer { pendingFade = 0 }
        return pendingFade
    }

    private func refreshIndices() {
        sequence.prepareNeighbours()
        currentIndex = sequence.current
        upcomingIndex = sequence.upcoming
        precedingIndex = sequence.preceding
        elapsed = 0
        waited = 0
    }

    /// The clock runs unless a finger is on the screen, the photo is zoomed, the slideshow is paused or
    /// held, or the app is not in front.
    private var isClockRunning: Bool {
        photos.count > 1 && !isTouching && !isTransitioning && dragAxis == .none && !isZoomed && isAppActive
            && !isPaused && !isHeld
    }

    /// Whether the interval is over in less than `margin` seconds.
    private func isNextDue(within margin: Double) -> Bool {
        guard isClockRunning, let seconds = SlideshowInterval.seconds(at: intervalIndex) else { return false }
        return elapsed > seconds - margin
    }

    /// Advances the clock while it runs; true when the next photo is due. A video longer than the
    /// interval is played to its end.
    func tick(_ delta: Double) -> Bool {
        guard isClockRunning, let seconds = SlideshowInterval.seconds(at: intervalIndex) else { return false }
        let plays = current.kind == .video && video.photoID == current.id
        if waited < Self.longestWait, isLoading || (plays && video.isWaiting) {
            waited += delta
            return false
        }
        elapsed += delta
        return elapsed >= seconds && (!plays || video.isThrough || waited >= Self.longestWait)
    }

    // MARK: - Buttons

    /// The play or shuffle button. The one of the order playing is the pause button: it pauses, and
    /// pressed again it plays on. The other one plays in its order from the photo shown.
    func pressPlay(shuffle requested: Bool) {
        if requested == shuffle {
            isPaused.toggle()
        } else {
            shuffle = requested
            isPaused = false
            sequence = SlideshowSequence(count: photos.count, shuffle: requested, start: currentIndex)
            refreshIndices()
        }
        syncPlayback()
        scheduleChromeHide()
    }

    /// Whether the button of this order shows pause (its order is playing).
    func showsPause(shuffle requested: Bool) -> Bool {
        requested == shuffle && !isPaused
    }

    /// Sharing or the delete confirmation holds the current position.
    func setHeld(_ held: Bool) {
        guard held != isHeld else { return }
        isHeld = held
        syncPlayback()
        if held {
            chromeHideTask?.cancel()
        } else {
            scheduleChromeHide()
        }
    }

    /// Takes the current photo (deleted) out of the slideshow, which goes on with the photo that was
    /// next. False when it was the last photo.
    @discardableResult
    func removeCurrent() -> Bool {
        guard photos.count > 1 else { return false }
        let nextID = upcoming.id
        photos.remove(at: currentIndex)
        let start = photos.firstIndex { $0.id == nextID } ?? 0
        sequence = SlideshowSequence(count: photos.count, shuffle: shuffle, start: start)
        pendingFade = 0.3
        refreshIndices()
        return true
    }

    // MARK: - Buttons on screen

    /// A tap on the photo shows the buttons, or hides them when they are shown.
    func toggleChrome() {
        guard showsChrome else { return }
        if chromeVisible {
            chromeHideTask?.cancel()
            // The slider goes away with a finger still on it.
            sliderInteracting = false
            withAnimation(.easeInOut(duration: 0.25)) { chromeVisible = false }
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { chromeVisible = true }
            scheduleChromeHide()
        }
    }

    /// Hides the buttons after `seconds`, unless the slider is being used or sharing or deleting is
    /// open. With VoiceOver they stay, so that they can be reached.
    func scheduleChromeHide(after seconds: Double = 2) {
        chromeHideTask?.cancel()
        guard chromeVisible, !UIAccessibility.isVoiceOverRunning else { return }
        chromeHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.sliderInteracting, !self.isHeld else { return }
            withAnimation(.easeInOut(duration: 0.4)) { self.chromeVisible = false }
        }
    }
}
