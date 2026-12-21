import SwiftUI
import UIKit

/// A corner (an L) or a side (a short bar) of the crop frame, drawn at the centre of its frame.
struct CropHandleMark: Shape {
    let handle: CropHandle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset: CGFloat = 1.5
        let sx: CGFloat = handle.movesLeft ? 1 : (handle.movesRight ? -1 : 0)
        let sy: CGFloat = handle.movesTop ? 1 : (handle.movesBottom ? -1 : 0)
        let bend = CGPoint(x: rect.midX - sx * inset, y: rect.midY - sy * inset)
        if handle.isCorner {
            let length: CGFloat = 18
            path.move(to: CGPoint(x: bend.x + sx * length, y: bend.y))
            path.addLine(to: bend)
            path.addLine(to: CGPoint(x: bend.x, y: bend.y + sy * length))
        } else if sx != 0 {
            path.move(to: CGPoint(x: bend.x, y: bend.y - 9))
            path.addLine(to: CGPoint(x: bend.x, y: bend.y + 9))
        } else {
            path.move(to: CGPoint(x: bend.x - 9, y: bend.y))
            path.addLine(to: CGPoint(x: bend.x + 9, y: bend.y))
        }
        return path
    }
}

/// Rule-of-thirds guide lines.
struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 1...2 {
            let x = rect.minX + rect.width * CGFloat(step) / 3
            let y = rect.minY + rect.height * CGFloat(step) / 3
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

/// Pinching and moving the photo under the crop frame. UIKit recognisers, so that one or two fingers
/// move it and two fingers zoom it at once, as in Photos. Whenever a finger comes or goes, the
/// gesture starts again from what is shown (`onBegin`), so nothing jumps.
struct CropGestureLayer: UIViewRepresentable {
    var onBegin: () -> Void
    /// Scale since the last start, how far the fingers' middle moved, and where it was at the start.
    var onChange: (_ scale: CGFloat, _ translation: CGSize, _ anchor: CGPoint) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        pan.maximumNumberOfTouches = 2
        pinch.delegate = context.coordinator
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(pan)
        context.coordinator.view = view
        context.coordinator.pinch = pinch
        context.coordinator.pan = pan
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CropGestureLayer
        weak var view: UIView?
        weak var pinch: UIPinchGestureRecognizer?
        weak var pan: UIPanGestureRecognizer?
        private var running = false
        private var start: CGPoint = .zero
        private var touches = 0

        init(parent: CropGestureLayer) {
            self.parent = parent
            super.init()
        }

        private func isActive(_ recognizer: UIGestureRecognizer?) -> Bool {
            recognizer?.state == .began || recognizer?.state == .changed
        }

        /// The fingers' middle and how many fingers, from whichever recogniser is running.
        private func fingers(in view: UIView) -> (point: CGPoint, count: Int)? {
            if let pan, isActive(pan) { return (pan.location(in: view), pan.numberOfTouches) }
            if let pinch, isActive(pinch) { return (pinch.location(in: view), pinch.numberOfTouches) }
            return nil
        }

        private func restart(in view: UIView) {
            guard let current = fingers(in: view) else { return }
            parent.onBegin()
            start = current.point
            touches = current.count
            pinch?.scale = 1
        }

        @objc func handle(_ recognizer: UIGestureRecognizer) {
            guard let view else { return }
            switch recognizer.state {
            case .began:
                running = true
                restart(in: view)
            case .changed:
                guard running, let current = fingers(in: view) else { return }
                if current.count != touches {
                    restart(in: view)
                    return
                }
                let scale = isActive(pinch) ? (pinch?.scale ?? 1) : 1
                parent.onChange(scale, CGSize(width: current.point.x - start.x, height: current.point.y - start.y), start)
            default:
                if isActive(pinch) || isActive(pan) {
                    restart(in: view)
                } else if running {
                    running = false
                    parent.onEnd()
                }
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === pinch || other === pan
        }
    }
}
