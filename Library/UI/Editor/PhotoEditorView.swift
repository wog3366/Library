import SwiftUI

/// Non-destructive photo editor: crop, rotate, mirror, brightness, contrast and saturation.
/// The original file is never changed; the edit is rendered to a separate file on "完了".
struct PhotoEditorView: View {
    let photo: PhotoRef
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case adjust
        case crop

        var id: Self { self }
        var title: String { self == .adjust ? "調整" : "切り取り" }
    }

    @State private var recipe = EditRecipe()
    @State private var initialRecipe = EditRecipe()
    @State private var revertRequested = false
    @State private var source: EditSource?
    @State private var preview: EditPreview?
    @State private var loadFailed = false
    @State private var mode: Mode = .adjust
    @State private var adjustment: Adjustment = .brightness
    @State private var saving = false
    @State private var confirmingDiscard = false
    @State private var errorMessage: String?

    private var needsSave: Bool { revertRequested || recipe != initialRecipe }
    private var orientedSize: CGSize? { source.map { recipe.orientedSize(of: $0.fullSize) } }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
            GeometryReader { proxy in
                canvas(bounds: CGRect(origin: .zero, size: proxy.size))
            }
            bottomPanel
                .padding(.bottom, 8)
        }
        .background(Color.black.ignoresSafeArea())
        .disabled(saving)
        .overlay {
            if saving {
                ProgressView("保存中…")
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: Corner.panel))
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .task { await load() }
        .task(id: ColorKey(recipe: recipe, ready: source != nil)) { await renderPreview() }
        .confirmationDialog("変更を破棄しますか？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("変更を破棄", role: .destructive) { dismiss() }
            Button("編集を続ける", role: .cancel) {}
        }
        .alert("保存できませんでした",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassTextButton(title: "キャンセル") {
                if needsSave { confirmingDiscard = true } else { dismiss() }
            }
            .accessibilityIdentifier("editor.cancel")
            Spacer(minLength: 0)
            if photo.hasEdit || !recipe.isIdentity {
                Button("オリジナルに戻す") {
                    withAnimation(.smooth(duration: 0.3)) {
                        recipe = EditRecipe()
                        revertRequested = photo.hasEdit
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Corner.control))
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
        if let preview, let size = orientedSize {
            let padding: CGFloat = mode == .crop ? 30 : 14
            let layout = EditorLayout.make(area: bounds.insetBy(dx: padding, dy: padding), imageSize: size,
                                           crop: recipe.crop, showingWhole: mode == .crop)
            let image = UIImage(cgImage: preview.image, scale: 1, orientation: recipe.imageOrientation)
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: layout.image.width, height: layout.image.height)
                    .position(x: layout.image.midX, y: layout.image.midY)
                    .mask(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: layout.visible.width, height: layout.visible.height)
                            .offset(x: layout.visible.minX, y: layout.visible.minY)
                    }
                    .accessibilityLabel("編集中の写真")
                if mode == .crop {
                    CropOverlay(crop: $recipe.crop, imageRect: layout.image,
                                ratio: recipe.aspect.ratio(imageSize: size), imageSize: size)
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

    // MARK: - Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 18) {
            Group {
                if mode == .adjust { adjustPanel } else { cropPanel }
            }
            .frame(height: 132)
            .transition(.opacity)

            Picker("編集の種類", selection: modeBinding) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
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
            HStack(spacing: 22) {
                ForEach(Adjustment.allCases) { item in
                    AdjustmentButton(item: item, value: recipe[keyPath: item.keyPath], selected: item == adjustment) {
                        withAnimation(.snappy(duration: 0.2)) { adjustment = item }
                    }
                }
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
        VStack(spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { aspect in
                        Button(aspect.title) { choose(aspect) }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .foregroundStyle(recipe.aspect == aspect ? Color.black : Color.white)
                            .background(recipe.aspect == aspect ? Color.white : Color.clear, in: .rect(cornerRadius: Corner.chip))
                            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Corner.chip))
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
                            recipe.crop = EditRecipe.fullCrop
                            recipe.aspect = .free
                        }
                    }
                    .disabled(!recipe.hasCrop && recipe.aspect == .free)
                    .accessibilityIdentifier("editor.resetCrop")
                }
            }
        }
    }

    private func choose(_ aspect: CropAspect) {
        guard let size = orientedSize else { return }
        withAnimation(.smooth(duration: 0.3)) {
            recipe.aspect = aspect
            recipe.crop = CropMath.fit(ratio: aspect.ratio(imageSize: size), imageSize: size, around: recipe.crop)
        }
    }

    // MARK: - Work

    private func load() async {
        let stored = library.editRecipe(for: photo.id) ?? EditRecipe()
        recipe = stored
        initialRecipe = stored
        let url = photo.originalURL
        let loaded = await Task.detached(priority: .userInitiated) { EditRenderer.loadSource(from: url) }.value
        if let loaded {
            source = loaded
        } else {
            loadFailed = true
        }
    }

    /// Re-renders the colour preview after a short pause so quick slider moves coalesce.
    private func renderPreview() async {
        guard let source else { return }
        if preview != nil {
            try? await Task.sleep(for: .milliseconds(12))
            guard !Task.isCancelled else { return }
        }
        let recipe = self.recipe
        let rendered = await Task.detached(priority: .userInitiated) {
            EditRenderer.renderPreview(source, recipe: recipe)
        }.value
        guard !Task.isCancelled, let rendered else { return }
        preview = rendered
    }

    private func save() {
        guard needsSave else {
            dismiss()
            return
        }
        saving = true
        let recipe = self.recipe
        let photo = self.photo
        Task { @MainActor in
            do {
                if recipe.isIdentity {
                    let info = await Task.detached(priority: .userInitiated) { ImageFile.inspect(photo.originalURL) }.value
                    guard let info else { throw EditRenderer.RenderError.unreadable }
                    library.applyEdit(photoID: photo.id, renderedFileName: nil, recipe: nil,
                                      pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight)
                } else {
                    let fileName = "\(photo.id.uuidString)-r\(photo.revision + 1).heic"
                    let rendered = try await Task.detached(priority: .userInitiated) {
                        try EditRenderer.renderFull(originalURL: photo.originalURL, recipe: recipe, fileName: fileName)
                    }.value
                    library.applyEdit(photoID: photo.id, renderedFileName: rendered.fileName, recipe: recipe,
                                      pixelWidth: rendered.pixelWidth, pixelHeight: rendered.pixelHeight)
                }
                dismiss()
            } catch {
                saving = false
                errorMessage = "編集を保存できませんでした。空き容量を確認して、もう一度お試しください。（\(error.localizedDescription)）"
            }
        }
    }
}

/// Changes that require a new colour preview (geometry and crop are drawn without re-rendering).
private struct ColorKey: Equatable {
    let brightness: Double
    let contrast: Double
    let saturation: Double
    let ready: Bool

    init(recipe: EditRecipe, ready: Bool) {
        brightness = recipe.brightness
        contrast = recipe.contrast
        saturation = recipe.saturation
        self.ready = ready
    }
}

/// The three colour adjustments and how their values are shown (-100…100).
enum Adjustment: CaseIterable, Identifiable {
    case brightness
    case contrast
    case saturation

    var id: Self { self }

    var title: String {
        switch self {
        case .brightness: return "明るさ"
        case .contrast: return "コントラスト"
        case .saturation: return "彩度"
        }
    }

    var systemImage: String {
        switch self {
        case .brightness: return "sun.max.fill"
        case .contrast: return "circle.lefthalf.filled"
        case .saturation: return "drop.fill"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .brightness: return -0.4...0.4
        case .contrast: return 0.6...1.4
        case .saturation: return 0...2
        }
    }

    var neutral: Double { self == .brightness ? 0 : 1 }

    var keyPath: WritableKeyPath<EditRecipe, Double> {
        switch self {
        case .brightness: return \.brightness
        case .contrast: return \.contrast
        case .saturation: return \.saturation
        }
    }

    private var halfSpan: Double { (range.upperBound - range.lowerBound) / 2 }

    func displayValue(_ value: Double) -> Int {
        Int(((value - neutral) / halfSpan * 100).rounded())
    }

    /// Clamps to the range and snaps to neutral near the middle.
    func snapped(_ value: Double) -> Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return abs(clamped - neutral) < halfSpan * 0.03 ? neutral : clamped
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
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(selected ? Color.yellow : Color.white)
                }
                // The ring stays round (it is a gauge); the glass behind it is a rounded square
                // like the other buttons.
                .padding(7)
                .frame(width: 52, height: 52)
                .glassEffect(selected ? .regular.interactive() : .clear.interactive(),
                             in: .rect(cornerRadius: Corner.control))
                Text(item.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
            }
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
