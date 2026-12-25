import CryptoKit
import Foundation
import Photos

/// A picture or video in the Photos app, as a folder of Library shows it. It is not in the database: what is in
/// the Photos app is read again at every start, and whenever it changes there (`DeviceLibrary`).
struct DevicePhoto: Identifiable, Hashable, Sendable {
    let id: UUID
    /// What it is in the Photos app, as it is recorded once it is hidden or saved (`Photo.sourceKey`).
    let key: String
    let addedAt: Date
    let takenAt: Date
    let pixelWidth: Int
    let pixelHeight: Int
    let kind: MediaKind
    /// Length of a video in seconds; 0 for the rest.
    let duration: Double
    /// Another one after every change made in the Photos app, so that nothing old is shown of it.
    let revision: Int
}

extension DevicePhoto {
    /// In front of the name the Photos app has for a photo, in its `key`.
    static let keyPrefix = "device:"

    /// `PHAsset.localIdentifier` of the photo with this `key`.
    static func identifier(in key: String) -> String { String(key.dropFirst(keyPrefix.count)) }

    /// Nil for what is neither a picture nor a video.
    init?(_ asset: PHAsset, in folderID: UUID) {
        let kind: MediaKind
        switch asset.mediaType {
        case .image: kind = asset.playbackStyle == .imageAnimated ? .animation : .image
        case .video: kind = .video
        default: return nil
        }
        let added = asset.addedDate
        let taken = asset.creationDate ?? added ?? .distantPast
        self.init(id: Self.id(of: asset.localIdentifier, in: folderID),
                  key: Self.keyPrefix + asset.localIdentifier,
                  addedAt: added ?? taken, takenAt: taken,
                  pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
                  kind: kind, duration: kind == .video ? asset.duration : 0,
                  revision: Int(asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0))
    }

    /// The same at every start. A photo that is in several folders (everything, and an album) is another
    /// one in each of them.
    static func id(of identifier: String, in folderID: UUID) -> UUID {
        var bytes = (UUID(uuidString: String(identifier.prefix(36))) ?? digest(of: identifier)).uuid
        withUnsafeMutableBytes(of: &bytes) { own in
            withUnsafeBytes(of: folderID.uuid) { folder in
                for index in own.indices { own[index] ^= folder[index] }
            }
        }
        return UUID(uuid: bytes)
    }

    private static func digest(of text: String) -> UUID {
        var bytes = UUID().uuid
        withUnsafeMutableBytes(of: &bytes) { $0.copyBytes(from: Array(SHA256.hash(data: Data(text.utf8)).prefix(16))) }
        return UUID(uuid: bytes)
    }
}

// MARK: - Order

extension DevicePhoto {
    /// A random order that stays as it is, without being recorded photo by photo, until they are shuffled again.
    struct Shuffle: Equatable {
        let seed: Int
        /// Photos that came in later are put first.
        let at: Date

        fileprivate func place(of id: UUID) -> UInt64 {
            let (high, low) = withUnsafeBytes(of: id.uuid) {
                ($0.loadUnaligned(fromByteOffset: 0, as: UInt64.self), $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
            }
            return Self.mixed(Self.mixed(high ^ UInt64(bitPattern: Int64(seed))) ^ low)
        }

        /// SplitMix64.
        private static func mixed(_ value: UInt64) -> UInt64 {
            var mixed = value &+ 0x9e37_79b9_7f4a_7c15
            mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
            return mixed ^ (mixed >> 31)
        }
    }

    /// `photos`, which are in the order they are kept in (the one added last first), in another order.
    static func sorted(_ photos: [DevicePhoto], by sort: PhotoSort, shuffle: Shuffle? = nil) -> [DevicePhoto] {
        switch sort {
        case .addedNewest, .custom:
            return photos
        case .addedOldest:
            return photos.reversed()
        case .takenNewest:
            return photos.sorted { $0.takenAt > $1.takenAt }
        case .takenOldest:
            return photos.reversed().sorted { $0.takenAt < $1.takenAt }
        case .random:
            guard let shuffle else { return photos }
            let start = photos.firstIndex { $0.addedAt <= shuffle.at } ?? photos.count
            let places = photos[start...].map { (place: shuffle.place(of: $0.id), photo: $0) }
            return Array(photos[..<start]) + places.sorted { $0.place < $1.place }.map { $0.photo }
        }
    }

    /// The first of `sorted`, without putting them all in order.
    static func first(of photos: [DevicePhoto], by sort: PhotoSort, shuffle: Shuffle? = nil) -> DevicePhoto? {
        switch sort {
        case .addedNewest, .custom:
            return photos.first
        case .addedOldest:
            return photos.last
        case .takenNewest:
            // `min` gives the first one of those that are equal.
            return photos.min { $0.takenAt > $1.takenAt }
        case .takenOldest:
            return photos.reversed().min { $0.takenAt < $1.takenAt }
        case .random:
            guard let shuffle, let first = photos.first, first.addedAt <= shuffle.at else { return photos.first }
            return photos.min { shuffle.place(of: $0.id) < shuffle.place(of: $1.id) }
        }
    }
}

extension PhotoRef {
    /// `updatedAt` is when its folder was updated.
    init(_ photo: DevicePhoto, folderID: UUID, updatedAt: Date?) {
        // It has no file here (`DeviceFiles` makes a copy when one is needed).
        self.init(id: photo.id, folderID: folderID, fileURL: LibraryPaths.device, originalURL: LibraryPaths.device,
                  revision: photo.revision, pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight,
                  addedAt: photo.addedAt, takenAt: photo.takenAt, hasEdit: false, kind: photo.kind,
                  duration: photo.duration, device: DeviceOrigin(key: photo.key, updatedAt: updatedAt))
    }
}
