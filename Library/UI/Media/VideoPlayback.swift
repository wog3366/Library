import AVFoundation
import Combine
import Observation
import UIKit
import VideoToolbox

/// Plays one video at a time: the one shown in the viewer, whose state `VideoControls` shows, or the
/// one shown in a slideshow.
@MainActor
@Observable
final class VideoPlayback {
    private(set) var photoID: UUID?
    /// Playing, or about to as soon as there is enough of the video.
    private(set) var isPlaying = false
    /// It should be playing but has nothing to show yet.
    private(set) var isWaiting = false
    private(set) var hasFailed = false
    /// Seconds.
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var isMuted = true
    /// False once it is known to have no sound.
    private(set) var hasSound = true
    /// It has been played to its end (or cannot be played): a slideshow may go on.
    @ObservationIgnored private(set) var isThrough = false
    /// Asked at the end of a video in a slideshow: whether its last frame stays, because the next photo is
    /// about to fade in over it.
    @ObservationIgnored var staysAtEnd: @MainActor () -> Bool = { false }

    /// Whether videos are heard in the viewer: not until the speaker button is pressed, then until the
    /// app ends.
    private static var soundOn = false

    /// A slideshow: silent, and over again from the start at the end.
    private let isSlideshow: Bool
    /// In the viewer, a video without sound that is no longer than this goes round as GIFs do: the GIFs
    /// of X are such videos.
    private static let longestRound: Double = 60
    private var goesRound: Bool { isSlideshow || (!hasSound && duration <= Self.longestRound) }
    private let player = AVPlayer()
    @ObservationIgnored private weak var layer: AVPlayerLayer?
    @ObservationIgnored private var ref: PhotoRef?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var orientation = UIImage.Orientation.up
    /// A video of the Photos app is played while it still comes from iCloud; if that fails, it is copied whole first.
    @ObservationIgnored private var isStreaming = false
    @ObservationIgnored private var startingTime: Double = 0
    /// If the page leaves again before its first frame, keep the position we were still seeking to.
    var resumeTime: Double { time > 0 ? time : startingTime }
    @ObservationIgnored private var isScrubbing = false
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var scrubTarget: Double?
    /// Whether it plays on after scrubbing, or when it is shown again.
    @ObservationIgnored private var playsOn = false

    init(isSlideshow: Bool = false) {
        self.isSlideshow = isSlideshow
        player.isMuted = true
        updateEnd()
    }

    // MARK: - Starting and stopping

    /// Plays the video of `ref` in `layer`; one that was only suspended goes on. So does one whose
    /// page was replaced (the screen was turned), in the layer of the new page.
    func start(_ ref: PhotoRef, in layer: AVPlayerLayer, at seconds: Double = 0) {
        if self.ref == ref {
            if self.layer !== layer {
                self.layer?.player = nil
                self.layer = layer
                layer.player = player
            }
            resume()
            return
        }
        stop()
        self.ref = ref
        self.layer = layer
        photoID = ref.id
        duration = ref.duration
        startingTime = seconds.isFinite && seconds > 0 && (duration == 0 || seconds < duration) ? seconds : 0
        isPlaying = true
        isWaiting = true
        let muted = isSlideshow || !Self.soundOn
        isMuted = muted
        player.isMuted = muted
        // The new layer must never receive the old item's last buffered frame.
        observePlayer()
        loading = Task { [weak self] in
            await PlaybackAudio.use(sound: !muted)
            guard !Task.isCancelled else { return }
            if !ref.isOnDevice {
                self?.open(AVURLAsset(url: ref.fileURL))
            } else if let asset = await DeviceMedia.shared.video(of: ref) {
                guard !Task.isCancelled else { return }
                self?.isStreaming = (asset as? AVURLAsset)?.url.isFileURL != true
                self?.open(asset)
            } else if !Task.isCancelled {
                await self?.openWhole(ref)
            }
        }
    }

    func stop() {
        guard photoID != nil else { return }
        loading?.cancel()
        loading = nil
        subscriptions.removeAll()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        layer?.player = nil
        player.replaceCurrentItem(with: nil)
        layer = nil
        ref = nil
        orientation = .up
        isStreaming = false
        isScrubbing = false
        scrubTarget = nil
        playsOn = false
        isThrough = false
        photoID = nil
        isPlaying = false
        isWaiting = false
        hasFailed = false
        time = 0
        startingTime = 0
        duration = 0
        if !isMuted { PlaybackAudio.release() }
        isMuted = true
        hasSound = true
        updateEnd()
    }

    /// Starts over a video that could not be played (one in iCloud, when the network is back).
    func retry() {
        guard let ref, let layer else { return }
        stop()
        start(ref, in: layer)
    }

    /// Keeps the frame shown while its page is swiped away; `start` goes on if it is swiped back.
    func suspend() {
        guard isPlaying else { return }
        playsOn = true
        pause()
    }

    private func resume() {
        guard playsOn, !isScrubbing else { return }
        playsOn = false
        play()
    }

    private func open(_ asset: AVAsset) {
        let item = AVPlayerItem(asset: asset)
        item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard self?.player.currentItem === item else { return }
            self?.itemStatusChanged()
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                if self?.player.currentItem === item { self?.reachedEnd() }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                if self?.player.currentItem === item { self?.failed() }
            }.store(in: &subscriptions)
        if startingTime > 0 {
            let target = CMTime(seconds: startingTime, preferredTimescale: 600)
            item.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        }
        player.automaticallyWaitsToMinimizeStalling = isStreaming
        player.replaceCurrentItem(with: item)
        layer?.player = player
        if isPlaying { player.play() }
        Task { [weak self] in
            let sounds = try? await asset.loadTracks(withMediaType: .audio)
            let transform = try? await asset.loadTracks(withMediaType: .video).first?.load(.preferredTransform)
            guard let self, player.currentItem === item else { return }
            if let transform { orientation = Self.orientation(of: transform) }
            hasSound = sounds?.isEmpty != true
            updateEnd()
        }
    }

    /// One that goes round keeps playing while it is taken back to its start. As it never ends, it does not
    /// keep the screen from locking either (a slideshow sees to that itself).
    private func updateEnd() {
        player.actionAtItemEnd = goesRound ? .none : .pause
        player.preventsDisplaySleepDuringVideoPlayback = !goesRound
    }

    /// Copies a video of the Photos app whole before playing it.
    private func openWhole(_ ref: PhotoRef) async {
        do {
            let file = try await DeviceFiles.shared.file(for: ref)
            guard photoID == ref.id, !Task.isCancelled else { return }
            open(AVURLAsset(url: file))
        } catch {
            guard photoID == ref.id, !Task.isCancelled else { return }
            failed()
        }
    }

    private func observePlayer() {
        player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.playerStatusChanged()
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.suspend() }.store(in: &subscriptions)
        // Not behind the lock screen, but once it is gone.
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .merge(with: NotificationCenter.default.publisher(for: AppLock.unlocked))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                if !AppLock.shared.isLocked { self?.resume() }
            }.store(in: &subscriptions)
        let observed = ref
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                if self?.ref == observed { self?.timeChanged(time.seconds) }
            }
        }
    }

    // MARK: - What the player reports

    private func itemStatusChanged() {
        guard let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 {
                duration = seconds
                updateEnd()
            }
        case .failed:
            failed()
        default:
            break
        }
    }

    private func failed() {
        guard let ref, !hasFailed else { return }
        if isStreaming {
            isStreaming = false
            loading = Task { [weak self] in await self?.openWhole(ref) }
            return
        }
        hasFailed = true
        isThrough = true
        isPlaying = false
        isWaiting = false
    }

    private func playerStatusChanged() {
        switch player.timeControlStatus {
        case .playing:
            isWaiting = false
        case .waitingToPlayAtSpecifiedRate:
            isWaiting = isPlaying
        case .paused:
            // Paused by the system: a call, headphones unplugged.
            guard isPlaying, player.currentItem?.status == .readyToPlay else { return }
            isPlaying = false
            isWaiting = false
        @unknown default:
            break
        }
    }

    private func timeChanged(_ seconds: Double) {
        guard !isScrubbing, seconds.isFinite, player.currentItem != nil else { return }
        time = max(seconds, 0)
        if time > 0 { startingTime = 0 }
    }

    private func reachedEnd() {
        isThrough = true
        if player.actionAtItemEnd == .none {
            if !staysAtEnd() { player.seek(to: .zero) }
        } else {
            isPlaying = false
            isWaiting = false
            time = duration
        }
    }

    // MARK: - Controls

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    /// Plays on, from the start when it is at its end.
    func play() {
        guard photoID != nil, !hasFailed, !isPlaying else { return }
        isPlaying = true
        guard player.currentItem != nil else {
            isWaiting = true
            return
        }
        if duration > 0, time >= duration {
            time = 0
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        isWaiting = false
        player.pause()
    }

    func toggleSound() {
        let sound = isMuted
        Self.soundOn = sound
        isMuted = !sound
        if !sound { player.isMuted = true }
        Task {
            await PlaybackAudio.use(sound: sound)
            player.isMuted = isMuted
        }
    }

    /// The slider: the frame at `seconds` is shown while the finger moves.
    func scrub(to seconds: Double) {
        guard player.currentItem != nil else { return }
        if !isScrubbing {
            isScrubbing = true
            playsOn = isPlaying
            pause()
        }
        time = min(max(seconds, 0), duration)
        scrubTarget = time
        seekToScrubTarget()
    }

    func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        resume()
    }

    /// One seek at a time, always to where the finger is by then.
    private func seekToScrubTarget() {
        guard !isSeeking, let target = scrubTarget else { return }
        isSeeking = true
        scrubTarget = nil
        let tolerance = isStreaming ? CMTime(value: 3, timescale: 10) : .zero
        Task {
            _ = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance)
            isSeeking = false
            seekToScrubTarget()
        }
    }

    // MARK: - The frame shown

    /// Stops on the frame on screen and returns it, for the photo shrinking back into the grid or fading
    /// out in a slideshow. Nil before the first one.
    func freeze() -> UIImage? {
        // The layer gives its frame only while the player is paused.
        player.pause()
        guard let buffer = layer?.displayedPixelBuffer() else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image.map { UIImage(cgImage: $0, scale: 1, orientation: orientation) }
    }

    /// How a video's frames are turned to be shown (they are stored as the camera held them).
    nonisolated static func orientation(of transform: CGAffineTransform) -> UIImage.Orientation {
        switch (transform.a.rounded(), transform.b.rounded(), transform.c.rounded(), transform.d.rounded()) {
        case (0, 1, -1, 0): return .right
        case (0, -1, 1, 0): return .left
        case (-1, 0, 0, -1): return .down
        default: return .up
        }
    }
}

/// The app's audio session. A silent video leaves the music of other apps playing; one with sound is
/// also heard when the iPhone is set to silent.
enum PlaybackAudio {
    /// Setting up audio can take a moment, so it is kept off the main thread.
    private static let queue = DispatchQueue(label: "Library.PlaybackAudio", qos: .userInitiated)

    static func use(sound: Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                if session.category == (sound ? .playback : .ambient) {
                    continuation.resume()
                    return
                }
                if sound {
                    try? session.setCategory(.playback, mode: .moviePlayback)
                } else {
                    try? session.setCategory(.ambient)
                }
                continuation.resume()
            }
        }
    }

    /// After a video with sound, the music it stopped goes on.
    static func release() {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(.ambient)
        }
    }
}
