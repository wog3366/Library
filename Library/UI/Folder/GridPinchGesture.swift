import SwiftUI
import UIKit

/// A UIKit pinch recognizer for the photo grid. Unlike a SwiftUI gesture on a ScrollView it is
/// recognised together with the scroll view's own pan, so pinching always reaches the grid.
struct GridPinchGesture: UIGestureRecognizerRepresentable {
    /// Called with the pinch scale (1 at the start) and the centre of the fingers (global coordinates).
    let onChange: (CGFloat, CGPoint) -> Void
    let onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let recognizer = UIPinchGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChange(recognizer.scale, context.converter.location(in: .global))
        case .ended, .cancelled, .failed:
            onEnd()
        default:
            break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
