import SwiftUI

@main
struct LibraryApp: App {
    /// What the app is about, once its database was opened.
    private struct Opened {
        let library: LibraryStore
        let online: OnlineLibrary
    }

    @State private var opened: Result<Opened, Error>
    @State private var hasTriedAgain = false
    @State private var app = AppModel()
    @State private var pro: Pro
    @AppStorage(SettingsKeys.appearance) private var appearanceRaw = AppearanceMode.system.rawValue

    init() {
        // UIKit screens (share sheet, photo picker, alerts) take their tint from the window.
        UIWindow.appearance().tintColor = .libraryAccent
        #if DEBUG
        DebugSeeder.resetIfRequested()
        #endif
        LockWindow.start(.shared)
        // The language may also have been chosen in the Settings app: tell the share extension.
        AppLanguage.share(AppLanguage.fromAppDefaults())
        let pro = Pro.make()
        pro.start()
        _pro = State(initialValue: pro)
        _opened = State(initialValue: Self.open(pro))
    }

    private static func open(_ pro: Pro) -> Result<Opened, Error> {
        Result {
            let library = try LibraryStore.open()
            library.photoLimit = pro.photoLimit
            #if DEBUG
            DebugSeeder.seedIfRequested(library)
            let web: WebPages = DebugSeeder.isRequested ? FakePages() : WebSheet()
            #else
            let web: WebPages = WebSheet()
            #endif
            library.removeUnrecordedFiles()
            library.findOlderAnimations()
            return Opened(library: library, online: OnlineLibrary(library: library, web: web))
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch opened {
                case .success(let opened):
                    RootView()
                        .environment(opened.library)
                        .environment(opened.online)
                        .environment(AppLock.shared)
                        .environment(pro)
                        .environment(app)
                        .preferredColorScheme(colorScheme)
                case .failure(let error):
                    // iOS may have started Library ahead of time, while the iPhone was locked and nothing could be
                    // read. Now that it is seen, once more.
                    StartupErrorView(message: error.localizedDescription)
                        .opacity(hasTriedAgain ? 1 : 0)
                        .task {
                            opened = Self.open(pro)
                            hasTriedAgain = true
                        }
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
