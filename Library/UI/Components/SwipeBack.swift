import SwiftUI
import UIKit

/// Keeps the swipe back to the previous screen while `active`, for a screen that hides its
/// navigation bar: UIKit refuses both of its swipes (from the edge and, since iOS 26, across the
/// content) while the bar is hidden.
struct SwipeBackWhileBarHidden: UIViewRepresentable {
    let active: Bool

    func makeUIView(context: Context) -> Anchor {
        Anchor()
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.active = active
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.active = false
    }

    /// Finds the navigation controller from where it sits, and stands in for the delegate of its
    /// swipes while active and on screen.
    final class Anchor: UIView {
        var active = false {
            didSet {
                if active != oldValue { refresh() }
            }
        }
        private var delegates: [SwipeBackDelegate] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }

        private func refresh() {
            if active, window != nil {
                install()
            } else {
                delegates.forEach { $0.restore() }
                delegates = []
            }
        }

        private func install() {
            guard delegates.isEmpty, let navigation = enclosingNavigationController else { return }
            for recognizer in [navigation.interactivePopGestureRecognizer,
                               navigation.interactiveContentPopGestureRecognizer] {
                guard let recognizer, !(recognizer.delegate is SwipeBackDelegate) else { continue }
                let delegate = SwipeBackDelegate(navigation: navigation, recognizer: recognizer)
                recognizer.delegate = delegate
                delegates.append(delegate)
            }
        }

        private var enclosingNavigationController: UINavigationController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController {
                    return controller.navigationController
                }
                responder = current.next
            }
            return nil
        }
    }
}

/// Stands in for UIKit's own delegate of a swipe back and asks it everything else; only whether to
/// begin is answered here, since with the bar hidden UIKit always says no.
@MainActor
final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    private weak var navigation: UINavigationController?
    private weak var recognizer: UIGestureRecognizer?
    /// Read by the forwarding below, which UIKit calls on the main thread.
    nonisolated(unsafe) private weak var original: (any UIGestureRecognizerDelegate)?

    init(navigation: UINavigationController, recognizer: UIGestureRecognizer) {
        self.navigation = navigation
        self.recognizer = recognizer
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
        guard gestureRecognizer === navigation.interactiveContentPopGestureRecognizer else {
            // The swipe from the edge: the recognizer itself only begins at the edge.
            return true
        }
        // Across the content only a swipe toward the previous screen goes back, so that scrolling
        // the photos stays scrolling.
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return original?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? false
        }
        var moved = pan.translation(in: pan.view)
        if moved == .zero { moved = pan.velocity(in: pan.view) }
        let towardBack = navigation.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -moved.x : moved.x
        return towardBack > abs(moved.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        true
    }

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }
}
