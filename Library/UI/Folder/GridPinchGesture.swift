import SwiftUI
import UIKit

/// Adds a pinch recognizer to the UIScrollView that hosts this view (place it inside a ScrollView).
///
/// SwiftUI gestures attached to a ScrollView compete with its scrolling (iOS 26 SDK), so the grid's
/// pinch lives on the scroll view itself and is recognised together with the scroll view's own pan.
/// The view itself is invisible and never receives touches.
struct ScrollViewPinch: UIViewRepresentable {
    /// Called with the pinch scale (1 at the start) and the centre of the fingers in window coordinates.
    var onChange: (CGFloat, CGPoint) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onEnd = onEnd
    }

    static func dismantleUIView(_ view: FinderView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// Finds the nearest UIScrollView above it whenever it enters a window.
    final class FinderView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                coordinator?.detach()
                return
            }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            coordinator?.attach(to: ancestor as? UIScrollView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onChange: ((CGFloat, CGPoint) -> Void)?
        var onEnd: (() -> Void)?
        private weak var scrollView: UIScrollView?
        private lazy var recognizer: UIPinchGestureRecognizer = {
            let recognizer = UIPinchGestureRecognizer(target: self, action: #selector(handle(_:)))
            recognizer.delegate = self
            return recognizer
        }()

        func attach(to scrollView: UIScrollView?) {
            guard scrollView !== self.scrollView else { return }
            detach()
            guard let scrollView else { return }
            scrollView.addGestureRecognizer(recognizer)
            self.scrollView = scrollView
        }

        func detach() {
            scrollView?.removeGestureRecognizer(recognizer)
            scrollView = nil
        }

        @objc private func handle(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                onChange?(recognizer.scale, recognizer.location(in: nil))
            case .ended, .cancelled, .failed:
                onEnd?()
            default:
                break
            }
        }

        /// Only together with the scroll view's own pan: a pinch must never also count as a tap on a photo.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer === scrollView?.panGestureRecognizer
        }
    }
}
