import SwiftUI

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @Environment(DeviceLibrary.self) private var device
    @Environment(Pro.self) private var pro
    @Environment(\.scenePhase) private var scenePhase

    private var showsBanner: Bool { !pro.isOn && !app.isReading }

    var body: some View {
        @Bindable var app = app
        ZStack {
            VStack(spacing: 0) {
                NavigationStack(path: $app.path) {
                    HomeView()
                        .navigationDestination(for: UUID.self) { folderID in
                            FolderGridView(folderID: folderID)
                        }
                }
                if showsBanner { BannerView() }
            }
            // The banner stays where it is while a folder is named.
            .ignoresSafeArea(showsBanner ? .keyboard : [], edges: .bottom)

            #if DEBUG
            // Drive the native share sheet with a post URL, without a file or a signed-in account.
            if DebugSeeder.isRequested, let post = UserDefaults.standard.string(forKey: "uiTestXPost"),
               let url = URL(string: post) {
                Button("Share post") {
                    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    UIApplication.shared.topViewController?.present(sheet, animated: true)
                }
                .accessibilityIdentifier("debug.sharePost")
            }
            #endif

            if let viewer = app.viewer {
                ViewerOverlay(session: viewer)
                    .id(ObjectIdentifier(viewer))
                    .zIndex(1)
            }

            if let slideshow = app.slideshow {
                SlideshowOverlay(session: slideshow)
                    .id(ObjectIdentifier(slideshow))
                    .transition(.opacity)
                    .zIndex(2)
            }

            if let progress = library.importProgress {
                ImportProgressBadge(progress: progress, bottom: app.viewer != nil ? 140 : showsBanner ? 90 + BannerView.height : 90)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .animation(.smooth(duration: 0.3), value: library.importProgress == nil)
        // At the start as well: the App Store may have answered before this was here. Bought, it brings in what was shared
        // and had no room.
        .onChange(of: pro.photoLimit, initial: true) { old, limit in
            library.photoLimit = limit
            if limit != old { library.importSharedInbox() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                library.importSharedInbox()
                device.refresh()
            }
            // Out of sight a slideshow would only use the battery: its clock waits while the app is
            // not in front, and leaving the app ends it on its photo, as swiping down does.
            guard let slideshow = app.slideshow else { return }
            slideshow.isAppActive = phase == .active
            if phase == .background {
                slideshow.isTransitioning = true
                app.finishSlideshow(showing: slideshow.current)
            }
        }
        .sheet(isPresented: $app.isShowingPro) {
            NavigationStack { ProView(isSheet: true) }
                .proNotice(pro)
        }
        .alert(library.alert?.title ?? "",
               isPresented: Binding(get: { library.alert != nil }, set: { if !$0 { library.alert = nil } }),
               presenting: library.alert) { alert in
            if alert.leadsToPro {
                Button("Library Pro を見る") { app.isShowingPro = true }
            }
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }
}

/// Small glass capsule at the bottom while photos are being imported, or copied from the Photos app.
struct ImportProgressBadge: View {
    let progress: ImportProgress
    /// How far it is from the bottom: above the buttons there, and in the viewer above the controls of a video.
    let bottom: CGFloat

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                // It keeps turning: a single long video counts as 0 / 1 for a while.
                ProgressView()
                Text("読み込み中 \(progress.done) / \(progress.total)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, bottom)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
