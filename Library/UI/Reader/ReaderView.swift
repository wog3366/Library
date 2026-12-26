import Observation
import SwiftUI

/// The photos of the vertical scroll and their order, which is this screen's own: the folder keeps the
/// one it has.
@MainActor
@Observable
final class ReaderModel: Hashable {
    /// The grid it was opened from, which is told the photo shown to be there on the way back.
    let grid: FolderPhotosModel
    private(set) var photos: [PhotoRef]
    /// Nil once they were shuffled.
    private(set) var sort: PhotoSort?
    /// Rises with every change of the photos, and `arrangements` with every order chosen.
    private(set) var version = 0
    private(set) var arrangements = 0
    let startID: UUID?

    init(grid: FolderPhotosModel, sort: PhotoSort) {
        self.grid = grid
        self.sort = sort
        photos = grid.photos
        startID = grid.firstVisibleID
    }

    func arrange(by sort: PhotoSort, from library: LibraryStore) {
        self.sort = sort
        photos = library.photos(in: grid.folderID, sort: sort)
        version += 1
        arrangements += 1
    }

    /// Deals a new order every time.
    func shuffle() {
        sort = nil
        photos.shuffle()
        version += 1
        arrangements += 1
    }

    /// Photos came, went or changed. A shuffled order stays, with the new ones at its end.
    func reload(from library: LibraryStore) {
        var fresh = library.photos(in: grid.folderID, sort: sort)
        if sort == nil {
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
    @Environment(\.dismiss) private var dismiss
    @State private var chromeVisible = true

    var body: some View {
        ReaderPhotos(model: model, version: model.version, showsBar: chromeVisible,
                     onTap: { showChrome(!chromeVisible) }, onScroll: { showChrome($0) })
        .ignoresSafeArea()
        // The same without the buttons: between the photos it would flicker with every turn of the scrolling.
        .background(Color(.systemBackground), ignoresSafeAreaEdges: .all)
        .navigationTitle(library.folder(id: model.grid.folderID)?.name ?? "")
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
        // Also when it goes back to the home screen at once, where the photo grid does not notice.
        .onDisappear { app.isReading = false }
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .onChange(of: library.version) {
            model.reload(from: library)
            if model.photos.isEmpty { dismiss() }
        }
    }

    private func showChrome(_ isVisible: Bool) {
        guard isVisible != chromeVisible else { return }
        DiagLog.shared.note("C \(isVisible)")
        withAnimation(.easeInOut(duration: 0.2)) { chromeVisible = isVisible }
    }

    private var sorts: [PhotoSort] { library.folder(id: model.grid.folderID)?.photoSorts ?? PhotoSort.allCases }

    private func sortToggle(_ sort: PhotoSort) -> some View {
        Toggle(sort.title, isOn: Binding(get: { model.sort == sort },
                                         set: { _ in model.arrange(by: sort, from: library) }))
    }
}

private struct ReaderPhotos: UIViewControllerRepresentable {
    let model: ReaderModel
    let version: Int
    let showsBar: Bool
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
        controller.photos.onCurrent = { [grid = model.grid] in grid.readerPhotoID = $0 }
        return controller
    }

    func updateUIViewController(_ controller: ReaderController, context: Context) {
        controller.showBar(showsBar)
        let view = controller.photos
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
