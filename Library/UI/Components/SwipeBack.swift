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

/// Stands in for UIKit's own delegate of a swipe back. UIKit's is asked nothing meanwhile: with the bar
/// hidden it turns the touches away before they reach the swipe (in a private delegate method, seen in
/// the simulator), so handing on what is not answered here kept the swipe from working.
@MainActor
final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    private weak var navigation: UINavigationController?
    private weak var recognizer: UIGestureRecognizer?
    private weak var original: (any UIGestureRecognizerDelegate)?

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
        // The swipe from the edge: the recognizer itself only begins at the edge.
        guard gestureRecognizer === navigation.interactiveContentPopGestureRecognizer,
              let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        // Across the content only a swipe toward the previous screen goes back, so that scrolling
        // the photos stays scrolling.
        var moved = pan.translation(in: pan.view)
        if moved == .zero { moved = pan.velocity(in: pan.view) }
        let towardBack = navigation.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -moved.x : moved.x
        return towardBack > abs(moved.y)
    }
}
