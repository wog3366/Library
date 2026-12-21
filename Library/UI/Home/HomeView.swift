import SwiftUI

/// The start screen: custom slideshow buttons on top, then every folder as a square tile.
/// Pinch to change between 2 and 6 columns.
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @AppStorage(SettingsKeys.homeColumns) private var storedColumns = 4
    @State private var showingSettings = false
    @State private var nameAlert: NameAlert?
    @State private var nameText = ""
    @State private var deletingFolder: FolderSummary?
    @State private var pinchBaseColumns: Int?
    @State private var pinchEndedAt = Date.distantPast

    private static let columnRange = 2...6

    private enum NameAlert: Equatable {
        case create
        case rename(UUID)
    }

    private var sortedFolders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders)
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
                    ForEach(sortedFolders) { folder in
                        Button {
                            open(folder)
                        } label: {
                            FolderTile(folder: folder, columns: columns)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { folderMenu(folder) }
                        .confirmationDialog("「\(folder.name)」を削除しますか？",
                                            isPresented: deleteBinding(for: folder),
                                            titleVisibility: .visible) {
                            Button(folder.count > 0 ? "フォルダと\(folder.count)枚の写真を削除" : "フォルダを削除",
                                   role: .destructive) {
                                library.deleteFolder(folder.id)
                            }
                            Button("キャンセル", role: .cancel) {}
                        } message: {
                            Text("フォルダ内の写真も Library から削除されます。この操作は取り消せません。")
                        }
                        .accessibilityAction(named: "列を減らす") { setColumns(columns - 1) }
                        .accessibilityAction(named: "列を増やす") { setColumns(columns + 1) }
                        .accessibilityIdentifier("folder.\(folder.name)")
                    }
                }
                .padding(.horizontal, 16)
                .background {
                    ScrollViewPinch(onChange: pinchChanged, onEnd: pinchEnded)
                }
            }
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("home.scroll")
        .scrollDisabled(pinchBaseColumns != nil)
        .navigationTitle("Library")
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
        .alert(nameAlert == .create ? "新しいフォルダ" : "名前を変更",
               isPresented: Binding(get: { nameAlert != nil }, set: { if !$0 { nameAlert = nil } })) {
            TextField("名前", text: $nameText)
            Button(nameAlert == .create ? "作成" : "変更") { commitName() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("フォルダの名前を入力してください。")
        }
    }

    @ViewBuilder
    private func folderMenu(_ folder: FolderSummary) -> some View {
        if !folder.isInbox {
            Button {
                nameText = folder.name
                nameAlert = .rename(folder.id)
            } label: {
                Label("名前を変更", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deletingFolder = folder
            } label: {
                Label("フォルダを削除", systemImage: "trash")
            }
        }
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
            library.alert = AppAlert(title: "写真がありません",
                                     message: "「\(preset.name)」のフォルダに写真がありません。")
            return
        }
        app.startSlideshow(photos: photos, startID: nil, shuffle: preset.shuffle, origin: .preset)
    }

    private func open(_ folder: FolderSummary) {
        // A finger lifted at the end of a pinch is not a tap.
        guard pinchBaseColumns == nil, Date.now.timeIntervalSince(pinchEndedAt) > 0.35 else { return }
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
    @Environment(\.displayScale) private var displayScale

    private var compact: Bool { columns >= 4 }
    private var cornerRadius: CGFloat { [2: 22, 3: 18, 4: 16, 5: 14][columns] ?? 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover }
                .clipShape(.rect(cornerRadius: cornerRadius))
                .overlay(alignment: .bottomTrailing) {
                    if columns <= 5 {
                        Text(folder.count, format: .number)
                            .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                            .monospacedDigit()
                            .padding(.horizontal, compact ? 6 : 9)
                            .padding(.vertical, compact ? 3 : 5)
                            .glassEffect(.regular, in: .capsule)
                            .padding(compact ? 5 : 8)
                    }
                }
            HStack(spacing: 4) {
                if folder.isInbox {
                    Image(systemName: "tray.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(folder.name)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.name)、\(folder.count)枚")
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
                Image(systemName: folder.isInbox ? "tray" : "photo.on.rectangle.angled")
                    .font(.system(size: compact ? 22 : 34, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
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
                Image(systemName: preset.shuffle ? "shuffle" : "play.fill")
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
