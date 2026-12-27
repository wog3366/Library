import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Horizontally paged, zoomable photos (UIKit, for Photos-app-like gestures):
/// pinch and double-tap to zoom, tap to toggle the bars, drag down at normal size to close.
/// The video or GIF shown plays once its page has come to rest.
struct PhotoPager: UIViewRepresentable {
    let session: ViewerSession
    let photos: [PhotoRef]
    let version: Int
    let currentID: UUID
    let displayPixelSize: Int
    /// Videos and GIFs play: the viewer is open and nothing covers it.
    let playsMedia: Bool
    let onPageChange: (UUID) -> Void
    let onTap: () -> Void
    /// A finger touched the photos, before any gesture is recognized.
    let onTouchDown: () -> Void
    let onDismissProgress: (CGFloat) -> Void
    let onDismiss: (CGRect, UIImage?) -> Void

    func makeUIView(context: Context) -> PhotoPagerView {
        let view = PhotoPagerView(video: session.video)
        session.freeze = { [weak view] in view?.freeze() }
        apply(to: view)
        return view
    }

    func updateUIView(_ view: PhotoPagerView, context: Context) {
        apply(to: view)
    }

    static func dismantleUIView(_ view: PhotoPagerView, coordinator: ()) {
        view.playsMedia = false
    }

    private func apply(to view: PhotoPagerView) {
        view.onPageChange = onPageChange
        view.onTap = onTap
        view.onTouchDown = onTouchDown
        view.onDismissProgress = onDismissProgress
        view.onDismiss = onDismiss
        view.displayPixelSize = displayPixelSize
        view.update(photos: photos, version: version, currentID: currentID)
        view.playsMedia = playsMedia
    }
}

final class PhotoPagerView: UIView, UICollectionViewDataSource, UICollectionViewDelegate,
                            UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate {
    static let pageGap: CGFloat = 20

    var onPageChange: ((UUID) -> Void)?
    var onTap: (() -> Void)?
    var onTouchDown: (() -> Void)?
    var onDismissProgress: ((CGFloat) -> Void)?
    var onDismiss: ((CGRect, UIImage?) -> Void)?
    var displayPixelSize = 2048
    var playsMedia = false {
        didSet { if playsMedia != oldValue { updatePlayback() } }
    }

    private let video: VideoPlayback
    private let layout = PagerLayout()
    private let collectionView: UICollectionView
    private let dismissPan = UIPanGestureRecognizer()
    private var photos: [PhotoRef] = []
    private var version = -1
    private var currentID: UUID?
    private var laidOutSize: CGSize = .zero
    private var isAdjustingOffset = false

    init(video: VideoPlayback) {
        self.video = video
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        backgroundColor = .clear

        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = Self.pageGap
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = UIEdgeInsets(top: 0, left: Self.pageGap / 2, bottom: 0, right: Self.pageGap / 2)

        collectionView.backgroundColor = .clear
        collectionView.isPagingEnabled = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceVertical = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(ZoomCell.self, forCellWithReuseIdentifier: ZoomCell.reuseIdentifier)
        collectionView.accessibilityIdentifier = "viewer.pager"
        addSubview(collectionView)

        dismissPan.addTarget(self, action: #selector(handleDismissPan(_:)))
        dismissPan.delegate = self
        collectionView.addGestureRecognizer(dismissPan)
        collectionView.panGestureRecognizer.require(toFail: dismissPan)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        collectionView.addGestureRecognizer(doubleTap)
        collectionView.addGestureRecognizer(singleTap)

        let touchDown = TouchDownObserver { [weak self] in self?.onTouchDown?() }
        collectionView.addGestureRecognizer(touchDown)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        guard size != laidOutSize else { return }
        laidOutSize = size
        isAdjustingOffset = true
        collectionView.frame = CGRect(x: -Self.pageGap / 2, y: 0, width: size.width + Self.pageGap, height: size.height)
        layout.itemSize = size
        layout.invalidateLayout()
        collectionView.layoutIfNeeded()
        isAdjustingOffset = false
        scrollToCurrent()
        // The screen was turned: the photo shown may have another page now.
        updatePlayback()
    }

    func update(photos newPhotos: [PhotoRef], version newVersion: Int, currentID newID: UUID) {
        if newVersion != version {
            let removed = FolderPhotosModel.removedIndexes(from: photos, to: newPhotos)
            version = newVersion
            photos = newPhotos
            currentID = newID
            if let removed, window != nil, bounds.width > 0, !UIAccessibility.isReduceMotionEnabled {
                animateRemoval(of: removed)
                return
            }
            isAdjustingOffset = true
            collectionView.reloadData()
            collectionView.layoutIfNeeded()
            isAdjustingOffset = false
            scrollToCurrent()
            updatePlayback()
        } else if newID != currentID, !collectionView.isDragging, !collectionView.isDecelerating {
            currentID = newID
            scrollToCurrent()
            updatePlayback()
        }
    }

    /// A deleted photo shrinks and fades while the next one slides into its place.
    private func animateRemoval(of indexes: [Int]) {
        isAdjustingOffset = true
        collectionView.performBatchUpdates {
            collectionView.deleteItems(at: indexes.map { IndexPath(item: $0, section: 0) })
        } completion: { [weak self] _ in
            guard let self, !collectionView.isDragging, !collectionView.isDecelerating else { return }
            scrollToCurrent()
            updatePlayback()
        }
        isAdjustingOffset = false
    }

    private func scrollToCurrent() {
        guard let id = currentID, let index = photos.firstIndex(where: { $0.id == id }), bounds.width > 0 else { return }
        isAdjustingOffset = true
        collectionView.setContentOffset(CGPoint(x: CGFloat(index) * (bounds.width + Self.pageGap), y: 0), animated: false)
        isAdjustingOffset = false
    }

    private func currentCell() -> ZoomCell? {
        guard let id = currentID else { return nil }
        return collectionView.visibleCells.compactMap { $0 as? ZoomCell }.first { $0.photoID == id }
    }

    // MARK: - Videos and GIFs

    /// Plays the video or GIF of the photo shown and stops any other. Called when the pages are at
    /// rest: while one is swiped, a video waits as soon as the next page shows more of itself.
    private func updatePlayback() {
        collectionView.layoutIfNeeded()
        let cell = playsMedia ? currentCell() : nil
        for other in collectionView.visibleCells.compactMap({ $0 as? ZoomCell }) where other !== cell {
            other.imageView.stopFrames()
            if let id = other.photoID, video.photoID == id, other.frame.intersects(collectionView.bounds) {
                other.imageView.holdFrame(video.freeze())
            }
        }
        if let cell, let ref = cell.ref, ref.kind == .video {
            video.start(ref, in: cell.imageView.playerLayer)
        } else {
            video.stop()
            cell?.imageView.startFrames(maxPixel: displayPixelSize)
        }
    }

    /// Stops the video or GIF shown and returns the frame on screen; nil for a photo, which has only one.
    func freeze() -> UIImage? {
        guard let cell = currentCell(), let ref = cell.ref else { return nil }
        switch ref.kind {
        case .image:
            return nil
        case .animation:
            cell.imageView.stopFrames()
            return cell.imageView.image
        case .video:
            return video.photoID == ref.id ? video.freeze() : nil
        }
    }

    // MARK: - Data source

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        photos.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ZoomCell.reuseIdentifier, for: indexPath)
        if let zoomCell = cell as? ZoomCell, indexPath.item < photos.count {
            zoomCell.configure(with: photos[indexPath.item], displayPixelSize: displayPixelSize)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths where indexPath.item < photos.count {
            ImagePipeline.shared.prefetchDisplayImage(for: photos[indexPath.item], maxPixel: displayPixelSize)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths where indexPath.item < photos.count {
            ImagePipeline.shared.cancelPrefetch(for: photos[indexPath.item], maxPixel: displayPixelSize)
        }
    }

    // MARK: - Paging

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingOffset, scrollView === collectionView, bounds.width > 0, !photos.isEmpty else { return }
        let page = Int((scrollView.contentOffset.x / (bounds.width + Self.pageGap)).rounded())
        let id = photos[min(max(page, 0), photos.count - 1)].id
        if id != currentID {
            currentID = id
            video.suspend()
            onPageChange?(id)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate, scrollView === collectionView { updatePlayback() }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        (cell as? ZoomCell)?.retryIfFailed()
    }

    /// A photo that went off screen is back at its normal size when it comes back (the cell keeps
    /// its photo, and was shown still zoomed when swiped back to). A GIF does not run on unseen.
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? ZoomCell else { return }
        cell.resetZoom()
        cell.imageView.stopFrames()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        for cell in collectionView.visibleCells.compactMap({ $0 as? ZoomCell }) where cell.photoID != currentID {
            cell.resetZoom()
        }
        updatePlayback()
    }

    // MARK: - Gestures

    // UIView already declares this method; the same selector also serves as the pan's delegate method.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard let cell = currentCell(), cell.isAtMinimumZoom, !collectionView.isDecelerating else { return false }
        let velocity = dismissPan.velocity(in: self)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.2
    }

    @objc private func handleDismissPan(_ recognizer: UIPanGestureRecognizer) {
        guard let cell = currentCell() else { return }
        let translation = recognizer.translation(in: self)
        let progress = max(0, min(1, translation.y / max(bounds.height * 0.45, 1)))
        switch recognizer.state {
        case .began, .changed:
            let scale = 1 - 0.3 * progress
            cell.scrollView.transform = CGAffineTransform(translationX: translation.x, y: translation.y)
                .scaledBy(x: scale, y: scale)
            onDismissProgress?(progress)
        case .ended, .cancelled, .failed:
            let velocity = recognizer.velocity(in: self)
            if recognizer.state == .ended && (translation.y > 110 || velocity.y > 900) {
                let frame = cell.imageView.convert(cell.imageView.bounds, to: nil)
                onDismiss?(frame, freeze() ?? cell.imageView.image)
            } else {
                UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.86,
                               initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                    cell.scrollView.transform = .identity
                }
                onDismissProgress?(0)
            }
        default:
            break
        }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let cell = currentCell() else { return }
        cell.toggleZoom(at: recognizer.location(in: cell))
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        onTap?()
    }
}

/// One page: a zooming scroll view holding the photo, sized to fit the screen.
final class ZoomCell: UICollectionViewCell, UIScrollViewDelegate {
    static let reuseIdentifier = "ZoomCell"

    let scrollView = UIScrollView()
    let imageView = MediaImageView()
    private(set) var ref: PhotoRef?
    /// Photos of the Photos app only, once one has to be waited for.
    private var status: DeviceStatusView?
    private var displayPixelSize = 2048
    private var loadTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    /// The sharper decode was asked for, and is shown.
    private var detailRequested = false
    private var hasDetail = false

    var photoID: UUID? { ref?.id }
    var isAtMinimumZoom: Bool { scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.delegate = self
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.bouncesZoom = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        scrollView.addSubview(imageView)
        contentView.addSubview(scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        detailTask?.cancel()
        scrollView.transform = .identity
        scrollView.setZoomScale(1, animated: false)
        imageView.show(nil)
        imageView.image = nil
        showStatus(.none)
        ref = nil
    }

    func configure(with ref: PhotoRef, displayPixelSize: Int) {
        guard self.ref != ref else { return }
        self.ref = ref
        self.displayPixelSize = displayPixelSize
        detailTask?.cancel()
        detailRequested = false
        hasDetail = false
        scrollView.transform = .identity
        scrollView.setZoomScale(1, animated: false)
        imageView.show(ref)
        imageView.image = ImagePipeline.shared.bestCachedImage(for: ref)
        imageView.accessibilityLabel = ref.accessibilityDescription
        setNeedsLayout()
        load(ref)
    }

    private func load(_ ref: PhotoRef) {
        loadTask?.cancel()
        showStatus(ref.isOnDevice && imageView.image == nil ? .loading : .none)
        let maxPixel = displayPixelSize
        loadTask = Task { @MainActor [weak self] in
            let image = await ImagePipeline.shared.displayImage(for: ref, maxPixel: maxPixel)
            guard let self, self.ref == ref, !Task.isCancelled else { return }
            showStatus(ref.isOnDevice && imageView.image == nil && image == nil ? .failed : .none)
            guard let image, !hasDetail, !imageView.showsFrames else { return }
            imageView.image = image
            // What the Photos app says about the size of a photo may be wrong; the picture is right.
            if ref.isOnDevice, isAtMinimumZoom { layoutImage() }
        }
    }

    /// Shown again: a photo that could not be read from iCloud is tried once more.
    func retryIfFailed() {
        if let ref, status?.state == .failed { load(ref) }
    }

    private func showStatus(_ state: DeviceStatusView.State) {
        guard state != .none || status != nil else { return }
        let view = status ?? DeviceStatusView()
        if status == nil {
            view.frame = contentView.bounds
            contentView.addSubview(view)
            status = view
        }
        view.show(state)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if scrollView.bounds.size != contentView.bounds.size {
            scrollView.transform = .identity
            scrollView.frame = contentView.bounds
            scrollView.setZoomScale(1, animated: false)
            layoutImage()
        } else if isAtMinimumZoom {
            layoutImage()
        }
    }

    private func layoutImage() {
        guard let ref else { return }
        let size = scrollView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let fit = ViewerGeometry.fitRect(aspect: ref.aspectRatio(shownIn: imageView.image), in: CGRect(origin: .zero, size: size))
        imageView.frame = CGRect(origin: .zero, size: fit.size)
        scrollView.contentSize = fit.size
        let pixelLongSide = CGFloat(min(max(ref.pixelWidth, ref.pixelHeight), 4096))
        let fitLongSide = max(fit.width, fit.height) * max(traitCollection.displayScale, 1)
        scrollView.maximumZoomScale = max(3, pixelLongSide / max(fitLongSide, 1) * 1.5)
        centerImage()
        scrollView.contentOffset = CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top)
    }

    private func centerImage() {
        let bounds = scrollView.bounds.size
        let content = scrollView.contentSize
        let insetX = max(0, (bounds.width - content.width) / 2)
        let insetY = max(0, (bounds.height - content.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: insetY, left: insetX, bottom: insetY, right: insetX)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        if scrollView.zoomScale > 1.3 { loadDetailIfNeeded() }
    }

    func resetZoom() {
        guard !isAtMinimumZoom else { return }
        scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
    }

    /// Double tap: zoom in around the tapped point (to fill the screen), or back out.
    func toggleZoom(at point: CGPoint) {
        guard isAtMinimumZoom else {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            return
        }
        let bounds = scrollView.bounds.size
        let imageSize = imageView.frame.size
        let fill = max(bounds.width / max(imageSize.width, 1), bounds.height / max(imageSize.height, 1))
        let target = min(scrollView.maximumZoomScale, max(2, fill))
        let location = imageView.convert(point, from: self)
        let size = CGSize(width: bounds.width / target, height: bounds.height / target)
        let rect = CGRect(x: location.x - size.width / 2, y: location.y - size.height / 2,
                          width: size.width, height: size.height)
        scrollView.zoom(to: rect, animated: true)
    }

    /// Loads a sharper decode the first time the user zooms in.
    private func loadDetailIfNeeded() {
        guard !detailRequested, let ref, ref.kind == .image else { return }
        detailRequested = true
        let longSide = max(ref.pixelWidth, ref.pixelHeight)
        guard longSide > displayPixelSize else { return }
        let maxPixel = min(longSide, 4096)
        detailTask = Task { @MainActor [weak self] in
            let image = await ImagePipeline.shared.displayImage(for: ref, maxPixel: maxPixel)
            guard let self, let image, self.ref == ref, !Task.isCancelled else { return }
            self.hasDetail = true
            self.imageView.image = image
        }
    }
}

/// Paging layout whose deleted pages shrink and fade instead of just disappearing.
final class PagerLayout: UICollectionViewFlowLayout {
    private var deleting: Set<IndexPath> = []

    override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
        super.prepare(forCollectionViewUpdates: updateItems)
        deleting = Set(updateItems.filter { $0.updateAction == .delete }.compactMap(\.indexPathBeforeUpdate))
    }

    override func finalizeCollectionViewUpdates() {
        super.finalizeCollectionViewUpdates()
        deleting = []
    }

    override func finalLayoutAttributesForDisappearingItem(at itemIndexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        let attributes = super.finalLayoutAttributesForDisappearingItem(at: itemIndexPath)
        guard deleting.contains(itemIndexPath),
              let shrinking = attributes?.copy() as? UICollectionViewLayoutAttributes else { return attributes }
        shrinking.alpha = 0
        shrinking.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        return shrinking
    }
}

/// Reports a finger touching down without taking part in any gesture: it fails at once, so every
/// other recognizer goes on as if it were not there.
final class TouchDownObserver: UIGestureRecognizer {
    private let onTouchDown: () -> Void

    init(onTouchDown: @escaping () -> Void) {
        self.onTouchDown = onTouchDown
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        onTouchDown()
        state = .failed
    }
}
