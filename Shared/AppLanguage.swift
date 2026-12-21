import Foundation

/// The language chosen in Settings › 表示 › 言語; `.system` follows the iPhone's languages.
///
/// Library shows it through `AppleLanguages` in its own defaults, which iOS reads when Library
/// starts (the same setting as the language on Library's page in the Settings app), so a change
/// shows once Library is opened again. The share extension cannot read the app's defaults: the
/// choice is also kept in the App Group, and the extension looks its texts up in that language.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case japanese = "ja"
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"

    var id: String { rawValue }

    /// Each language in its own words, so that it can be found whatever language is shown.
    var nativeName: String {
        switch self {
        case .system: return String(localized: "iPhone と同じ", bundle: AppLanguage.bundle)
        case .japanese: return "日本語"
        case .english: return "English"
        case .chineseSimplified: return "简体中文"
        case .chineseTraditional: return "繁體中文"
        case .korean: return "한국어"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        }
    }

    private static let appleLanguagesKey = "AppleLanguages"

    /// The language set in Library's own defaults (here or in the Settings app), if it is one of these.
    static func fromAppDefaults(_ defaults: UserDefaults = .standard,
                                bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> AppLanguage {
        guard let bundleIdentifier,
              let list = defaults.persistentDomain(forName: bundleIdentifier)?[appleLanguagesKey] as? [String],
              let first = list.first else { return .system }
        return matching(first)
    }

    /// The language for a code such as "en-US", "zh-Hant-TW" or "zh-HK"; `.system` when not offered.
    static func matching(_ code: String) -> AppLanguage {
        let parts = code.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").map(String.init)
        guard let base = parts.first else { return .system }
        if base == "zh" {
            let traditional = parts.contains("hant") || (!parts.contains("hans") && parts.contains { ["tw", "hk", "mo"].contains($0) })
            return traditional ? .chineseTraditional : .chineseSimplified
        }
        return allCases.first { $0 != .system && $0.rawValue == base } ?? .system
    }

    /// Makes this Library's language from its next start, and tells the share extension.
    func apply(defaults: UserDefaults = .standard) {
        if self == .system {
            defaults.removeObject(forKey: Self.appleLanguagesKey)
        } else {
            defaults.set([rawValue], forKey: Self.appleLanguagesKey)
        }
        Self.share(self)
    }

    // MARK: - The share extension's copy

    private static var sharedFile: URL? { AppGroup.containerURL?.appendingPathComponent("language") }

    /// Keeps the choice where the share extension can read it.
    static func share(_ language: AppLanguage) {
        guard let file = sharedFile, shared != language else { return }
        try? Data(language.rawValue.utf8).write(to: file, options: .atomic)
    }

    /// The language chosen in Library, as the share extension sees it.
    static var shared: AppLanguage {
        guard let file = sharedFile, let data = try? Data(contentsOf: file) else { return .system }
        return AppLanguage(rawValue: String(decoding: data, as: UTF8.self)) ?? .system
    }

    /// Where texts are looked up. The app already starts in its language, so it uses its own
    /// bundle; the share extension uses the folder of the language chosen in Library.
    static let bundle: Bundle = {
        guard Bundle.main.bundleURL.pathExtension == "appex" else { return .main }
        let language = shared
        guard language != .system, let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }()
}
