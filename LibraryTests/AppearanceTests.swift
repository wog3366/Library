import UIKit
import XCTest
@testable import Library

/// The app's accent colour must reach the built app: the asset and the Info.plist key that names it.
final class AppearanceTests: XCTestCase {
    @MainActor
    func testAccentColorIsNamedInInfoPlist() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSAccentColorName") as? String, "AccentColor")
    }

    @MainActor
    func testAccentColorIsInTheAssetCatalog() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor", in: .main, compatibleWith: nil),
                                   "AccentColor is missing from the compiled asset catalog")
        for style in [UIUserInterfaceStyle.light, .dark] {
            let resolved = accent.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            XCTAssertTrue(resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            // A blue violet, clearly different from the system blue (red ≈ 0).
            XCTAssertGreaterThan(red, 0.2, "style \(style.rawValue)")
            XCTAssertGreaterThan(blue, 0.75, "style \(style.rawValue)")
        }
    }

    /// The colour applied in code (`UIColor.libraryAccent`) must match the asset in both appearances.
    @MainActor
    func testCodeAccentMatchesTheAsset() throws {
        let asset = try XCTUnwrap(UIColor(named: "AccentColor", in: .main, compatibleWith: nil))
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let expected = components(asset.resolvedColor(with: traits))
            let actual = components(UIColor.libraryAccent.resolvedColor(with: traits))
            for (lhs, rhs) in zip(expected, actual) {
                XCTAssertEqual(lhs, rhs, accuracy: 0.01, "style \(style.rawValue)")
            }
        }
    }

    private func components(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        return [red, green, blue, alpha]
    }
}
