import SwiftUI

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var app = app
        ZStack {
            NavigationStack(path: $app.path) {
                HomeView()
                    .navigationDestination(for: UUID.self) { folderID in
                        FolderGridView(folderID: folderID)
                    }
            }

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
                ImportProgressBadge(progress: progress, isAboveViewer: app.viewer != nil)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .animation(.smooth(duration: 0.3), value: library.importProgress == nil)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { library.importSharedInbox() }
            // Out of sight a slideshow would only use the battery: its clock waits while the app is
            // not in front, and leaving the app ends it on its photo, as swiping down does.
            guard let slideshow = app.slideshow else { return }
            slideshow.isAppActive = phase == .active
            if phase == .background {
                slideshow.isTransitioning = true
                app.finishSlideshow(showing: slideshow.current)
            }
        }
        .alert(library.alert?.title ?? "",
               isPresented: Binding(get: { library.alert != nil }, set: { if !$0 { library.alert = nil } }),
               presenting: library.alert) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }
}

/// Small glass capsule at the bottom while photos are being imported, or read from an online folder.
struct ImportProgressBadge: View {
    let progress: ImportProgress
    /// Over the viewer, which has the controls of a video where the badge otherwise is.
    var isAboveViewer = false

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
            .padding(.bottom, isAboveViewer ? 140 : 90)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
