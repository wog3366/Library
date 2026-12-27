import AVFoundation
import SwiftUI

/// Previews the original at the handle being dragged, or plays just the selected range.
@MainActor
@Observable
final class MotionPreview {
    let timeline: MotionTimeline
    let player: AVPlayer?
    private let frames: AnimatedFrames?
    private(set) var image: CGImage?
    private(set) var playing = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(url: URL, timeline: MotionTimeline) {
        self.timeline = timeline
        if timeline.isMovie {
            let player = AVPlayer(url: url)
            player.isMuted = true
            self.player = player
            frames = nil
        } else {
            player = nil
            frames = AnimatedFrames(url: url, maxPixel: EditRenderer.previewMaxPixel)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.pause()
        playing = false
    }

    func show(_ recipe: EditRecipe, end: Bool = false, play: Bool = false) {
        stop()
        let range = timeline.range(recipe)
        playing = play
        if let player {
            let last = max(range.lowerBound, range.upperBound - 1.0 / 30)
            let time = CMTime(seconds: end ? last : range.lowerBound, preferredTimescale: 60000)
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: range.upperBound, preferredTimescale: 60000)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            if play { player.play() }
        } else if let frames {
            let indexes = timeline.frameRange(start: range.lowerBound, end: range.upperBound)
            task = Task { [weak self] in
                for index in (end ? indexes.upperBound - 1 : indexes.lowerBound)..<indexes.upperBound {
                    guard let frame = await frames.frame(at: index), !Task.isCancelled else { return }
                    self?.image = frame.image.cgImage
                    if !play { break }
                    try? await Task.sleep(for: .seconds(frame.duration))
                    if Task.isCancelled { return }
                }
                self?.playing = false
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
    let originalSize: CGSize
    @Binding var recipe: EditRecipe

    private var timeline: MotionTimeline { preview.timeline }
    private var range: Range<Double> { timeline.range(recipe) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                GlassIconButton(title: preview.playing ? "一時停止" : "再生",
                                systemImage: preview.playing ? "pause.fill" : "play.fill", size: 44) {
                    if preview.playing { preview.stop() } else { preview.show(recipe, play: true) }
                }
                .accessibilityIdentifier("editor.preview")
                VStack(spacing: 4) {
                    handle(end: false)
                    handle(end: true)
                }
            }
            let size = timeline.outputSize(originalSize, recipe: recipe)
            HStack(spacing: 10) {
                Text("サイズ")
                Slider(value: $recipe.outputScale, in: 0.1...1, step: 0.05)
                    .accessibilityLabel("サイズ")
                    .accessibilityIdentifier("editor.size")
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "\(Int((recipe.outputScale * 100).rounded()))%")
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 84, alignment: .trailing)
            }
        }
        .monospacedDigit()
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .onDisappear { preview.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime,
                                                         object: preview.player?.currentItem)) { _ in
            if preview.player != nil { preview.stop() }
        }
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
