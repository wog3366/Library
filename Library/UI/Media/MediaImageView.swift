import AVFoundation
import UIKit

/// Shows a photo, the frames of a GIF, or a video over its first frame.
final class MediaImageView: UIImageView {
    private var ref: PhotoRef?
    private var playerView: PlayerLayerView?
    private let animator = FrameAnimator()
    /// A frame of the running GIF is shown: its first picture, arriving late, must not replace it.
    private(set) var showsFrames = false

    /// Goes over to `ref`, whose picture is set as the image once it is there.
    func show(_ ref: PhotoRef?) {
        animator.stop()
        showsFrames = false
        playerView?.removeFromSuperview()
        playerView = nil
        self.ref = ref
    }

    /// The layer a video plays in, inside this view so that it is zoomed and moved with it.
    var playerLayer: AVPlayerLayer {
        if let playerView { return playerView.playerLayer }
        let view = PlayerLayerView(gravity: contentMode == .scaleAspectFill ? .resizeAspectFill : .resizeAspect)
        view.frame = bounds
        addSubview(view)
        playerView = view
        return view.playerLayer
    }

    /// Runs the frames of a GIF until `stopFrames`; nothing for the other kinds.
    func startFrames(maxPixel: Int) {
        guard let ref, ref.kind == .animation, !animator.isRunning else { return }
        animator.start(ref, maxPixel: maxPixel) { [weak self] frame in
            self?.showsFrames = true
            self?.image = frame
        }
    }

    func stopFrames() {
        animator.stop()
    }

    var runsFrames: Bool { animator.isRunning }
}

/// A view that is an `AVPlayerLayer`. It is clear until the video has a frame to show.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    init(gravity: AVLayerVideoGravity) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerLayer.videoGravity = gravity
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
