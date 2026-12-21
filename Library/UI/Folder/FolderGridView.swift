import SwiftUI

/// The photos of one folder as square thumbnails. Pinch to change between 1 and 10 columns.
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
    @State private var pinchBaseColumns: Int?
    @State private var pinchEndedAt = Date.distantPast
    @State private var showingImporter = false
    @State private var confirmingDelete = false
    @State private var showingMoveSheet = false

    init(folderID: UUID) {
        self.folderID = folderID
        _model = State(initialValue: FolderPhotosModel(folderID: folderID))
    }

    private var columns: Int { min(max(storedColumns, 1), 10) }
    private var folder: FolderSummary? { library.folder(id: folderID) }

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
            .confirmationDialog(deleteTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("\(selection.count)枚を削除", role: .destructive) { deleteSelection() }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("Library から完全に削除されます。この操作は取り消せません。")
            }
            .sheet(isPresented: $showingMoveSheet) {
                MoveToFolderSheet(currentFolderID: folderID, count: selection.count) { target in
                    moveSelection(to: target)
                }
            }
            .onAppear(perform: appeared)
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
            LazyVGrid(columns: gridColumns, spacing: FolderPhotosModel.spacing) {
                ForEach(model.photos) { ref in
                    cell(for: ref)
                }
            }
            .background {
                ScrollViewPinch(onChange: pinchChanged, onEnd: pinchEnded)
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
        selection.formIntersection(Set(model.photos.map(\.id)))
    }

    private func viewportChanged(_ frame: CGRect) {
        model.viewportFrame = frame
        if abs(frame.width - viewportWidth) > 0.5 { viewportWidth = frame.width }
    }

    private func deleteSelection() {
        library.deletePhotos(selection)
        endSelection()
    }

    private func moveSelection(to target: UUID) {
        library.movePhotos(selection, to: target)
        endSelection()
    }

    // MARK: - Cells

    private func cell(for ref: PhotoRef) -> some View {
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
            .opacity(isShownInViewer ? 0 : 1)
            .contentShape(.rect)
            .onTapGesture { tap(ref) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ref.accessibilityDescription)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selecting && isSelected ? .isSelected : [])
            .accessibilityAction(named: "列を減らす") { applyColumns(max(columns - 1, 1), keeping: ref.id, at: 0.5) }
            .accessibilityAction(named: "列を増やす") { applyColumns(min(columns + 1, 10), keeping: ref.id, at: 0.5) }
            .accessibilityIdentifier("photo.\(model.index(of: ref.id) ?? -1)")
            .id(ref.id)
    }

    private func tap(_ ref: PhotoRef) {
        // A finger lifted at the end of a pinch is not a tap.
        guard pinchBaseColumns == nil, Date.now.timeIntervalSince(pinchEndedAt) > 0.35 else { return }
        if selecting {
            if selection.contains(ref.id) { selection.remove(ref.id) } else { selection.insert(ref.id) }
        } else {
            app.openViewer(folder: model, photoID: ref.id, animated: true)
        }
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
        position.scrollTo(id: id, anchor: .center)
    }

    private func openPendingViewer() {
        guard let pending = app.pendingViewer, pending.folderID == folderID else { return }
        app.pendingViewer = nil
        model.reload(from: library)
        guard model.index(of: pending.photoID) != nil else { return }
        position.scrollTo(id: pending.photoID, anchor: .center)
        app.openViewer(folder: model, photoID: pending.photoID, animated: false)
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
                    selection = allSelected ? [] : Set(model.photos.map(\.id))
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
                Button {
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
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("選択") {
                    selection = []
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
        selection = []
    }

    private func play(shuffle: Bool) {
        app.startSlideshow(photos: model.photos, startID: nil, shuffle: shuffle, origin: .grid(model))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("写真がありません", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("写真アプリから読み込むか、Safari などの共有メニューで「Library」を選ぶと保存できます。")
        } actions: {
            Button {
                showingImporter = true
            } label: {
                Label("写真を読み込む", systemImage: "plus")
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.roundedRectangle(radius: Corner.control))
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
            .clipShape(.rect(cornerRadius: Corner.small))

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
