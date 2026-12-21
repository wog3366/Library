import SwiftUI

/// Full-screen slideshow. Photos change on their own after the chosen interval (cross-fade);
/// swiping left/right moves and restarts the interval; touching stops it at once, and it waits
/// while the photo is pinched larger; a tap brings the interval slider back; swiping down or
/// leaving the app ends it.
/// The photos and the swipes are `SlideshowPager`; this view adds the clock and the interval slider.
struct SlideshowOverlay: View {
    @Bindable var session: SlideshowSession
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.slideshowTransition) private var transitionIndex = SlideshowTransition.defaultIndex
    @AppStorage(SettingsKeys.slideshowAutoZoom) private var autoZoom = false
    @AppStorage(SettingsKeys.slideshowZoomPortrait) private var zoomPortrait = SlideshowZoom.defaultTenths
    @AppStorage(SettingsKeys.slideshowZoomLandscape) private var zoomLandscape = SlideshowZoom.defaultTenths
    @State private var pixelSize = 2048

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                SlideshowPager(session: session, preceding: session.preceding, current: session.current,
                               upcoming: session.upcoming, maxPixel: pixelSize,
                               zoomTenths: zoomTenths(for: proxy.size), reduceMotion: reduceMotion,
                               onTap: { session.revealSlider() }, onExit: { exit() })
                    .onAppear { updatePixelSize(for: proxy.size) }
                    .onChange(of: proxy.size) { updatePixelSize(for: proxy.size) }
            }
            .ignoresSafeArea()

            if session.sliderVisible {
                sliderPanel
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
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
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.scheduleSliderHide()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: session.intervalIndex) { session.elapsed = 0 }
    }

    /// Only the interval slider and the current value, on one glass capsule.
    private var sliderPanel: some View {
        HStack(spacing: 14) {
            StepSlider.interval(index: $session.intervalIndex, showsEndLabels: false) { editing in
                session.sliderInteracting = editing
                if !editing { session.scheduleSliderHide() }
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
        .padding(.vertical, 8)
        .frame(maxWidth: 480)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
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
