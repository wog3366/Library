import Observation
import SwiftUI

/// State of a running slideshow. The interval chosen here lasts only for this slideshow.
@MainActor
@Observable
final class SlideshowSession {
    enum Origin {
        case viewer(FolderPhotosModel)
        case grid(FolderPhotosModel)
        case preset
    }

    enum DragAxis {
        case none
        case horizontal
        case vertical
    }

    let photos: [PhotoRef]
    let origin: Origin
    private(set) var currentIndex: Int
    private(set) var upcomingIndex: Int
    private(set) var precedingIndex: Int
    var intervalIndex: Int
    // Set by the pager, read by the clock.
    @ObservationIgnored var isTouching = false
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
    var sliderVisible: Bool
    var sliderInteracting = false
    /// "スライダーを表示する": the slider shows at the start and when the photo is tapped.
    let showsSlider: Bool
    @ObservationIgnored var elapsed: Double = 0
    @ObservationIgnored private var sequence: SlideshowSequence
    @ObservationIgnored private var sliderHideTask: Task<Void, Never>?
    /// The cross-fade asked for by the clock's last advance.
    @ObservationIgnored private var pendingFade: Double = 0

    init(photos: [PhotoRef], startIndex: Int?, shuffle: Bool, intervalIndex: Int, showsSlider: Bool = true, origin: Origin) {
        var sequence = SlideshowSequence(count: photos.count, shuffle: shuffle, start: startIndex)
        sequence.prepareNeighbours()
        self.photos = photos
        self.origin = origin
        self.intervalIndex = SlideshowInterval.clamped(intervalIndex)
        self.showsSlider = showsSlider
        self.sliderVisible = showsSlider
        self.sequence = sequence
        self.currentIndex = sequence.current
        self.upcomingIndex = sequence.upcoming
        self.precedingIndex = sequence.preceding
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
    }

    /// Advances the clock unless a finger is on the screen, the photo is zoomed or the app is not
    /// in front; true when the next photo is due.
    func tick(_ delta: Double) -> Bool {
        guard photos.count > 1, let seconds = SlideshowInterval.seconds(at: intervalIndex),
              !isTouching, !isTransitioning, dragAxis == .none, !isZoomed, isAppActive else {
            return false
        }
        elapsed += delta
        return elapsed >= seconds
    }

    /// A tap on the photo brings the interval slider back; it fades out again as at the start.
    func revealSlider() {
        guard showsSlider else { return }
        if !sliderVisible {
            withAnimation(.easeInOut(duration: 0.25)) { sliderVisible = true }
        }
        scheduleSliderHide()
    }

    /// Fades the interval slider out after `seconds`, unless it is being used. With VoiceOver it
    /// stays, so that it can be reached.
    func scheduleSliderHide(after seconds: Double = 2) {
        sliderHideTask?.cancel()
        guard sliderVisible, !UIAccessibility.isVoiceOverRunning else { return }
        sliderHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.sliderInteracting else { return }
            withAnimation(.easeInOut(duration: 0.6)) { self.sliderVisible = false }
        }
    }
}
