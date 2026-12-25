import StoreKit
import UIKit

/// Where Pro is sold: the App Store, or something in its place (`PretendShop`, and in tests).
@MainActor
protocol ProShop: AnyObject {
    func price() async throws -> String
    func buy() async throws -> ProPurchase
    /// Whether it was bought, and not given back.
    func isOwned() async -> Bool
    /// Looks for what was bought earlier. False when the person cancelled it.
    func restore() async throws -> Bool
    /// Tells whether it is owned now, each time it was bought or given back outside of Library.
    func changes() -> AsyncStream<Bool>
}

enum ProPurchase {
    case bought
    case awaitingApproval
    case cancelled
}

enum ProShopError: LocalizedError {
    case notForSale
    case notConfirmed

    var errorDescription: String? {
        switch self {
        case .notForSale: String(localized: "App Store に接続できませんでした。時間をおいて、もう一度お試しください。")
        case .notConfirmed: String(localized: "購入を確認できませんでした。「購入を復元」をお試しください。")
        }
    }
}

/// The App Store. It keeps what was bought on the iPhone, so that is known without a connection, too.
final class AppStoreShop: ProShop {
    private var found: Product?

    private func product() async throws -> Product {
        if let found { return found }
        guard let product = try await Product.products(for: [Pro.productID]).first else { throw ProShopError.notForSale }
        found = product
        return product
    }

    func price() async throws -> String { try await product().displayPrice }

    func buy() async throws -> ProPurchase {
        let product = try await product()
        let scenes = UIApplication.shared.connectedScenes
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return .cancelled }
        switch try await product.purchase(confirmIn: scene) {
        case .success(.verified(let transaction)):
            await transaction.finish()
            return .bought
        case .success(.unverified): throw ProShopError.notConfirmed
        case .pending: return .awaitingApproval
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func isOwned() async -> Bool { await owns(besides: nil) }

    private func owns(besides returned: Transaction.ID?) async -> Bool {
        for await case .verified(let transaction) in Transaction.currentEntitlements(for: Pro.productID)
        where transaction.revocationDate == nil && transaction.id != returned { return true }
        return false
    }

    func restore() async throws -> Bool {
        do {
            try await AppStore.sync()
            return true
        } catch StoreKitError.userCancelled {
            return false
        }
    }

    func changes() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let task = Task {
                for await case .verified(let transaction) in Transaction.updates where transaction.productID == Pro.productID {
                    await transaction.finish()
                    // The list of what is owned can be a moment behind: it is only asked about other purchases.
                    let isOwned = transaction.revocationDate == nil ? true : await owns(besides: transaction.id)
                    continuation.yield(isOwned)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
