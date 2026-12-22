import Foundation
import Observation
import SwiftData

/// The free version of Library shows a banner below the folders and the photos, and keeps 500 photos. Pro, which is
/// bought once, has neither.
///
/// The build setting LIBRARY_EDITION says which Library is built. "personal" is the owner's own: it is always Pro and
/// never asks the App Store. "store" is the one for the App Store.
@MainActor
@Observable
final class Pro {
    nonisolated static let productID = "io.github.wog3366.library.pro"
    /// How many photos the free version keeps, in all folders together.
    nonisolated static let freePhotos = 500

    private(set) var isOn: Bool
    /// As the App Store writes it, once it has answered.
    private(set) var price: String?
    private(set) var isLoadingPrice = false
    /// Buying, or looking for an earlier purchase.
    private(set) var isBusy = false
    /// It is bought as soon as someone else agrees (Ask to Buy).
    private(set) var isAwaitingApproval = false
    /// What went wrong, until it was read.
    var problem: AppAlert?

    /// It was bought since Library was started. The App Store's list of what is owned may not have it yet.
    @ObservationIgnored private var isBoughtNow = false
    @ObservationIgnored private let shop: ProShop?
    @ObservationIgnored private let freePhotos: Int
    @ObservationIgnored private let defaults: UserDefaults

    /// Without a shop it is the owner's own Library.
    init(shop: ProShop?, freePhotos: Int = Pro.freePhotos, defaults: UserDefaults = .standard) {
        self.shop = shop
        self.freePhotos = freePhotos
        self.defaults = defaults
        // What the App Store said last, until it answers.
        isOn = shop == nil || defaults.bool(forKey: SettingsKeys.pro)
    }

    static func make() -> Pro {
        #if DEBUG
        if let freePhotos = DebugSeeder.freePhotos { return Pro(shop: FakeShop(), freePhotos: freePhotos) }
        #endif
        return Pro(shop: edition == "personal" ? nil : AppStoreShop())
    }

    static var edition: String? { Bundle.main.object(forInfoDictionaryKey: "LibraryEdition") as? String }

    var isPersonal: Bool { shop == nil }
    /// How many photos can be kept; nil for any number.
    var photoLimit: Int? { isOn ? nil : freePhotos }

    /// Follows what is bought and given back, also outside of Library, for as long as it runs.
    func start() {
        guard let shop else { return }
        Task { for await isOwned in shop.changes() { learn(isOwned: isOwned) } }
        Task { await refresh() }
    }

    func loadPrice() async {
        guard let shop, price == nil, !isLoadingPrice else { return }
        isLoadingPrice = true
        price = try? await shop.price()
        isLoadingPrice = false
    }

    func buy() async {
        await work(orSay: String(localized: "購入できませんでした")) { shop in
            switch try await shop.buy() {
            case .bought: self.learn(isOwned: true)
            case .awaitingApproval: self.isAwaitingApproval = true
            case .cancelled: break
            }
        }
    }

    func restore() async {
        let title = String(localized: "購入を復元できませんでした")
        await work(orSay: title) { shop in
            guard try await shop.restore() else { return }
            await self.refresh()
            guard !self.isOn else { return }
            self.problem = AppAlert(title: title, message: String(localized: "この Apple Account で Library Pro を購入した記録はありませんでした。"))
        }
    }

    private func work(orSay title: String, _ work: (ProShop) async throws -> Void) async {
        guard let shop, !isBusy else { return }
        isBusy = true
        do {
            try await work(shop)
        } catch {
            problem = AppAlert(title: title, message: error.localizedDescription)
        }
        isBusy = false
    }

    private func refresh() async {
        guard let shop else { return }
        let isOwned = await shop.isOwned()
        if isOwned || !isBoughtNow { set(isOwned) }
    }

    /// From the purchase itself, or its return.
    private func learn(isOwned: Bool) {
        isBoughtNow = isOwned
        set(isOwned)
    }

    private func set(_ isOn: Bool) {
        if isOn { isAwaitingApproval = false }
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        defaults.set(isOn, forKey: SettingsKeys.pro)
    }
}

// MARK: - The free version's limit

extension LibraryStore {
    /// How many photos Library keeps. Those of linked folders are only shown, and do not count.
    var keptPhotos: Int {
        (try? context.fetchCount(FetchDescriptor<Photo>(predicate: #Predicate { !$0.isOnline }))) ?? 0
    }

    /// How many more it can keep.
    var room: Int { photoLimit.map { max(0, $0 - keptPhotos) } ?? .max }
}

extension AppAlert {
    /// The free version cannot keep that many photos.
    static func full(_ limit: Int, room: Int = 0) -> AppAlert {
        full(limit, message: room > 0 ? String(localized: "あと\(room)枚保存できます。Library Pro では、枚数の制限なく保存できます。")
                                      : String(localized: "Library Pro では、枚数の制限なく保存できます。"))
    }

    static func full(_ limit: Int, message: String) -> AppAlert {
        AppAlert(title: String(localized: "無料版で保存できるのは\(limit)枚までです"), message: message, leadsToPro: true)
    }
}
