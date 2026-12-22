import UIKit

/// Auto-lock is off while anything needs the screen on: a slideshow playing, photos being saved.
@MainActor
enum AutoLock {
    private static var owners = Set<ObjectIdentifier>()

    static func disable(for owner: AnyObject) {
        owners.insert(ObjectIdentifier(owner))
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func enable(for owner: AnyObject) {
        owners.remove(ObjectIdentifier(owner))
        UIApplication.shared.isIdleTimerDisabled = !owners.isEmpty
    }
}

/// Stops auto-lock and asks for time to finish if Library goes to the background.
@MainActor
final class KeepAwake {
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        AutoLock.disable(for: self)
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Library work") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    func end() {
        AutoLock.enable(for: self)
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
