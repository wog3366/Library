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

    /// The image that flies between the grid cell and the full-screen position.
    struct Hero: Equatable {
        var ref: PhotoRef
        var image: UIImage?
        /// Global coordinates.
        var frame: CGRect
        var opacity: Double = 1
    }

    let folder: FolderPhotosModel
    var currentID: UUID
    let animatedOpen: Bool
    var phase: Phase = .opening
    var chromeVisible = true
    /// 0...1 while the photo is dragged down to close.
    var dragProgress: CGFloat = 0
    var backgroundOpacity: Double = 0
    var pagerVisible = false
    var hero: Hero?

    init(folder: FolderPhotosModel, currentID: UUID, animatedOpen: Bool) {
        self.folder = folder
        self.currentID = currentID
        self.animatedOpen = animatedOpen
    }

    var current: PhotoRef? { folder.photo(id: currentID) }
}
