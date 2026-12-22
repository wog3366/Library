import SwiftUI

@main
struct LibraryApp: App {
    @State private var library: LibraryStore?
    @State private var online: OnlineLibrary?
    @State private var startupError: String?
    @State private var app = AppModel()
    @AppStorage(SettingsKeys.appearance) private var appearanceRaw = AppearanceMode.system.rawValue

    init() {
        // UIKit screens (share sheet, photo picker, alerts) take their tint from the window.
        UIWindow.appearance().tintColor = .libraryAccent
        #if DEBUG
        DebugSeeder.resetIfRequested()
        #endif
        // The language may also have been chosen in the Settings app: tell the share extension.
        AppLanguage.share(AppLanguage.fromAppDefaults())
        do {
            let store = try LibraryStore.open()
            #if DEBUG
            DebugSeeder.seedIfRequested(store)
            #endif
            store.removeUnrecordedFiles()
            store.findOlderAnimations()
            _library = State(initialValue: store)
            #if DEBUG
            _online = State(initialValue: OnlineLibrary(library: store, web: DebugSeeder.isRequested ? FakePages() : WebSheet()))
            #else
            _online = State(initialValue: OnlineLibrary(library: store, web: WebSheet()))
            #endif
        } catch {
            _startupError = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let library, let online {
                    RootView()
                        .environment(library)
                        .environment(online)
                        .environment(app)
                        .preferredColorScheme(colorScheme)
                } else {
                    StartupErrorView(message: startupError ?? "")
                }
            }
            .tint(.libraryAccent)
        }
    }

    /// The appearance chosen in Settings ("外観モード"); UI tests may force dark.
    private var colorScheme: ColorScheme? {
        #if DEBUG
        if let forced = DebugSeeder.forcedColorScheme { return forced }
        #endif
        return (AppearanceMode(rawValue: appearanceRaw) ?? .system).colorScheme
    }
}

/// Shown instead of the library when the database cannot be opened. Nothing is deleted or reset.
struct StartupErrorView: View {
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("ライブラリを開けませんでした", systemImage: "exclamationmark.triangle")
        } description: {
            Text("写真のデータは消していません。アプリを再起動しても直らない場合は、次の内容を確認してください。\n\n\(message)")
        }
    }
}
