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
    static let slideshowShowsSlider = "slideshowShowsSlider"
    /// Index into `SlideshowTransition.options`.
    static let slideshowTransition = "slideshowTransition"
    /// "自動で写真を拡大する" and its targets, in tenths of the screen (`SlideshowZoom`).
    static let slideshowAutoZoom = "slideshowAutoZoom"
    static let slideshowZoomPortrait = "slideshowZoomPortrait"
    static let slideshowZoomLandscape = "slideshowZoomLandscape"
}

/// Light or dark appearance chosen in Settings. `.system` follows the iPhone.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "iPhone と同じ"
        case .light: return "ライト"
        case .dark: return "ダーク"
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

/// Order of folders on the home screen. "未分類" always stays first.
enum FolderSort: String, CaseIterable, Identifiable {
    case createdNewest
    case createdOldest
    case recentlyAdded
    case name
    case count

    var id: String { rawValue }

    var title: String {
        switch self {
        case .createdNewest: return "新しい追加順"
        case .createdOldest: return "古い追加順"
        case .recentlyAdded: return "写真を最近追加した順"
        case .name: return "名前順"
        case .count: return "枚数の多い順"
        }
    }

    func sorted(_ folders: [FolderSummary]) -> [FolderSummary] {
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
        case .addedNewest: return "追加日が新しい順"
        case .addedOldest: return "追加日が古い順"
        case .takenNewest: return "撮影日が新しい順"
        case .takenOldest: return "撮影日が古い順"
        case .custom: return "カスタム"
        case .random: return "ランダム"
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
        options[clamped(index)].map { "\($0)秒" } ?? "自動遷移なし"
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
        if value == 0 { return "すぐ" }
        if value == value.rounded() { return "\(Int(value))秒" }
        return String(format: "%.1f秒", value)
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

    static func label(_ tenths: Int) -> String {
        "\(clamped(tenths))割"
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
