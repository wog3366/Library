import Foundation
import Photos

/// An album of the Photos app, as Settings offers it.
struct DeviceAlbum: Identifiable, Hashable, Sendable {
    /// `PHAssetCollection.localIdentifier`, or `favorites`.
    let id: String
    let title: String

    /// "お気に入り", which is found by what it is: every iPhone has one.
    static let favorites = "favorites"
}

/// Lists what is in the Photos app. Only once Library may read all of it: iOS asks for access as soon as
/// anything is looked for. Takes a while with many photos, so not on the main thread.
enum DeviceReader {
    struct Contents: Sendable {
        /// The one added last first.
        let photos: [DevicePhoto]
        /// What the album is called now; nil for everything.
        let title: String?
    }

    /// What is in an album, or in the whole Photos app. Nil when the album is no longer there. `changes` knows from
    /// then on when the folder has to be read again.
    static func contents(of album: String?, for folderID: UUID, watchedBy changes: DeviceChanges) -> Contents? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.wantsIncrementalChangeDetails = false

        changes.willRead(folderID)
        var found: PHAssetCollection?
        let assets: PHFetchResult<PHAsset>
        if let album {
            guard let collection = find(album) else { return nil }
            found = collection
            assets = PHAsset.fetchAssets(in: collection, options: options)
        } else {
            assets = PHAsset.fetchAssets(with: options)
        }
        changes.didRead(folderID, from: assets)

        var photos: [DevicePhoto] = []
        photos.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, _ in
            if let photo = DevicePhoto(asset, in: folderID) { photos.append(photo) }
        }
        // Those that came in at the same moment stay as they were taken, the latest first.
        photos.sort { $0.addedAt > $1.addedAt }
        return Contents(photos: photos, title: album == DeviceAlbum.favorites ? nil : found?.localizedTitle)
    }

    /// The albums the person made, by name. "お気に入り" is not one of them.
    static func albums() -> [DeviceAlbum] {
        var albums: [DeviceAlbum] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { album, _, _ in
            guard let title = album.localizedTitle, !title.isEmpty else { return }
            albums.append(DeviceAlbum(id: album.localIdentifier, title: title))
        }
        return albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func find(_ album: String) -> PHAssetCollection? {
        if album == DeviceAlbum.favorites {
            return PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil).firstObject
        }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject
    }
}

/// Tells when something changes in the Photos app, and which folders were read before that. Safe from every
/// thread, as PhotoKit calls it from its own.
///
/// `PHChange.changeDetails(for:)` is of no use here: in some launches iOS tells about every change, but has no
/// details of any, as if it had nothing to do with what was fetched (seen in the simulator with iOS 26.5).
final class DeviceChanges: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var isRegistered = false
    /// How far the history of the Photos app went before the folders were read.
    private var starts: [UUID: PHPersistentChangeToken] = [:]
    /// What they were read from, kept because iOS tells about changes to what was fetched.
    private var fetched: [UUID: PHFetchResult<PHAsset>] = [:]
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    /// To be called before anything is fetched: what changes in the middle of it counts as changed after it.
    func willRead(_ folderID: UUID) {
        let isFirst = lock.withLock {
            defer { isRegistered = true }
            return !isRegistered
        }
        if isFirst { PHPhotoLibrary.shared().register(self) }
        let start = PHPhotoLibrary.shared().currentChangeToken
        lock.withLock { starts[folderID] = start }
    }

    func didRead(_ folderID: UUID, from assets: PHFetchResult<PHAsset>) {
        lock.withLock { fetched[folderID] = assets }
    }

    func forget(_ folderID: UUID) {
        lock.withLock {
            starts[folderID] = nil
            fetched[folderID] = nil
        }
    }

    /// The folders that were read before something changed, whatever it was. Not for the main thread: it asks the
    /// Photos app.
    func changedFolders() -> Set<UUID> {
        let starts = lock.withLock { self.starts }
        return Set(starts.filter { Self.hasChanged(since: $0.value) }.keys)
    }

    private static func hasChanged(since start: PHPersistentChangeToken) -> Bool {
        // The history does not go back for ever.
        guard let changes = try? PHPhotoLibrary.shared().fetchPersistentChanges(since: start) else { return true }
        return changes.contains { _ in true }
    }

    func photoLibraryDidChange(_ change: PHChange) { onChange() }
}
