import UIKit

/// Sees to the swipe back to the previous screen for a view that can hide the navigation bar: UIKit
/// refuses both of its swipes (from the edge and, since iOS 26, across the content) while the bar is
/// hidden. While the view is on screen, this stands in for the delegate of both.
@MainActor
final class SwipeBack {
    /// Whether a swipe across the content may go back now. The one from the edge always may.
    var mayBegin: () -> Bool = { true }
    private var delegates: [SwipeBackDelegate] = []

    /// Call it when `view` has moved to a window, or left it, and until then whenever it is laid out: in
    /// the window it may still be without a navigation controller. Called again, it does nothing.
    func follow(_ view: UIView) {
        guard view.window != nil else {
            delegates.forEach { $0.restore() }
            delegates = []
            return
        }
        guard delegates.isEmpty, let navigation = Self.navigationController(around: view) else { return }
        for recognizer in [navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer] {
            guard let recognizer, !(recognizer.delegate is SwipeBackDelegate) else { continue }
            let delegate = SwipeBackDelegate(navigation: navigation, recognizer: recognizer) { [weak self] in
                self?.mayBegin() ?? false
            }
            recognizer.delegate = delegate
            delegates.append(delegate)
        }
    }

    private static func navigationController(around view: UIView) -> UINavigationController? {
        var responder: UIResponder? = view.next
        while let current = responder {
            if let controller = current as? UIViewController { return controller.navigationController }
            responder = current.next
        }
        return nil
    }
}

/// Stands in for UIKit's own delegate of a swipe back. UIKit's is asked nothing meanwhile: with the bar
/// hidden it turns the touches away before they reach the swipe (in a private delegate method, seen in
/// the simulator), so handing on what is not answered here kept the swipe from working.
@MainActor
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    private weak var navigation: UINavigationController?
    private weak var recognizer: UIGestureRecognizer?
    private weak var original: (any UIGestureRecognizerDelegate)?
    private let mayBegin: () -> Bool

    init(navigation: UINavigationController, recognizer: UIGestureRecognizer, mayBegin: @escaping () -> Bool) {
        self.navigation = navigation
        self.recognizer = recognizer
        self.mayBegin = mayBegin
        original = recognizer.delegate
    }

    /// Gives the swipe back its own delegate.
    func restore() {
        guard let recognizer, recognizer.delegate === self else { return }
        recognizer.delegate = original
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation, navigation.viewControllers.count > 1,
              navigation.transitionCoordinator == nil else { return false }
        // The swipe from the edge: the recognizer itself only begins at the edge.
        guard gestureRecognizer === navigation.interactiveContentPopGestureRecognizer,
              let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        // Across the content only a swipe toward the previous screen goes back, so that scrolling
        // the photos stays scrolling.
        var moved = pan.translation(in: pan.view)
        if moved == .zero { moved = pan.velocity(in: pan.view) }
        let towardBack = navigation.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -moved.x : moved.x
        return towardBack > abs(moved.y) && mayBegin()
    }
}
