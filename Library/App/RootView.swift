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
            // VoiceOver must not reach what is covered.
            .accessibilityHidden(app.viewer != nil || app.slideshow != nil)

            if let viewer = app.viewer {
                ViewerOverlay(session: viewer)
                    .id(ObjectIdentifier(viewer))
                    .accessibilityHidden(app.slideshow != nil)
                    .zIndex(1)
            }

            if let slideshow = app.slideshow {
                SlideshowOverlay(session: slideshow)
                    .id(ObjectIdentifier(slideshow))
                    .transition(.opacity)
                    .zIndex(2)
            }

            if let progress = library.importProgress {
                ImportProgressBadge(progress: progress)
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

/// Small glass capsule at the bottom while photos are being imported.
struct ImportProgressBadge: View {
    let progress: ImportProgress

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .progressViewStyle(.circular)
                Text("読み込み中 \(progress.done) / \(progress.total)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 90)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
