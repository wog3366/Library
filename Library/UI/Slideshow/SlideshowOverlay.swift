import SwiftUI

/// Full-screen slideshow. Photos change on their own after the chosen interval (cross-fade);
/// swiping left/right moves and restarts the interval; touching pauses it; swiping down ends it.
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

    private let gap: CGFloat = 24

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                let size = proxy.size
                let progress = verticalProgress(in: size)
                let zoom = zoomTenths(for: size)
                ZStack {
                    Color.black.opacity(1 - progress * 0.85)

                    ZStack {
                        if session.dragAxis == .horizontal {
                            SlideImage(ref: session.preceding, maxPixel: pixelSize, zoomTenths: zoom)
                                .offset(x: -(size.width + gap) + session.dragOffset.width)
                            SlideImage(ref: session.upcoming, maxPixel: pixelSize, zoomTenths: zoom)
                                .offset(x: size.width + gap + session.dragOffset.width)
                        }
                        SlideImage(ref: session.current, maxPixel: pixelSize, zoomTenths: zoom)
                            .id(session.current.id)
                            .transition(.opacity)
                            .offset(x: session.dragAxis == .horizontal ? session.dragOffset.width : 0,
                                    y: session.dragAxis == .vertical ? max(0, session.dragOffset.height) : 0)
                            .scaleEffect(1 - 0.25 * progress)
                    }
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .contentShape(.rect)
                    .gesture(dragGesture(in: size))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(session.current.accessibilityDescription)
                    .accessibilityHint("左右にスワイプで写真を移動、下にスワイプで終了します")
                    .accessibilityAction(named: "次の写真") { page(forward: true, width: size.width, animated: false) }
                    .accessibilityAction(named: "前の写真") { page(forward: false, width: size.width, animated: false) }
                    .accessibilityAction(named: "スライドショーを終了") { exit() }
                    .accessibilityIdentifier("slideshow.view")
                }
                .onAppear { updatePixelSize(for: size) }
                .onChange(of: size) { updatePixelSize(for: size) }
            }
            .ignoresSafeArea()

            if session.sliderVisible {
                sliderPanel
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .accessibilityAction(.escape) { exit() }
        .task { await runClock() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.scheduleSliderHide()
            prefetchNeighbours()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: session.currentIndex) { prefetchNeighbours() }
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

    // MARK: - Gestures

    private func verticalProgress(in size: CGSize) -> CGFloat {
        guard session.dragAxis == .vertical, size.height > 0 else { return 0 }
        return min(max(session.dragOffset.height / (size.height * 0.5), 0), 1)
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !session.isTouching { session.isTouching = true }
                guard !session.isTransitioning else { return }
                let translation = value.translation
                if session.dragAxis == .none {
                    if abs(translation.width) > 12, abs(translation.width) > abs(translation.height) {
                        session.dragAxis = .horizontal
                    } else if translation.height > 12, translation.height > abs(translation.width) {
                        session.dragAxis = .vertical
                    }
                }
                if session.dragAxis != .none {
                    session.dragOffset = translation
                }
            }
            .onEnded { value in
                session.isTouching = false
                guard !session.isTransitioning else { return }
                let translation = value.translation
                let predicted = value.predictedEndTranslation
                switch session.dragAxis {
                case .horizontal:
                    let threshold = size.width * 0.22
                    if translation.width < -threshold || predicted.width < -size.width * 0.5 {
                        page(forward: true, width: size.width, animated: true)
                    } else if translation.width > threshold || predicted.width > size.width * 0.5 {
                        page(forward: false, width: size.width, animated: true)
                    } else {
                        snapBack()
                    }
                case .vertical:
                    if translation.height > 140 || predicted.height > 320 {
                        exit()
                    } else {
                        snapBack()
                    }
                case .none:
                    break
                }
            }
    }

    private func snapBack() {
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
            session.dragOffset = .zero
        } completion: {
            session.dragAxis = .none
        }
    }

    /// Moves one photo forward or back after a swipe, then restarts the interval.
    private func page(forward: Bool, width: CGFloat, animated: Bool) {
        guard session.photos.count > 1 else {
            snapBack()
            return
        }
        let commit = {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if forward { session.moveForward() } else { session.moveBackward() }
                session.dragOffset = .zero
                session.dragAxis = .none
            }
            session.isTransitioning = false
        }
        guard animated, !reduceMotion else {
            commit()
            return
        }
        session.isTransitioning = true
        session.dragAxis = .horizontal
        withAnimation(.spring(duration: 0.32, bounce: 0), completionCriteria: .logicallyComplete) {
            session.dragOffset = CGSize(width: forward ? -(width + gap) : width + gap, height: 0)
        } completion: {
            commit()
        }
    }

    /// Cross-fades to the next photo over "切り替え時間" (0 switches at once).
    /// Swipes stay possible during the fade.
    private func autoAdvance() {
        var duration = SlideshowTransition.seconds(at: transitionIndex)
        // A fade longer than the interval would overlap the next one.
        if let interval = SlideshowInterval.seconds(at: session.intervalIndex) { duration = min(duration, interval * 0.9) }
        guard !reduceMotion, duration > 0 else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { session.moveForward() }
            return
        }
        withAnimation(.easeInOut(duration: duration)) {
            session.moveForward()
        }
    }

    private func exit() {
        session.isTransitioning = true
        app.finishSlideshow(showing: session.current)
    }

    // MARK: - Clock and images

    private func runClock() async {
        let clock = ContinuousClock()
        var last = clock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            let now = clock.now
            let delta = (now - last) / .seconds(1)
            last = now
            if session.tick(delta) { autoAdvance() }
        }
    }

    private func updatePixelSize(for size: CGSize) {
        pixelSize = ViewerGeometry.displayPixelSize(for: size, scale: displayScale)
        prefetchNeighbours()
    }

    private func prefetchNeighbours() {
        ImagePipeline.shared.prefetchDisplayImage(for: session.upcoming, maxPixel: pixelSize)
        ImagePipeline.shared.prefetchDisplayImage(for: session.preceding, maxPixel: pixelSize)
    }
}

/// One photo fitted to the screen. With `zoomTenths` ("自動で写真を拡大する") it is enlarged until it
/// covers that share of the screen, and the parts beyond the screen are cut off.
struct SlideImage: View {
    let ref: PhotoRef
    let maxPixel: Int
    var zoomTenths: Int?
    @State private var image: UIImage?

    init(ref: PhotoRef, maxPixel: Int, zoomTenths: Int? = nil) {
        self.ref = ref
        self.maxPixel = maxPixel
        self.zoomTenths = zoomTenths
        _image = State(initialValue: ImagePipeline.shared.bestCachedImage(for: ref))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoomScale(in: proxy.size))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
        .task(id: "\(ref.cacheKey)-\(maxPixel)") {
            let loaded = await ImagePipeline.shared.displayImage(for: ref, maxPixel: maxPixel)
            if let loaded, !Task.isCancelled { image = loaded }
        }
    }

    private func zoomScale(in size: CGSize) -> CGFloat {
        guard let zoomTenths else { return 1 }
        return SlideshowZoom.scale(imageSize: CGSize(width: ref.pixelWidth, height: ref.pixelHeight),
                                   containerSize: size, tenths: zoomTenths)
    }
}
