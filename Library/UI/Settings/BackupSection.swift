import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings › バックアップ: writes the whole library to one ZIP file and brings photos back from one.
struct BackupSection: View {
    @Environment(LibraryStore.self) private var library
    @Bindable var backup: BackupController
    @State private var choosingFile = false

    var body: some View {
        Section("バックアップ") {
            // The buttons stay on screen while working (disabled), so that the file screens and the
            // message attached to them are never taken away mid-presentation.
            Button("バックアップを作成") { backup.create(library: library) }
                .disabled(backup.isBusy)
                .accessibilityIdentifier("backup.create")
                .fileMover(isPresented: $backup.showsSaving, file: backup.readyFile) { result in
                    backup.savingEnded(result)
                } onCancellation: {
                    backup.savingEnded(nil)
                }
            Button("バックアップから戻す") { choosingFile = true }
                .disabled(backup.isBusy)
                .accessibilityIdentifier("backup.restore")
                .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.zip]) { result in
                    switch result {
                    case .success(let url):
                        backup.restore(from: url, library: library)
                    case .failure(let error):
                        backup.message = AppAlert(title: String(localized: "ファイルを開けませんでした"), message: error.localizedDescription)
                    }
                }
                .alert(backup.message?.title ?? "", isPresented: messageShown, presenting: backup.message) { _ in
                    Button("OK", role: .cancel) {}
                } message: { alert in
                    Text(alert.message)
                }
            if let activity = backup.activity {
                VStack(alignment: .leading, spacing: 8) {
                    Text(activity == .creating ? String(localized: "バックアップを作成しています…") : String(localized: "バックアップから戻しています…"))
                    ProgressView(value: backup.progress)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("backup.progress")
                Button("キャンセル", role: .cancel) { backup.cancel() }
                    .accessibilityIdentifier("backup.cancel")
            }
        }
    }

    private var messageShown: Binding<Bool> {
        Binding(get: { backup.message != nil }, set: { if !$0 { backup.message = nil } })
    }
}

/// Runs a backup or a restore off the main thread and keeps the screen on meanwhile
/// (photo files cannot be read while the iPhone is locked).
@MainActor
@Observable
final class BackupController {
    enum Activity {
        case creating
        case restoring
    }

    private(set) var activity: Activity?
    private(set) var progress: Double = 0
    /// A finished backup waiting to be moved where the person chooses.
    private(set) var readyFile: URL?
    var showsSaving = false
    var message: AppAlert?
    @ObservationIgnored private var cancelWork: (() -> Void)?
    @ObservationIgnored private var keepAwake: KeepAwake?

    var isBusy: Bool { activity != nil }

    func create(library: LibraryStore) {
        guard activity == nil else { return }
        discardReadyFile()
        let container = library.container
        let appVersion = SettingsView.versionString
        let directory = LibraryPaths.exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(BackupService.fileName(for: .now))
        let report = progressReporter()
        let work = Task.detached(priority: .userInitiated) { () throws -> URL in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let manifest = try LibraryStore.backupManifest(of: container, appVersion: appVersion)
                try BackupService.write(manifest, to: url, report: report)
                return url
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }
        begin(.creating) { work.cancel() }
        Task {
            do {
                let file = try await work.value
                finish()
                readyFile = file
                showsSaving = true
            } catch BackupError.cancelled {
                finish()
            } catch {
                finish()
                message = AppAlert(title: String(localized: "バックアップを作成できませんでした"), message: error.localizedDescription)
            }
        }
    }

    func restore(from url: URL, library: LibraryStore) {
        guard activity == nil else { return }
        let existing = library.allPhotoIDs()
        let report = progressReporter()
        let work = Task.detached(priority: .userInitiated) {
            try BackupService.read(picked: url, skipping: existing, report: report)
        }
        begin(.restoring) { work.cancel() }
        Task {
            do {
                let restored = try await work.value
                if let summary = library.applyRestore(restored) {
                    message = Self.restoreMessage(summary, failed: restored.failed)
                } else {
                    message = AppAlert(title: String(localized: "バックアップから戻せませんでした"),
                                       message: String(localized: "写真をライブラリに記録できませんでした。"))
                }
            } catch BackupError.cancelled {
            } catch {
                message = AppAlert(title: String(localized: "バックアップから戻せませんでした"), message: error.localizedDescription)
            }
            finish()
        }
    }

    func cancel() {
        cancelWork?()
    }

    /// The backup was moved where the person chose (`result` is the new place), or the picker was closed.
    func savingEnded(_ result: Result<URL, Error>?) {
        showsSaving = false
        discardReadyFile()
        switch result {
        case .success(let destination)?:
            message = AppAlert(title: String(localized: "バックアップを保存しました"), message: destination.lastPathComponent)
        case .failure(let error)?:
            message = AppAlert(title: String(localized: "バックアップを保存できませんでした"), message: error.localizedDescription)
        case nil:
            break
        }
    }

    private func discardReadyFile() {
        guard let readyFile else { return }
        self.readyFile = nil
        try? FileManager.default.removeItem(at: readyFile.deletingLastPathComponent())
    }

    private func begin(_ activity: Activity, cancel: @escaping () -> Void) {
        self.activity = activity
        progress = 0
        cancelWork = cancel
        keepAwake = KeepAwake()
    }

    private func finish() {
        activity = nil
        cancelWork = nil
        keepAwake?.end()
        keepAwake = nil
    }

    private func progressReporter() -> @Sendable (Double) -> Void {
        { [weak self] value in
            Task { @MainActor in
                guard let self, self.activity != nil else { return }
                self.progress = value
            }
        }
    }

    private static func restoreMessage(_ summary: LibraryStore.RestoreSummary, failed: Int) -> AppAlert {
        var lines: [String] = []
        if summary.photos > 0 { lines.append(String(localized: "写真 \(summary.photos) 枚を戻しました。")) }
        if summary.folders > 0 { lines.append(String(localized: "フォルダ \(summary.folders) 個を戻しました。")) }
        if summary.presets > 0 { lines.append(String(localized: "カスタムスライドショー \(summary.presets) 個を戻しました。")) }
        if failed > 0 { lines.append(String(localized: "\(failed) 枚は、ファイルが壊れていたため戻せませんでした。")) }
        guard !lines.isEmpty else {
            return AppAlert(title: String(localized: "戻す写真はありませんでした"), message: String(localized: "バックアップの写真は、すべてライブラリにあります。"))
        }
        return AppAlert(title: String(localized: "バックアップから戻しました"), message: lines.joined(separator: "\n"))
    }
}

/// Stops auto-lock and asks for time to finish if Library goes to the background.
@MainActor
final class KeepAwake {
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Library work") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
