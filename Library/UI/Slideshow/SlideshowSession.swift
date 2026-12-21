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
    var isTouching = false
    var isTransitioning = false
    var dragOffset: CGSize = .zero
    var dragAxis: DragAxis = .none
    var sliderVisible: Bool
    var sliderInteracting = false
    @ObservationIgnored var elapsed: Double = 0
    @ObservationIgnored private var sequence: SlideshowSequence
    @ObservationIgnored private var sliderHideTask: Task<Void, Never>?

    init(photos: [PhotoRef], startIndex: Int?, shuffle: Bool, intervalIndex: Int, showsSlider: Bool = true, origin: Origin) {
        var sequence = SlideshowSequence(count: photos.count, shuffle: shuffle, start: startIndex)
        sequence.prepareNeighbours()
        self.photos = photos
        self.origin = origin
        self.intervalIndex = SlideshowInterval.clamped(intervalIndex)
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

    private func refreshIndices() {
        sequence.prepareNeighbours()
        currentIndex = sequence.current
        upcomingIndex = sequence.upcoming
        precedingIndex = sequence.preceding
        elapsed = 0
    }

    /// Advances the clock unless a finger is on the screen; true when the next photo is due.
    func tick(_ delta: Double) -> Bool {
        guard photos.count > 1, let seconds = SlideshowInterval.seconds(at: intervalIndex),
              !isTouching, !isTransitioning, dragAxis == .none else {
            return false
        }
        elapsed += delta
        return elapsed >= seconds
    }

    /// Fades the interval slider out after `seconds`, unless it is being used.
    func scheduleSliderHide(after seconds: Double = 2) {
        sliderHideTask?.cancel()
        guard sliderVisible else { return }
        sliderHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.sliderInteracting else { return }
            withAnimation(.easeInOut(duration: 0.6)) { self.sliderVisible = false }
        }
    }
}
