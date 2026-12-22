import SwiftData
import XCTest
@testable import Library

/// The languages of Settings › 表示 › 言語: each has its texts in the app, and the choice is what
/// Library starts in.
final class LocalizationTests: XCTestCase {
    private let translated = AppLanguage.allCases.filter { $0 != .system && $0 != .japanese }

    private func table(_ name: String, in language: AppLanguage, file: StaticString = #filePath,
                       line: UInt = #line) throws -> [String: String] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "strings", subdirectory: nil,
                                                localization: language.rawValue),
                                "\(name).strings for \(language.rawValue)", file: file, line: line)
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], file: file, line: line)
    }

    /// The values a text takes, in order: %lld, %@ and %% (a mismatch can crash when the text is shown).
    private func specifiers(in text: String) -> [String] {
        var result: [String] = []
        var rest = Substring(text)
        while let percent = rest.firstIndex(of: "%") {
            rest = rest[rest.index(after: percent)...]
            for specifier in ["lld", "@", "%"] where rest.hasPrefix(specifier) {
                result.append(specifier)
                rest = rest.dropFirst(specifier.count)
                break
            }
        }
        return result
    }

    func testEveryLanguageHasTheSameTextsWithTheSameValues() throws {
        let english = try table("Localizable", in: .english)
        XCTAssertGreaterThan(english.count, 150)
        for language in translated {
            let texts = try table("Localizable", in: language)
            XCTAssertEqual(Set(texts.keys), Set(english.keys), language.rawValue)
            for (key, value) in texts {
                XCTAssertFalse(value.isEmpty, "\(language.rawValue): \(key)")
                XCTAssertEqual(specifiers(in: value), specifiers(in: key), "\(language.rawValue): \(key)")
            }
        }
    }

    func testPermissionTextsAreTranslated() throws {
        for language in translated {
            let texts = try table("InfoPlist", in: language)
            for key in ["NSFaceIDUsageDescription", "NSPhotoLibraryAddUsageDescription", "NSPhotoLibraryUsageDescription"] {
                XCTAssertFalse(texts[key, default: ""].isEmpty, "\(language.rawValue): \(key)")
            }
        }
    }

    func testLanguagesAreFoundByTheirCodes() {
        XCTAssertEqual(AppLanguage.matching("ja"), .japanese)
        XCTAssertEqual(AppLanguage.matching("en-US"), .english)
        XCTAssertEqual(AppLanguage.matching("fr-CA"), .french)
        XCTAssertEqual(AppLanguage.matching("zh-Hans-CN"), .chineseSimplified)
        XCTAssertEqual(AppLanguage.matching("zh-CN"), .chineseSimplified)
        XCTAssertEqual(AppLanguage.matching("zh-Hant-TW"), .chineseTraditional)
        XCTAssertEqual(AppLanguage.matching("zh_HK"), .chineseTraditional)
        XCTAssertEqual(AppLanguage.matching("pt-BR"), .system, "a language Library does not have")
    }

    /// The choice is kept where iOS reads the app's language when it starts (AppleLanguages in the
    /// app's own defaults); "iPhone と同じ" removes it.
    func testTheChoiceIsKeptForTheNextStart() throws {
        let name = "LocalizationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(AppLanguage.fromAppDefaults(defaults, bundleIdentifier: name), .system)

        AppLanguage.german.apply(defaults: defaults)
        XCTAssertEqual(defaults.persistentDomain(forName: name)?["AppleLanguages"] as? [String], ["de"])
        XCTAssertEqual(AppLanguage.fromAppDefaults(defaults, bundleIdentifier: name), .german)

        AppLanguage.system.apply(defaults: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: name)?["AppleLanguages"])
        XCTAssertEqual(AppLanguage.fromAppDefaults(defaults, bundleIdentifier: name), .system)
    }

    /// "未分類" is shown in the language of the app, whatever it was called when it was made.
    @MainActor
    func testTheInboxIsNamedInTheLanguageShown() throws {
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let store = LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
        let inbox = try XCTUnwrap(store.folders.first { $0.isInbox })
        XCTAssertEqual(inbox.name, String(localized: "未分類"))
    }
}
