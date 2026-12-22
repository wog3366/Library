import Observation
import SwiftUI

struct PendingViewer: Equatable {
    let folderID: UUID
    let photoID: UUID
}

/// Navigation and full-screen presentation state shared by the whole app.
@MainActor
@Observable
final class AppModel {
    var path: [UUID] = []
    var viewer: ViewerSession?
    var slideshow: SlideshowSession?
    /// A photo to open as soon as its folder's grid appears (after a custom slideshow ends).
    var pendingViewer: PendingViewer?
    /// "縦スクロール" is open. The free version's banner is only below the folders and the photos.
    var isReading = false
    var isShowingPro = false

    func openViewer(folder: FolderPhotosModel, photoID: UUID, animated: Bool) {
        guard folder.index(of: photoID) != nil else { return }
        viewer = ViewerSession(folder: folder, currentID: photoID, animatedOpen: animated)
    }

    func startSlideshow(photos: [PhotoRef], startID: UUID?, shuffle: Bool, origin: SlideshowSession.Origin) {
        guard !photos.isEmpty else { return }
        let startIndex = startID.flatMap { id in photos.firstIndex { $0.id == id } }
        let defaults = UserDefaults.standard
        let storedInterval = defaults.object(forKey: SettingsKeys.slideshowInterval) != nil
            ? defaults.integer(forKey: SettingsKeys.slideshowInterval)
            : SlideshowInterval.defaultIndex
        let showsChrome = defaults.object(forKey: SettingsKeys.slideshowShowsChrome) == nil
            || defaults.bool(forKey: SettingsKeys.slideshowShowsChrome)
        let session = SlideshowSession(photos: photos, startIndex: startIndex, shuffle: shuffle,
                                       intervalIndex: storedInterval, showsChrome: showsChrome, origin: origin)
        withAnimation(.easeInOut(duration: 0.35)) {
            slideshow = session
        }
    }

    /// Ends the slideshow and shows `photo` in the viewer, as the specification asks; a custom
    /// slideshow set to go back where it started only closes. Nil (its last photo was deleted) only closes.
    func finishSlideshow(showing photo: PhotoRef?) {
        guard let session = slideshow else { return }
        switch (session.origin, photo) {
        case (_, nil):
            break
        case (.viewer(let folder), let photo?):
            if folder.index(of: photo.id) != nil { viewer?.currentID = photo.id }
        case (.grid(let folder), let photo?):
            openViewer(folder: folder, photoID: photo.id, animated: false)
        case (.preset(let returnsToStart), let photo?):
            guard !returnsToStart else { break }
            pendingViewer = PendingViewer(folderID: photo.folderID, photoID: photo.id)
            if path.last != photo.folderID { path = [photo.folderID] }
        }
        withAnimation(.easeOut(duration: 0.3)) {
            slideshow = nil
        }
    }
}
