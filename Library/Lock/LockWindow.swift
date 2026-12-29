import SwiftUI

/// Shows the lock screen over everything of Library, also over its sheets and alerts and the pages of others in it, and
/// black over all of that while Library is not in front.
@MainActor
final class LockWindow: UIWindow {
    private static var current: LockWindow?
    private static weak var scene: UIWindowScene?

    /// Called before Library has a window.
    static func start(_ lock: AppLock) {
        lock.onChange = { update(lock) }
        // At once, not later on the main queue: Library is not to be seen in the app switcher.
        func observe(_ name: Notification.Name, _ act: @escaping @MainActor (UIWindowScene) -> Void) {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
                MainActor.assumeIsolated {
                    if let scene = notification.object as? UIWindowScene { act(scene) }
                }
            }
        }
        observe(UIScene.willConnectNotification) { scene in
            if self.scene !== scene { current = nil }
            self.scene = scene
            lock.start()
            update(lock)
        }
        observe(UIScene.willDeactivateNotification) { _ in lock.cover(inBackground: false) }
        observe(UIScene.didEnterBackgroundNotification) { _ in
            // With the side button, the cover was just taken off again (`appeared`).
            lock.cover()
            lock.lock()
        }
        // It was in the background, whether iOS said so or not.
        observe(UIScene.willEnterForegroundNotification) { _ in lock.lock() }
        observe(UIScene.didActivateNotification) { _ in lock.appeared() }
    }

    private static func update(_ lock: AppLock) {
        guard let scene else { return }
        // Cover the existing windows before building a new lock screen, which can take a moment.
        if lock.isCovered, lock.isLocked, current == nil { CoverView.cover(scene) { lock.appeared() } }
        if lock.isLocked { show(lock, in: scene) } else { hide() }
        // Cover the new lock window as well.
        if lock.isCovered { CoverView.cover(scene) { lock.appeared() } } else { CoverView.uncover(slowly: lock.isLocked) }
    }

    private static func show(_ lock: AppLock, in scene: UIWindowScene) {
        guard current == nil else { return }
        let window = LockWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let appearance = UserDefaults.standard.string(forKey: SettingsKeys.appearance)
        if let scheme = AppearanceMode.preferredScheme(for: appearance) {
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        }
        let screen = UIHostingController(rootView: LockScreen(lock: lock))
        // For VoiceOver there is nothing behind it.
        screen.view.accessibilityViewIsModal = true
        window.rootViewController = screen
        // The keyboard would be above the lock.
        scene.windows.forEach { $0.endEditing(true) }
        window.makeKeyAndVisible()
        current = window
    }

    private static func hide() {
        guard let window = current else { return }
        current = nil
        window.isUserInteractionEnabled = false
        if window.isKeyWindow { window.windowScene?.windows.first { !($0 is LockWindow) }?.makeKey() }
        // The padlock is seen to open.
        UIView.animate(withDuration: 0.35, delay: 0.1, options: .curveEaseOut) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
        }
    }
}

/// Black over a window. It lies in the window that is there: that shows in the app switcher with the next frame, while
/// another window has to be taken in by iOS first, and is sometimes too late.
private final class CoverView: UIView {
    /// Nearly black.
    private static let color = UIColor(white: 0.08, alpha: 1)
    private static var covers: [CoverView] = []

    private let onTap: () -> Void

    private init(over window: UIWindow, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: window.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = Self.color
        // Also above what comes into the window meanwhile.
        layer.zPosition = 10_000
        isAccessibilityElement = true
        accessibilityViewIsModal = true
        accessibilityLabel = "Library"
        accessibilityIdentifier = "lock.cover"
        // Whoever can tap it has Library in front.
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        window.addSubview(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func tapped() {
        guard window?.windowScene?.activationState == .foregroundActive else { return }
        onTap()
    }

    static func cover(_ scene: UIWindowScene, onTap: @escaping () -> Void) {
        for window in scene.windows where !covers.contains(where: { $0.superview === window }) {
            covers.append(CoverView(over: window, onTap: onTap))
        }
        CATransaction.flush()
    }

    /// Slowly over the lock screen, which looks different.
    static func uncover(slowly: Bool) {
        let old = covers
        covers = []
        guard !old.isEmpty else { return }
        guard !UIAccessibility.isReduceMotionEnabled else {
            old.forEach { $0.removeFromSuperview() }
            CATransaction.flush()
            return
        }
        old.forEach { $0.isUserInteractionEnabled = false }
        UIView.animate(withDuration: slowly ? 0.25 : 0.16, delay: 0, options: .curveEaseOut) {
            old.forEach { $0.alpha = 0 }
        } completion: { _ in
            old.forEach { $0.removeFromSuperview() }
        }
    }
}
