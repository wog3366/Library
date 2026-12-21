import SwiftUI
import UIKit

/// Drag-to-select for the photo grid, like the Photos app: in selection mode, a sideways swipe that
/// starts on a photo selects (or deselects) every photo between it and the finger; moving up or down
/// extends the range, and holding the finger near the top or bottom edge scrolls.
///
/// Like `ScrollViewPinch`, the pan recognizer is added to the hosting UIScrollView, because SwiftUI
/// gestures on a ScrollView compete with its scrolling. Vertical swipes still scroll as usual.
struct ScrollViewDragSelect: UIViewRepresentable {
    var isEnabled: Bool
    /// Where the touch started, in window coordinates. Returns false when it is not on a photo.
    var onBegin: (CGPoint) -> Bool
    /// The finger position in window coordinates (also called while the grid scrolls under it).
    var onChange: (CGPoint) -> Void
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
        let coordinator = context.coordinator
        coordinator.onBegin = onBegin
        coordinator.onChange = onChange
        coordinator.onEnd = onEnd
        coordinator.setEnabled(isEnabled)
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
        var onBegin: ((CGPoint) -> Bool)?
        var onChange: ((CGPoint) -> Void)?
        var onEnd: (() -> Void)?
        private weak var scrollView: UIScrollView?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval = 0
        /// Latest finger position in window coordinates.
        private var location: CGPoint = .zero
        private lazy var recognizer: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            recognizer.isEnabled = false
            return recognizer
        }()

        /// Distance from the visible edge where scrolling starts, and the fastest speed (points per second).
        private let edgeZone: CGFloat = 70
        private let maxSpeed: CGFloat = 1100

        func setEnabled(_ enabled: Bool) {
            if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
            if !enabled { stopAutoScroll() }
        }

        func attach(to scrollView: UIScrollView?) {
            guard scrollView !== self.scrollView else { return }
            detach()
            guard let scrollView else { return }
            scrollView.addGestureRecognizer(recognizer)
            self.scrollView = scrollView
        }

        func detach() {
            stopAutoScroll()
            scrollView?.removeGestureRecognizer(recognizer)
            scrollView = nil
        }

        @objc private func handle(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                // Selecting replaces scrolling for this touch.
                if let pan = scrollView?.panGestureRecognizer {
                    pan.isEnabled = false
                    pan.isEnabled = true
                }
                location = recognizer.location(in: nil)
                onChange?(location)
                startAutoScroll()
            case .changed:
                location = recognizer.location(in: nil)
                onChange?(location)
            case .ended, .cancelled, .failed:
                stopAutoScroll()
                onEnd?()
            default:
                break
            }
        }

        /// Only a mostly sideways swipe that starts on a photo selects; anything else scrolls.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === recognizer, let view = recognizer.view else { return true }
            let velocity = recognizer.velocity(in: view)
            guard abs(velocity.x) > abs(velocity.y) * 1.2 else { return false }
            let current = recognizer.location(in: nil)
            let translation = recognizer.translation(in: nil)
            return onBegin?(CGPoint(x: current.x - translation.x, y: current.y - translation.y)) ?? false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer === scrollView?.panGestureRecognizer
        }

        // MARK: - Scrolling near the edges

        private func startAutoScroll() {
            guard displayLink == nil else { return }
            lastTimestamp = 0
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopAutoScroll() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func step(_ link: CADisplayLink) {
            defer { lastTimestamp = link.timestamp }
            guard let scrollView, lastTimestamp > 0 else { return }
            let elapsed = CGFloat(link.timestamp - lastTimestamp)
            let point = scrollView.convert(location, from: nil)
            let insets = scrollView.adjustedContentInset
            let top = scrollView.bounds.minY + insets.top
            let bottom = scrollView.bounds.maxY - insets.bottom
            var speed: CGFloat = 0
            if point.y < top + edgeZone {
                speed = -min(1, (top + edgeZone - point.y) / edgeZone)
            } else if point.y > bottom - edgeZone {
                speed = min(1, (point.y - (bottom - edgeZone)) / edgeZone)
            }
            guard speed != 0 else { return }
            let minY = -insets.top
            let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
            let target = min(max(scrollView.contentOffset.y + speed * maxSpeed * elapsed, minY), maxY)
            guard abs(target - scrollView.contentOffset.y) > 0.1 else { return }
            scrollView.contentOffset.y = target
            onChange?(location)
        }
    }
}
