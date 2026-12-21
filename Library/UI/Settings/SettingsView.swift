import Photos
import SwiftUI

/// Slideshow settings (interval, custom slideshows) and library settings.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKeys.slideshowInterval) private var intervalIndex = SlideshowInterval.defaultIndex
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @AppStorage(SettingsKeys.deleteAfterImport) private var deleteAfterImport = false
    @State private var creatingPreset = false
    @State private var permissionMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("切り替えの間隔")
                            Spacer()
                            Text(SlideshowInterval.label(at: intervalIndex))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        IntervalSlider(index: $intervalIndex)
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("スライドショー")
                } footer: {
                    Text("スライドショーの開始から2秒間は、画面上部のスライダーでその回だけ間隔を変えられます。")
                }

                Section {
                    ForEach(library.presets) { preset in
                        NavigationLink {
                            PresetEditorView(preset: preset, isSheet: false)
                        } label: {
                            PresetRow(preset: preset, folderNames: folderNames(for: preset))
                        }
                    }
                    Button {
                        creatingPreset = true
                    } label: {
                        Label("新しいスライドショーを作成", systemImage: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("settings.newPreset")
                } header: {
                    Text("カスタムスライドショー")
                } footer: {
                    Text("作ったスライドショーはホーム画面の上部に並びます。ボタンを長押しすると編集できます。")
                }

                Section {
                    Picker("フォルダの並び順", selection: $folderSortRaw) {
                        ForEach(FolderSort.allCases) { sort in
                            Text(sort.title).tag(sort.rawValue)
                        }
                    }
                    Toggle("読み込み後に写真アプリから削除", isOn: deleteBinding)
                } header: {
                    Text("ライブラリ")
                } footer: {
                    Text("オンにすると、Library に読み込み終えた写真を写真アプリから削除します。削除の前に iOS の確認が表示され、削除した写真は写真アプリの「最近削除した項目」に一定期間残ります。")
                }

                Section("情報") {
                    LabeledContent("バージョン", value: Self.versionString)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
            .sheet(isPresented: $creatingPreset) {
                NavigationStack {
                    PresetEditorView(preset: nil, isSheet: true)
                }
            }
            .alert("写真へのアクセス",
                   isPresented: Binding(get: { permissionMessage != nil }, set: { if !$0 { permissionMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(permissionMessage ?? "")
            }
        }
    }

    /// Turning the option on asks for photo library access, which deleting requires.
    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteAfterImport }, set: { newValue in
            guard newValue else {
                deleteAfterImport = false
                return
            }
            Task { @MainActor in
                switch await PhotoLibraryCleaner.requestAccess() {
                case .authorized:
                    deleteAfterImport = true
                case .limited:
                    deleteAfterImport = true
                    permissionMessage = "写真へのアクセスが「選択した写真」に限られています。許可していない写真は削除できません。確実に削除するには、設定アプリ › Library › 写真 で「フルアクセス」を選んでください。"
                default:
                    deleteAfterImport = false
                    permissionMessage = "写真へのアクセスが許可されていないため、オンにできません。設定アプリ › Library › 写真 で許可してください。"
                }
            }
        })
    }

    private func folderNames(for preset: PresetSummary) -> String {
        let names = preset.folderIDs.compactMap { library.folder(id: $0)?.name }
        return names.isEmpty ? "フォルダがありません" : names.joined(separator: "、")
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version)（\(build)）"
    }
}

struct PresetRow: View {
    let preset: PresetSummary
    let folderNames: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: preset.shuffle ? "shuffle" : "play.fill")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Color.libraryAccent)
                .frame(width: 28, height: 28)
                .background(Color.libraryAccent.opacity(0.15), in: .rect(cornerRadius: Corner.small))
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.name)
                Text(folderNames)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Creates or edits a custom slideshow: a name, a set of folders and the playback order.
struct PresetEditorView: View {
    let preset: PresetSummary?
    let isSheet: Bool
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @State private var name: String
    @State private var selected: Set<UUID>
    @State private var shuffle: Bool
    @State private var confirmingDelete = false

    init(preset: PresetSummary?, isSheet: Bool) {
        self.preset = preset
        self.isSheet = isSheet
        _name = State(initialValue: preset?.name ?? "")
        _selected = State(initialValue: Set(preset?.folderIDs ?? []))
        _shuffle = State(initialValue: preset?.shuffle ?? true)
    }

    private var folders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders)
    }

    private var canSave: Bool {
        !LibraryStore.cleanName(name).isEmpty && !selected.isEmpty
    }

    var body: some View {
        Form {
            Section("名前") {
                TextField("例：旅行と猫", text: $name)
                    .submitLabel(.done)
                    .accessibilityIdentifier("preset.name")
            }
            Section {
                Toggle("シャッフル再生", isOn: $shuffle)
            } footer: {
                Text("オフにすると、フォルダの順・各フォルダの並び順で再生します。")
            }
            Section {
                ForEach(folders) { folder in
                    Button {
                        if selected.contains(folder.id) { selected.remove(folder.id) } else { selected.insert(folder.id) }
                    } label: {
                        FolderRow(folder: folder, selected: selected.contains(folder.id))
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("フォルダ")
            } footer: {
                Text("\(selected.count)個のフォルダを選択中")
            }
            if preset != nil {
                Section {
                    Button("このスライドショーを削除", role: .destructive) {
                        confirmingDelete = true
                    }
                }
            }
        }
        .navigationTitle(preset == nil ? "新しいスライドショー" : "スライドショーを編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("決定") { save() }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                    .accessibilityIdentifier("preset.save")
            }
        }
        .confirmationDialog("このスライドショーを削除しますか？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                if let preset { library.deletePreset(preset.id) }
                dismiss()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("フォルダと写真は削除されません。")
        }
    }

    private func save() {
        let ordered = folders.map(\.id).filter { selected.contains($0) }
        if let preset {
            library.updatePreset(preset.id, name: name, folderIDs: ordered, shuffle: shuffle)
        } else {
            library.createPreset(name: name, folderIDs: ordered, shuffle: shuffle)
        }
        dismiss()
    }
}
