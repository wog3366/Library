import SwiftUI

/// Lengths of videos as "0:12" and "1:02:03".
enum MediaClock {
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, 359_999))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

extension MediaKind {
    /// The question and the button of the confirmation before a photo or video is deleted.
    var deleteQuestion: LocalizedStringKey {
        self == .video ? "この動画を削除しますか？" : "この写真を削除しますか？"
    }

    var deleteButton: LocalizedStringKey {
        self == .video ? "動画を削除" : "写真を削除"
    }
}

/// Play, the position and the sound of the video shown, on one glass capsule above the viewer's buttons.
struct VideoControls: View {
    let playback: VideoPlayback
    let ref: PhotoRef
    /// The spinner in place of the play button, only when waiting takes a moment.
    @State private var showsWaiting = false

    /// The video is the one playing (while it is swiped into view, another one still is).
    private var isCurrent: Bool { playback.photoID == ref.id }
    private var time: Double { isCurrent ? playback.time : 0 }
    private var duration: Double { isCurrent && playback.duration > 0 ? playback.duration : ref.duration }
    private var length: Double { max(duration, 0.1) }

    var body: some View {
        HStack(spacing: 6) {
            if isCurrent && playback.hasFailed {
                Text("再生できませんでした")
                    .font(.footnote.weight(.semibold))
                    .padding(.leading, 14)
                PlainIconButton(title: "もう一度試す", systemImage: "arrow.clockwise", size: 44) { playback.retry() }
                    .accessibilityIdentifier("video.retry")
            } else {
                controls
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 48)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 520)
        .task(id: isCurrent && playback.isWaiting) {
            showsWaiting = false
            guard isCurrent, playback.isWaiting else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { showsWaiting = true }
        }
    }

    @ViewBuilder
    private var controls: some View {
        let isPlaying = !isCurrent || playback.isPlaying
        PlainIconButton(title: isPlaying ? "一時停止" : "再生", systemImage: isPlaying ? "pause.fill" : "play.fill", size: 44) {
            playback.togglePlay()
        }
        .contentTransition(.symbolEffect(.replace))
        .opacity(showsWaiting ? 0 : 1)
        .overlay {
            if showsWaiting { ProgressView().allowsHitTesting(false) }
        }
        .accessibilityIdentifier("video.play")
        label(time)
            .accessibilityIdentifier("video.time")
        Slider(value: Binding(get: { min(time, length) }, set: { playback.scrub(to: $0) }), in: 0...length) { editing in
            if !editing { playback.endScrub() }
        }
        .accessibilityLabel("再生位置")
        .accessibilityValue(MediaClock.text(time))
        .accessibilityIdentifier("video.position")
        label(duration)
        PlainIconButton(title: playback.isMuted ? "音を出す" : "消音",
                        systemImage: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", size: 44) {
            playback.toggleSound()
        }
        .contentTransition(.symbolEffect(.replace))
        .disabled(isCurrent && !playback.hasSound)
        .accessibilityIdentifier("video.sound")
    }

    private func label(_ seconds: Double) -> some View {
        Text(MediaClock.text(seconds))
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }
}
