import SwiftUI

/// Shows the lock screen, or the cover, over everything of Library, also over its sheets and alerts and the pages of
/// others in it.
@MainActor
final class LockWindow: UIWindow {
    private static var current: LockWindow?
    private static weak var scene: UIWindowScene?
    /// It took the passcode or Face ID to make it go away.
    private var wasLocked = false

    /// Called before Library has a window.
    static func start(_ lock: AppLock) {
        lock.onChange = { update(lock) }
        // At once, not later on the main queue: Library is not to be seen in the app switcher.
        func observe(_ name: Notification.Name, _ act: @escaping @MainActor (UIWindowScene) -> Void) {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
                MainActor.assumeIsolated {
                    if let scene = notification.object as? UIWindowScene {
                        DiagLog.shared.note("E \(name.rawValue) \(scene.activationState.rawValue)")
                        act(scene)
                        DiagLog.shared.note("e \(name.rawValue) covered \(lock.isCovered) window \(current != nil)")
                    }
                }
            }
        }
        observe(UIScene.willConnectNotification) { scene in
            if self.scene !== scene { current = nil }
            self.scene = scene
            lock.start()
            update(lock)
        }
        observe(UIScene.willDeactivateNotification) { _ in lock.cover() }
        observe(UIScene.didEnterBackgroundNotification) { _ in
            lock.lock()
            // Without a passcode: with the side button, the cover was just taken off again (`appeared`).
            lock.cover()
        }
        // It was in the background, whether iOS said so or not.
        observe(UIScene.willEnterForegroundNotification) { _ in lock.lock() }
        observe(UIScene.didActivateNotification) { _ in lock.appeared() }
    }

    private static func update(_ lock: AppLock) {
        guard lock.isLocked || lock.isCovered else {
            guard let window = current else { return }
            current = nil
            window.isUserInteractionEnabled = false
            if window.isKeyWindow { window.windowScene?.windows.first { !($0 is LockWindow) }?.makeKey() }
            // The padlock is seen to open.
            UIView.animate(withDuration: window.wasLocked ? 0.35 : 0.2, delay: window.wasLocked ? 0.1 : 0, options: .curveEaseOut) {
                window.alpha = 0
            } completion: { _ in
                window.isHidden = true
            }
            return
        }
        guard let scene else { return }
        let window = current ?? make(for: lock, in: scene)
        current = window
        // Only covered, Library goes on where it was, also with the keyboard.
        guard lock.isLocked else { return }
        // The keyboard would be above the lock.
        scene.windows.forEach { $0.endEditing(true) }
        window.makeKey()
        window.wasLocked = true
    }

    private static func make(for lock: AppLock, in scene: UIWindowScene) -> LockWindow {
        let window = LockWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.tintColor = .white
        // First only a color, on the screen at once. To draw the rest takes longer, the first time up to 7 seconds in a
        // simulator (CI, 2026-12-22), and for so long the app switcher would show what is under it.
        window.backgroundColor = UIColor(red: 0.17, green: 0.13, blue: 0.40, alpha: 1)
        window.rootViewController = UIViewController()
        window.isHidden = false
        CATransaction.flush()
        let screen = UIHostingController(rootView: LockScreen(lock: lock, onlyHides: !lock.isLocked && !lock.isOn))
        screen.view.backgroundColor = .clear
        // For VoiceOver there is nothing behind it.
        screen.view.accessibilityViewIsModal = true
        window.rootViewController = screen
        window.layoutIfNeeded()
        CATransaction.flush()
        return window
    }
}
