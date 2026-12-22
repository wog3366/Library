import Foundation

/// A folder on the home screen whose photos and videos are read from the connected Google account
/// instead of being stored. The raw value is stored (`Folder.sourceRaw`).
enum OnlineSource: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Chosen by hand in Google Photos, which lets no app list a library.
    case photos = "google.photos"
    /// Every picture and video in Google Drive.
    case drive = "google.drive"
    case driveStarred = "google.starred"

    var id: String { rawValue }

    /// What the person has to allow for it.
    var scope: String {
        self == .photos ? GoogleSignIn.photosScope : GoogleSignIn.driveScope
    }

    /// The folder's name, in the language shown.
    var title: String {
        switch self {
        case .photos: return String(localized: "Googleフォト")
        case .drive: return String(localized: "Googleドライブ")
        case .driveStarred: return String(localized: "ドライブのスター付き")
        }
    }

    /// The name under its tile on the home screen, which has little room and marks it with a cloud:
    /// without "Google", behind which the rest was cut off.
    var tileTitle: String {
        title.replacingOccurrences(of: "Google", with: "").trimmingCharacters(in: .whitespaces)
    }
}
