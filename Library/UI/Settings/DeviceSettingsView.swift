import SwiftUI

/// Settings › 写真アプリ: which parts of the Photos app are folders on the home screen.
struct DeviceSettingsView: View {
    @Environment(OnlineLibrary.self) private var online
    @Environment(\.openURL) private var openURL

    private var device: DeviceLibrary { online.device }

    var body: some View {
        @Bindable var device = online.device
        Form {
            if device.canRead { folders } else { access }
        }
        .navigationTitle("写真アプリ")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: device.canRead) { await device.loadAlbums() }
        .alert("フルアクセスが必要です", isPresented: $device.needsSettingsApp) {
            Button("設定アプリを開く") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("設定アプリ › Library › 写真 で「フルアクセス」を選んでください。")
        }
    }

    private var access: some View {
        Section {
            Button("写真へのアクセスを許可") {
                Task { await device.connect() }
            }
            .accessibilityIdentifier("device.allow")
        }
    }

    @ViewBuilder
    private var folders: some View {
        Section("有効にする項目") {
            toggle(Text("すべての写真"), for: .device(album: nil))
                .accessibilityIdentifier("device.all")
            toggle(Text("お気に入り"), for: .device(album: DeviceAlbum.favorites))
                .accessibilityIdentifier("device.favorites")
        }
        if !device.albums.isEmpty {
            Section("アルバム") {
                ForEach(device.albums) { album in
                    toggle(Text(album.title), for: .device(album: album.id), name: album.title)
                        .accessibilityIdentifier("device.album.\(album.title)")
                }
            }
        }
    }

    private func toggle(_ title: Text, for source: OnlineSource, name: String? = nil) -> some View {
        Toggle(isOn: Binding(get: { device.isShown(source) },
                             set: { device.setShown($0, for: source, name: name) })) { title }
    }
}
