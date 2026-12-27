import Observation
import SwiftUI

/// Photos of one open folder plus the grid geometry the viewer needs for its zoom transition.
@MainActor
@Observable
final class FolderPhotosModel {
    static let spacing: CGFloat = 2

    let folderID: UUID
    private(set) var photos: [PhotoRef] = []
    private(set) var version = 0
    @ObservationIgnored private var indexByID: [UUID: Int] = [:]
    /// The library version the photos were fetched at: the viewer and the grid both reload after a
    /// change, and the folder is fetched only once for it.
    @ObservationIgnored private var loadedVersion: Int?
    /// Global frame of the grid content and of the scroll view; updated while scrolling, so
    /// they are not observed (reading them never re-renders a view).
    @ObservationIgnored var gridFrame: CGRect = .zero
    @ObservationIgnored var viewportFrame: CGRect = .zero
    @ObservationIgnored var columns = 4
    /// How much of the grid is above the lower edge of the bar.
    @ObservationIgnored var scrolledAway: CGFloat = 0
    /// The photo last in the middle of the vertical scroll, for the grid to be at on the way back.
    @ObservationIgnored var readerPhotoID: UUID?

    /// A viewer opened from vertical scrolling follows its temporary order, including shuffle.
    @ObservationIgnored private weak var reader: ReaderModel?

    convenience init(reader: ReaderModel) {
        self.init(folderID: reader.source.id)
        self.reader = reader
        apply(reader.photos)
    }

    init(folderID: UUID) {
        self.folderID = folderID
    }

    /// Reloads the photos. When photos were only taken away (deleted or moved out), the change runs
    /// in `removal`, so the grid lets them fade and closes the gap instead of jumping.
    func reload(from library: LibraryStore, removal: Animation? = nil) {
        guard loadedVersion != library.version else { return }
        loadedVersion = library.version
        reader?.reload(from: library)
        let fresh = reader?.photos ?? library.photos(in: folderID)
        guard fresh != photos else { return }
        if let removal, Self.removedIndexes(from: photos, to: fresh) != nil {
            withAnimation(removal) { apply(fresh) }
        } else {
            apply(fresh)
        }
    }

    private func apply(_ fresh: [PhotoRef]) {
        photos = fresh
        indexByID = Dictionary(fresh.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        version &+= 1
    }

    /// The positions (in `old`) of the photos that are gone, when nothing else changed: the rest are
    /// the same photos in the same order. Nil for any other change, or when nothing was removed.
    nonisolated static func removedIndexes(from old: [PhotoRef], to new: [PhotoRef]) -> [Int]? {
        guard new.count < old.count else { return nil }
        var removed: [Int] = []
        var next = 0
        for (index, ref) in old.enumerated() {
            if next < new.count, new[next] == ref {
                next += 1
            } else {
                removed.append(index)
            }
        }
        return next == new.count ? removed : nil
    }

    func index(of id: UUID) -> Int? { indexByID[id] }

    func photo(id: UUID) -> PhotoRef? {
        indexByID[id].map { photos[$0] }
    }

    var metrics: GridMetrics {
        GridMetrics(columns: columns, spacing: Self.spacing, width: gridFrame.width)
    }

    /// Where the photo's cell is on screen (global coordinates), even if it is scrolled away.
    func cellFrame(for id: UUID) -> CGRect? {
        if let reader { return reader.scrollView?.pageFrame(for: id) }
        guard let index = indexByID[id], gridFrame.width > 0 else { return nil }
        return metrics.frame(at: index, origin: gridFrame.origin)
    }

    func photoID(atGlobal point: CGPoint) -> UUID? {
        guard let index = metrics.index(at: point, origin: gridFrame.origin, count: photos.count) else { return nil }
        return photos[index].id
    }

    /// Puts the photos in the given order at once (while they are being rearranged by hand).
    func applyOrder(_ orderedIDs: [UUID]) {
        let reordered = orderedIDs.compactMap { photo(id: $0) }
        guard reordered.count == photos.count, reordered != photos else { return }
        // No longer what the library has: the next reload fetches again.
        loadedVersion = nil
        photos = reordered
        indexByID = Dictionary(reordered.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        version &+= 1
    }

    enum RevealAnchor {
        case top, center, bottom
    }

    /// How to scroll so the photo is in view: centred, unless that would scroll past the top or
    /// bottom of the grid (which leaves an empty band until the grid is touched).
    func revealAnchor(for id: UUID) -> RevealAnchor? {
        guard let index = indexByID[id], gridFrame.width > 0, viewportFrame.height > 0, columns > 0 else { return nil }
        let frame = metrics.frame(at: index, origin: .zero)
        let rows = (photos.count + columns - 1) / columns
        let contentHeight = CGFloat(rows) * (metrics.itemSide + Self.spacing) - Self.spacing
        let half = viewportFrame.height / 2
        if frame.midY <= half { return .top }
        if contentHeight - frame.midY <= half { return .bottom }
        return .center
    }

    /// Where to scroll when `target` columns are shown, so that the photo stays at `relativeY` of the
    /// screen (0 = top, 1 = bottom): an edge when that would pass it. Nil when it is not known.
    func columnsAnchor(for id: UUID, columns target: Int, at relativeY: CGFloat) -> RevealAnchor? {
        guard let index = indexByID[id], gridFrame.width > 0, viewportFrame.height > 0, target > 0 else { return nil }
        let metrics = GridMetrics(columns: target, spacing: Self.spacing, width: gridFrame.width)
        let rows = (photos.count + target - 1) / target
        let contentHeight = CGFloat(rows) * (metrics.itemSide + Self.spacing) - Self.spacing
        let offset = metrics.frame(at: index, origin: .zero).minY + relativeY * (metrics.itemSide - viewportFrame.height)
        if offset <= 0 { return .top }
        if offset + viewportFrame.height >= contentHeight { return .bottom }
        return .center
    }

    /// The first photo of the topmost row of which at least half is below the bar.
    var firstVisibleID: UUID? {
        let point = CGPoint(x: 0, y: scrolledAway + metrics.itemSide / 2)
        return metrics.nearestIndex(at: point, origin: .zero, count: photos.count).map { photos[$0].id }
    }

    /// True when the cell is on screen and not hidden under the navigation or bottom bar.
    func isComfortablyVisible(_ id: UUID) -> Bool {
        guard let frame = cellFrame(for: id), viewportFrame.height > 0 else { return false }
        let safe = CGRect(x: viewportFrame.minX, y: viewportFrame.minY + 110,
                          width: viewportFrame.width, height: max(0, viewportFrame.height - 220))
        return safe.contains(CGPoint(x: frame.midX, y: frame.midY))
    }
}

/// A square thumbnail that shows the cached image immediately and loads a sharper one if needed.
struct PhotoThumbnailView: View {
    let ref: PhotoRef
    let pixelSide: Int
    @State private var image: UIImage?
    /// The picture of a photo in the Photos app could not be read.
    @State private var isMissing = false

    init(ref: PhotoRef, pixelSide: Int) {
        self.ref = ref
        self.pixelSide = pixelSide
        _image = State(initialValue: ImagePipeline.shared.cachedThumbnail(for: ref, pixelSide: pixelSide)
                       ?? ImagePipeline.shared.bestCachedImage(for: ref))
    }

    var body: some View {
        Rectangle()
            .fill(Color(.secondarySystemFill))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if isMissing {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: loadID) {
                if let cached = ImagePipeline.shared.cachedThumbnail(for: ref, pixelSide: pixelSide) {
                    image = cached
                    return
                }
                let loaded = await ImagePipeline.shared.thumbnail(for: ref, pixelSide: pixelSide)
                guard !Task.isCancelled else { return }
                if let loaded { image = loaded }
                isMissing = loaded == nil && ref.isOnDevice
            }
    }

    /// Once a folder of the Photos app is updated, what could not be read is tried again.
    private var loadID: String {
        let updatedAt = ref.device?.updatedAt?.timeIntervalSinceReferenceDate ?? 0
        return "\(ref.cacheKey)-\(ImagePipeline.bucket(forPixelSide: pixelSide))-\(updatedAt)"
    }
}
