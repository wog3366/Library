import SwiftUI

/// Non-destructive photo editor, as in Photos. Cropping: the photo is pinched and moved under the
/// frame, the frame's corners and sides are dragged (it then grows back to fill the screen), the
/// photo is straightened, turned and mirrored. Adjusting: light and colour. The original file is
/// never changed; the edit is rendered to a separate file on "完了".
struct PhotoEditorView: View {
    let photo: PhotoRef
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case adjust
        case crop

        var id: Self { self }
        var title: String { self == .adjust ? String(localized: "調整") : String(localized: "切り取り") }
    }

    /// What the fingers started from when they came down on the photo.
    private struct PinchStart {
        let crop: CGRect
        let frame: CGRect
        let canvas: CGRect
    }

    @State private var recipe = EditRecipe()
    @State private var initialRecipe = EditRecipe()
    @State private var revertRequested = false
    @State private var source: EditSource?
    @State private var preview: EditPreview?
    @State private var motion: MotionPreview?
    @State private var loadFailed = false
    @State private var mode: Mode = .crop
    @State private var adjustment: Adjustment = .exposure
    @State private var saving = false
    @State private var confirmingDiscard = false
    @State private var errorMessage: String?
    /// While a side or corner is dragged, the photo stays where it was on screen.
    @State private var pinnedCanvas: CGRect?
    @State private var handleStart: CGRect?
    /// The handle being dragged stays even where the frame gets too short for it.
    @State private var activeHandle: CropHandle?
    /// Also goes back to false when the system takes the finger away, which `onEnded` does not report.
    @GestureState private var handleTouched = false
    @State private var pinchStart: PinchStart?
    /// The crop and angle when straightening began.
    @State private var straightenStart: (crop: CGRect, angle: Double)?
    @State private var showsGuides = false
    @State private var previewRenders = PreviewRenders()

    private var needsSave: Bool { revertRequested || recipe != initialRecipe }
    private var space: CropSpace? { source.map { recipe.cropSpace(for: $0.fullSize) } }
    /// The crop's pixel width / height to keep, or nil for a free crop.
    private var cropRatio: CGFloat? { space.flatMap { recipe.aspect.ratio(imageSize: $0.imageSize) } }

    var body: some View {
        VStack(spacing: 0) {
            // In front of the photo, which can reach under them when zoomed in or straightened.
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .zIndex(1)
            GeometryReader { proxy in
                canvas(bounds: CGRect(origin: .zero, size: proxy.size))
            }
            bottomPanel
                .padding(.bottom, 8)
                .zIndex(1)
        }
        .background(Color.black.ignoresSafeArea())
        .disabled(saving)
        .overlay {
            if saving {
                ProgressView("保存中…")
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .task { await load() }
        .onDisappear { motion?.stop() }
        .onChange(of: previewKey, initial: true) { renderPreview() }
        .onChange(of: handleTouched) { _, touched in
            if !touched { endHandleDrag() }
        }
        .alert("保存できませんでした",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// The colour preview changes with the colour values; the vignette, shown while adjusting, also
    /// with where the crop is.
    private var previewKey: PreviewKey {
        let vignette = mode == .adjust ? source.flatMap { EditRenderer.previewVignette(for: recipe, source: $0) } : nil
        return PreviewKey(color: recipe.colorValues, vignette: vignette, ready: source != nil)
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassTextButton(title: "キャンセル") {
                if needsSave { confirmingDiscard = true } else { dismiss() }
            }
            .accessibilityIdentifier("editor.cancel")
            // On iOS 26 the dialog points at the view it is attached to.
            .confirmationDialog("変更を破棄しますか？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("変更を破棄", role: .destructive) { dismiss() }
                Button("編集を続ける", role: .cancel) {}
            }
            Spacer(minLength: 0)
            if photo.hasEdit || !recipe.isIdentity {
                Button("オリジナルに戻す") {
                    withAnimation(.smooth(duration: 0.3)) {
                        recipe = EditRecipe()
                        motion?.show(recipe)
                        revertRequested = photo.hasEdit
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityIdentifier("editor.revert")
                .transition(.opacity)
            }
            Spacer(minLength: 0)
            GlassTextButton(title: "完了", prominent: true) { save() }
                .accessibilityIdentifier("editor.done")
        }
        .animation(.easeInOut(duration: 0.2), value: photo.hasEdit || !recipe.isIdentity)
    }

    // MARK: - Canvas

    @ViewBuilder
    private func canvas(bounds: CGRect) -> some View {
        if let preview, let space {
            let padding: CGFloat = mode == .crop ? 30 : 14
            let area = bounds.insetBy(dx: padding, dy: padding)
            let layout = pinnedCanvas.map { EditorLayout.make(canvas: $0, space: space, crop: recipe.crop) }
                ?? EditorLayout.make(area: area, space: space, crop: recipe.crop)
            // While adjusting only the crop shows; while cropping the rest is dimmed around it.
            let shown = mode == .crop ? bounds : layout.frame
            ZStack {
                previewImage(preview, size: layout.image.size)
                    .rotationEffect(.degrees(recipe.angle))
                    .position(x: layout.image.midX, y: layout.image.midY)
                    .mask {
                        Rectangle()
                            .frame(width: shown.width, height: shown.height)
                            .position(x: shown.midX, y: shown.midY)
                    }
                    .accessibilityLabel("編集中の写真")
                    // Larger than its area when zoomed in: clipping hides the rest but would not stop
                    // it from taking the touches meant for the buttons above and below.
                    .allowsHitTesting(false)
                if mode == .crop {
                    cropOverlay(layout: layout, bounds: bounds, area: area, space: space)
                        .transition(.opacity)
                }
            }
            .frame(width: bounds.width, height: bounds.height)
            .clipped()
        } else if loadFailed {
            ContentUnavailableView("写真を読み込めませんでした", systemImage: "exclamationmark.triangle",
                                   description: Text("元のファイルが読めないため編集できません。"))
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func previewImage(_ preview: EditPreview, size: CGSize) -> some View {
        if let player = motion?.player {
            let natural = recipe.orientedSize(of: size)
            EditorMovie(player: player)
                .frame(width: natural.width, height: natural.height)
                .rotationEffect(.degrees(Double(recipe.quarterTurns) * 90))
                .scaleEffect(x: recipe.flipped ? -1 : 1, y: 1)
                .frame(width: size.width, height: size.height)
        } else {
            let image = UIImage(cgImage: motion?.image ?? preview.image, scale: 1, orientation: recipe.imageOrientation)
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
        }
    }

    private func cropOverlay(layout: EditorLayout, bounds: CGRect, area: CGRect, space: CropSpace) -> some View {
        let frame = layout.frame
        return ZStack {
            Path { path in
                path.addRect(bounds.insetBy(dx: -2, dy: -2))
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            CropGestureLayer(onBegin: { beginPinch(layout: layout) },
                             onChange: { scale, translation, anchor in pinchChanged(scale, translation, anchor) },
                             onEnd: endPinch)
                .accessibilityHidden(true)

            ThirdsGrid()
                .stroke(Color.white.opacity(showsGuides ? 0.55 : 0), lineWidth: 0.5)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: showsGuides)

            Rectangle()
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 1)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)

            // Read by VoiceOver and the UI tests: what is kept, and smaller or larger.
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("切り取り範囲")
                .accessibilityValue("幅 \(Int((recipe.crop.width * 100).rounded()))%、高さ \(Int((recipe.crop.height * 100).rounded()))%")
                .accessibilityAction(named: "範囲を狭める") { zoomCrop(by: 1 / 0.9) }
                .accessibilityAction(named: "範囲を広げる") { zoomCrop(by: 0.9) }
                .accessibilityIdentifier("editor.crop")

            ForEach(CropHandle.allCases) { handle in
                // The sides' handles only where the frame is long enough for them beside the corners.
                let room = handle.movesLeft || handle.movesRight ? frame.height : frame.width
                if handle.isCorner || room > 120 || activeHandle == handle {
                    CropHandleMark(handle: handle)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: handle.isCorner ? 4 : 3, lineCap: .round))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .position(handle.point(in: frame))
                        .gesture(handleGesture(handle, layout: layout, area: area, space: space))
                        .accessibilityHidden(true)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: showsGuides)
    }

    // MARK: - Cropping by hand

    /// The frame stays inside `area` on screen while the photo is held still under it.
    private func handleGesture(_ handle: CropHandle, layout: EditorLayout, area: CGRect, space: CropSpace) -> some Gesture {
        // In the window's coordinates: the handle itself moves with the frame.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($handleTouched) { _, touched, _ in touched = true }
            .onChanged { value in
                if handleStart == nil {
                    handleStart = recipe.crop
                    activeHandle = handle
                    pinnedCanvas = layout.canvas
                    showsGuides = true
                }
                guard let start = handleStart, let canvas = pinnedCanvas, canvas.width > 0, canvas.height > 0 else { return }
                let delta = CGSize(width: value.translation.width / canvas.width, height: value.translation.height / canvas.height)
                let desired = space.dragged(start, handle: handle, by: delta, ratio: cropRatio)
                let onScreen = CGRect(x: (area.minX - canvas.minX) / canvas.width, y: (area.minY - canvas.minY) / canvas.height,
                                      width: area.width / canvas.width, height: area.height / canvas.height)
                recipe.crop = space.resized(from: recipe.crop, to: desired, keepingShape: cropRatio != nil, within: onScreen)
            }
            .onEnded { _ in endHandleDrag() }
    }

    private func endHandleDrag() {
        guard handleStart != nil else { return }
        handleStart = nil
        activeHandle = nil
        showsGuides = false
        // The frame grows back to fill the screen, taking the photo with it.
        withAnimation(.smooth(duration: 0.45)) { pinnedCanvas = nil }
    }

    private func beginPinch(layout: EditorLayout) {
        pinchStart = PinchStart(crop: recipe.crop, frame: layout.frame, canvas: layout.canvas)
        showsGuides = true
    }

    private func pinchChanged(_ scale: CGFloat, _ translation: CGSize, _ anchor: CGPoint) {
        guard let start = pinchStart, let space, start.frame.width > 0, start.frame.height > 0,
              start.canvas.width > 0, start.canvas.height > 0 else { return }
        let held = CGPoint(x: (anchor.x - start.frame.minX) / start.frame.width,
                           y: (anchor.y - start.frame.minY) / start.frame.height)
        let offset = CGSize(width: translation.width / start.canvas.width, height: translation.height / start.canvas.height)
        recipe.crop = space.zoomed(start.crop, scale: scale, anchor: held, offset: offset, previous: recipe.crop)
    }

    private func endPinch() {
        pinchStart = nil
        showsGuides = false
    }

    /// VoiceOver: zooms the photo in the frame (above 1 keeps less of it).
    private func zoomCrop(by scale: CGFloat) {
        guard let space else { return }
        withAnimation(.smooth(duration: 0.3)) {
            recipe.crop = space.zoomed(recipe.crop, scale: scale, anchor: CGPoint(x: 0.5, y: 0.5),
                                       offset: .zero, previous: recipe.crop)
        }
    }

    // MARK: - Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 16) {
            Group {
                if mode == .crop {
                    cropPanel
                } else if let motion, let source {
                    MotionControls(preview: motion, originalSize: source.fullSize, recipe: $recipe)
                } else {
                    adjustPanel
                }
            }
            .frame(height: 150)
            .transition(.opacity)

            Picker("編集の種類", selection: modeBinding) {
                ForEach(Mode.allCases) { mode in
                    if mode == .adjust, photo.kind != .image {
                        Text("長さとサイズ").tag(mode)
                    } else {
                        Text(mode.title).tag(mode)
                    }
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)
            .accessibilityIdentifier("editor.mode")
        }
        .padding(.horizontal, 16)
        .disabled(source == nil)
    }

    private var modeBinding: Binding<Mode> {
        Binding(get: { mode }, set: { newMode in
            withAnimation(.smooth(duration: 0.35)) { mode = newMode }
        })
    }

    private var adjustPanel: some View {
        VStack(spacing: 14) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(Adjustment.allCases) { item in
                            AdjustmentButton(item: item, value: recipe[keyPath: item.keyPath], selected: item == adjustment) {
                                withAnimation(.snappy(duration: 0.2)) { adjustment = item }
                                withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(item, anchor: .center) }
                            }
                            .id(item)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .scrollClipDisabled()
            }
            AdjustmentSlider(item: adjustment, value: adjustmentBinding(adjustment))
        }
    }

    private func adjustmentBinding(_ item: Adjustment) -> Binding<Double> {
        Binding(get: { recipe[keyPath: item.keyPath] }, set: { newValue in
            recipe[keyPath: item.keyPath] = item.snapped(newValue)
        })
    }

    private var cropPanel: some View {
        VStack(spacing: 14) {
            StraightenSlider(angle: angleBinding) { editing in
                if editing {
                    straightenStart = (crop: recipe.crop, angle: recipe.angle)
                    showsGuides = true
                } else {
                    straightenStart = nil
                    showsGuides = false
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { aspect in
                        Button(aspect.title) { choose(aspect) }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .foregroundStyle(recipe.aspect == aspect ? Color.black : Color.white)
                            .background(recipe.aspect == aspect ? Color.white : Color.clear, in: .capsule)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .accessibilityAddTraits(recipe.aspect == aspect ? .isSelected : [])
                            .accessibilityIdentifier("editor.aspect.\(aspect.rawValue)")
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()

            GlassEffectContainer(spacing: 20) {
                HStack(spacing: 20) {
                    GlassIconButton(title: "左に90度回転", systemImage: "rotate.left") {
                        withAnimation(.smooth(duration: 0.3)) { recipe.rotateCounterclockwise() }
                    }
                    .accessibilityIdentifier("editor.rotate")
                    GlassIconButton(title: "左右反転", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                        withAnimation(.smooth(duration: 0.3)) { recipe.flipHorizontally() }
                    }
                    .accessibilityIdentifier("editor.flip")
                    GlassTextButton(title: "リセット") {
                        withAnimation(.smooth(duration: 0.3)) {
                            recipe.angle = 0
                            recipe.crop = EditRecipe.fullCrop
                            recipe.aspect = .free
                        }
                    }
                    .disabled(!recipe.hasCrop && recipe.aspect == .free && !recipe.hasStraightening)
                    .accessibilityIdentifier("editor.resetCrop")
                }
            }
        }
    }

    /// Straightening turns the photo about what is in the frame; the frame shrinks only when the photo
    /// would no longer fill it, and grows back as it is turned back.
    private var angleBinding: Binding<Double> {
        Binding(get: { recipe.angle }, set: { newValue in
            guard let source else { return }
            var angle = min(max(newValue, EditRecipe.angleRange.lowerBound), EditRecipe.angleRange.upperBound)
            if abs(angle) < 0.3 { angle = 0 }
            let start = straightenStart ?? (crop: recipe.crop, angle: recipe.angle)
            let size = recipe.orientedSize(of: source.fullSize)
            let old = CropSpace(imageSize: size, angle: start.angle)
            recipe.angle = angle
            recipe.crop = CropSpace(imageSize: size, angle: angle).straightened(start.crop, from: old)
        })
    }

    private func choose(_ aspect: CropAspect) {
        guard let space else { return }
        withAnimation(.smooth(duration: 0.3)) {
            recipe.aspect = aspect
            if let ratio = aspect.ratio(imageSize: space.imageSize) {
                recipe.crop = space.largest(ratio: ratio, around: recipe.crop)
            }
        }
    }

    // MARK: - Work

    private func load() async {
        let stored = library.editRecipe(for: photo.id) ?? EditRecipe()
        recipe = stored
        initialRecipe = stored
        let url = photo.originalURL
        if photo.kind != .image {
            do {
                let (loaded, timeline) = try await MotionRenderer.source(at: url)
                guard !Task.isCancelled else { return }
                let preview = MotionPreview(url: url, timeline: timeline)
                preview.show(stored)
                motion = preview
                mode = .adjust
                source = loaded
            } catch {
                loadFailed = true
            }
            return
        }
        let loaded = await Task.detached(priority: .userInitiated) { EditRenderer.loadSource(from: url) }.value
        if let loaded {
            source = loaded
        } else {
            loadFailed = true
        }
    }

    /// Renders the colour preview, one at a time: values that change meanwhile (a slider being
    /// dragged) are rendered as soon as the render under way is done, the latest ones only.
    private func renderPreview() {
        previewRenders.pending = true
        guard !previewRenders.running, source != nil else { return }
        previewRenders.running = true
        Task { @MainActor in
            while previewRenders.pending, let source {
                previewRenders.pending = false
                let recipe = self.recipe
                let vignette = previewKey.vignette
                let rendered = await Task.detached(priority: .userInitiated) {
                    EditRenderer.renderPreview(source, recipe: recipe, vignette: vignette)
                }.value
                if let rendered { preview = rendered }
            }
            previewRenders.running = false
        }
    }

    private func save() {
        guard needsSave else {
            dismiss()
            return
        }
        guard let source else { return }
        motion?.stop()
        saving = true
        let recipe = self.recipe
        let photo = self.photo
        // Time to finish if Library is left meanwhile.
        let keepAwake = KeepAwake()
        Task { @MainActor in
            defer { keepAwake.end() }
            do {
                let saved: Bool
                if recipe.isIdentity {
                    guard let info = await MediaFile.inspect(photo.originalURL) else { throw EditRenderer.RenderError.unreadable }
                    saved = library.applyEdit(photoID: photo.id, renderedFileName: nil, recipe: nil,
                                              pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight, media: info)
                } else if let timeline = motion?.timeline {
                    let (name, info) = try await MotionRenderer.render(photo, recipe: recipe, timeline: timeline,
                                                                       originalSize: source.fullSize)
                    saved = library.applyEdit(photoID: photo.id, renderedFileName: name, recipe: recipe,
                                              pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight, media: info)
                } else {
                    let fileName = "\(photo.id.uuidString)-r\(photo.revision + 1).heic"
                    let rendered = try await Task.detached(priority: .userInitiated) {
                        try EditRenderer.renderFull(originalURL: photo.originalURL, recipe: recipe, fileName: fileName)
                    }.value
                    saved = library.applyEdit(photoID: photo.id, renderedFileName: rendered.fileName, recipe: recipe,
                                              pixelWidth: rendered.pixelWidth, pixelHeight: rendered.pixelHeight)
                }
                guard saved else { throw EditRenderer.RenderError.emptyResult }
                dismiss()
            } catch {
                saving = false
                errorMessage = String(localized: "編集を保存できませんでした。空き容量を確認して、もう一度お試しください。（\(error.localizedDescription)）")
            }
        }
    }
}

/// Whether a preview render is under way, and whether another one is wanted after it. Not observed.
@MainActor
private final class PreviewRenders {
    var running = false
    var pending = false
}

/// What the colour preview depends on (geometry is drawn without rendering again).
private struct PreviewKey: Equatable {
    let color: [Double]
    let vignette: VignettePlacement?
    let ready: Bool
}

/// The adjustments, in Photos' order, and how their values are shown (−100…100; sharpness 0…100).
enum Adjustment: CaseIterable, Identifiable, Hashable {
    case exposure
    case highlights
    case shadows
    case brightness
    case contrast
    case blackPoint
    case saturation
    case vibrance
    case warmth
    case tint
    case sharpness
    case vignette

    var id: Self { self }

    var title: String {
        switch self {
        case .exposure: return String(localized: "露出")
        case .highlights: return String(localized: "ハイライト")
        case .shadows: return String(localized: "シャドウ")
        case .brightness: return String(localized: "明るさ")
        case .contrast: return String(localized: "コントラスト")
        case .blackPoint: return String(localized: "ブラックポイント")
        case .saturation: return String(localized: "彩度")
        case .vibrance: return String(localized: "自然な彩度")
        case .warmth: return String(localized: "暖かみ")
        case .tint: return String(localized: "色合い")
        case .sharpness: return String(localized: "シャープネス")
        case .vignette: return String(localized: "ビネット")
        }
    }

    var systemImage: String {
        switch self {
        case .exposure: return "plusminus.circle"
        case .highlights: return "circle.tophalf.filled"
        case .shadows: return "circle.bottomhalf.filled"
        case .brightness: return "sun.max.fill"
        case .contrast: return "circle.lefthalf.filled"
        case .blackPoint: return "circle.fill"
        case .saturation: return "drop.fill"
        case .vibrance: return "drop.halffull"
        case .warmth: return "thermometer.medium"
        case .tint: return "eyedropper.halffull"
        case .sharpness: return "triangle.lefthalf.filled"
        case .vignette: return "smallcircle.filled.circle"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .brightness: return -0.4...0.4
        case .contrast: return 0.6...1.4
        case .saturation: return 0...2
        case .sharpness: return 0...1
        default: return -1...1
        }
    }

    var neutral: Double { self == .contrast || self == .saturation ? 1 : 0 }

    var keyPath: WritableKeyPath<EditRecipe, Double> {
        switch self {
        case .exposure: return \.exposure
        case .highlights: return \.highlights
        case .shadows: return \.shadows
        case .brightness: return \.brightness
        case .contrast: return \.contrast
        case .blackPoint: return \.blackPoint
        case .saturation: return \.saturation
        case .vibrance: return \.vibrance
        case .warmth: return \.warmth
        case .tint: return \.tint
        case .sharpness: return \.sharpness
        case .vignette: return \.vignette
        }
    }

    func displayValue(_ value: Double) -> Int {
        let span = value >= neutral ? range.upperBound - neutral : neutral - range.lowerBound
        guard span > 0 else { return 0 }
        return Int(((value - neutral) / span * 100).rounded())
    }

    /// Clamps to the range and snaps to neutral near it.
    func snapped(_ value: Double) -> Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return abs(clamped - neutral) < (range.upperBound - range.lowerBound) * 0.015 ? neutral : clamped
    }
}

private struct AdjustmentButton: View {
    let item: Adjustment
    let value: Double
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let amount = Double(item.displayValue(value)) / 100
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: abs(amount))
                        .stroke(selected ? Color.yellow : Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .scaleEffect(x: amount < 0 ? -1 : 1, y: 1)
                    Image(systemName: item.systemImage)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(selected ? Color.yellow : Color.white)
                }
                .frame(width: 52, height: 52)
                .glassEffect(selected ? .regular.interactive() : .clear.interactive(), in: .circle)
                Text(item.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
            }
            .frame(minWidth: 60)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue("\(item.displayValue(value))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("editor.tool.\(String(describing: item))")
    }
}

private struct AdjustmentSlider: View {
    let item: Adjustment
    @Binding var value: Double

    var body: some View {
        let display = item.displayValue(value)
        HStack(spacing: 12) {
            Text(display > 0 ? "+\(display)" : "\(display)")
                .font(.footnote.monospacedDigit().weight(.semibold))
                .frame(width: 40, alignment: .trailing)
            Slider(value: $value, in: item.range)
                .tint(.yellow)
                .accessibilityLabel(item.title)
                .accessibilityValue("\(display)")
                .accessibilityIdentifier("editor.slider")
            Button {
                value = item.neutral
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.footnote.weight(.bold))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .opacity(display == 0 ? 0.3 : 1)
            .disabled(display == 0)
            .accessibilityLabel("\(item.title)を元に戻す")
        }
        .foregroundStyle(.white)
        .sensoryFeedback(.selection, trigger: display == 0)
    }
}

/// Straightening: −45°…45°, 0 in the middle.
private struct StraightenSlider: View {
    @Binding var angle: Double
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        let tenths = Int((angle * 10).rounded())
        let label = tenths == 0 ? "0°" : String(format: "%+.1f°", Double(tenths) / 10)
        HStack(spacing: 12) {
            Text("傾き")
                .font(.footnote.weight(.semibold))
                .fixedSize()
                .accessibilityHidden(true)
            Slider(value: $angle, in: EditRecipe.angleRange, onEditingChanged: onEditingChanged)
                .tint(.yellow)
                .accessibilityLabel("傾き")
                .accessibilityValue(label)
                .accessibilityIdentifier("editor.straighten")
            Text(label)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
            Button {
                withAnimation(.smooth(duration: 0.3)) { angle = 0 }
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.footnote.weight(.bold))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .opacity(tenths == 0 ? 0.3 : 1)
            .disabled(tenths == 0)
            .accessibilityLabel("\(String(localized: "傾き"))を元に戻す")
        }
        .foregroundStyle(.white)
        .sensoryFeedback(.selection, trigger: tenths == 0)
    }
}
