import SwiftUI
import UIKit

extension UIColor {
    /// Library's accent colour, a blue violet. The same values are in Assets.xcassets (AccentColor);
    /// a unit test keeps the two in step.
    ///
    /// On iOS 26, controls and Liquid Glass do not reliably pick up the asset-catalog accent colour,
    /// so the app applies this colour explicitly with `.tint(.libraryAccent)` at its roots.
    static let libraryAccent = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(displayP3Red: 0.553, green: 0.541, blue: 1.0, alpha: 1)
            : UIColor(displayP3Red: 0.369, green: 0.341, blue: 0.882, alpha: 1)
    }
}

extension Color {
    static let libraryAccent = Color(uiColor: .libraryAccent)
}
