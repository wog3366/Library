import Foundation
import SwiftData
import SwiftUI

enum SettingsKeys {
    static let folderSort = "folderSort"
    static let deleteAfterImport = "deleteAfterImport"
    static let slideshowInterval = "slideshowInterval"
    static let gridColumns = "gridColumns"
    /// Columns of folder tiles on the home screen (pinch to change, like the photo grid).
    static let homeColumns = "homeColumns"
    /// `AppearanceMode` raw value.
    static let appearance = "appearance"
    /// Whether the interval slider appears for two seconds when a slideshow starts.
    static let slideshowShowsChrome = "slideshowShowsChrome"
    /// Index into `SlideshowTransition.options`.
    static let slideshowTransition = "slideshowTransition"
    /// "自動で写真を拡大する" and its targets, in tenths of the screen (`SlideshowZoom`).
    static let slideshowAutoZoom = "slideshowAutoZoom"
    static let slideshowZoomPortrait = "slideshowZoomPortrait"
    static let slideshowZoomLandscape = "slideshowZoomLandscape"
    /// The folder (its id) that images saved from other apps go into; empty or gone means "未分類".
    static let shareDestination = "shareDestination"
    /// The OAuth client made for this app in the person's own Google Cloud project. Not a secret.
    static let googleClientID = "googleClientID"
    /// `OnlineSpan` raw value: how far back Google Drive is read.
    static let onlineSpan = "onlineSpan"
    /// `PhotosChoice`: which photos were chosen in Google Photos.
    static let googlePhotosChoice = "googlePhotosChoice"
    /// Set once the photos from before 1.1.0 have been searched for GIFs.
    static let foundOlderAnimations = "foundOlderAnimations"
    /// Set when the folder with everything in the Photos app was turned off.
    static let devicePhotosOff = "devicePhotosOff"
    /// Set while there is a passcode lock. The passcode is in the keychain; see `AppLock`.
    static let passcodeLock = "passcodeLock"
    /// Whether Library Pro was bought, as the App Store said last (`Pro`).
    static let pro = "pro"
}

/// Light or dark appearance chosen in Settings. `.system` follows the iPhone.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "iPhone と同じ")
        case .light: return String(localized: "ライト")
        case .dark: return String(localized: "ダーク")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// How far back an online folder goes ("さかのぼる期間").
enum OnlineSpan: Int, CaseIterable, Identifiable {
    case week = 7
    case month = 30
    case threeMonths = 90
    case halfYear = 180
    case year = 365
    case all = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .week: return String(localized: "1週間")
        case .month: return String(localized: "1か月")
        case .threeMonths: return String(localized: "3か月")
        case .halfYear: return String(localized: "6か月")
        case .year: return String(localized: "1年")
        case .all: return String(localized: "すべて")
        }
    }

    /// The oldest time to read from; nil reads everything.
    func start(from now: Date = .now) -> Date? {
        self == .all ? nil : now.addingTimeInterval(-Double(rawValue) * 86_400)
    }

    static var chosen: OnlineSpan {
        OnlineSpan(rawValue: UserDefaults.standard.integer(forKey: SettingsKeys.onlineSpan)) ?? .all
    }
}

/// Order of folders on the home screen. "未分類" always stays first.
enum FolderSort: String, CaseIterable, Identifiable {
    case createdNewest
    case createdOldest
    case recentlyAdded
    case name
    case count
    /// The order the folders were dragged into on the home screen ("未分類" too).
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .createdNewest: return String(localized: "新しい追加順")
        case .createdOldest: return String(localized: "古い追加順")
        case .recentlyAdded: return String(localized: "写真を最近追加した順")
        case .name: return String(localized: "名前順")
        case .count: return String(localized: "枚数の多い順")
        case .custom: return String(localized: "カスタム")
        }
    }

    func sorted(_ folders: [FolderSummary]) -> [FolderSummary] {
        if self == .custom {
            return folders.sorted { $0.sortIndex != $1.sortIndex ? $0.sortIndex < $1.sortIndex : $0.createdAt < $1.createdAt }
        }
        let inbox = folders.filter(\.isInbox)
        let others = folders.filter { !$0.isInbox }
        let ordered: [FolderSummary]
        switch self {
        case .createdNewest:
            ordered = others.sorted { $0.createdAt > $1.createdAt }
        case .createdOldest:
            ordered = others.sorted { $0.createdAt < $1.createdAt }
        case .recentlyAdded:
            ordered = others.sorted { ($0.lastAddedAt ?? $0.createdAt) > ($1.lastAddedAt ?? $1.createdAt) }
        case .name:
            ordered = others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .count:
            ordered = others.sorted { $0.count != $1.count ? $0.count > $1.count : $0.createdAt > $1.createdAt }
        case .custom:
            ordered = others
        }
        return inbox + ordered
    }
}

/// Order of photos inside a folder, chosen per folder.
enum PhotoSort: String, CaseIterable, Identifiable {
    case addedNewest
    case addedOldest
    case takenNewest
    case takenOldest
    /// A new random order each time it is chosen (`Photo.shuffleIndex`, smaller first).
    /// Photos added afterwards are put first, newest first, and the rest keep their order.
    case random
    /// Arranged by hand (`Photo.sortIndex`, smaller first). New photos are put first.
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .addedNewest: return String(localized: "追加日が新しい順")
        case .addedOldest: return String(localized: "追加日が古い順")
        case .takenNewest: return String(localized: "撮影日が新しい順")
        case .takenOldest: return String(localized: "撮影日が古い順")
        case .custom: return String(localized: "カスタム")
        case .random: return String(localized: "ランダム")
        }
    }

    var descriptors: [SortDescriptor<Photo>] {
        switch self {
        case .addedNewest:
            return [SortDescriptor(\Photo.addedAt, order: .reverse)]
        case .addedOldest:
            return [SortDescriptor(\Photo.addedAt, order: .forward)]
        case .takenNewest:
            return [SortDescriptor(\Photo.takenAt, order: .reverse), SortDescriptor(\Photo.addedAt, order: .reverse)]
        case .takenOldest:
            return [SortDescriptor(\Photo.takenAt, order: .forward), SortDescriptor(\Photo.addedAt, order: .forward)]
        case .custom:
            return [SortDescriptor(\Photo.sortIndex, order: .forward), SortDescriptor(\Photo.addedAt, order: .reverse)]
        case .random:
            return [SortDescriptor(\Photo.shuffleIndex, order: .forward), SortDescriptor(\Photo.addedAt, order: .reverse)]
        }
    }
}

/// Seconds between slides. `nil` means the slideshow only moves when swiped.
enum SlideshowInterval {
    static let options: [Int?] = [1, 2, 3, 5, 10, 20, 30, 45, 60, 180, nil]
    static let defaultIndex = 3

    static func clamped(_ index: Int) -> Int {
        min(max(index, 0), options.count - 1)
    }

    static func seconds(at index: Int) -> Double? {
        options[clamped(index)].map { Double($0) }
    }

    static func label(at index: Int) -> String {
        options[clamped(index)].map { String(localized: "\($0)秒") } ?? String(localized: "自動遷移なし")
    }
}

/// How long one slide takes to fade into the next ("切り替え時間"). 0 switches at once.
enum SlideshowTransition {
    static let options: [Double] = [0, 0.3, 0.5, 0.8, 1.2, 2, 3]
    /// 0.8 seconds, the cross-fade the slideshow has always used.
    static let defaultIndex = 3

    static func clamped(_ index: Int) -> Int {
        min(max(index, 0), options.count - 1)
    }

    static func seconds(at index: Int) -> Double {
        options[clamped(index)]
    }

    static func label(at index: Int) -> String {
        let value = seconds(at: index)
        if value == 0 { return String(localized: "すぐ") }
        if value == value.rounded() { return String(localized: "\(Int(value))秒") }
        return String(localized: "\(value.formatted(.number.precision(.fractionLength(1))))秒")
    }
}

/// "自動で写真を拡大する": during a slideshow, a photo is enlarged (and cropped at the edges)
/// until it covers a set share of the screen, chosen separately for portrait and landscape.
/// Shares are in tenths (割); 10 fills the screen completely.
enum SlideshowZoom {
    static let range = 4...10
    static let defaultTenths = 8

    static func clamped(_ tenths: Int) -> Int {
        min(max(tenths, range.lowerBound), range.upperBound)
    }

    /// "8割" in Japanese, "80%" (as the language writes it) in the others.
    static func label(_ tenths: Int) -> String {
        let value = clamped(tenths)
        let language = Bundle.main.preferredLocalizations.first ?? "ja"
        guard !language.hasPrefix("ja") else { return "\(value)割" }
        return (Double(value) / 10).formatted(.percent.locale(Locale(identifier: language)))
    }

    /// Extra scale to apply on top of aspect-fit. Fitting leaves empty bands along one axis;
    /// the photo is enlarged until it spans `tenths / 10` of the screen along that axis.
    /// Never shrinks the photo, and at 10 it matches aspect-fill exactly.
    static func scale(imageSize: CGSize, containerSize: CGSize, tenths: Int) -> CGFloat {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return 1 }
        let fit = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let coverage = min(imageSize.width * fit / containerSize.width,
                           imageSize.height * fit / containerSize.height)
        guard coverage > 0 else { return 1 }
        let target = CGFloat(clamped(tenths)) / 10
        return max(1, target / coverage)
    }
}
