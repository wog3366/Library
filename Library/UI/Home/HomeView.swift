import SwiftUI

/// The start screen: custom slideshow buttons on top, then every folder as a square tile.
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @State private var showingSettings = false
    @State private var editingPreset: PresetSummary?
    @State private var nameAlert: NameAlert?
    @State private var nameText = ""
    @State private var deletingFolder: FolderSummary?

    private enum NameAlert: Equatable {
        case create
        case rename(UUID)
    }

    private var sortedFolders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PresetBar(presets: library.presets,
                          onSettings: { showingSettings = true },
                          onPlay: play,
                          onEdit: { editingPreset = $0 })

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 16)],
                          alignment: .leading, spacing: 22) {
                    ForEach(sortedFolders) { folder in
                        NavigationLink(value: folder.id) {
                            FolderTile(folder: folder)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { folderMenu(folder) }
                        .accessibilityIdentifier("folder.\(folder.name)")
                    }
                }
                .padding(.horizontal, 16)

                if library.folders.count <= 1 {
                    Text("右上のボタンでフォルダを作り、写真アプリから写真を読み込めます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 28)
        }
        .navigationTitle("Library")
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
        .sheet(item: $editingPreset) { preset in
            NavigationStack {
                PresetEditorView(preset: preset, isSheet: true)
            }
        }
        .alert(nameAlert == .create ? "新しいフォルダ" : "名前を変更",
               isPresented: Binding(get: { nameAlert != nil }, set: { if !$0 { nameAlert = nil } })) {
            TextField("名前", text: $nameText)
            Button(nameAlert == .create ? "作成" : "変更") { commitName() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("フォルダの名前を入力してください。")
        }
        .confirmationDialog("「\(deletingFolder?.name ?? "")」を削除しますか？",
                            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
                            titleVisibility: .visible,
                            presenting: deletingFolder) { folder in
            Button(folder.count > 0 ? "フォルダと\(folder.count)枚の写真を削除" : "フォルダを削除", role: .destructive) {
                library.deleteFolder(folder.id)
            }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("フォルダ内の写真も Library から削除されます。この操作は取り消せません。")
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
                                     message: "「\(preset.name)」のフォルダに写真がありません。長押しでフォルダを選び直せます。")
            return
        }
        app.startSlideshow(photos: photos, startID: nil, shuffle: preset.shuffle, origin: .preset)
    }
}

/// A folder as a square cover with its name below and the photo count on the cover.
struct FolderTile: View {
    let folder: FolderSummary
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover }
                .clipShape(.rect(cornerRadius: Corner.tile))
                .overlay(alignment: .bottomTrailing) {
                    Text(folder.count, format: .number)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: .rect(cornerRadius: Corner.small))
                        .padding(8)
                }
            HStack(spacing: 5) {
                if folder.isInbox {
                    Image(systemName: "tray.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(folder.name)
                    .font(.subheadline.weight(.semibold))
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
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Settings button followed by one glass button per custom slideshow.
/// Tap plays a slideshow; long-press opens its editor.
struct PresetBar: View {
    let presets: [PresetSummary]
    let onSettings: () -> Void
    let onPlay: (PresetSummary) -> Void
    let onEdit: (PresetSummary) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    GlassIconButton(title: "スライドショーの設定", systemImage: "gearshape.fill", size: 44, action: onSettings)
                        .accessibilityIdentifier("home.settings")
                    ForEach(presets) { preset in
                        PresetChip(preset: preset, onPlay: { onPlay(preset) }, onEdit: { onEdit(preset) })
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
    let onEdit: () -> Void
    @State private var editTrigger = 0

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: preset.shuffle ? "shuffle" : "play.fill")
                .font(.footnote.weight(.bold))
            Text(preset.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .contentShape(.rect(cornerRadius: Corner.control))
        .glassEffect(.regular.tint(Color.libraryAccent.opacity(0.22)).interactive(), in: .rect(cornerRadius: Corner.control))
        .onTapGesture(perform: onPlay)
        .onLongPressGesture(minimumDuration: 0.45) {
            editTrigger += 1
            onEdit()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: editTrigger)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preset.name)
        .accessibilityHint("タップで再生、長押しで編集します")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onPlay() }
        .accessibilityAction(named: "編集") { onEdit() }
        .accessibilityIdentifier("preset.\(preset.name)")
    }
}
