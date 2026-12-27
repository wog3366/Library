import AVFoundation
import Combine
import SwiftUI

/// The play button alone changes playback while trimming. Both kinds of media follow the
/// latest handle positions, looping within the same range that will be exported.
@MainActor
@Observable
final class MotionPreview {
    let timeline: MotionTimeline
    let player: AVPlayer?
    private let frames: AnimatedFrames?
    private(set) var image: CGImage?
    private(set) var playing = false
    @ObservationIgnored private var selection: Range<Double>
    @ObservationIgnored private var atEnd: AnyCancellable?
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var indexes = 0..<0
    @ObservationIgnored private(set) var frameIndex: Int?

    init(url: URL, timeline: MotionTimeline) {
        self.timeline = timeline
        selection = 0..<timeline.duration
        if timeline.isMovie {
            let player = AVPlayer(url: url)
            player.isMuted = true
            player.automaticallyWaitsToMinimizeStalling = false
            self.player = player
            frames = nil
            atEnd = NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in
                    guard let self, self.playing, self.seekTarget == nil else { return }
                    self.seek(to: self.selection.lowerBound)
                }
        } else {
            player = nil
            frames = AnimatedFrames(url: url, maxPixel: EditRenderer.previewMaxPixel)
        }
    }

    func stop() {
        playing = false
        task?.cancel()
        task = nil
        seekTarget = nil
        player?.pause()
    }

    func play(_ recipe: EditRecipe) {
        playing = true
        show(recipe, restart: true)
    }

    /// While paused, show the frame at the handle. While playing, leave the playhead alone
    /// unless it has just been trimmed out, in which case wrap to the new start.
    func show(_ recipe: EditRecipe, end: Bool = false, restart: Bool = false) {
        let range = timeline.range(recipe)
        selection = range
        if let player {
            let position = seekTarget ?? player.currentTime().seconds
            if !playing {
                let last = max(range.lowerBound, range.upperBound - 1.0 / 30)
                seek(to: end ? last : range.lowerBound)
            } else if restart || !range.contains(position) {
                seek(to: range.lowerBound)
            } else if seekTarget == nil {
                setEnd(on: player)
            }
        } else if let frames {
            indexes = timeline.frameRange(start: range.lowerBound, end: range.upperBound)
            if playing, !restart, let frameIndex, indexes.contains(frameIndex) { return }
            draw(frames, from: !playing && end ? indexes.upperBound - 1 : indexes.lowerBound)
        }
    }

    private func setEnd(on player: AVPlayer) {
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: selection.upperBound, preferredTimescale: 60000)
    }

    /// An end moved behind the playhead can leave AVPlayer parked at the limit. Seek without
    /// the old limit, then restore the latest end and resume only after the seek completes.
    private func seek(to seconds: Double) {
        guard let player else { return }
        let pending = seekTarget != nil
        seekTarget = seconds
        guard !pending else { return }
        player.pause()
        player.currentItem?.forwardPlaybackEndTime = .invalid
        task = Task { [weak self] in
            while !Task.isCancelled, let target = self?.seekTarget {
                let time = CMTime(seconds: target, preferredTimescale: 60000)
                _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
                guard let self, !Task.isCancelled else { return }
                // A moving handle may already have replaced this target.
                guard self.seekTarget == target else { continue }
                self.seekTarget = nil
                self.setEnd(on: player)
                if self.playing { player.play() }
                return
            }
        }
    }

    private func draw(_ frames: AnimatedFrames, from first: Int) {
        task?.cancel()
        task = Task { [weak self] in
            var index = first
            while !Task.isCancelled {
                guard let self else { return }
                if !self.indexes.contains(index) { index = self.indexes.lowerBound }
                guard let frame = await frames.frame(at: index), !Task.isCancelled else { return }
                // A handle may have crossed this frame while it was decoding.
                guard self.indexes.contains(index) else { continue }
                self.image = frame.image.cgImage
                self.frameIndex = index
                guard self.playing else { return }
                try? await Task.sleep(for: .seconds(frame.duration))
                index += 1
            }
        }
    }
}

struct EditorMovie: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView(gravity: .resize)
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {}
}

struct MotionControls: View {
    let preview: MotionPreview
    @Binding var recipe: EditRecipe

    private var timeline: MotionTimeline { preview.timeline }
    private var range: Range<Double> { timeline.range(recipe) }

    var body: some View {
        HStack(spacing: 12) {
            GlassIconButton(title: preview.playing ? "一時停止" : "再生",
                            systemImage: preview.playing ? "pause.fill" : "play.fill", size: 44) {
                if preview.playing { preview.stop() } else { preview.play(recipe) }
            }
            .accessibilityIdentifier("editor.preview")
            VStack(spacing: 8) {
                handle(end: false)
                handle(end: true)
            }
        }
        .monospacedDigit()
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func handle(end: Bool) -> some View {
        let title: LocalizedStringKey = end ? "終了" : "開始"
        let seconds = end ? range.upperBound : range.lowerBound
        let value = Binding<Double>(get: { end ? range.upperBound : range.lowerBound }, set: { update($0, end: end) })
        return HStack(spacing: 8) {
            Text(title).frame(minWidth: 34, alignment: .leading)
            Slider(value: value, in: 0...timeline.duration)
                .accessibilityLabel(title)
                .accessibilityValue(time(seconds))
                .accessibilityIdentifier(end ? "editor.end" : "editor.start")
            Text(verbatim: time(seconds))
                .frame(minWidth: 68, alignment: .trailing)
        }
    }

    private func time(_ seconds: Double) -> String {
        let ticks = Int((seconds * 100).rounded())
        return String(format: "%d:%02d.%02d", ticks / 6000, ticks / 100 % 60, ticks % 100)
    }

    private func update(_ value: Double, end: Bool) {
        var time: Double
        if timeline.isMovie {
            let minimum = min(0.1, timeline.duration)
            time = end ? min(timeline.duration, max(range.lowerBound + minimum, value))
                       : max(0, min(range.upperBound - minimum, value))
        } else {
            let frames = timeline.frameRange(start: range.lowerBound, end: range.upperBound)
            let index = timeline.index(at: value)
            let boundary = end ? max(index, frames.lowerBound + 2) : min(index, frames.upperBound - 2)
            time = timeline.boundaries[boundary]
        }
        if end { recipe.trimEnd = time >= timeline.duration ? 0 : time }
        else { recipe.trimStart = time }
        preview.show(recipe, end: end)
    }
}
