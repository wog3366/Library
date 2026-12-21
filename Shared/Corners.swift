import CoreGraphics

/// Corner radii for the app and the share extension, kept in one place.
///
/// Deliberately modest: rounded rectangles instead of the capsules and circles that iOS 26 uses
/// by default, because the owner asked for less rounding overall.
enum Corner {
    /// Count badges, small thumbnails, the slider knob.
    static let small: CGFloat = 6
    /// Short chips (about 34 pt tall), such as the crop ratios.
    static let chip: CGFloat = 9
    /// Buttons, button groups and the custom-slideshow chips (44–52 pt tall).
    static let control: CGFloat = 12
    /// Folder covers on the home screen.
    static let tile: CGFloat = 12
    /// Floating panels and cards.
    static let panel: CGFloat = 16
}
