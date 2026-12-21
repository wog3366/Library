import SwiftUI
import UIKit

/// Plays a `ViewerSession.Transition`: the photo moves between two rectangles while the
/// background fades. UIKit hands the animation to Core Animation, which draws every frame outside
/// the app's main thread, so the work of setting up the viewer cannot make it stutter.
struct HeroTransitionView: UIViewRepresentable {
    let transition: ViewerSession.Transition
    let onFinish: (UUID) -> Void

    func makeUIView(context: Context) -> HeroView {
        HeroView()
    }

    func updateUIView(_ view: HeroView, context: Context) {
        view.onFinish = onFinish
        view.run(transition)
    }

    final class HeroView: UIView {
        var onFinish: ((UUID) -> Void)?
        private let background = UIView()
        private let imageView = UIImageView()
        private var runningID: UUID?
        private var animator: UIViewPropertyAnimator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            background.frame = bounds
            background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(background)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            addSubview(imageView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        func run(_ transition: ViewerSession.Transition) {
            guard runningID != transition.id else { return }
            runningID = transition.id
            animator?.stopAnimation(true)

            background.backgroundColor = transition.backgroundColor
            background.alpha = transition.backgroundFrom
            imageView.image = transition.image
            imageView.backgroundColor = transition.image == nil ? .secondarySystemFill : .clear
            imageView.alpha = 1
            imageView.frame = transition.from

            let animator: UIViewPropertyAnimator
            if let target = transition.to {
                // With only a damping ratio, the spring settles exactly within the duration.
                animator = UIViewPropertyAnimator(duration: transition.duration,
                                                  timingParameters: UISpringTimingParameters(dampingRatio: transition.dampingRatio))
                animator.addAnimations { [imageView, background] in
                    imageView.frame = target
                    background.alpha = transition.backgroundTo
                }
            } else {
                animator = UIViewPropertyAnimator(duration: transition.duration, curve: .easeOut) { [imageView, background] in
                    imageView.alpha = 0
                    background.alpha = transition.backgroundTo
                }
            }
            let id = transition.id
            animator.addCompletion { [weak self] _ in
                self?.onFinish?(id)
            }
            animator.startAnimation()
            self.animator = animator
        }
    }
}
