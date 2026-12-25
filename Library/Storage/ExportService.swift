import UIKit

/// Hands photos to the system share sheet (save to Photos, AirDrop, other apps…).
@MainActor
enum ExportService {
    /// `completion` runs when the share sheet has closed (or could not open). The files of photos in the Photos app
    /// are copied first; those that cannot be are left out, and the user is told.
    static func share(_ refs: [PhotoRef], library: LibraryStore, completion: (() -> Void)? = nil) {
        guard refs.contains(where: \.isOnDevice) else {
            present(prepareFiles(refs), completion: completion)
            return
        }
        Task {
            let onDevice = refs.filter(\.isOnDevice)
            var files: [UUID: URL] = [:]
            library.beginProgress(onDevice.count)
            await withTaskGroup(of: (UUID, URL?).self) { group in
                for ref in onDevice { group.addTask { (ref.id, await copy(ref)) } }
                for await (id, file) in group {
                    files[id] = file
                    library.advanceProgress()
                }
            }
            library.endProgress(onDevice.count)
            let urls = prepareFiles(refs.filter { !$0.isOnDevice || files[$0.id] != nil }, copies: files)
            for file in files.values { try? FileManager.default.removeItem(at: file) }
            // The alert waits for the sheet to close: behind it, it would not be shown.
            present(urls) {
                completion?()
                guard urls.count < refs.count else { return }
                library.alert = AppAlert(title: String(localized: "共有できなかった写真があります"),
                                         message: String(localized: "\(refs.count - urls.count)枚を読み込めませんでした。"))
            }
        }
    }

    /// The file of a photo in the Photos app under a name of its own: `DeviceFiles` may let go of its copy to make room
    /// for the next ones.
    private nonisolated static func copy(_ ref: PhotoRef) async -> URL? {
        guard let file = try? await DeviceFiles.shared.file(for: ref) else { return nil }
        let own = PhotoFiles.incomingURL(like: file)
        do {
            try FileManager.default.linkItem(at: file, to: own)
        } catch {
            guard (try? FileManager.default.copyItem(at: file, to: own)) != nil else { return nil }
        }
        return own
    }

    private static func present(_ urls: [URL], completion: (() -> Void)?) {
        guard !urls.isEmpty, let presenter = UIApplication.shared.topViewController else {
            completion?()
            return
        }
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        if let bundleIdentifier = Bundle.main.bundleIdentifier {
            // Our own share extension would just put the photos back into "未分類".
            controller.excludedActivityTypes = [UIActivity.ActivityType(rawValue: bundleIdentifier + ".share")]
        }
        controller.completionWithItemsHandler = { _, _, _, _ in
            if let directory = urls.first?.deletingLastPathComponent() {
                try? FileManager.default.removeItem(at: directory)
            }
            completion?()
        }
        controller.popoverPresentationController?.sourceView = presenter.view
        presenter.present(controller, animated: true)
    }

    /// Links (or copies) the files under readable names in a temporary folder. `copies` has the files of the
    /// photos that are not stored in Library.
    static func prepareFiles(_ refs: [PhotoRef], copies: [UUID: URL] = [:]) -> [URL] {
        let directory = LibraryPaths.exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return []
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        /// The number for the next photo of the same second and type.
        var next: [String: Int] = [:]
        return refs.compactMap { ref in
            let file = copies[ref.id] ?? ref.fileURL
            let ext = file.pathExtension.isEmpty ? "jpg" : file.pathExtension
            let base = "Library_" + formatter.string(from: ref.takenAt)
            let plain = base + "." + ext
            let number = next[plain] ?? 1
            next[plain] = number + 1
            let name = number == 1 ? plain : "\(base)_\(number).\(ext)"
            let target = directory.appendingPathComponent(name)
            do {
                try FileManager.default.linkItem(at: file, to: target)
            } catch {
                do { try FileManager.default.copyItem(at: file, to: target) } catch { return nil }
                PhotoFiles.protect(target)
            }
            return target
        }
    }
}

extension UIApplication {
    /// The view controller currently on screen, for presenting UIKit sheets from SwiftUI.
    var topViewController: UIViewController? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        // Never the lock screen: what is shown over it could be used without the passcode.
        let windows = scene?.windows.filter { !($0 is LockWindow) } ?? []
        var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
