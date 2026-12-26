#if DEBUG
import UIKit

/// In place of the App Store in UI tests (`-uiTestFree`). Pro costs ¥500 here, too, but nothing is paid.
final class PretendShop: ProShop {
    private static let price = "¥500"
    private var isBought = false

    func price() async throws -> String { Self.price }

    func buy() async throws -> ProPurchase {
        guard await isConfirmed() else { return .cancelled }
        isBought = true
        return .bought
    }

    func isOwned() async -> Bool { isBought }
    func restore() async throws -> Bool { true }
    func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }

    /// Asks where the App Store would show its own page.
    private func isConfirmed() async -> Bool {
        guard let presenter = UIApplication.shared.topViewController else { return false }
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(title: "Library Pro  \(Self.price)", message: "お金はかかりません。", preferredStyle: .alert)
            let buy = UIAlertAction(title: "購入", style: .default) { _ in answer.resume(returning: true) }
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in answer.resume(returning: false) })
            alert.addAction(buy)
            alert.preferredAction = buy
            presenter.present(alert, animated: true)
        }
    }
}
#endif
