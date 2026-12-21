import UIKit

/// Hands photos to the system share sheet (save to Photos, AirDrop, other apps…).
@MainActor
enum ExportService {
    /// `completion` runs when the share sheet has closed (or could not open).
    static func share(_ refs: [PhotoRef], completion: (() -> Void)? = nil) {
        guard !refs.isEmpty else {
            completion?()
            return
        }
        let urls = prepareFiles(refs)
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

    /// Links (or copies) the files under readable names in a temporary folder.
    static func prepareFiles(_ refs: [PhotoRef]) -> [URL] {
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
            let ext = ref.fileURL.pathExtension.isEmpty ? "jpg" : ref.fileURL.pathExtension
            let base = "Library_" + formatter.string(from: ref.takenAt)
            let plain = base + "." + ext
            let number = next[plain] ?? 1
            next[plain] = number + 1
            let name = number == 1 ? plain : "\(base)_\(number).\(ext)"
            let target = directory.appendingPathComponent(name)
            do {
                try FileManager.default.linkItem(at: ref.fileURL, to: target)
            } catch {
                do { try FileManager.default.copyItem(at: ref.fileURL, to: target) } catch { return nil }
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
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
