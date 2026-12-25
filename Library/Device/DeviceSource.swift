import Foundation

/// What a folder shows of the Photos app of this iPhone: everything in it, or one album. The raw value is stored
/// (`Folder.sourceRaw`).
struct DeviceSource: Hashable, Sendable {
    /// `DeviceAlbum.id`; nil for everything.
    let album: String?

    static let everything = DeviceSource(album: nil)
    static let favorites = DeviceSource(album: DeviceAlbum.favorites)

    private static let everythingRaw = "device"
    private static let albumPrefix = "device:"

    init(album: String?) {
        self.album = album
    }

    init?(rawValue: String) {
        if rawValue == Self.everythingRaw {
            album = nil
        } else if rawValue.hasPrefix(Self.albumPrefix) {
            album = String(rawValue.dropFirst(Self.albumPrefix.count))
        } else {
            return nil
        }
    }

    var rawValue: String { album.map { Self.albumPrefix + $0 } ?? Self.everythingRaw }

    /// The folder's name, in the language shown. Nil for an album, which is called what it is called in the Photos app.
    var title: String? {
        guard let album else { return String(localized: "写真") }
        return album == DeviceAlbum.favorites ? String(localized: "お気に入り") : nil
    }
}
