import SwiftUI

/// Full-screen viewer drawn above the navigation stack. Opening zooms the photo out of its grid
/// cell; closing (button or swipe down) shrinks it back into the cell it now corresponds to.
struct ViewerOverlay: View {
    @Bindable var session: ViewerSession
    @Environment(AppModel.self) private var app
    @Environment(DeviceLibrary.self) private var device
    @Environment(LibraryStore.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var containerFrame: CGRect = .zero
    @State private var confirmingDelete = false
    @State private var editingPhoto: PhotoRef?
    @State private var movingPhoto: PhotoRef?

    private var backgroundColor: Color {
        session.chromeVisible ? Color(.systemBackground) : Color.black
    }

    private var chromeOpacity: Double {
        guard session.chromeVisible else { return 0 }
        return max(0, session.chromeReveal - Double(session.dragProgress) * 2.5)
    }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                ZStack {
                    backgroundColor
                        .opacity(session.backgroundOpacity * (1 - Double(session.dragProgress)))
                        .animation(.easeInOut(duration: 0.2), value: session.chromeVisible)

                    PhotoPager(
                        session: session,
                        photos: session.folder.photos,
                        version: session.folder.version,
                        currentID: session.currentID,
                        displayPixelSize: ViewerGeometry.displayPixelSize(for: proxy.size, scale: displayScale),
                        playsMedia: session.phase == .presented && editingPhoto == nil && app.slideshow == nil,
                        onPageChange: { session.currentID = $0 },
                        onTap: {
                            withAnimation(.easeInOut(duration: 0.2)) { session.chromeVisible.toggle() }
                        },
                        onTouchDown: finishOpeningEarly,
                        onDismissProgress: { session.dragProgress = $0 },
                        onDismiss: { frame, image in close(from: frame, image: image) }
                    )
                    // While opening, hidden under the moving photo but not quite transparent: UIKit
                    // passes touches through a view below 1% opacity, and a finger on the photo then
                    // ends the opening (`finishOpeningEarly`), so a swipe straight away works.
                    .opacity(session.pagerVisible ? 1 : (session.phase == .opening ? 0.02 : 0))
                    .allowsHitTesting(session.phase != .closing)
                    .accessibilityHidden(session.phase != .presented)

                    if let transition = session.transition {
                        HeroTransitionView(transition: transition) { finishTransition($0) }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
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
        .statusBarHidden(app.slideshow != nil || !session.chromeVisible)
        .persistentSystemOverlays(app.slideshow == nil && session.chromeVisible ? .automatic : .hidden)
        .accessibilityAction(.escape) { close() }
        .fullScreenCover(item: $editingPhoto) { photo in
            PhotoEditorView(photo: photo)
        }
        .sheet(item: $movingPhoto) { photo in
            MoveToFolderSheet(currentFolderID: photo.folderID, count: 1) { target in
                if photo.isOnDevice {
                    device.save([photo.id], to: target)
                } else if photo.id == session.currentID {
                    removeCurrent(movingTo: target)
                }
            }
        }
        .onChange(of: library.version) { session.folder.reload(from: library) }
        .onChange(of: session.folder.version) { keepCurrentPhotoValid() }
    }

    // MARK: - Hero transition

    /// The background behind the photo, as a UIKit colour for the hero view.
    private var backgroundUIColor: UIColor {
        guard session.chromeVisible else { return .black }
        return UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light))
    }

    /// A rectangle in global coordinates, in the viewer's own coordinates.
    private func local(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -containerFrame.minX, dy: -containerFrame.minY)
    }

    private func open() {
        guard let ref = session.current else {
            app.viewer = nil
            return
        }
        let image = ImagePipeline.shared.bestCachedImage(for: ref)
        let target = ViewerGeometry.fitRect(aspect: ref.aspectRatio(shownIn: image), in: containerFrame)
        if session.animatedOpen, !reduceMotion,
           let source = session.folder.cellFrame(for: ref.id), containerFrame.intersects(source) {
            session.transition = .init(purpose: .open, image: image,
                                       from: local(source), to: local(target), backgroundColor: backgroundUIColor,
                                       backgroundFrom: 0, backgroundTo: 1, duration: 0.42, dampingRatio: 0.86)
            withAnimation(.easeOut(duration: 0.3)) { session.chromeReveal = 1 }
        } else if session.animatedOpen {
            session.pagerVisible = true
            withAnimation(.easeOut(duration: 0.22), completionCriteria: .logicallyComplete) {
                session.backgroundOpacity = 1
                session.chromeReveal = 1
            } completion: {
                session.phase = .presented
            }
        } else {
            session.pagerVisible = true
            session.backgroundOpacity = 1
            session.chromeReveal = 1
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
        let image = image ?? session.freeze() ?? ImagePipeline.shared.bestCachedImage(for: ref)
        let start = startFrame ?? ViewerGeometry.fitRect(aspect: ref.aspectRatio(shownIn: image), in: containerFrame)
        let target = session.folder.cellFrame(for: ref.id).flatMap { frame in
            !reduceMotion && containerFrame.insetBy(dx: -40, dy: -40).intersects(frame) ? frame : nil
        }
        // The hero view takes over the photo and the background as they are on screen right now.
        let shownBackground = session.backgroundOpacity * (1 - Double(session.dragProgress))
        session.phase = .closing
        session.transition = .init(purpose: .close, image: image,
                                   from: local(start), to: target.map(local), backgroundColor: backgroundUIColor,
                                   backgroundFrom: shownBackground, backgroundTo: 0,
                                   duration: target == nil ? 0.22 : 0.36, dampingRatio: 0.92)
        session.pagerVisible = false
        session.backgroundOpacity = 0
        withAnimation(.easeOut(duration: 0.2)) { session.chromeReveal = 0 }
    }

    /// A finger on the photo while it is still opening ends the opening at once, so that a swipe
    /// straight after the tap (down to close, sideways to the next photo) acts on the photo shown.
    private func finishOpeningEarly() {
        guard session.phase == .opening else { return }
        if let transition = session.transition, transition.purpose == .open {
            finishTransition(transition.id)
        } else {
            session.pagerVisible = true
            session.backgroundOpacity = 1
            session.phase = .presented
        }
    }

    private func finishTransition(_ id: UUID) {
        guard let transition = session.transition, transition.id == id else { return }
        switch transition.purpose {
        case .open:
            session.backgroundOpacity = 1
            session.pagerVisible = true
            session.transition = nil
            session.phase = .presented
        case .close:
            app.viewer = nil
        }
    }

    // MARK: - Chrome

    private var chrome: some View {
        VStack(spacing: 12) {
            topBar
            Spacer(minLength: 0)
            if let ref = session.current, ref.kind == .video {
                VideoControls(playback: session.video, ref: ref)
                    .transition(.opacity)
            }
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .animation(.easeInOut(duration: 0.2), value: session.current?.kind)
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                GlassIconButton(title: "閉じる", systemImage: "chevron.backward") { close() }
                    .accessibilityIdentifier("viewer.close")
                Spacer(minLength: 4)
                if session.current?.canBeEdited != false {
                    // The sliders of Photos' edit button; "編集" stays as what VoiceOver reads.
                    GlassIconButton(title: "編集", systemImage: "slider.horizontal.3") { editingPhoto = session.current }
                        .accessibilityIdentifier("viewer.edit")
                }
            }
        }
    }

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 0) {
                GlassIconButton(title: "書き出す", systemImage: "square.and.arrow.up",
                                symbolLift: GlassIconButton.shareSymbolLift) { export() }
                    .accessibilityIdentifier("viewer.export")
                Spacer(minLength: 8)
                GlassButtonGroup {
                    PlainIconButton(title: "スライドショー", systemImage: "play.fill") { play(shuffle: false) }
                        .accessibilityIdentifier("viewer.play")
                    PlainIconButton(title: "シャッフル再生", systemImage: "shuffle") { play(shuffle: true) }
                        .accessibilityIdentifier("viewer.shuffle")
                }
                Spacer(minLength: 8)
                GlassButtonGroup {
                    PlainIconButton(title: "フォルダへ移動", systemImage: "folder") { movingPhoto = session.current }
                        .accessibilityIdentifier("viewer.move")
                    if session.current?.isOnDevice == true {
                        PlainIconButton(title: "非表示", systemImage: "eye.slash") { removeCurrent() }
                            .accessibilityIdentifier("viewer.hide")
                    } else {
                        PlainIconButton(title: "削除", systemImage: "trash") { confirmingDelete = true }
                            .accessibilityIdentifier("viewer.delete")
                            // Attached to the button so the dialog points at it.
                            .confirmationDialog(currentKind.deleteQuestion, isPresented: $confirmingDelete,
                                                titleVisibility: .visible) {
                                Button(currentKind.deleteButton, role: .destructive) { removeCurrent() }
                                Button("キャンセル", role: .cancel) {}
                            } message: {
                                Text("Library から完全に削除されます。この操作は取り消せません。")
                            }
                    }
                }
            }
        }
    }

    private var currentKind: MediaKind { session.current?.kind ?? .image }

    // MARK: - Actions

    private func export() {
        guard let ref = session.current else { return }
        ExportService.share([ref], library: library)
    }

    private func play(shuffle: Bool) {
        app.startSlideshow(photos: session.folder.photos, startID: session.currentID,
                           shuffle: shuffle, origin: .viewer(session.folder))
    }

    /// Deletes the photo shown, or hides it in a folder of the Photos app.
    private func removeCurrent(movingTo target: UUID? = nil) {
        let photos = session.folder.photos
        guard let index = session.folder.index(of: session.currentID) else { return }
        let removing = photos[index]
        if photos.count > 1 {
            session.currentID = index + 1 < photos.count ? photos[index + 1].id : photos[index - 1].id
        }
        if let target {
            library.movePhotos([removing.id], to: target)
        } else {
            library.deletePhotos([removing.id])
        }
        session.folder.reload(from: library)
        if session.folder.photos.isEmpty { dismissWithoutTarget() }
        else if session.folder.index(of: removing.id) != nil { session.currentID = removing.id }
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
            session.chromeReveal = 0
        } completion: {
            app.viewer = nil
        }
    }
}
