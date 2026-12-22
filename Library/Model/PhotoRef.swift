import UIKit

/// Where a photo of an online folder is read from.
struct OnlineOrigin: Hashable, Sendable {
    let source: OnlineSource
    /// What it is in that account (`Photo.sourceKey`).
    let key: String
    /// When its folder was updated last: what could not be read before is tried again after that.
    let updatedAt: Date?
}

/// An immutable snapshot of a photo (or GIF, or video), safe to pass to views, UIKit and background work.
struct PhotoRef: Identifiable, Hashable, Sendable {
    let id: UUID
    let folderID: UUID
    /// The file to display: the edited rendering when there is one, otherwise the original. For an
    /// online photo, where the file is kept once it has been read (`OnlineMedia`).
    let fileURL: URL
    let originalURL: URL
    let revision: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let addedAt: Date
    let takenAt: Date
    let hasEdit: Bool
    var kind = MediaKind.image
    /// Length of a video in seconds; 0 for the rest.
    var duration: Double = 0
    /// Nil for the photos stored in Library.
    var online: OnlineOrigin?

    /// Only pictures stored in Library can be edited.
    var canBeEdited: Bool { kind == .image && online == nil }

    var aspectRatio: CGFloat {
        guard pixelWidth > 0, pixelHeight > 0 else { return 1 }
        return CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    /// The shape to show the photo in. What an account says about an online photo can be missing or
    /// turned on its side, so there the picture itself, once read, is what counts.
    func aspectRatio(shownIn image: UIImage?) -> CGFloat {
        guard online != nil, let size = image?.size, size.width > 0, size.height > 0 else { return aspectRatio }
        return size.width / size.height
    }

    var cacheKey: String { "\(id.uuidString)-r\(revision)" }

    var accessibilityDescription: String {
        let date = takenAt.formatted(date: .long, time: .shortened)
        switch kind {
        case .image: return String(localized: "写真、\(date)")
        case .animation: return String(localized: "GIF、\(date)")
        case .video: return String(localized: "動画、\(date)")
        }
    }
}

extension PhotoRef {
    /// `source` is given for the photos of an online folder, with when it was updated.
    init(_ photo: Photo, source: OnlineSource? = nil, updatedAt: Date? = nil) {
        let fileName = photo.fileName
        let original = source == nil ? PhotoFiles.originalURL(fileName) : PhotoFiles.onlineURL(fileName)
        let kind = MediaKind(rawValue: photo.kindRaw) ?? .image
        self.init(
            id: photo.id,
            folderID: photo.folderID,
            fileURL: photo.editedFileName.map { PhotoFiles.editedURL($0) } ?? original,
            originalURL: original,
            revision: photo.revision,
            pixelWidth: photo.pixelWidth,
            pixelHeight: photo.pixelHeight,
            addedAt: photo.addedAt,
            takenAt: photo.takenAt,
            hasEdit: photo.editedFileName != nil,
            kind: kind,
            duration: kind == .video ? photo.duration : 0,
            online: source.map { OnlineOrigin(source: $0, key: photo.sourceKey, updatedAt: updatedAt) }
        )
    }
}
