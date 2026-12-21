import Foundation
import SwiftData

/// A folder of photos. "未分類" (isSystemInbox) receives images saved from the share sheet.
@Model
final class Folder {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var lastAddedAt: Date?
    var isSystemInbox: Bool
    var photoSortRaw: String
    /// Place in the folder order "カスタム" (smaller comes first). Added in 1.0.5: 0 for older folders.
    var sortIndex: Double = 0
    /// The photo chosen as the folder's thumbnail ("サムネイルに設定"); nil shows the first photo.
    /// Added in 1.0.6. Cleared when that photo leaves the folder.
    var coverPhotoID: UUID?

    init(id: UUID = UUID(), name: String, createdAt: Date = .now, isSystemInbox: Bool = false) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.lastAddedAt = nil
        self.isSystemInbox = isSystemInbox
        self.photoSortRaw = PhotoSort.addedNewest.rawValue
    }
}

/// A photo stored in the app's own container. The original file is never modified;
/// an edit is rendered to a separate file and can be reverted.
@Model
final class Photo {
    #Index<Photo>([\.folderID, \.addedAt], [\.folderID, \.takenAt], [\.folderID, \.sortIndex], [\.folderID, \.shuffleIndex])

    @Attribute(.unique) var id: UUID
    var folderID: UUID
    var fileName: String
    var editedFileName: String?
    var editRecipe: Data?
    var addedAt: Date
    /// Capture date from EXIF, or the date it was added when unknown.
    var takenAt: Date
    /// Size of the file currently shown (the edited one when present).
    var pixelWidth: Int
    var pixelHeight: Int
    var fileSize: Int
    /// Increases on every edit so caches keyed by it are never stale.
    var revision: Int
    /// Position in the folder's "カスタム" order (smaller comes first). Starts as the negated
    /// time it was added, so the custom order begins as newest first; `LibraryStore` lowers it
    /// below the folder's current minimum whenever a photo is added or moved in.
    var sortIndex: Double = 0
    /// Position in the folder's "ランダム" order (smaller comes first). `LibraryStore` deals the
    /// folder's photos new positions each time ランダム is chosen, and lowers it below the folder's
    /// current minimum whenever a photo is added or moved in, so those come first.
    var shuffleIndex: Double = 0

    init(id: UUID = UUID(), folderID: UUID, fileName: String, addedAt: Date, takenAt: Date,
         pixelWidth: Int, pixelHeight: Int, fileSize: Int) {
        self.id = id
        self.folderID = folderID
        self.fileName = fileName
        self.editedFileName = nil
        self.editRecipe = nil
        self.addedAt = addedAt
        self.takenAt = takenAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSize = fileSize
        self.revision = 0
        self.sortIndex = -addedAt.timeIntervalSinceReferenceDate
    }
}

/// A named slideshow made of several folders, shown as a button on the home screen.
@Model
final class SlideshowPreset {
    @Attribute(.unique) var id: UUID
    var name: String
    var folderIDs: [UUID]
    var shuffle: Bool
    var createdAt: Date
    /// Place among the custom slideshows (smaller comes first). Added in 1.0.5: 0 for older ones,
    /// which then stay in the order they were made.
    var sortIndex: Double = 0
    /// When it ends: true goes back to the screen it was started from, false (the default, and older
    /// slideshows) opens the photo it ended on. Added in 1.0.6.
    var returnsToStart: Bool = false

    init(id: UUID = UUID(), name: String, folderIDs: [UUID], shuffle: Bool, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.folderIDs = folderIDs
        self.shuffle = shuffle
        self.createdAt = createdAt
    }
}
