import UIKit

/// One photo of the vertical scroll.
final class ReaderPage: UIView {
    /// The thumbnails of the grid as it is at first: they are the most likely to be there already.
    private static let thumbnailSide = 400
    private static let largestFrame = 1536

    let imageView = MediaImageView()
    private(set) var ref: PhotoRef?
    var index = 0
    var menu: (PhotoRef) -> [GridMenuItem] = { _ in [] }
    var open: (PhotoRef) -> Void = { _ in }
    /// Told the shape of a photo in the Photos app once its picture is there.
    var onShape: (UUID, CGFloat) -> Void = { _, _ in }
    var isOnScreen = false {
        didSet { if isOnScreen && !oldValue { hasFailed = false } }
    }

    func startAnimation(from position: FrameAnimator.Position) {
        imageView.startFrames(maxPixel: min(max(1, pictureSize), Self.largestFrame), from: position)
    }

    /// The long side of the picture shown, or on its way; 0 before one is asked for.
    private(set) var pictureSize = 0
    private var hasFailed = false
    private var loading: Task<Void, Never>?
    /// Photos of the Photos app only, once one has to be waited for.
    private var status: DeviceStatusView?
    private var menuVisible = false
    private var pendingAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(imageView)
        isAccessibilityElement = true
        accessibilityTraits = [.image, .button]
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Goes over to `ref` with what is in memory; `load` brings the rest. Nil empties the page.
    func show(_ ref: PhotoRef?) {
        guard self.ref != ref else { return }
        loading?.cancel()
        loading = nil
        isOnScreen = false
        pictureSize = 0
        hasFailed = false
        self.ref = ref
        imageView.show(ref)
        setImage(ref.flatMap { ImagePipeline.shared.bestCachedImage(for: $0) })
        showStatus(.none)
        accessibilityLabel = ref?.accessibilityDescription
    }

    /// Reads the picture with a long side of `size` pixels, unless one as large is there or on its way.
    func load(size: Int) {
        guard let ref, size > pictureSize, !hasFailed else { return }
        pictureSize = size
        loading?.cancel()
        showStatus(ref.isOnDevice && imageView.image == nil ? .loading : .none)
        loading = Task { [weak self] in
            if self?.imageView.image == nil {
                let thumbnail = await ImagePipeline.shared.thumbnail(for: ref, pixelSide: Self.thumbnailSide)
                guard let self, !Task.isCancelled else { return }
                if let thumbnail, imageView.image == nil { set(thumbnail, for: ref) }
            }
            // Photos that only rush past are not read any larger.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let image = await ImagePipeline.shared.displayImage(for: ref, maxPixel: size)
            guard let self, !Task.isCancelled else { return }
            if let image {
                set(image, for: ref)
            } else if imageView.showsFrames {
                showStatus(.none)
            } else {
                pictureSize = 0
                hasFailed = true
                showStatus(ref.isOnDevice && imageView.image == nil ? .failed : .none)
            }
        }
    }

    /// Takes the video off again, leaving the frame it was on.
    func endVideo(at frame: UIImage?) {
        imageView.show(ref)
        if let frame {
            backgroundColor = .clear
            imageView.holdFrame(frame)
        }
    }

    private func set(_ image: UIImage, for ref: PhotoRef) {
        if !imageView.showsFrames { setImage(image) }
        showStatus(.none)
        if ref.isOnDevice { onShape(ref.id, ref.aspectRatio(shownIn: image)) }
    }

    /// The place of a picture still to come is grey; behind one that is there nothing shows, as it may
    /// be partly clear.
    private func setImage(_ image: UIImage?) {
        imageView.image = image
        backgroundColor = image == nil ? .secondarySystemFill : .clear
    }

    private func showStatus(_ state: DeviceStatusView.State) {
        guard state != .none || status != nil else { return }
        let view = status ?? DeviceStatusView()
        if status == nil {
            view.frame = bounds
            addSubview(view)
            status = view
        }
        view.show(state)
        accessibilityValue = view.accessibilityLabel
    }

    override func accessibilityActivate() -> Bool {
        guard let ref else { return false }
        open(ref)
        return true
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let ref else { return nil }
            return menu(ref).map { item in
                UIAccessibilityCustomAction(name: item.title) { _ in
                    item.action()
                    return true
                }
            }
        }
        set {}
    }
}

extension ReaderPage: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let ref else { return nil }
        let items = menu(ref)
        let frame = imageView.image ?? ImagePipeline.shared.bestCachedImage(for: ref)
        return UIContextMenuConfiguration(identifier: ref.id.uuidString as NSString, previewProvider: {
            let controller = UIViewController()
            let image = UIImageView(image: frame)
            // UIKit enlarges this very view on commit. Match the full-screen viewer, including its margins.
            image.backgroundColor = .systemBackground
            image.contentMode = .scaleAspectFit
            image.isAccessibilityElement = true
            image.accessibilityLabel = ref.accessibilityDescription
            controller.view = image
            controller.preferredContentSize = ViewerGeometry.fitRect(aspect: ref.aspectRatio(shownIn: frame),
                                                                     in: CGRect(x: 0, y: 0, width: 420, height: 580)).size
            return controller
        }) { [weak self] _ in
            UIMenu(children: items.map { item in
                UIAction(title: item.title, image: UIImage(systemName: item.systemImage),
                         attributes: item.isDestructive ? .destructive : []) { [weak self] _ in
                    if let self, self.menuVisible { self.pendingAction = item.action }
                    else { item.action() }
                }
            })
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        menuVisible = true
    }

    // Present editors, sheets and alerts only once the menu has finished leaving.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willEndFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        let finish = { [weak self] in
            guard let self else { return }
            self.menuVisible = false
            let action = self.pendingAction
            self.pendingAction = nil
            action?()
        }
        if let animator { animator.addCompletion(finish) } else { finish() }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                animator: any UIContextMenuInteractionCommitAnimating) {
        guard let ref, (configuration.identifier as? NSString) == ref.id.uuidString as NSString else { return }
        // Install the pager underneath the expanding preview. Waiting for dismissal would
        // briefly show the scroll view again and then cut to the full-screen photo.
        animator.preferredCommitStyle = .pop
        animator.addAnimations { [open] in open(ref) }
    }
}
