import Observation
import SwiftUI

/// The photos of the vertical scroll and their order, which is this screen's own: the folder keeps the
/// one it has.
@MainActor
@Observable
final class ReaderModel: Hashable {
    @MainActor
    enum Source {
        case folder(FolderPhotosModel)
        case preset(PresetSummary)

        var id: UUID {
            switch self {
            case .folder(let grid): grid.folderID
            case .preset(let preset): preset.id
            }
        }
    }

    let source: Source
    @ObservationIgnored weak var scrollView: ReaderScrollView?
    private(set) var photos: [PhotoRef]
    /// Nil uses each folder's own order, or a temporary shuffle.
    private(set) var sort: PhotoSort?
    private var shuffled = false
    /// Rises with every change of the photos, and `arrangements` with every order chosen.
    private(set) var version = 0
    private(set) var arrangements = 0
    let startID: UUID?

    init(grid: FolderPhotosModel, sort: PhotoSort) {
        source = .folder(grid)
        self.sort = sort
        photos = grid.photos
        startID = grid.firstVisibleID
    }

    init(preset: PresetSummary, photos: [PhotoRef]) {
        source = .preset(preset)
        sort = nil
        startID = nil
        shuffled = preset.shuffle
        self.photos = preset.shuffle ? photos.shuffled() : photos
    }

    private func fetch(from library: LibraryStore) -> [PhotoRef] {
        switch source {
        case .folder(let grid): library.photos(in: grid.folderID, sort: sort)
        case .preset(let preset): library.photos(inFolders: preset.folderIDs, sort: sort)
        }
    }

    func arrange(by sort: PhotoSort, from library: LibraryStore) {
        self.sort = sort
        shuffled = false
        photos = fetch(from: library)
        version += 1
        arrangements += 1
    }

    /// Deals a new order every time.
    func shuffle() {
        sort = nil
        shuffled = true
        photos.shuffle()
        version += 1
        arrangements += 1
    }

    /// Photos came, went or changed. A shuffled order stays, with the new ones at its end.
    func reload(from library: LibraryStore) {
        var fresh = fetch(from: library)
        if shuffled {
            let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let known = Set(photos.map(\.id))
            fresh = photos.compactMap { byID[$0.id] } + fresh.filter { !known.contains($0.id) }
        }
        guard fresh != photos else { return }
        photos = fresh
        version += 1
    }

    nonisolated static func == (a: ReaderModel, b: ReaderModel) -> Bool { a === b }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

/// "縦スクロール": the photos of a folder in one column, whole and a little apart, to scroll and zoom like a
/// page in a browser. The buttons go on the way down and come back on the way up, and at a tap; a swipe to the
/// right goes back to the grid. The order chosen here, or shuffled, lasts until then.
struct ReaderView: View {
    let model: ReaderModel
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @Environment(DeviceLibrary.self) private var device
    @State private var editing: PhotoRef?
    @State private var moving: PhotoRef?
    @State private var deleting: PhotoRef?
    @Environment(\.dismiss) private var dismiss
    @State private var chromeVisible = true
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKeys.readerPlayAll) private var playAll = false

    var body: some View {
        ReaderPhotos(model: model, version: model.version, showsBar: chromeVisible,
                     viewerID: app.viewer?.currentID,
                     playsMedia: editing == nil && app.viewer == nil && app.slideshow == nil
                         && scenePhase == .active && !AppLock.shared.isLocked,
                     playAll: playAll,
                     menu: menu, open: open,
                     onTap: { showChrome(!chromeVisible) }, onScroll: { showChrome($0) })
        .ignoresSafeArea()
        // The same without the buttons: between the photos it would flicker with every turn of the scrolling.
        .background(Color(.systemBackground), ignoresSafeAreaEdges: .all)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Section("並び順") {
                        ForEach(sorts.filter { $0 != .random }) { sortToggle($0) }
                    }
                } label: {
                    Label("並び順", systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityIdentifier("reader.sort")
                Button {
                    model.shuffle()
                } label: {
                    Label("シャッフル", systemImage: "shuffle")
                }
                .accessibilityIdentifier("reader.shuffle")
            }
        }
        .fullScreenCover(item: $editing, onDismiss: { model.reload(from: library) }) { photo in
            PhotoEditorView(photo: photo)
        }
        .sheet(item: $moving) { photo in
            MoveToFolderSheet(currentFolderID: photo.folderID, count: 1) { folder in
                if photo.isOnDevice { device.save([photo.id], to: folder) }
                else { library.movePhotos([photo.id], to: folder) }
            }
        }
        .confirmationDialog((deleting?.kind ?? .image).deleteQuestion,
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { photo in
            Button(photo.kind.deleteButton, role: .destructive) { library.deletePhotos([photo.id]) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("Library から完全に削除されます。この操作は取り消せません。")
        }
        // Also when it goes back to the home screen at once, where the photo grid does not notice.
        .onAppear { app.isReading = true }
        .onDisappear { if editing == nil { app.isReading = false } }
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .onChange(of: library.version) {
            model.reload(from: library)
            if model.photos.isEmpty { dismiss() }
        }
    }

    private func menu(_ photo: PhotoRef) -> [GridMenuItem] {
        GridMenuItem.photo(photo, library: library, onEdit: { editing = photo },
                           onShare: { ExportService.share([photo], library: library) },
                           onMove: { moving = photo }, onDelete: { deleting = photo })
    }

    private func open(_ photo: PhotoRef) {
        guard app.viewer == nil else { return }
        app.openViewer(folder: FolderPhotosModel(reader: model), photoID: photo.id, animated: false)
    }

    private func showChrome(_ isVisible: Bool) {
        guard isVisible != chromeVisible else { return }
        withAnimation(.easeInOut(duration: 0.2)) { chromeVisible = isVisible }
    }

    private var title: String {
        switch model.source {
        case .folder(let grid): library.folder(id: grid.folderID)?.name ?? ""
        case .preset(let preset): preset.name
        }
    }

    private var sorts: [PhotoSort] {
        switch model.source {
        case .folder(let grid): library.folder(id: grid.folderID)?.photoSorts ?? PhotoSort.allCases
        case .preset: PhotoSort.allCases.filter { $0 != .custom }
        }
    }

    private func sortToggle(_ sort: PhotoSort) -> some View {
        Toggle(sort.title, isOn: Binding(get: { model.sort == sort },
                                         set: { _ in model.arrange(by: sort, from: library) }))
    }
}

private struct ReaderPhotos: UIViewControllerRepresentable {
    let model: ReaderModel
    let version: Int
    let showsBar: Bool
    let viewerID: UUID?
    let playsMedia: Bool
    let playAll: Bool
    let menu: (PhotoRef) -> [GridMenuItem]
    let open: (PhotoRef) -> Void
    let onTap: () -> Void
    let onScroll: (Bool) -> Void

    final class Coordinator {
        var version: Int?
        var arrangements = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> ReaderController {
        let controller = ReaderController()
        controller.photos.accessibilityIdentifier = "reader.scroll"
        model.scrollView = controller.photos
        if case .folder(let grid) = model.source {
            controller.photos.onCurrent = { grid.readerPhotoID = $0 }
        }
        return controller
    }

    func updateUIViewController(_ controller: ReaderController, context: Context) {
        controller.showBar(showsBar)
        let view = controller.photos
        view.viewerID = viewerID
        view.playAll = playAll
        view.playsMedia = playsMedia
        view.menu = menu
        view.open = open
        view.onTap = onTap
        view.onScroll = onScroll
        let shown = context.coordinator
        guard shown.version != version else { return }
        if shown.version == nil {
            view.show(model.photos, from: model.startID ?? model.photos.first?.id)
        } else if shown.arrangements != model.arrangements {
            // Another order begins at its first photo.
            UIView.transition(with: view, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                view.show(model.photos, from: model.photos.first?.id)
                view.layoutIfNeeded()
            }
        } else {
            view.show(model.photos, from: nil)
        }
        shown.version = version
        shown.arrangements = model.arrangements
    }

    static func dismantleUIViewController(_ controller: ReaderController, coordinator: Coordinator) {
        controller.photos.close()
    }
}

/// Has the photos, and shows and hides the navigation bar over them. The bar stays where it is and only fades: taken away,
/// it would have the whole screen laid out anew while a finger moves the photos, and that was to be felt.
private final class ReaderController: UIViewController {
    let photos = ReaderScrollView()
    private weak var bar: UINavigationBar?

    override func loadView() { view = photos }

    func showBar(_ shows: Bool) {
        guard shows != photos.showsBar else { return }
        bar = navigationController?.navigationBar
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.photos.showsBar = shows
            self.bar?.alpha = shows ? 1 : 0
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Returning from the editor also restores the way the bar was before it opened.
        if !photos.showsBar { navigationController?.navigationBar.alpha = 0 }
    }

    /// The screen it goes back to has the same bar, unless the swipe is not carried through.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard !photos.showsBar, let bar else { return }
        guard let transitionCoordinator else {
            bar.alpha = 1
            return
        }
        transitionCoordinator.animate { _ in
            bar.alpha = 1
        } completion: { transition in
            if transition.isCancelled { bar.alpha = 0 }
        }
    }
}
