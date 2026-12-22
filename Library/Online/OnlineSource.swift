import Foundation

/// Where the photos of a folder are that are not stored in Library: in the connected Google account, or in
/// the Photos app of this iPhone. The raw value is stored (`Folder.sourceRaw`).
enum OnlineSource: Hashable, Identifiable, Sendable {
    /// Chosen by hand in Google Photos, which lets no app list a library.
    case photos
    /// Every picture and video in Google Drive.
    case drive
    case driveStarred
    /// The Photos app: everything in it, or one album (`DeviceAlbum.id`).
    case device(album: String?)

    /// What the Google account can show.
    static let google: [OnlineSource] = [.photos, .drive, .driveStarred]

    private static let everything = "device"
    private static let albumPrefix = "device:"

    init?(rawValue: String) {
        switch rawValue {
        case "google.photos": self = .photos
        case "google.drive": self = .drive
        case "google.starred": self = .driveStarred
        case Self.everything: self = .device(album: nil)
        default:
            guard rawValue.hasPrefix(Self.albumPrefix) else { return nil }
            self = .device(album: String(rawValue.dropFirst(Self.albumPrefix.count)))
        }
    }

    var rawValue: String {
        switch self {
        case .photos: return "google.photos"
        case .drive: return "google.drive"
        case .driveStarred: return "google.starred"
        case .device(let album): return album.map { Self.albumPrefix + $0 } ?? Self.everything
        }
    }

    var id: String { rawValue }

    var isDevice: Bool {
        if case .device = self { return true }
        return false
    }

    /// What the person has to allow for it in the Google account.
    var scope: String {
        self == .photos ? GoogleSignIn.photosScope : GoogleSignIn.driveScope
    }

    /// The folder's name, in the language shown. Nil for an album of the Photos app, which is called
    /// what it is called there.
    var title: String? {
        switch self {
        case .photos: return String(localized: "Googleフォト")
        case .drive: return String(localized: "Googleドライブ")
        case .driveStarred: return String(localized: "ドライブのスター付き")
        case .device(let album):
            guard let album else { return String(localized: "写真アプリ") }
            return album == DeviceAlbum.favorites ? String(localized: "お気に入り") : nil
        }
    }
}
