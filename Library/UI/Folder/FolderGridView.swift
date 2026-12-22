import SwiftUI

/// The photos of one folder as square thumbnails. Pinch to change between 1 and 10 columns.
/// Long-press a photo for share / move / thumbnail / delete. In selection mode a sideways swipe selects
/// a range. A long-pressed photo can be dragged (`ScrollViewGridInteractions`): with the "カスタム"
/// order it is rearranged, with the others it only follows the finger and goes back, as in Photos.
/// "写真だけを表示" hides the bars until another screen is opened; the folder's name then scrolls
/// with the photos, and tapping it brings the bars back.
/// Videos and GIFs do not move here; a mark says what they are. In an online folder photos are hidden
/// instead of deleted, moving them to a folder of Library stores them, and "＋" is an update button.
struct FolderGridView: View {
    let folderID: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(OnlineLibrary.self) private var online
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.gridColumns) private var storedColumns = 4
    @State private var model: FolderPhotosModel
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var viewportWidth: CGFloat = 0
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    /// The selected photos in the order they were selected ("最初に移動" keeps this order).
    @State private var selectionOrder: [UUID] = []
    @State private var dragSelect: DragSelectState?
    @State private var draggingID: UUID?
    /// The photo whose long-press menu is open (its cell steps aside for the lifted copy).
    @State private var menuPhotoID: UUID?
    @State private var pinchBaseColumns: Int?
    @State private var pinchEndedAt = Date.distantPast
    @State private var showingImporter = false
    @State private var confirmingDelete = false
    @State private var menuDeleteID: UUID?
    @State private var movingIDs = Set<UUID>()
    @State private var showingMoveSheet = false
    /// "写真だけを表示": no bars, only the photos (and the folder's name above them).
    @State private var chromeHidden = false

    /// A drag across the grid in selection mode: photos between `anchor` and `current` are
    /// added to (or removed from) the selection that existed when the drag began.
    private struct DragSelectState {
        /// The photo it began on: photos may come in or go meanwhile.
        let anchor: UUID
        let adding: Bool
        let base: [UUID]
        var current: Int
    }

    init(folderID: UUID) {
        self.folderID = folderID
        _model = State(initialValue: FolderPhotosModel(folderID: folderID))
    }

    private var columns: Int { min(max(storedColumns, 1), 10) }
    private var folder: FolderSummary? { library.folder(id: folderID) }
    private var isCustomOrder: Bool { folder?.photoSort == .custom }
    /// The account an online folder is read from; nil for a folder of Library.
    private var source: OnlineSource? { folder?.source }

    private var pixelSide: Int {
        let metrics = GridMetrics(columns: columns, spacing: FolderPhotosModel.spacing, width: viewportWidth)
        return max(64, Int(metrics.itemSide * displayScale))
    }

    var body: some View {
        decoratedGrid
            .navigationTitle(navigationTitle)
            .navigationSubtitle(selecting ? "" : String(localized: "\(model.photos.count)枚"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(selecting)
            .toolbar { toolbarContent }
            .toolbarVisibility(chromeHidden ? .hidden : .automatic, for: .navigationBar, .bottomBar)
            .scrollEdgeEffectHidden(chromeHidden, for: .all)
            .background { SwipeBackWhileBarHidden(active: chromeHidden) }
            .photoImporter(isPresented: $showingImporter, folderID: folderID, library: library)
            .sheet(isPresented: $showingMoveSheet) {
                MoveToFolderSheet(currentFolderID: folderID, count: movingIDs.count) { target in
                    move(movingIDs, to: target)
                }
            }
            .onAppear(perform: appeared)
            // Another screen brings the bars back: going back, or a photo opened. Under the viewer once
            // it covers the screen, so that the photo zooms out of its cell where it was, and back into
            // it where it is now.
            .onDisappear { chromeHidden = false }
            .onChange(of: app.viewer?.phase == .presented) { _, presented in
                if presented { chromeHidden = false }
            }
            .onChange(of: library.version) { libraryChanged() }
            .onChange(of: columns) { _, value in model.columns = value }
            .onChange(of: app.viewer?.currentID) { _, id in followViewer(id) }
            .onChange(of: app.pendingViewer) { openPendingViewer() }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: FolderPhotosModel.spacing), count: columns)
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if chromeHidden { header }
                photoGrid
            }
        }
        .accessibilityIdentifier("grid.scroll")
        .scrollPosition($position)
        .scrollDisabled(pinchBaseColumns != nil)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewportChanged($0) }
    }

    /// The name stays where the bar showed it, but scrolls with the photos while the bars are hidden;
    /// tapping it brings them back.
    private var header: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { chromeHidden = false }
        } label: {
            Text(navigationTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 60)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("ボタンを表示します")
        .accessibilityIdentifier("grid.header")
        .transition(.opacity)
    }

    private var photoGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: FolderPhotosModel.spacing) {
            ForEach(model.photos) { ref in
                cell(for: ref)
            }
        }
        .background {
            ScrollViewPinch(onChange: pinchChanged, onEnd: pinchEnded)
        }
        .background {
            ScrollViewDragSelect(isEnabled: selecting, onBegin: dragSelectBegan,
                                 onChange: dragSelectChanged, onEnd: { dragSelect = nil })
        }
        .background {
            ScrollViewGridInteractions(menuEnabled: !selecting,
                                       dragEnabled: !selecting,
                                       itemAt: photoHit(at:),
                                       frameOf: { model.cellFrame(for: $0) },
                                       menuItems: photoMenu,
                                       onMenuItemChange: { menuPhotoID = $0 },
                                       onReorderBegin: { draggingID = $0 },
                                       onReorderMove: reorderMoved,
                                       onReorderEnd: finishReorder)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.gridFrame = $0 }
    }

    private var decoratedGrid: some View {
        grid
            .overlay {
                if model.photos.isEmpty { emptyState }
            }
    }

    private var navigationTitle: String {
        selecting ? String(localized: "\(selection.count)枚を選択") : (folder?.name ?? "")
    }

    private var deleteTitle: String {
        String(localized: "\(selection.count)枚の写真を削除しますか？")
    }

    private func appeared() {
        model.columns = columns
        model.reload(from: library)
        openPendingViewer()
    }

    private func libraryChanged() {
        // Deleted or moved-out photos shrink away and the others close the gap.
        model.reload(from: library, removal: reduceMotion ? nil : .smooth(duration: 0.35))
        let existing = Set(model.photos.map(\.id))
        if !selection.isSubset(of: existing) {
            setSelection(selectionOrder.filter { existing.contains($0) })
        }
    }

    private func viewportChanged(_ frame: CGRect) {
        model.viewportFrame = frame
        if abs(frame.width - viewportWidth) > 0.5 { viewportWidth = frame.width }
    }

    private func deleteSelection() {
        library.deletePhotos(selection)
        endSelection()
    }

    private func move(_ ids: Set<UUID>, to target: UUID) {
        if source == nil {
            library.movePhotos(ids, to: target)
        } else {
            online.save(ids, to: target)
        }
        movingIDs = []
        if selecting { endSelection() }
    }

    // MARK: - Selection

    private func setSelection(_ ordered: [UUID]) {
        selectionOrder = ordered
        selection = Set(ordered)
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            setSelection(selectionOrder.filter { $0 != id })
        } else {
            setSelection(selectionOrder + [id])
        }
    }

    private func dragSelectBegan(at point: CGPoint) -> Bool {
        guard selecting, pinchBaseColumns == nil,
              let index = model.metrics.index(at: point, origin: model.gridFrame.origin, count: model.photos.count)
        else { return false }
        let id = model.photos[index].id
        dragSelect = DragSelectState(anchor: id, adding: !selection.contains(id), base: selectionOrder, current: index)
        applyDragSelect()
        return true
    }

    private func dragSelectChanged(at point: CGPoint) {
        guard var state = dragSelect,
              let index = model.metrics.nearestIndex(at: point, origin: model.gridFrame.origin, count: model.photos.count),
              index != state.current else { return }
        state.current = index
        dragSelect = state
        applyDragSelect()
    }

    private func applyDragSelect() {
        guard let state = dragSelect, let anchor = model.index(of: state.anchor),
              state.current < model.photos.count else { return }
        let step = state.current >= anchor ? 1 : -1
        let range = stride(from: anchor, through: state.current, by: step).map { model.photos[$0].id }
        if state.adding {
            let base = Set(state.base)
            setSelection(state.base + range.filter { !base.contains($0) })
        } else {
            let removing = Set(range)
            setSelection(state.base.filter { !removing.contains($0) })
        }
    }

    // MARK: - Cells

    private func cell(for ref: PhotoRef) -> some View {
        cellActions(cellImage(for: ref), for: ref)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    /// The thumbnail with its selection mark.
    private func cellImage(for ref: PhotoRef) -> some View {
        let isSelected = selection.contains(ref.id)
        let isShownInViewer = app.viewer?.folder === model && app.viewer?.currentID == ref.id
        let markSize = min(24, max(14, CGFloat(pixelSide) / displayScale * 0.28))
        // As in Photos: only a selected photo is marked, and it darkens a little.
        return PhotoThumbnailView(ref: ref, pixelSide: pixelSide)
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomLeading) { kindMark(for: ref) }
            .overlay {
                if selecting && isSelected { Color.black.opacity(0.25) }
            }
            .overlay(alignment: .bottomTrailing) {
                if selecting && isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: markSize, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Color.libraryAccent)
                        .background(Circle().fill(Color.white).padding(-1.5))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                }
            }
            .opacity(isShownInViewer || menuPhotoID == ref.id ? 0 : (draggingID == ref.id ? 0.35 : 1))
            .contentShape(.rect)
            .onTapGesture { tap(ref) }
    }

    /// The length of a video (a play symbol when it is not known), or "GIF", while the thumbnails are
    /// large enough for it.
    @ViewBuilder
    private func kindMark(for ref: PhotoRef) -> some View {
        let side = CGFloat(pixelSide) / displayScale
        if ref.kind != .image, side >= 52 {
            let mark = ref.kind == .animation ? Text(verbatim: "GIF")
                : (ref.duration > 0 ? Text(verbatim: MediaClock.text(ref.duration)) : Text(Image(systemName: "play.fill")))
            mark
                .font(.system(size: min(13, max(10, side * 0.13)), weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 2)
                .padding(5)
        }
    }

    /// Delete confirmation and accessibility of one cell (the menu and dragging live on the scroll view).
    private func cellActions(_ content: some View, for ref: PhotoRef) -> some View {
        let isSelected = selection.contains(ref.id)
        return content
            .confirmationDialog(ref.kind.deleteQuestion, isPresented: menuDeleteBinding(for: ref.id),
                                titleVisibility: .visible) {
                Button(ref.kind.deleteButton, role: .destructive) { library.deletePhotos([ref.id]) }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("Library から完全に削除されます。この操作は取り消せません。")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ref.accessibilityDescription)
            #if DEBUG
            // Lets UI tests follow a photo when the order changes (sample library only).
            .accessibilityValue(DebugSeeder.isRequested ? ref.id.uuidString : "")
            #endif
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selecting && isSelected ? .isSelected : [])
            .accessibilityAction(named: "列を減らす") { applyColumns(max(columns - 1, 1), keeping: ref.id, at: 0.5) }
            .accessibilityAction(named: "列を増やす") { applyColumns(min(columns + 1, 10), keeping: ref.id, at: 0.5) }
            .accessibilityActions {
                if !selecting {
                    Button("共有") { share(ref.id) }
                    Button("フォルダへ移動") { startMove(ref.id) }
                    Button("サムネイルに設定") { library.setCover(ref.id, for: folderID) }
                    if source == nil {
                        Button("削除") { menuDeleteID = ref.id }
                    } else {
                        Button("非表示") { library.deletePhotos([ref.id]) }
                    }
                }
                if isCustomOrder && !selecting {
                    Button("前に移動") { shiftPhoto(ref.id, by: -1) }
                    Button("後ろに移動") { shiftPhoto(ref.id, by: 1) }
                }
            }
            .accessibilityIdentifier("photo.\(model.index(of: ref.id) ?? -1)")
            .id(ref.id)
    }

    /// The delete confirmation from a photo's menu points at that photo.
    private func menuDeleteBinding(for id: UUID) -> Binding<Bool> {
        Binding(get: { menuDeleteID == id }, set: { if !$0 { menuDeleteID = nil } })
    }

    private func tap(_ ref: PhotoRef) {
        // A finger lifted at the end of a pinch, a long press that opened the menu or a drag is not a tap.
        guard pinchBaseColumns == nil, menuPhotoID == nil, draggingID == nil,
              Date.now.timeIntervalSince(pinchEndedAt) > 0.35 else { return }
        if selecting {
            toggleSelection(ref.id)
        } else {
            app.openViewer(folder: model, photoID: ref.id, animated: true)
        }
    }

    // MARK: - Long-press menu

    /// The photo under a point (window coordinates) for the long-press menu and dragging.
    private func photoHit(at point: CGPoint) -> GridItemHit? {
        guard pinchBaseColumns == nil, model.viewportFrame.contains(point),
              let id = model.photoID(atGlobal: point), let ref = model.photo(id: id),
              let frame = model.cellFrame(for: id) else { return nil }
        return GridItemHit(id: id, frame: frame, image: ImagePipeline.shared.thumbnailNow(for: ref, pixelSide: pixelSide))
    }

    /// The long-press menu of one photo.
    private func photoMenu(_ id: UUID) -> [GridMenuItem] {
        let remove = source == nil
            ? GridMenuItem(title: String(localized: "削除"), systemImage: "trash", isDestructive: true) { menuDeleteID = id }
            : GridMenuItem(title: String(localized: "非表示"), systemImage: "eye.slash") { library.deletePhotos([id]) }
        return [
            GridMenuItem(title: String(localized: "共有"), systemImage: "square.and.arrow.up") { share(id) },
            GridMenuItem(title: String(localized: "フォルダへ移動"), systemImage: "folder") { startMove(id) },
            GridMenuItem(title: String(localized: "サムネイルに設定"), systemImage: "pin") {
                library.setCover(id, for: folderID)
            },
            remove,
        ]
    }

    private func share(_ id: UUID) {
        guard let ref = model.photo(id: id) else { return }
        ExportService.share([ref], library: library)
    }

    private func startMove(_ id: UUID) {
        movingIDs = [id]
        showingMoveSheet = true
    }

    // MARK: - Custom order

    /// While dragging in the "カスタム" order, the photo takes the place of the photo under the finger;
    /// it is saved when let go. In the other orders nothing moves, and the photo goes back.
    private func reorderMoved(_ id: UUID, to point: CGPoint) {
        guard isCustomOrder, let from = model.index(of: id),
              let to = model.metrics.nearestIndex(at: point, origin: model.gridFrame.origin, count: model.photos.count),
              from != to else { return }
        var order = model.photos.map(\.id)
        order.remove(at: from)
        order.insert(id, at: to)
        withAnimation(.smooth(duration: 0.25)) { model.applyOrder(order) }
    }

    /// The photo was let go: keep the order shown ("カスタム").
    private func finishReorder() {
        guard draggingID != nil else { return }
        draggingID = nil
        if isCustomOrder { library.setCustomOrder(model.photos.map(\.id), in: folderID) }
    }

    /// Moves a photo to the place of another photo and keeps that order.
    private func movePhoto(_ id: UUID, onto targetID: UUID) {
        guard let from = model.index(of: id), let to = model.index(of: targetID), from != to else { return }
        var order = model.photos.map(\.id)
        order.remove(at: from)
        order.insert(id, at: to)
        withAnimation(.smooth(duration: 0.25)) { model.applyOrder(order) }
        library.setCustomOrder(order, in: folderID)
    }

    /// VoiceOver: moves a photo one place earlier or later.
    private func shiftPhoto(_ id: UUID, by offset: Int) {
        guard let index = model.index(of: id) else { return }
        let target = index + offset
        guard model.photos.indices.contains(target) else { return }
        movePhoto(id, onto: model.photos[target].id)
    }

    /// "最初に移動" / "最後に移動": the selected photos, in the order they were selected.
    private func moveSelectionToEdge(first: Bool) {
        let chosen = selectionOrder.filter { model.index(of: $0) != nil }
        guard !chosen.isEmpty else { return }
        let chosenSet = Set(chosen)
        let rest = model.photos.map(\.id).filter { !chosenSet.contains($0) }
        let order = first ? chosen + rest : rest + chosen
        withAnimation(.smooth(duration: 0.3)) {
            model.applyOrder(order)
            position.scrollTo(edge: first ? .top : .bottom)
        }
        library.setCustomOrder(order, in: folderID)
        endSelection()
    }

    // MARK: - Pinch

    /// Pinching in shows more columns, pinching out fewer (1...10); scrolling pauses meanwhile.
    private func pinchChanged(scale: CGFloat, location: CGPoint) {
        if pinchBaseColumns == nil { pinchBaseColumns = columns }
        let base = Double(pinchBaseColumns ?? columns)
        let target = min(max(Int((base / Double(max(scale, 0.05))).rounded()), 1), 10)
        guard target != columns else { return }
        changeColumns(to: target, anchor: location)
    }

    private func pinchEnded() {
        pinchBaseColumns = nil
        pinchEndedAt = .now
    }

    /// Changes the column count and keeps the photo under the fingers roughly in place.
    private func changeColumns(to target: Int, anchor: CGPoint) {
        let viewport = model.viewportFrame
        let relativeY = viewport.height > 0 ? min(max((anchor.y - viewport.minY) / viewport.height, 0), 1) : 0.5
        applyColumns(target, keeping: model.photoID(atGlobal: anchor), at: relativeY)
    }

    /// Sets the column count; `anchorID` stays at `relativeY` (0 = top, 1 = bottom of the screen).
    private func applyColumns(_ target: Int, keeping anchorID: UUID?, at relativeY: CGFloat) {
        guard target != columns else { return }
        withAnimation(.smooth(duration: 0.3)) {
            storedColumns = target
            if let anchorID {
                // Never past an edge, which leaves an empty band until the grid is touched.
                switch model.columnsAnchor(for: anchorID, columns: target, at: relativeY) {
                case .top: position.scrollTo(edge: .top)
                case .bottom: position.scrollTo(edge: .bottom)
                case .center, nil: position.scrollTo(id: anchorID, anchor: UnitPoint(x: 0.5, y: relativeY))
                }
            }
        }
        model.columns = target
    }

    // MARK: - Viewer coordination

    /// Keeps the photo shown in the viewer visible behind it, so closing zooms into the right cell.
    private func followViewer(_ id: UUID?) {
        guard let id, let viewer = app.viewer, viewer.folder === model, !model.isComfortablyVisible(id) else { return }
        reveal(id)
    }

    private func openPendingViewer() {
        guard let pending = app.pendingViewer, pending.folderID == folderID else { return }
        app.pendingViewer = nil
        chromeHidden = false
        model.reload(from: library)
        guard model.index(of: pending.photoID) != nil else { return }
        reveal(pending.photoID)
        app.openViewer(folder: model, photoID: pending.photoID, animated: false)
    }

    /// Scrolls the photo into view without scrolling past either end of the grid.
    private func reveal(_ id: UUID) {
        switch model.revealAnchor(for: id) {
        case .top: position.scrollTo(edge: .top)
        case .bottom: position.scrollTo(edge: .bottom)
        case .center: position.scrollTo(id: id, anchor: .center)
        case nil: break
        }
    }

    // MARK: - Toolbar

    private var allSelected: Bool {
        !model.photos.isEmpty && selection.count == model.photos.count
    }

    private var selectedRefs: [PhotoRef] {
        model.photos.filter { selection.contains($0.id) }
    }

    /// A menu item for an order, checked when it is the folder's. A toggle rather than a picker
    /// option, so that choosing "ランダム" again (already checked) deals a new order.
    private func sortToggle(_ sort: PhotoSort) -> some View {
        Toggle(sort.title, isOn: Binding(get: { (folder?.photoSort ?? .addedNewest) == sort },
                                         set: { _ in library.setPhotoSort(sort, for: folderID) }))
    }

    /// Whether the folder shows pictures, or videos and GIFs.
    private func kindToggle(_ title: LocalizedStringKey, systemImage: String, isOn: WritableKeyPath<ShownKinds, Bool>) -> some View {
        Toggle(isOn: Binding(
            get: { shownKinds[keyPath: isOn] },
            set: { on in
                var kinds = shownKinds
                kinds[keyPath: isOn] = on
                library.setShownKinds(images: kinds.images, videos: kinds.videos, for: folderID)
            }
        )) {
            Label(title, systemImage: systemImage)
        }
    }

    private struct ShownKinds {
        var images: Bool
        var videos: Bool
    }

    private var shownKinds: ShownKinds {
        ShownKinds(images: folder?.showsImages ?? true, videos: folder?.showsVideos ?? true)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? String(localized: "選択解除") : String(localized: "すべて選択")) {
                    setSelection(allSelected ? [] : model.photos.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("キャンセル") { endSelection() }
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    ExportService.share(selectedRefs, library: library)
                } label: {
                    Label("書き出す", systemImage: "square.and.arrow.up")
                }
                .disabled(selection.isEmpty)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItemGroup(placement: .bottomBar) {
                if isCustomOrder {
                    Button {
                        moveSelectionToEdge(first: true)
                    } label: {
                        Label("最初に移動", systemImage: "arrow.up.to.line")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("grid.moveFirst")
                    Button {
                        moveSelectionToEdge(first: false)
                    } label: {
                        Label("最後に移動", systemImage: "arrow.down.to.line")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("grid.moveLast")
                }
                Button {
                    movingIDs = selection
                    showingMoveSheet = true
                } label: {
                    Label("フォルダへ移動", systemImage: "folder")
                }
                .disabled(selection.isEmpty)
                if source == nil {
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("削除", systemImage: "trash")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("grid.delete")
                    // Attached to the button so the dialog points at it.
                    .confirmationDialog(deleteTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("\(selection.count)枚を削除", role: .destructive) { deleteSelection() }
                        Button("キャンセル", role: .cancel) {}
                    } message: {
                        Text("Library から完全に削除されます。この操作は取り消せません。")
                    }
                } else {
                    // Undone by updating the folder, so it asks nothing.
                    Button {
                        deleteSelection()
                    } label: {
                        Label("非表示", systemImage: "eye.slash")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("grid.hide")
                }
            }
        } else {
            // Two separate glass buttons, as in Photos.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("並び順") {
                        ForEach(PhotoSort.allCases) { sortToggle($0) }
                    }
                    Section("表示する種類") {
                        kindToggle("画像", systemImage: "photo", isOn: \.images)
                        kindToggle("動画・GIF", systemImage: "video", isOn: \.videos)
                    }
                } label: {
                    Label("並び順", systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityIdentifier("grid.sort")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("選択") {
                    setSelection([])
                    selecting = true
                }
                .disabled(model.photos.isEmpty)
                .accessibilityIdentifier("grid.select")
            }
            ToolbarItem(placement: .bottomBar) {
                if let source {
                    updateButton(source)
                } else {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("写真・動画を読み込む", systemImage: "plus")
                    }
                    .accessibilityIdentifier("grid.import")
                }
            }
            // The slideshow buttons in the middle, where the viewer has them.
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    play(shuffle: false)
                } label: {
                    Label("スライドショー", systemImage: "play.fill")
                }
                .disabled(model.photos.isEmpty)
                .accessibilityIdentifier("grid.play")
                Button {
                    play(shuffle: true)
                } label: {
                    Label("シャッフル再生", systemImage: "shuffle")
                }
                .disabled(model.photos.isEmpty)
                .accessibilityIdentifier("grid.shuffle")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { chromeHidden = true }
                } label: {
                    Label("写真だけを表示", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .disabled(model.photos.isEmpty)
                .accessibilityIdentifier("grid.hideChrome")
            }
        }
    }

    private func endSelection() {
        selecting = false
        dragSelect = nil
        setSelection([])
    }

    private func play(shuffle: Bool) {
        app.startSlideshow(photos: model.photos, startID: nil, shuffle: shuffle, origin: .grid(model))
    }

    /// "更新" of an online folder; it turns while the folder is updated.
    private func updateButton(_ source: OnlineSource) -> some View {
        Button {
            online.update(source)
        } label: {
            Label("更新", systemImage: "arrow.clockwise")
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: online.isUpdating(source))
        }
        .disabled(online.isUpdating(source))
        .accessibilityIdentifier("grid.update")
    }

    @ViewBuilder
    private var emptyState: some View {
        if let source, online.isUpdating(source) {
            ProgressView()
                .controlSize(.large)
        } else if let folder, folder.totalCount > 0, !(folder.showsImages && folder.showsVideos) {
            // There are some, of the kind the folder does not show.
            ContentUnavailableView {
                Label("表示する種類の写真がありません", systemImage: "line.3.horizontal.decrease")
            } actions: {
                Button("すべて表示") { library.setShownKinds(images: true, videos: true, for: folderID) }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("grid.showAll")
            }
        } else {
            ContentUnavailableView {
                Label("写真がありません", systemImage: source == nil ? "photo.on.rectangle.angled" : "cloud")
            } actions: {
                if let source {
                    Button {
                        online.update(source)
                    } label: {
                        Label("更新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.glassProminent)
                } else {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("写真・動画を読み込む", systemImage: "plus")
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
    }
}

/// Lets the user choose (or create) the folder that selected photos move to.
struct MoveToFolderSheet: View {
    let currentFolderID: UUID
    let count: Int
    let onSelect: (UUID) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @State private var naming = false
    @State private var newName = ""

    private var destinations: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest)
            .sorted(library.folders)
            .filter { $0.id != currentFolderID && $0.source == nil }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newName = ""
                        naming = true
                    } label: {
                        Label("新しいフォルダに移動", systemImage: "folder.badge.plus")
                    }
                }
                Section("移動先") {
                    ForEach(destinations) { folder in
                        Button {
                            onSelect(folder.id)
                            dismiss()
                        } label: {
                            FolderRow(folder: folder)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("\(count)枚を移動")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
            .alert("新しいフォルダ", isPresented: $naming) {
                TextField("名前", text: $newName)
                Button("作成して移動") {
                    if let id = library.createFolder(named: newName) {
                        onSelect(id)
                        dismiss()
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("フォルダの名前を入力してください。")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A compact folder row with a small cover, used in lists.
struct FolderRow: View {
    let folder: FolderSummary
    var selected: Bool? = nil
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let cover = folder.cover {
                    PhotoThumbnailView(ref: cover, pixelSide: Int(44 * displayScale))
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemFill))
                        .overlay {
                            Image(systemName: folder.emptySymbol)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(.rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .foregroundStyle(.primary)
                Text("\(folder.count)枚")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.libraryAccent : Color.secondary)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.name)、\(folder.count)枚")
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}
