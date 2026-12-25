import SwiftUI

/// Full-screen slideshow. Photos change on their own after the chosen interval (cross-fade);
/// swiping left/right moves and restarts the interval; touching stops it at once, and it waits
/// while the photo is pinched larger; swiping down or leaving the app ends it.
/// A tap shows the viewer's buttons (with the interval slider in place of "編集", and no back button:
/// swiping down ends) or hides them, unless they are turned off in Settings; they start hidden and
/// hide again 2 seconds after they were last used. The button of the order playing pauses; sharing
/// and deleting keep the photo on screen until they are done.
/// The photos and the swipes are `SlideshowPager`; this view adds the clock and the buttons.
struct SlideshowOverlay: View {
    @Bindable var session: SlideshowSession
    @Environment(AppModel.self) private var app
    @Environment(LibraryStore.self) private var library
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.slideshowTransition) private var transitionIndex = SlideshowTransition.defaultIndex
    @AppStorage(SettingsKeys.slideshowAutoZoom) private var autoZoom = false
    @AppStorage(SettingsKeys.slideshowZoomPortrait) private var zoomPortrait = SlideshowZoom.defaultTenths
    @AppStorage(SettingsKeys.slideshowZoomLandscape) private var zoomLandscape = SlideshowZoom.defaultTenths
    @State private var pixelSize = 2048
    @State private var confirmingDelete = false

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                SlideshowPager(session: session, preceding: session.preceding, current: session.current,
                               upcoming: session.upcoming, maxPixel: pixelSize,
                               zoomTenths: zoomTenths(for: proxy.size), reduceMotion: reduceMotion,
                               onTap: { session.toggleChrome() }, onExit: { exit() })
                    .onAppear { updatePixelSize(for: proxy.size) }
                    .onChange(of: proxy.size) { updatePixelSize(for: proxy.size) }
            }
            .ignoresSafeArea()

            if session.chromeVisible {
                chrome
                    .transition(.opacity)
            }

            #if DEBUG
            if DebugSeeder.isRequested {
                // Read by the UI tests when a swipe did not do what they expected.
                Text(session.debugGesture)
                    .font(.system(size: 2))
                    .opacity(0.05)
                    .frame(width: 4, height: 4)
                    .allowsHitTesting(false)
                    .accessibilityLabel(session.debugGesture)
                    .accessibilityIdentifier("debug.gesture")
            }
            #endif
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .accessibilityAction(.escape) { exit() }
        .task { await runClock() }
        // Paused, the screen may lock by itself.
        .onChange(of: session.isPaused, initial: true) { _, paused in
            if paused { AutoLock.enable(for: session) } else { AutoLock.disable(for: session) }
        }
        .onDisappear { AutoLock.enable(for: session) }
        .onChange(of: session.intervalIndex) {
            session.elapsed = 0
            session.scheduleChromeHide()
        }
        .onChange(of: confirmingDelete) { _, open in
            if !open { session.setHeld(false) }
        }
    }

    // MARK: - Buttons

    /// The viewer's buttons, on dark glass over the photo.
    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .environment(\.colorScheme, .dark)
    }

    private var topBar: some View {
        sliderPanel
            .frame(maxWidth: .infinity)
    }

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 16) {
            ZStack {
                HStack(spacing: 12) {
                    GlassIconButton(title: "書き出す", systemImage: "square.and.arrow.up",
                                    symbolLift: GlassIconButton.shareSymbolLift) { share() }
                        .accessibilityIdentifier("slideshow.share")
                    Spacer()
                    if session.current.isOnDevice {
                        GlassIconButton(title: "非表示", systemImage: "eye.slash") { deleteCurrent() }
                            .accessibilityIdentifier("slideshow.hide")
                    } else {
                        GlassIconButton(title: "削除", systemImage: "trash") {
                            session.setHeld(true)
                            confirmingDelete = true
                        }
                        .accessibilityIdentifier("slideshow.delete")
                        // Attached to the button so the dialog points at it.
                        .confirmationDialog(session.current.kind.deleteQuestion, isPresented: $confirmingDelete,
                                            titleVisibility: .visible) {
                            Button(session.current.kind.deleteButton, role: .destructive) { deleteCurrent() }
                            Button("キャンセル", role: .cancel) {}
                        } message: {
                            Text("Library から完全に削除されます。この操作は取り消せません。")
                        }
                    }
                }
                GlassButtonGroup {
                    playButton(shuffle: false)
                    playButton(shuffle: true)
                }
            }
        }
    }

    /// Play or shuffle; the one of the order playing is the pause button.
    private func playButton(shuffle: Bool) -> some View {
        let pauses = session.showsPause(shuffle: shuffle)
        let title: LocalizedStringKey = pauses ? "一時停止" : (shuffle ? "シャッフル再生" : "スライドショー")
        return PlainIconButton(title: title,
                               systemImage: pauses ? "pause.fill" : (shuffle ? "shuffle" : "play.fill")) {
            session.pressPlay(shuffle: shuffle)
        }
        .contentTransition(.symbolEffect(.replace))
        .accessibilityIdentifier(shuffle ? "slideshow.shuffle" : "slideshow.play")
    }

    /// Only the interval slider and the current value, on one glass capsule.
    private var sliderPanel: some View {
        HStack(spacing: 14) {
            StepSlider.interval(index: $session.intervalIndex) { editing in
                session.sliderInteracting = editing
                if !editing { session.scheduleChromeHide() }
            }
            Text(SlideshowInterval.label(at: session.intervalIndex))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 18)
        .frame(maxWidth: 480, minHeight: 48)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slideshow.interval")
    }

    /// Share of the screen "自動で写真を拡大する" fills, for the current screen orientation.
    private func zoomTenths(for size: CGSize) -> Int? {
        guard autoZoom else { return nil }
        return size.height >= size.width ? zoomPortrait : zoomLandscape
    }

    // MARK: - Advancing

    /// Moves on to the next photo, cross-fading over "切り替え時間" (0 switches at once).
    /// Swipes stay possible during the fade.
    private func autoAdvance() {
        var duration = SlideshowTransition.seconds(at: transitionIndex)
        // A fade longer than the interval would overlap the next one.
        if let interval = SlideshowInterval.seconds(at: session.intervalIndex) { duration = min(duration, interval * 0.9) }
        session.advance(fade: reduceMotion ? 0 : max(0, duration))
    }

    private func exit() {
        session.isTransitioning = true
        app.finishSlideshow(showing: session.current)
    }

    // MARK: - Sharing and deleting

    /// The photo stays while the share sheet is open; the slideshow is not paused.
    private func share() {
        session.setHeld(true)
        ExportService.share([session.current], library: library) { session.setHeld(false) }
    }

    /// Deletes the photo shown (hides it, in a folder of the Photos app) and goes on with the next one; the
    /// last photo ends the slideshow.
    private func deleteCurrent() {
        let deleting = session.current
        let wasLast = !session.removeCurrent()
        library.deletePhotos([deleting.id])
        if wasLast {
            session.isTransitioning = true
            app.finishSlideshow(showing: nil)
        }
    }

    // MARK: - Clock

    private func runClock() async {
        let clock = ContinuousClock()
        var last = clock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            let now = clock.now
            let delta = (now - last) / .seconds(1)
            last = now
            // Once the slideshow is ending, it stays on its photo.
            if app.slideshow === session, session.tick(delta) { autoAdvance() }
        }
    }

    private func updatePixelSize(for size: CGSize) {
        pixelSize = ViewerGeometry.displayPixelSize(for: size, scale: displayScale)
    }
}
