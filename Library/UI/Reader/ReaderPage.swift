import UIKit

/// One photo of the vertical scroll.
final class ReaderPage: UIView {
    /// The thumbnails of the grid as it is at first: they are the most likely to be there already.
    private static let thumbnailSide = 400
    private static let largestFrame = 1536

    let imageView = MediaImageView()
    private(set) var ref: PhotoRef?
    var index = 0
    /// Told the shape of a photo in the Photos app once its picture is there.
    var onShape: (UUID, CGFloat) -> Void = { _, _ in }
    /// On the screen, not only near it: a GIF runs, and a picture that could not be read is tried again.
    var isOnScreen = false {
        didSet {
            guard isOnScreen != oldValue else { return }
            if isOnScreen {
                hasFailed = false
                runFrames()
            } else {
                imageView.stopFrames()
            }
        }
    }
    /// The long side of the picture shown, or on its way; 0 before one is asked for.
    private(set) var pictureSize = 0
    private var hasPicture = false
    private var hasFailed = false
    private var loading: Task<Void, Never>?
    /// Photos of the Photos app only, once one has to be waited for.
    private var status: DeviceStatusView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(imageView)
        isAccessibilityElement = true
        accessibilityTraits = .image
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
        hasPicture = false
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
                hasPicture = true
                if !imageView.showsFrames { set(image, for: ref) }
                runFrames()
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
        if let frame { setImage(frame) }
    }

    private func set(_ image: UIImage, for ref: PhotoRef) {
        setImage(image)
        showStatus(.none)
        if ref.isOnDevice { onShape(ref.id, ref.aspectRatio(shownIn: image)) }
    }

    /// The place of a picture still to come is grey; behind one that is there nothing shows, as it may
    /// be partly clear.
    private func setImage(_ image: UIImage?) {
        imageView.image = image
        backgroundColor = image == nil ? .secondarySystemFill : .clear
    }

    private func runFrames() {
        guard isOnScreen, hasPicture else { return }
        imageView.startFrames(maxPixel: min(pictureSize, Self.largestFrame))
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
}
