import SwiftUI
import UIKit

/// The start screen: custom slideshow buttons on top, then every folder as a square tile.
/// Pinch to change between 2 and 6 columns. A long press opens a folder's menu; moving the finger
/// then (or after a short press) drags the folder to another place, and the folder order becomes
/// "カスタム" (`ScrollViewGridInteractions`, as in the photo grid).
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(DeviceLibrary.self) private var device
    @Environment(AppModel.self) private var app
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @AppStorage(SettingsKeys.homeColumns) private var storedColumns = 4
    @State private var showingSettings = false
    @State private var reader: ReaderModel?
    @State private var nameAlert: NameAlert?
    @State private var nameText = ""
    @State private var deletingFolder: FolderSummary?
    @State private var coverPickerFolder: FolderSummary?
    @State private var pinchBaseColumns: Int?
    @State private var pinchEndedAt = Date.distantPast
    @State private var menuFolderID: UUID?
    @State private var draggingFolderID: UUID?
    /// The order shown while a folder is dragged; saved when it is let go.
    @State private var dragOrder: [UUID]?
    @State private var tileFrames = FolderTileFrames()
    @Environment(\.displayScale) private var displayScale

    private static let columnRange = 2...6

    private enum NameAlert: Equatable {
        case create
        case rename(UUID)
    }

    private var allSortedFolders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders)
    }

    /// The folders on screen, in their order: an empty "未分類" is not shown.
    private var sortedFolders: [FolderSummary] {
        allSortedFolders.filter(\.isShownOnHome)
    }

    private func orderKeepingHidden(_ shown: [UUID]) -> [UUID] {
        FolderSummary.homeOrder(shown, keepingHiddenOf: allSortedFolders)
    }

    /// The folders in the order on screen: while one is dragged, the order it is being dragged into.
    private var displayedFolders: [FolderSummary] {
        let sorted = sortedFolders
        guard let dragOrder else { return sorted }
        let byID = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
        let shown = Set(dragOrder)
        return dragOrder.compactMap { byID[$0] } + sorted.filter { !shown.contains($0.id) }
    }

    private var columns: Int { min(max(storedColumns, Self.columnRange.lowerBound), Self.columnRange.upperBound) }
    private var columnSpacing: CGFloat { columns >= 4 ? 10 : 16 }
    private var rowSpacing: CGFloat { columns >= 4 ? 14 : 22 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PresetBar(presets: library.presets,
                          onSettings: { showingSettings = true },
                          onPlay: play)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: columnSpacing), count: columns),
                          alignment: .leading, spacing: rowSpacing) {
                    ForEach(Array(displayedFolders.enumerated()), id: \.element.id) { place, folder in
                        Button {
                            open(folder)
                        } label: {
                            FolderTile(folder: folder, columns: columns, coverHidden: menuFolderID == folder.id,
                                       isUpdating: folder.source.map { device.isUpdating($0) } ?? false) {
                                tileFrames.covers[folder.id] = $0
                            }
                        }
                        .buttonStyle(.plain)
                        .opacity(draggingFolderID == folder.id ? 0.35 : 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            tileFrames.tiles[folder.id] = $0
                            tileFrames.places[place] = (folder.id, $0)
                        }
                        // Hidden, not forgotten: coming back from a folder reports no new frame when the
                        // tile has not moved, and a long press must still find it.
                        .onAppear { tileFrames.show(folder.id) }
                        .onDisappear { tileFrames.hide(folder.id) }
                        .confirmationDialog("「\(folder.name)」を削除しますか？",
                                            isPresented: deleteBinding(for: folder),
                                            titleVisibility: .visible) {
                            Button(folder.totalCount > 0 ? String(localized: "フォルダと\(folder.totalCount)枚の写真を削除") : String(localized: "フォルダを削除"),
                                   role: .destructive) {
                                library.deleteFolder(folder.id)
                            }
                            Button("キャンセル", role: .cancel) {}
                        } message: {
                            Text("フォルダ内の写真も Library から削除されます。この操作は取り消せません。")
                        }
                        .accessibilityAction(named: "列を減らす") { setColumns(columns - 1) }
                        .accessibilityAction(named: "列を増やす") { setColumns(columns + 1) }
                        .accessibilityActions {
                            ForEach(folderMenuItems(folder.id), id: \.title) { item in
                                Button(item.title, action: item.action)
                            }
                            Button("前に移動") { shiftFolder(folder.id, by: -1) }
                            Button("後ろに移動") { shiftFolder(folder.id, by: 1) }
                        }
                        .accessibilityIdentifier("folder.\(folder.name)")
                    }
                }
                .padding(.horizontal, 16)
                .background {
                    ScrollViewPinch(onChange: pinchChanged, onEnd: pinchEnded)
                }
                .background {
                    ScrollViewGridInteractions(menuEnabled: true,
                                               dragEnabled: true,
                                               cornerRadius: FolderTile.cornerRadius(columns: columns),
                                               itemAt: folderHit(at:),
                                               frameOf: { tileFrames.covers[$0] },
                                               menuItems: folderMenuItems,
                                               onMenuItemChange: { menuFolderID = $0 },
                                               onReorderBegin: reorderBegan,
                                               onReorderMove: reorderMoved,
                                               onReorderEnd: reorderEnded)
                }
            }
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("home.scroll")
        .scrollDisabled(pinchBaseColumns != nil)
        .navigationTitle("Library")
        .navigationDestination(item: $reader) { ReaderView(model: $0) }
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    nameText = ""
                    nameAlert = .create
                } label: {
                    Label("新しいフォルダ", systemImage: "folder.badge.plus")
                }
                .accessibilityIdentifier("home.newFolder")
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(item: $coverPickerFolder) { folder in
            CoverPickerView(folder: folder)
        }
        .alert(nameAlert == .create ? String(localized: "新しいフォルダ") : String(localized: "名前を変更"),
               isPresented: Binding(get: { nameAlert != nil }, set: { if !$0 { nameAlert = nil } })) {
            TextField("名前", text: $nameText)
            Button(nameAlert == .create ? String(localized: "作成") : String(localized: "変更")) { commitName() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("フォルダの名前を入力してください。")
        }
    }

    /// The long-press menu of a folder: its thumbnail, and for folders other than "未分類" the name
    /// and deleting. A folder of the Photos app is updated here; it goes when it is turned off in Settings.
    private func folderMenuItems(_ id: UUID) -> [GridMenuItem] {
        guard let folder = library.folder(id: id) else { return [] }
        var items: [GridMenuItem] = []
        if let source = folder.source {
            items.append(GridMenuItem(title: String(localized: "更新"), systemImage: "arrow.clockwise") {
                device.update(source)
            })
        }
        if folder.count > 0 {
            items.append(GridMenuItem(title: String(localized: "サムネイル設定"), systemImage: "photo") {
                coverPickerFolder = folder
            })
        }
        if folder.hasPinnedCover {
            items.append(GridMenuItem(title: String(localized: "使用中のサムネイルを解除"), systemImage: "pin.slash") {
                library.setCover(nil, for: folder.id)
            })
        }
        guard !folder.isInbox, folder.source == nil else { return items }
        items.append(GridMenuItem(title: String(localized: "名前を変更"), systemImage: "pencil") {
            nameText = folder.name
            nameAlert = .rename(folder.id)
        })
        items.append(GridMenuItem(title: String(localized: "フォルダを削除"), systemImage: "trash", isDestructive: true) {
            deletingFolder = folder
        })
        return items
    }

    // MARK: - Rearranging

    /// The folder under a point (window coordinates), with its cover as the picture that lifts.
    private func folderHit(at point: CGPoint) -> GridItemHit? {
        guard pinchBaseColumns == nil, nameAlert == nil,
              let id = tileFrames.tile(at: point),
              let folder = library.folder(id: id), let cover = tileFrames.covers[id] else { return nil }
        return GridItemHit(id: id, frame: cover, image: coverImage(for: folder, side: cover.width))
    }

    private func coverImage(for folder: FolderSummary, side: CGFloat) -> UIImage {
        if let ref = folder.cover {
            let pixelSide = Int(side * displayScale)
            if let image = ImagePipeline.shared.cachedThumbnail(for: ref, pixelSide: pixelSide)
                ?? ImagePipeline.shared.bestCachedImage(for: ref) {
                return image
            }
        }
        // An empty folder: its tinted square with the symbol, as on the tile.
        let size = CGSize(width: max(side, 1), height: max(side, 1))
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(Color.libraryAccent).withAlphaComponent(0.15).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let configuration = UIImage.SymbolConfiguration(pointSize: size.width * 0.25, weight: .light)
            if let symbol = UIImage(systemName: folder.emptySymbol, withConfiguration: configuration)?
                .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal) {
                symbol.draw(at: CGPoint(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2))
            }
        }
    }

    private func reorderBegan(_ id: UUID) {
        #if DEBUG
        GridDebugLog.note("begin")
        #endif
        draggingFolderID = id
        dragOrder = displayedFolders.map(\.id)
    }

    /// While dragging, the folder takes the place under the finger.
    private func reorderMoved(_ id: UUID, to point: CGPoint) {
        guard var order = dragOrder, let from = order.firstIndex(of: id),
              let place = tileFrames.place(at: point, count: order.count), place != from else { return }
        order.remove(at: from)
        order.insert(id, at: place)
        #if DEBUG
        GridDebugLog.note("mv\(place)")
        #endif
        withAnimation(.smooth(duration: 0.25)) { dragOrder = order }
    }

    /// The folder was let go: a changed order is kept as "カスタム".
    private func reorderEnded() {
        guard draggingFolderID != nil else { return }
        draggingFolderID = nil
        let changed = dragOrder.map { $0 != sortedFolders.map(\.id) } ?? false
        #if DEBUG
        GridDebugLog.note(changed ? "save" : "same")
        #endif
        if changed, let order = dragOrder {
            library.setFolderOrder(orderKeepingHidden(order))
            folderSortRaw = FolderSort.custom.rawValue
        }
        dragOrder = nil
    }

    /// VoiceOver: moves a folder one place earlier or later.
    private func shiftFolder(_ id: UUID, by offset: Int) {
        var order = sortedFolders.map(\.id)
        guard let index = order.firstIndex(of: id), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        library.setFolderOrder(orderKeepingHidden(order))
        folderSortRaw = FolderSort.custom.rawValue
    }

    /// The delete confirmation points at the folder it was opened from.
    private func deleteBinding(for folder: FolderSummary) -> Binding<Bool> {
        Binding(get: { deletingFolder?.id == folder.id }, set: { if !$0 { deletingFolder = nil } })
    }

    private func commitName() {
        switch nameAlert {
        case .create:
            library.createFolder(named: nameText)
        case .rename(let id):
            library.renameFolder(id, to: nameText)
        case nil:
            break
        }
        nameAlert = nil
    }

    private func play(_ preset: PresetSummary) {
        let photos = library.photos(inFolders: preset.folderIDs)
        guard !photos.isEmpty else {
            library.alert = AppAlert(title: String(localized: "写真がありません"),
                                     message: String(localized: "「\(preset.name)」のフォルダに写真がありません。"))
            return
        }
        if preset.verticalScroll {
            reader = ReaderModel(preset: preset, photos: photos)
            return
        }
        app.startSlideshow(photos: photos, startID: nil, shuffle: preset.shuffle,
                           origin: .preset(returnsToStart: preset.returnsToStart))
    }

    private func open(_ folder: FolderSummary) {
        // A finger lifted at the end of a pinch, a long press that opened the menu or a drag is not a tap.
        guard pinchBaseColumns == nil, menuFolderID == nil, draggingFolderID == nil,
              Date.now.timeIntervalSince(pinchEndedAt) > 0.35 else { return }
        app.path.append(folder.id)
    }

    // MARK: - Pinch

    /// Pinching in shows more columns, pinching out fewer; scrolling pauses meanwhile.
    private func pinchChanged(scale: CGFloat, location: CGPoint) {
        if pinchBaseColumns == nil { pinchBaseColumns = columns }
        let base = Double(pinchBaseColumns ?? columns)
        setColumns(Int((base / Double(max(scale, 0.05))).rounded()))
    }

    private func pinchEnded() {
        pinchBaseColumns = nil
        pinchEndedAt = .now
    }

    private func setColumns(_ target: Int) {
        let clamped = min(max(target, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        guard clamped != columns else { return }
        withAnimation(.smooth(duration: 0.3)) { storedColumns = clamped }
    }
}

/// A folder as a square cover with its name below and the photo count on the cover.
/// Text and corners get smaller as more columns are shown.
struct FolderTile: View {
    let folder: FolderSummary
    let columns: Int
    /// While its menu is open, the cover steps aside for the menu's lifted copy.
    var coverHidden = false
    /// A folder of the Photos app that is being read again.
    var isUpdating = false
    /// Where the cover is (window coordinates), for the long press and dragging on the home screen.
    var onCoverFrame: ((CGRect) -> Void)?
    @Environment(\.displayScale) private var displayScale

    private var compact: Bool { columns >= 4 }
    private var cornerRadius: CGFloat { Self.cornerRadius(columns: columns) }

    static func cornerRadius(columns: Int) -> CGFloat {
        [2: 22, 3: 18, 4: 16, 5: 14][columns] ?? 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover }
                .clipShape(.rect(cornerRadius: cornerRadius))
                .overlay(alignment: .bottomTrailing) {
                    if columns <= 5, !folder.isReading {
                        Text(folder.count, format: .number)
                            .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                            .monospacedDigit()
                            .padding(.horizontal, compact ? 6 : 9)
                            .padding(.vertical, compact ? 3 : 5)
                            .glassEffect(.regular, in: .capsule)
                            .padding(compact ? 5 : 8)
                    }
                }
                .opacity(coverHidden ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onCoverFrame?($0) }
            HStack(spacing: 4) {
                if let mark = folder.markSymbol {
                    Image(systemName: isUpdating ? "arrow.trianglehead.2.clockwise" : mark)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .symbolEffect(.rotate, options: .repeat(.continuous), isActive: isUpdating)
                }
                Text(folder.name)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(folder.isReading ? Text(folder.name) : Text("\(folder.name)、\(folder.count)枚"))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var cover: some View {
        if let ref = folder.cover {
            GeometryReader { proxy in
                PhotoThumbnailView(ref: ref, pixelSide: Int(proxy.size.width * displayScale))
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        } else {
            ZStack {
                LinearGradient(colors: [Color.libraryAccent.opacity(0.22), Color.libraryAccent.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: folder.emptySymbol)
                    .font(.system(size: compact ? 22 : 34, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Where the folder tiles are on screen (window coordinates). Not observed: the frames change
/// while scrolling, and nothing has to be redrawn for that.
final class FolderTileFrames {
    var tiles: [UUID: CGRect] = [:]
    var covers: [UUID: CGRect] = [:]
    /// The places of the grid (0 is the first) and the folder last seen in each. A place stays where it
    /// is while folders move through it, so a dragged folder is placed by these, not by where the
    /// other folders were: their frames arrive a moment after they move, and the order would swing back.
    var places: [Int: (id: UUID, frame: CGRect)] = [:]

    /// Folders whose tiles are not on screen (scrolled away, deleted, or another screen in front). Their
    /// frames are kept but not used.
    private(set) var hidden: Set<UUID> = []

    func hide(_ id: UUID) {
        hidden.insert(id)
    }

    func show(_ id: UUID) {
        hidden.remove(id)
    }

    /// The folder whose tile is under a point (window coordinates).
    func tile(at point: CGPoint) -> UUID? {
        tiles.first { !hidden.contains($0.key) && $0.value.contains(point) }?.key
    }

    /// The place under a point (window coordinates), of the first `count`: the places of folders
    /// deleted since are still here.
    func place(at point: CGPoint, count: Int) -> Int? {
        places.first { $0.key < count && !hidden.contains($0.value.id) && $0.value.frame.contains(point) }?.key
    }
}

/// Settings button followed by one glass button per custom slideshow. Tap plays a slideshow;
/// slideshows are edited in Settings.
struct PresetBar: View {
    let presets: [PresetSummary]
    let onSettings: () -> Void
    let onPlay: (PresetSummary) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    GlassIconButton(title: "スライドショーの設定", systemImage: "gearshape.fill", size: 44, action: onSettings)
                        .accessibilityIdentifier("home.settings")
                    ForEach(presets) { preset in
                        PresetChip(preset: preset, onPlay: { onPlay(preset) })
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
        .scrollClipDisabled()
    }
}

struct PresetChip: View {
    let preset: PresetSummary
    let onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 7) {
                Image(systemName: preset.symbol)
                    .font(.footnote.weight(.bold))
                Text(preset.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(Color.libraryAccent.opacity(0.22)).interactive(), in: .capsule)
        .accessibilityLabel(preset.name)
        .accessibilityIdentifier("preset.\(preset.name)")
    }
}
