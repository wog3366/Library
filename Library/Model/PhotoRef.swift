import CoreGraphics
import Foundation

/// An immutable snapshot of a photo, safe to pass to views, UIKit and background work.
struct PhotoRef: Identifiable, Hashable, Sendable {
    let id: UUID
    let folderID: UUID
    /// The file to display: the edited rendering when there is one, otherwise the original.
    let fileURL: URL
    let originalURL: URL
    let revision: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let addedAt: Date
    let takenAt: Date
    let hasEdit: Bool

    var aspectRatio: CGFloat {
        guard pixelWidth > 0, pixelHeight > 0 else { return 1 }
        return CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    var cacheKey: String { "\(id.uuidString)-r\(revision)" }

    var accessibilityDescription: String {
        String(localized: "写真、\(takenAt.formatted(date: .long, time: .shortened))")
    }
}

extension PhotoRef {
    init(_ photo: Photo) {
        let original = PhotoFiles.originalURL(photo.fileName)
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
            hasEdit: photo.editedFileName != nil
        )
    }
}
