import SwiftUI
import UniformTypeIdentifiers

/// The photos of one folder as square thumbnails. Pinch to change between 1 and 10 columns.
/// Long-press a photo for share / move / delete. In selection mode a sideways swipe selects a range.
/// With the "カスタム" order, a photo is rearranged by long-pressing and dragging it.
struct FolderGridView: View {
    let folderID: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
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
    @State private var pinchBaseColumns: Int?
    @State private var pinchEndedAt = Date.distantPast
    @State private var showingImporter = false
    @State private var confirmingDelete = false
    @State private var menuDeleteID: UUID?
    @State private var movingIDs = Set<UUID>()
    @State private var showingMoveSheet = false

    /// A drag across the grid in selection mode: photos between `anchor` and `current` are
    /// added to (or removed from) the selection that existed when the drag began.
    private struct DragSelectState {
        let anchor: Int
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

    private var pixelSide: Int {
        let metrics = GridMetrics(columns: columns, spacing: FolderPhotosModel.spacing, width: viewportWidth)
        return max(64, Int(metrics.itemSide * displayScale))
    }

    var body: some View {
        decoratedGrid
            .navigationTitle(navigationTitle)
            .navigationSubtitle(selecting ? "" : "\(model.photos.count)枚")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(selecting)
            .toolbar { toolbarContent }
            .photoImporter(isPresented: $showingImporter, folderID: folderID, library: library)
            .sheet(isPresented: $showingMoveSheet) {
                MoveToFolderSheet(currentFolderID: folderID, count: movingIDs.count) { target in
                    move(movingIDs, to: target)
                }
            }
            .onAppear(perform: appeared)
            .onChange(of: library.version) { libraryChanged() }
            .onChange(of: columns) { _, value in model.columns = value }
            .onChange(of: app.viewer?.currentID) { _, id in followViewer(id) }
            .onChange(of: app.pendingViewer) { openPendingViewer() }
            .onChange(of: isCustomOrder) { draggingID = nil }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: FolderPhotosModel.spacing), count: columns)
    }

    private var grid: some View {
        ScrollView {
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
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.gridFrame = $0 }
        }
        .accessibilityIdentifier("grid.scroll")
        .scrollPosition($position)
        .scrollDisabled(pinchBaseColumns != nil)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewportChanged($0) }
    }

    private var decoratedGrid: some View {
        grid
            .overlay {
                if model.photos.isEmpty { emptyState }
            }
            // A photo dropped between cells still ends the rearranging.
            .onDrop(of: [.plainText], delegate: ReorderDropDelegate(targetID: nil, draggingID: $draggingID,
                                                                    move: movePhoto, finish: finishReorder))
    }

    private var navigationTitle: String {
        selecting ? "\(selection.count)枚を選択" : (folder?.name ?? "")
    }

    private var deleteTitle: String {
        "\(selection.count)枚の写真を削除しますか？"
    }

    private func appeared() {
        model.columns = columns
        model.reload(from: library)
        openPendingViewer()
    }

    private func libraryChanged() {
        model.reload(from: library)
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
        library.movePhotos(ids, to: target)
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
        dragSelect = DragSelectState(anchor: index, adding: !selection.contains(id), base: selectionOrder, current: index)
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
        guard let state = dragSelect, state.anchor < model.photos.count, state.current < model.photos.count else { return }
        let step = state.current >= state.anchor ? 1 : -1
        let range = stride(from: state.anchor, through: state.current, by: step).map { model.photos[$0].id }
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
    }

    /// The thumbnail with its selection mark.
    private func cellImage(for ref: PhotoRef) -> some View {
        let isSelected = selection.contains(ref.id)
        let isShownInViewer = app.viewer?.folder === model && app.viewer?.currentID == ref.id
        let markSize = min(24, max(14, CGFloat(pixelSide) / displayScale * 0.28))
        return PhotoThumbnailView(ref: ref, pixelSide: pixelSide)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if selecting && isSelected { Color.white.opacity(0.2) }
            }
            .overlay(alignment: .bottomTrailing) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: markSize, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, isSelected ? Color.libraryAccent : Color.black.opacity(0.2))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(4)
                }
            }
            .opacity(isShownInViewer ? 0 : (draggingID == ref.id ? 0.35 : 1))
            .contentShape(.rect)
            .onTapGesture { tap(ref) }
    }

    /// Menu, rearranging, delete confirmation and accessibility of one cell.
    private func cellActions(_ content: some View, for ref: PhotoRef) -> some View {
        let isSelected = selection.contains(ref.id)
        return content
            .modifier(PhotoMenuModifier(enabled: !selecting,
                                        onShare: { ExportService.share([ref]) },
                                        onMove: {
                                            movingIDs = [ref.id]
                                            showingMoveSheet = true
                                        },
                                        onDelete: { menuDeleteID = ref.id }))
            .modifier(ReorderModifier(enabled: isCustomOrder && !selecting, id: ref.id, draggingID: $draggingID,
                                      move: movePhoto, finish: finishReorder))
            .confirmationDialog("この写真を削除しますか？", isPresented: menuDeleteBinding(for: ref.id),
                                titleVisibility: .visible) {
                Button("写真を削除", role: .destructive) { library.deletePhotos([ref.id]) }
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
        draggingID = nil
        // A finger lifted at the end of a pinch is not a tap.
        guard pinchBaseColumns == nil, Date.now.timeIntervalSince(pinchEndedAt) > 0.35 else { return }
        if selecting {
            toggleSelection(ref.id)
        } else {
            app.openViewer(folder: model, photoID: ref.id, animated: true)
        }
    }

    // MARK: - Custom order

    /// Moves the dragged photo to the place of the photo under the finger, and keeps that order.
    private func movePhoto(_ id: UUID, onto targetID: UUID) {
        guard let from = model.index(of: id), let to = model.index(of: targetID), from != to else { return }
        var order = model.photos.map(\.id)
        order.remove(at: from)
        order.insert(id, at: to)
        withAnimation(.smooth(duration: 0.25)) { model.applyOrder(order) }
        library.setCustomOrder(order, in: folderID)
    }

    private func finishReorder() {
        draggingID = nil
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
                position.scrollTo(id: anchorID, anchor: UnitPoint(x: 0.5, y: relativeY))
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

    private var sortBinding: Binding<PhotoSort> {
        Binding(get: { folder?.photoSort ?? .addedNewest },
                set: { library.setPhotoSort($0, for: folderID) })
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "選択解除" : "すべて選択") {
                    setSelection(allSelected ? [] : model.photos.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("キャンセル") { endSelection() }
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    ExportService.share(selectedRefs)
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
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("並び順", selection: sortBinding) {
                        ForEach(PhotoSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                } label: {
                    Label("並び順", systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("grid.sort")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("選択") {
                    setSelection([])
                    draggingID = nil
                    selecting = true
                }
                .disabled(model.photos.isEmpty)
                .accessibilityIdentifier("grid.select")
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    showingImporter = true
                } label: {
                    Label("写真を読み込む", systemImage: "plus")
                }
                .accessibilityIdentifier("grid.import")
            }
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

    private var emptyState: some View {
        ContentUnavailableView {
            Label("写真がありません", systemImage: "photo.on.rectangle.angled")
        } actions: {
            Button {
                showingImporter = true
            } label: {
                Label("写真を読み込む", systemImage: "plus")
            }
            .buttonStyle(.glassProminent)
        }
    }
}

/// Share / move / delete on a long press (not in selection mode).
private struct PhotoMenuModifier: ViewModifier {
    let enabled: Bool
    let onShare: () -> Void
    let onMove: () -> Void
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button(action: onShare) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                Button(action: onMove) {
                    Label("フォルダへ移動", systemImage: "folder")
                }
                Button(role: .destructive, action: onDelete) {
                    Label("削除", systemImage: "trash")
                }
            }
        } else {
            content
        }
    }
}

/// Long-press and drag to rearrange (the "カスタム" order only).
private struct ReorderModifier: ViewModifier {
    let enabled: Bool
    let id: UUID
    @Binding var draggingID: UUID?
    let move: (UUID, UUID) -> Void
    let finish: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .onDrag {
                    draggingID = id
                    return PhotoDragItem.provider(for: id)
                }
                .onDrop(of: [.plainText], delegate: ReorderDropDelegate(targetID: id, draggingID: $draggingID,
                                                                        move: move, finish: finish))
        } else {
            content
        }
    }
}

/// While a photo is dragged over another, it takes that photo's place; dropping ends the drag.
private struct ReorderDropDelegate: DropDelegate {
    let targetID: UUID?
    @Binding var draggingID: UUID?
    let move: (UUID, UUID) -> Void
    let finish: () -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil
    }

    func dropEntered(info: DropInfo) {
        guard let draggingID, let targetID, draggingID != targetID else { return }
        move(draggingID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        let handled = draggingID != nil
        finish()
        return handled
    }
}

/// What a dragged photo carries while being rearranged: only its ID, and only inside Library.
private enum PhotoDragItem {
    static func provider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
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
            .filter { $0.id != currentFolderID }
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
                            Image(systemName: folder.isInbox ? "tray" : "photo.on.rectangle.angled")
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
