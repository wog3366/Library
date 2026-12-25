import Foundation
import Observation
import SwiftData

/// The free version of Library shows a banner below the folders and the photos, and keeps 500 photos. Pro, which is
/// bought once, has neither.
///
/// The build setting LIBRARY_EDITION says which Library is built. "personal" is the owner's own: it is Pro and never asks
/// the App Store, but can show itself as others have it ("無料版として表示"). "store" is the one for the App Store.
@MainActor
@Observable
final class Pro {
    nonisolated static let productID = "io.github.wog3366.library.pro"
    /// How many photos the free version keeps, in all folders together.
    nonisolated static let freePhotos = 500

    private(set) var isOn: Bool
    /// The owner's own Library.
    let isPersonal: Bool
    /// "無料版として表示" in it.
    private(set) var showsFreeVersion: Bool
    /// As the App Store writes it, once it has answered.
    private(set) var price: String?
    private(set) var isLoadingPrice = false
    /// Buying, or looking for an earlier purchase.
    private(set) var isBusy = false
    /// It is bought as soon as someone else agrees (Ask to Buy).
    private(set) var isAwaitingApproval = false
    /// What came of it, until it was read (`proNotice`).
    var notice: AppAlert?

    /// It was bought since Library was started. The App Store's list of what is owned may not have it yet.
    @ObservationIgnored private var isBoughtNow = false
    @ObservationIgnored private let shop: ProShop
    @ObservationIgnored private let freePhotos: Int
    @ObservationIgnored private let defaults: UserDefaults

    init(shop: ProShop, isPersonal: Bool = false, freePhotos: Int = Pro.freePhotos, defaults: UserDefaults = .standard) {
        self.shop = shop
        self.isPersonal = isPersonal
        self.freePhotos = freePhotos
        self.defaults = defaults
        let showsFreeVersion = isPersonal && defaults.bool(forKey: SettingsKeys.showsFreeVersion)
        self.showsFreeVersion = showsFreeVersion
        // What the App Store said last, until it answers.
        isOn = isPersonal && !showsFreeVersion || defaults.bool(forKey: SettingsKeys.pro)
    }

    static func make() -> Pro {
        #if DEBUG
        if let freePhotos = DebugSeeder.freePhotos { return Pro(shop: PretendShop(), freePhotos: freePhotos) }
        #endif
        let isPersonal = edition == "personal"
        return Pro(shop: isPersonal ? PretendShop() : AppStoreShop(), isPersonal: isPersonal)
    }

    static var edition: String? { Bundle.main.object(forInfoDictionaryKey: "LibraryEdition") as? String }

    /// Whether there is anything to buy, or to restore.
    var isForSale: Bool { !isPersonal || showsFreeVersion }
    /// How many photos can be kept; nil for any number.
    var photoLimit: Int? { isOn ? nil : freePhotos }

    /// Turned on, it is each time as if Library had just been installed: Pro that was bought before has to be restored.
    func showFreeVersion(_ shows: Bool) {
        guard isPersonal, shows != showsFreeVersion else { return }
        showsFreeVersion = shows
        defaults.set(shows, forKey: SettingsKeys.showsFreeVersion)
        defaults.removeObject(forKey: SettingsKeys.pro)
        isBoughtNow = false
        isOn = !shows
    }

    /// Follows what is bought and given back, also outside of Library, for as long as it runs.
    func start() {
        guard !isPersonal else { return }
        Task { for await isOwned in shop.changes() { learn(isOwned: isOwned) } }
        Task { await refresh() }
    }

    func loadPrice() async {
        guard price == nil, !isLoadingPrice else { return }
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

    /// Usually the App Store has already said by itself that Pro was bought, also after Library was installed again
    /// (`start`). This asks it once more.
    func restore() async {
        let title = String(localized: "購入を復元できませんでした")
        await work(orSay: title) { shop in
            guard try await shop.restore() else { return }
            await self.refresh()
            self.notice = self.isOn
                ? AppAlert(title: String(localized: "購入を復元しました"), message: "")
                : AppAlert(title: title, message: String(localized: "この Apple Account で Library Pro を購入した記録はありませんでした。"))
        }
    }

    private func work(orSay title: String, _ work: (ProShop) async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        do {
            try await work(shop)
        } catch {
            notice = AppAlert(title: title, message: error.localizedDescription)
        }
        isBusy = false
    }

    private func refresh() async {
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
    /// How many photos Library keeps. Those of the Photos app are only shown, and do not count.
    var keptPhotos: Int {
        (try? context.fetchCount(FetchDescriptor<Photo>(predicate: #Predicate { !$0.isOnline }))) ?? 0
    }

    /// How many more it can keep, besides those on their way in.
    var room: Int { photoLimit.map { max(0, $0 - keptPhotos - coming) } ?? .max }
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
