import Photos
import SwiftUI

/// Settings, in this order: Library Pro (in the owner's own Library only with "無料版として表示"), 表示, ライブラリ, 連携,
/// パスコードロック, カスタムスライドショー, スライドショー (a page of its own, so that its sliders are not touched by mistake
/// while scrolling), バックアップ, 情報.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(DeviceLibrary.self) private var device
    @Environment(AppLock.self) private var lock
    @Environment(Pro.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKeys.folderSort) private var folderSortRaw = FolderSort.createdNewest.rawValue
    @AppStorage(SettingsKeys.deleteAfterImport) private var deleteAfterImport = false
    @AppStorage(SettingsKeys.appearance) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(SettingsKeys.shareDestination) private var shareDestinationRaw = ""
    @State private var creatingPreset = false
    @State private var permissionMessage: String?
    @State private var backup = BackupController()
    @State private var editMode: EditMode = .inactive
    @State private var language = AppLanguage.fromAppDefaults()
    @State private var languageChanged = false

    var body: some View {
        NavigationStack {
            Form {
                if pro.isForSale {
                    Section {
                        NavigationLink {
                            ProView()
                        } label: {
                            LabeledContent {
                                if pro.isOn { Text("購入済み") } else { Text(pro.price ?? "") }
                            } label: {
                                Text(verbatim: "Library Pro")
                            }
                        }
                        .accessibilityIdentifier("settings.pro")
                        if !pro.isOn {
                            Button("購入を復元") { Task { await pro.restore() } }
                                .disabled(pro.isBusy)
                                .accessibilityIdentifier("settings.restore")
                        }
                    }
                    .task { await pro.loadPrice() }
                }

                Section("表示") {
                    Picker("外観モード", selection: $appearanceRaw) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .accessibilityIdentifier("settings.appearance")
                    Picker("言語", selection: $language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.nativeName).tag(language)
                        }
                    }
                    // Not while photos are being saved: "Library を終了" would cut that short.
                    .disabled(backup.isBusy || library.importProgress != nil)
                    .accessibilityIdentifier("settings.language")
                    .onChange(of: language) { _, newValue in
                        newValue.apply()
                        languageChanged = true
                    }
                }

                // The folders are put in order on the home screen, by dragging them ("カスタム").
                Section("ライブラリ") {
                    Picker("保存先フォルダ", selection: shareDestinationBinding) {
                        ForEach(storedFolders) { folder in
                            Text(folder.name).tag(folder.isInbox ? "" : folder.id.uuidString)
                        }
                    }
                    .accessibilityIdentifier("settings.shareDestination")
                    Toggle("読み込み後に「写真」から削除", isOn: deleteBinding)
                }

                Section("連携") {
                    NavigationLink {
                        DeviceSettingsView()
                    } label: {
                        LabeledContent("写真", value: showsDevice ? String(localized: "連携中") : "")
                    }
                    .accessibilityIdentifier("settings.device")
                }

                Section {
                    NavigationLink {
                        LockSettingsView()
                    } label: {
                        LabeledContent("パスコードロック", value: lock.isOn ? String(localized: "オン") : String(localized: "オフ"))
                    }
                    .accessibilityIdentifier("settings.lock")
                }

                Section {
                    ForEach(library.presets) { preset in
                        NavigationLink {
                            PresetEditorView(preset: preset, isSheet: false)
                        } label: {
                            PresetRow(preset: preset, folderNames: folderNames(for: preset))
                        }
                        .accessibilityIdentifier("settings.preset.\(preset.name)")
                    }
                    .onMove { library.movePresets(fromOffsets: $0, toOffset: $1) }
                    if !editMode.isEditing {
                        Button {
                            creatingPreset = true
                        } label: {
                            Label("新しいスライドショーを作成", systemImage: "plus.circle.fill")
                        }
                        .accessibilityIdentifier("settings.newPreset")
                    }
                } header: {
                    HStack {
                        Text("カスタムスライドショー")
                        Spacer()
                        if library.presets.count > 1 || editMode.isEditing {
                            Button(editMode.isEditing ? String(localized: "完了") : String(localized: "並べ替え")) {
                                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                            }
                            .font(.subheadline)
                            .textCase(nil)
                            .accessibilityIdentifier("settings.reorderPresets")
                        }
                    }
                }

                Section {
                    NavigationLink {
                        SlideshowSettingsView()
                    } label: {
                        Text("スライドショー")
                    }
                    .accessibilityIdentifier("settings.slideshow")
                }

                BackupSection(backup: backup)

                Section("情報") {
                    LabeledContent("バージョン", value: Self.versionString)
                    if pro.isPersonal {
                        LabeledContent("プラン", value: pro.isOn ? "Pro" : String(localized: "無料版"))
                        Toggle("無料版として表示", isOn: Binding(get: { pro.showsFreeVersion }, set: { pro.showFreeVersion($0) }))
                            .accessibilityIdentifier("settings.showsFree")
                            .id(Self.showsFreeRow)
                    }
                }
            }
            // "Library Pro" comes and goes at the top; the switch stays in sight.
            .keepInSight(Self.showsFreeRow, whenChanged: pro.showsFreeVersion)
            .environment(\.editMode, $editMode)
            .interactiveDismissDisabled(backup.isBusy)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                        .disabled(backup.isBusy)
                }
            }
            .sheet(isPresented: $creatingPreset) {
                NavigationStack {
                    PresetEditorView(preset: nil, isSheet: true)
                }
            }
            .alert("言語を変更しました", isPresented: $languageChanged) {
                // iOS reads the language when Library starts, as when it is changed in the Settings app.
                Button("Library を終了") { exit(0) }
                Button("あとで", role: .cancel) {}
            } message: {
                Text("Library を開き直すと、選んだ言語で表示されます。")
            }
            .alert("写真へのアクセス",
                   isPresented: Binding(get: { permissionMessage != nil }, set: { if !$0 { permissionMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(permissionMessage ?? "")
            }
        }
        .proNotice(pro)
    }

    private static let showsFreeRow = "showsFree"

    private var showsDevice: Bool {
        device.canRead && library.folders.contains { $0.source != nil }
    }

    /// The folders photos can be put in: those of the Photos app only show what is there.
    private var storedFolders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders.filter { $0.source == nil })
    }

    /// "未分類" unless another folder that still exists was chosen.
    private var shareDestinationBinding: Binding<String> {
        Binding(get: {
            storedFolders.contains { !$0.isInbox && $0.id.uuidString == shareDestinationRaw } ? shareDestinationRaw : ""
        }, set: { shareDestinationRaw = $0 })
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
                    permissionMessage = String(localized: "写真へのアクセスが「選択した写真」に限られています。許可していない写真は削除できません。確実に削除するには、設定アプリ › Library › 写真 で「フルアクセス」を選んでください。")
                default:
                    deleteAfterImport = false
                    permissionMessage = String(localized: "写真へのアクセスが許可されていないため、オンにできません。設定アプリ › Library › 写真 で許可してください。")
                }
            }
        })
    }

    private func folderNames(for preset: PresetSummary) -> String {
        let names = preset.folderIDs.compactMap { library.folder(id: $0)?.name }
        return names.isEmpty ? String(localized: "フォルダがありません") : ListFormatter.localizedString(byJoining: names)
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version)（\(build)）"
    }
}

/// Settings › スライドショー: how a slideshow plays.
struct SlideshowSettingsView: View {
    @AppStorage(SettingsKeys.slideshowInterval) private var intervalIndex = SlideshowInterval.defaultIndex
    @AppStorage(SettingsKeys.slideshowTransition) private var transitionIndex = SlideshowTransition.defaultIndex
    @AppStorage(SettingsKeys.slideshowShowsChrome) private var showsChrome = true
    @AppStorage(SettingsKeys.slideshowAutoZoom) private var autoZoom = false
    @AppStorage(SettingsKeys.slideshowZoomPortrait) private var zoomPortrait = SlideshowZoom.defaultTenths
    @AppStorage(SettingsKeys.slideshowZoomLandscape) private var zoomLandscape = SlideshowZoom.defaultTenths

    var body: some View {
        Form {
            Section {
                sliderRow(Text("切り替えの間隔"), value: SlideshowInterval.label(at: intervalIndex)) {
                    StepSlider.interval(index: $intervalIndex)
                }
                sliderRow(Text("切り替え時間"), value: SlideshowTransition.label(at: transitionIndex)) {
                    StepSlider(index: $transitionIndex, count: SlideshowTransition.options.count,
                               label: String(localized: "切り替え時間"), valueText: SlideshowTransition.label(at:),
                               identifier: "transition.slider")
                }
                Toggle("スライドショー中にUIを表示する", isOn: $showsChrome)
                    .accessibilityIdentifier("settings.showsChrome")
            }
            Section {
                Toggle("自動で写真を拡大する", isOn: $autoZoom.animation())
                    .accessibilityIdentifier("settings.autoZoom")
                if autoZoom {
                    zoomRow(String(localized: "縦向き"), tenths: $zoomPortrait, identifier: "zoom.portrait")
                    zoomRow(String(localized: "横向き"), tenths: $zoomLandscape, identifier: "zoom.landscape")
                }
            }
        }
        .navigationTitle("スライドショー")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sliderRow<Content: View>(_ title: Text, value: String,
                                         @ViewBuilder slider: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                title
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            slider()
        }
        .padding(.vertical, 2)
    }

    /// How far "自動で写真を拡大する" enlarges photos, in tenths of the screen (4割 to 10割).
    private func zoomRow(_ title: String, tenths: Binding<Int>, identifier: String) -> some View {
        let lower = SlideshowZoom.range.lowerBound
        let index = Binding(get: { SlideshowZoom.clamped(tenths.wrappedValue) - lower },
                            set: { tenths.wrappedValue = SlideshowZoom.clamped($0 + lower) })
        return sliderRow(Text(title), value: SlideshowZoom.label(tenths.wrappedValue)) {
            StepSlider(index: index, count: SlideshowZoom.range.count, label: String(localized: "\(title)の拡大"),
                       valueText: { SlideshowZoom.label($0 + lower) },
                       identifier: identifier)
        }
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
                .background(Color.libraryAccent.opacity(0.15), in: .circle)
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
    @State private var returnsToStart: Bool
    @State private var confirmingDelete = false

    init(preset: PresetSummary?, isSheet: Bool) {
        self.preset = preset
        self.isSheet = isSheet
        _name = State(initialValue: preset?.name ?? "")
        _selected = State(initialValue: Set(preset?.folderIDs ?? []))
        _shuffle = State(initialValue: preset?.shuffle ?? true)
        _returnsToStart = State(initialValue: preset?.returnsToStart ?? false)
    }

    private var folders: [FolderSummary] {
        (FolderSort(rawValue: folderSortRaw) ?? .createdNewest).sorted(library.folders.filter(\.isAvailable))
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
                Picker("終了したとき", selection: $returnsToStart) {
                    Text("その写真を開く").tag(false)
                    Text("元の画面に戻る").tag(true)
                }
                .accessibilityIdentifier("preset.whenEnded")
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
                    .accessibilityIdentifier("preset.delete")
                    // Attached to the button, so that the dialog points at it.
                    .confirmationDialog("このスライドショーを削除しますか？", isPresented: $confirmingDelete,
                                        titleVisibility: .visible) {
                        Button("削除", role: .destructive) {
                            if let preset { library.deletePreset(preset.id) }
                            dismiss()
                        }
                        Button("キャンセル", role: .cancel) {}
                    } message: {
                        Text("フォルダと写真は削除されません。")
                    }
                }
            }
        }
        .navigationTitle(preset == nil ? String(localized: "新しいスライドショー") : String(localized: "スライドショーを編集"))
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
    }

    private func save() {
        let ordered = folders.map(\.id).filter { selected.contains($0) }
        if let preset {
            library.updatePreset(preset.id, name: name, folderIDs: ordered, shuffle: shuffle,
                                 returnsToStart: returnsToStart)
        } else {
            library.createPreset(name: name, folderIDs: ordered, shuffle: shuffle, returnsToStart: returnsToStart)
        }
        dismiss()
    }
}

private extension View {
    /// When rows above it come or go, the row `id` of this list stays in sight.
    func keepInSight(_ id: String, whenChanged value: some Equatable) -> some View {
        ScrollViewReader { list in
            onChange(of: value) { list.scrollTo(id) }
        }
    }
}
