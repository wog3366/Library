import Observation
import UIKit

/// State of the full-screen photo viewer.
@MainActor
@Observable
final class ViewerSession {
    enum Phase {
        case opening
        case presented
        case closing
    }

    /// The photo flying between its grid cell and the full-screen position, with the background
    /// fading behind it. Core Animation runs it (`HeroTransitionView`), so it stays smooth while the
    /// viewer sets itself up on the main thread.
    struct Transition: Equatable {
        enum Purpose {
            case open
            case close
        }

        let id = UUID()
        let purpose: Purpose
        let image: UIImage?
        /// In the viewer's coordinates.
        let from: CGRect
        /// Where the photo lands; nil fades it out where it is.
        let to: CGRect?
        let backgroundColor: UIColor
        let backgroundFrom: Double
        let backgroundTo: Double
        let duration: TimeInterval
        let dampingRatio: CGFloat
    }

    /// Plays the video shown.
    let video = VideoPlayback()
    /// Stops the video or GIF shown and gives its frame on screen (set by the pager), which closing
    /// shrinks into the grid.
    @ObservationIgnored var freeze: () -> UIImage? = { nil }
    let folder: FolderPhotosModel
    var currentID: UUID
    let animatedOpen: Bool
    var phase: Phase = .opening
    var chromeVisible = true
    /// 0...1: the bars fade in as the photo opens and out as it closes.
    var chromeReveal: Double = 0
    /// 0...1 while the photo is dragged down to close.
    var dragProgress: CGFloat = 0
    var backgroundOpacity: Double = 0
    var pagerVisible = false
    var transition: Transition?

    init(folder: FolderPhotosModel, currentID: UUID, animatedOpen: Bool) {
        self.folder = folder
        self.currentID = currentID
        self.animatedOpen = animatedOpen
    }

    var current: PhotoRef? { folder.photo(id: currentID) }
}
