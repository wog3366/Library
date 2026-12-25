import UIKit

/// In place of the App Store when the owner looks at the free version ("無料版として表示"), and in UI tests. Pro costs
/// ¥500 here, too, but nothing is paid. What was bought is remembered as the App Store would, for "購入を復元".
final class PretendShop: ProShop {
    private static let price = "¥500"

    func price() async throws -> String { Self.price }

    func buy() async throws -> ProPurchase {
        guard await isConfirmed() else { return .cancelled }
        UserDefaults.standard.set(true, forKey: SettingsKeys.pretendedPurchase)
        return .bought
    }

    func isOwned() async -> Bool { UserDefaults.standard.bool(forKey: SettingsKeys.pretendedPurchase) }
    func restore() async throws -> Bool { true }
    func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }

    /// Asks where the App Store would show its own page.
    private func isConfirmed() async -> Bool {
        guard let presenter = UIApplication.shared.topViewController else { return false }
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(title: "Library Pro  \(Self.price)",
                                          message: String(localized: "試しの購入です。お金はかかりません。"), preferredStyle: .alert)
            let buy = UIAlertAction(title: String(localized: "購入"), style: .default) { _ in answer.resume(returning: true) }
            alert.addAction(UIAlertAction(title: String(localized: "キャンセル"), style: .cancel) { _ in answer.resume(returning: false) })
            alert.addAction(buy)
            alert.preferredAction = buy
            presenter.present(alert, animated: true)
        }
    }
}
