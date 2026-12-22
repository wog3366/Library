import UIKit

/// In the middle of an online photo that is not there yet: it is being read, or could not be.
final class OnlineStatusView: UIView {
    enum State {
        case none
        case loading
        case failed
    }

    private(set) var state = State.none
    private let spinner = UIActivityIndicatorView(style: .large)
    private let symbol = UIImageView()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        spinner.color = .systemGray
        symbol.image = UIImage(systemName: "icloud.slash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .light))
        symbol.tintColor = .systemGray
        symbol.isHidden = true
        for view in [spinner, symbol] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: centerXAnchor),
                view.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(_ state: State) {
        self.state = state
        state == .loading ? spinner.startAnimating() : spinner.stopAnimating()
        symbol.isHidden = state != .failed
        isAccessibilityElement = state == .failed
        accessibilityLabel = state == .failed ? String(localized: "読み込めませんでした") : nil
    }
}
