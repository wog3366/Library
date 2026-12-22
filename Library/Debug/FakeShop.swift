#if DEBUG
/// In place of the App Store while UI tests run: Pro costs ¥500, and is bought at once.
final class FakeShop: ProShop {
    private var isBought = false

    func price() async throws -> String { "¥500" }

    func buy() async throws -> ProPurchase {
        try await Task.sleep(for: .seconds(0.5))
        isBought = true
        return .bought
    }

    func isOwned() async -> Bool { isBought }
    func restore() async throws -> Bool { true }
    func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }
}
#endif
