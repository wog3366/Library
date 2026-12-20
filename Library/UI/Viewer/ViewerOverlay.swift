import SwiftUI

/// Full-screen viewer drawn above the navigation stack. Opening zooms the photo out of its grid
/// cell; closing (button or swipe down) shrinks it back into the cell it now corresponds to.
struct ViewerOverlay: View {
    @Bindable var session: ViewerSession
    @Environment(AppModel.self) private var app
    @Environment(LibraryStore.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var containerFrame: CGRect = .zero
    @State private var confirmingDelete = false
    @State private var showingImporter = false
    @State private var editingPhoto: PhotoRef?

    private var backgroundColor: Color {
        session.chromeVisible ? Color(.systemBackground) : Color.black
    }

    private var chromeOpacity: Double {
        guard session.phase != .closing, session.chromeVisible else { return 0 }
        let base = session.phase == .presented ? 1.0 : session.backgroundOpacity
        return max(0, base - Double(session.dragProgress) * 2.5)
    }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                ZStack {
                    backgroundColor
                        .opacity(session.backgroundOpacity * (1 - Double(session.dragProgress)))
                        .animation(.easeInOut(duration: 0.2), value: session.chromeVisible)

                    PhotoPager(
                        photos: session.folder.photos,
                        version: session.folder.version,
                        currentID: session.currentID,
                        displayPixelSize: ViewerGeometry.displayPixelSize(for: proxy.size, scale: displayScale),
                        onPageChange: { session.currentID = $0 },
                        onTap: {
                            withAnimation(.easeInOut(duration: 0.2)) { session.chromeVisible.toggle() }
                        },
                        onDismissProgress: { session.dragProgress = $0 },
                        onDismiss: { frame, image in close(from: frame, image: image) }
                    )
                    .opacity(session.pagerVisible ? 1 : 0)
                    .allowsHitTesting(session.phase == .presented)
                    .accessibilityHidden(session.phase != .presented)

                    if let hero = session.hero {
                        heroView(hero)
                    }
                }
                .onAppear {
                    containerFrame = proxy.frame(in: .global)
                    open()
                }
                .onChange(of: proxy.size) {
                    containerFrame = proxy.frame(in: .global)
                }
            }
            .ignoresSafeArea()

            chrome
                .opacity(chromeOpacity)
                .allowsHitTesting(session.phase == .presented && session.chromeVisible)
        }
        .statusBarHidden(app.slideshow != nil || !session.chromeVisible || session.phase != .presented)
        .persistentSystemOverlays(app.slideshow == nil && session.chromeVisible ? .automatic : .hidden)
        .accessibilityAction(.escape) { close() }
        .confirmationDialog("この写真を削除しますか？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("写真を削除", role: .destructive) { deleteCurrent() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("Library から完全に削除されます。この操作は取り消せません。")
        }
        .photoImporter(isPresented: $showingImporter, folderID: session.folder.folderID, library: library)
        .fullScreenCover(item: $editingPhoto) { photo in
            PhotoEditorView(photo: photo)
        }
        .onChange(of: session.folder.version) { keepCurrentPhotoValid() }
    }

    // MARK: - Hero transition

    private func heroView(_ hero: ViewerSession.Hero) -> some View {
        let frame = hero.frame.offsetBy(dx: -containerFrame.minX, dy: -containerFrame.minY)
        return Group {
            if let image = hero.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(Color(.secondarySystemFill))
            }
        }
        .frame(width: max(frame.width, 1), height: max(frame.height, 1))
        .clipped()
        .position(x: frame.midX, y: frame.midY)
        .opacity(hero.opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func open() {
        guard let ref = session.current else {
            app.viewer = nil
            return
        }
        let target = ViewerGeometry.fitRect(aspect: ref.aspectRatio, in: containerFrame)
        if session.animatedOpen, !reduceMotion,
           let source = session.folder.cellFrame(for: ref.id), containerFrame.intersects(source) {
            session.hero = .init(ref: ref, image: ImagePipeline.shared.bestCachedImage(for: ref), frame: source)
            withAnimation(.spring(duration: 0.42, bounce: 0.12), completionCriteria: .logicallyComplete) {
                session.hero?.frame = target
                session.backgroundOpacity = 1
            } completion: {
                session.pagerVisible = true
                session.hero = nil
                session.phase = .presented
            }
        } else if session.animatedOpen {
            session.pagerVisible = true
            withAnimation(.easeOut(duration: 0.22), completionCriteria: .logicallyComplete) {
                session.backgroundOpacity = 1
            } completion: {
                session.phase = .presented
            }
        } else {
            session.pagerVisible = true
            session.backgroundOpacity = 1
            session.phase = .presented
        }
    }

    /// Closes the viewer. `startFrame` is where the photo currently is on screen (after a drag).
    private func close(from startFrame: CGRect? = nil, image: UIImage? = nil) {
        guard session.phase == .presented else { return }
        guard let ref = session.current else {
            app.viewer = nil
            return
        }
        session.phase = .closing
        let start = startFrame ?? ViewerGeometry.fitRect(aspect: ref.aspectRatio, in: containerFrame)
        session.hero = .init(ref: ref, image: image ?? ImagePipeline.shared.bestCachedImage(for: ref), frame: start)
        session.pagerVisible = false
        let target = session.folder.cellFrame(for: ref.id)
        if let target, !reduceMotion, containerFrame.insetBy(dx: -40, dy: -40).intersects(target) {
            withAnimation(.spring(duration: 0.36, bounce: 0.06), completionCriteria: .logicallyComplete) {
                session.hero?.frame = target
                session.backgroundOpacity = 0
                session.dragProgress = 0
            } completion: {
                app.viewer = nil
            }
        } else {
            withAnimation(.easeOut(duration: 0.22), completionCriteria: .logicallyComplete) {
                session.hero?.opacity = 0
                session.backgroundOpacity = 0
                session.dragProgress = 0
            } completion: {
                app.viewer = nil
            }
        }
    }

    // MARK: - Chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                GlassIconButton(title: "閉じる", systemImage: "chevron.backward") { close() }
                    .accessibilityIdentifier("viewer.close")
                Spacer(minLength: 4)
                if let ref = session.current {
                    VStack(spacing: 1) {
                        Text(ref.takenAt.formatted(date: .long, time: .omitted))
                            .font(.subheadline.weight(.semibold))
                        Text(ref.takenAt.formatted(date: .omitted, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 4)
                GlassTextButton(title: "編集") { editingPhoto = session.current }
                    .accessibilityIdentifier("viewer.edit")
            }
        }
    }

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 16) {
            ZStack {
                HStack(spacing: 12) {
                    GlassButtonGroup {
                        PlainIconButton(title: "書き出す", systemImage: "square.and.arrow.up") { export() }
                            .accessibilityIdentifier("viewer.export")
                        PlainIconButton(title: "写真を読み込む", systemImage: "plus") { showingImporter = true }
                            .accessibilityIdentifier("viewer.import")
                    }
                    Spacer()
                    GlassIconButton(title: "削除", systemImage: "trash") { confirmingDelete = true }
                        .accessibilityIdentifier("viewer.delete")
                }
                GlassButtonGroup {
                    PlainIconButton(title: "スライドショー", systemImage: "play.fill") { play(shuffle: false) }
                        .accessibilityIdentifier("viewer.play")
                    PlainIconButton(title: "シャッフル再生", systemImage: "shuffle") { play(shuffle: true) }
                        .accessibilityIdentifier("viewer.shuffle")
                }
            }
        }
    }

    // MARK: - Actions

    private func export() {
        guard let ref = session.current else { return }
        ExportService.share([ref])
    }

    private func play(shuffle: Bool) {
        app.startSlideshow(photos: session.folder.photos, startID: session.currentID,
                           shuffle: shuffle, origin: .viewer(session.folder))
    }

    private func deleteCurrent() {
        let photos = session.folder.photos
        guard let index = session.folder.index(of: session.currentID) else { return }
        let deletingID = session.currentID
        if photos.count > 1 {
            session.currentID = index + 1 < photos.count ? photos[index + 1].id : photos[index - 1].id
        }
        library.deletePhotos([deletingID])
        session.folder.reload(from: library)
        if photos.count <= 1 { dismissWithoutTarget() }
    }

    /// After the folder changes (delete, move, re-sort), keep showing a photo that still exists.
    private func keepCurrentPhotoValid() {
        guard session.phase == .presented, session.current == nil else { return }
        if let first = session.folder.photos.first {
            session.currentID = first.id
        } else {
            dismissWithoutTarget()
        }
    }

    private func dismissWithoutTarget() {
        session.phase = .closing
        session.pagerVisible = false
        withAnimation(.easeOut(duration: 0.2), completionCriteria: .logicallyComplete) {
            session.backgroundOpacity = 0
        } completion: {
            app.viewer = nil
        }
    }
}
