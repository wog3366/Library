import Foundation
import Observation
import SwiftData

struct FolderSummary: Identifiable, Hashable {
    let id: UUID
    let name: String
    let createdAt: Date
    let lastAddedAt: Date?
    let isInbox: Bool
    /// The photos the folder shows (of the kinds chosen for it, and not hidden).
    let count: Int
    let cover: PhotoRef?
    /// The cover is a photo chosen with "サムネイルに設定" (not just the first photo).
    var hasPinnedCover = false
    let photoSort: PhotoSort
    /// Place in the folder order "カスタム".
    let sortIndex: Double
    /// Set for an online folder, and for one that shows the Photos app.
    var source: OnlineSource?
    var showsImages = true
    var showsVideos = true
    /// Every photo in the folder, also those of a kind it does not show.
    var totalCount = 0
    /// False for a folder of the Photos app that has nothing to show now: Library may not read everything
    /// there, or the album is gone.
    var isAvailable = true
    /// A folder of the Photos app that was not read yet since Library was started: `count` is not known.
    var isReading = false

    /// Shown in place of the cover while there is none.
    var emptySymbol: String {
        if isInbox { return "tray" }
        return source.map { $0.isDevice } ?? true ? "photo.on.rectangle.angled" : "cloud"
    }

    /// In front of the name of a folder that is not one of the person's own.
    var markSymbol: String? {
        if isInbox { return "tray.fill" }
        return source.map { $0.isDevice ? "photo.fill" : "cloud.fill" }
    }

    /// The name under its tile on the home screen, which has little room and marks a Google folder with a
    /// cloud: without "Google", behind which the rest was cut off.
    var tileTitle: String {
        guard let source, !source.isDevice else { return name }
        return name.replacingOccurrences(of: "Google", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// The orders it can have: the photos of the Photos app are not arranged by hand here.
    var photoSorts: [PhotoSort] {
        source?.isDevice == true ? PhotoSort.allCases.filter { $0 != .custom } : PhotoSort.allCases
    }

    /// On the home screen: every folder that has something to show, and "未分類" while it has photos (images
    /// saved from the share sheet still go there, and it can still be chosen as where they go).
    var isShownOnHome: Bool { isAvailable && (!isInbox || totalCount > 0) }

    /// `shown`, a new order of the folders on the home screen, with the folders of `all` (in their
    /// order) that are not shown kept in their places.
    static func homeOrder(_ shown: [UUID], keepingHiddenOf all: [FolderSummary]) -> [UUID] {
        var order = shown
        for (index, folder) in all.enumerated() where !folder.isShownOnHome {
            order.insert(folder.id, at: min(index, order.count))
        }
        return order
    }
}

struct PresetSummary: Identifiable, Hashable {
    let id: UUID
    let name: String
    let folderIDs: [UUID]
    let shuffle: Bool
    /// Ends on the screen it was started from instead of the photo it ended on.
    var returnsToStart = false
}

struct ImportProgress: Equatable {
    var done: Int
    var total: Int
}

struct AppAlert: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
    /// It is about the limit of the free version, and has a button to Library Pro.
    var leadsToPro = false
}

enum LibraryError: LocalizedError {
    case unreadableImage
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .unreadableImage: return String(localized: "画像や動画として読み込めませんでした。")
        case .tooLarge: return String(localized: "画像が大きすぎます（1億5000万画素まで）。")
        }
    }
}

/// The single owner of the database. Views read value snapshots (`FolderSummary`, `PhotoRef`)
/// and call the mutating methods here; `version` changes after every successful change.
@MainActor
@Observable
final class LibraryStore {
    static let inboxName = "未分類"
    nonisolated static let maxNameLength = 60
    /// The highest edit number kept from a backup: removing a photo walks through its revisions.
    nonisolated static let maxRevision = 1000

    let container: ModelContainer
    private(set) var version = 0
    private(set) var folders: [FolderSummary] = []
    private(set) var presets: [PresetSummary] = []
    var importProgress: ImportProgress?
    var alert: AppAlert?
    /// How many photos can be kept (`Pro`); nil for any number.
    var photoLimit: Int?
    /// How many shared files had no room when that was last told.
    @ObservationIgnored private var toldWaiting = 0
    @ObservationIgnored private(set) var isImportingInbox = false
    /// The Photos app (`LibraryStore+Device`).
    @ObservationIgnored var device = DeviceShelf()

    var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
        ensureInboxFolder()
        reload()
    }

    static func open() throws -> LibraryStore {
        try LibraryPaths.prepare()
        let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
        let configuration = ModelConfiguration(schema: schema, url: LibraryPaths.store, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return LibraryStore(container: container)
    }

    var inboxFolderID: UUID? { folders.first(where: \.isInbox)?.id }

    func folder(id: UUID) -> FolderSummary? { folders.first { $0.id == id } }

    // MARK: - Progress

    /// Photos on their way in (or out, from an account) are counted together on one badge: a job adds
    /// its photos, advances once for each of them, and takes them off when it is done.
    func beginProgress(_ count: Int) {
        importProgress = ImportProgress(done: importProgress?.done ?? 0, total: (importProgress?.total ?? 0) + count)
    }

    func advanceProgress() {
        importProgress?.done += 1
    }

    func endProgress(_ count: Int) {
        guard var progress = importProgress else { return }
        progress.done -= count
        progress.total -= count
        importProgress = progress.total > 0 ? progress : nil
    }

    // MARK: - Reading

    func reload() {
        reloadFolders()
        reloadPresets()
        version &+= 1
    }

    private func reloadFolders() {
        let all = (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\Folder.createdAt)]))) ?? []
        folders = all.map { folder in
            let id = folder.id
            let sort = PhotoSort(rawValue: folder.photoSortRaw) ?? .addedNewest
            let source = OnlineSource(rawValue: folder.sourceRaw)
            if let source, source.isDevice { return deviceSummary(of: folder, source: source) }
            let (images, videos) = (folder.showsImages, folder.showsVideos)
            @MainActor func count(images: Bool, videos: Bool) -> Int {
                let shown = Self.shown(in: id, images: images, videos: videos, online: source != nil)
                return (try? context.fetchCount(FetchDescriptor<Photo>(predicate: shown))) ?? 0
            }
            let shownCount = count(images: images, videos: videos)
            // The photo chosen as the thumbnail while the folder shows it, else the first photo.
            var pinned: PhotoRef?
            if let pinnedID = folder.coverPhotoID {
                var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.id == pinnedID && $0.folderID == id })
                descriptor.fetchLimit = 1
                pinned = (try? context.fetch(descriptor))?.first.flatMap { photo in
                    let isShown = !photo.isHidden && (photo.kindRaw == MediaKind.image.rawValue ? images : videos)
                    return isShown ? PhotoRef(photo, source: source, updatedAt: folder.lastAddedAt) : nil
                }
            }
            var cover = pinned
            if cover == nil {
                var coverDescriptor = FetchDescriptor<Photo>(
                    predicate: Self.shown(in: id, images: images, videos: videos, online: source != nil), sortBy: sort.descriptors)
                coverDescriptor.fetchLimit = 1
                cover = (try? context.fetch(coverDescriptor))?.first.map {
                    PhotoRef($0, source: source, updatedAt: folder.lastAddedAt)
                }
            }
            // "未分類" and the online folders are named in the language shown, whatever they were
            // called when they were made.
            let name = folder.isSystemInbox ? String(localized: "未分類") : (source?.title ?? folder.name)
            return FolderSummary(id: id, name: name, createdAt: folder.createdAt,
                                 lastAddedAt: folder.lastAddedAt, isInbox: folder.isSystemInbox,
                                 count: shownCount, cover: cover, hasPinnedCover: pinned != nil,
                                 photoSort: sort, sortIndex: folder.sortIndex, source: source,
                                 showsImages: images, showsVideos: videos,
                                 totalCount: images && videos ? shownCount : count(images: true, videos: true))
        }
    }

    /// The photos a folder shows: of the kinds chosen for it, and in an online folder not hidden.
    /// The plain folder of all kinds, the usual one, is asked for with its index alone.
    private static func shown(in id: UUID, images: Bool, videos: Bool, online: Bool) -> Predicate<Photo> {
        if images && videos && !online { return #Predicate<Photo> { $0.folderID == id } }
        // `MediaKind`: 0 is a picture, 1 and 2 move. From 1 to 0 there is nothing.
        let first = images ? 0 : 1
        let last = videos ? 2 : 0
        return #Predicate<Photo> {
            $0.folderID == id && $0.kindRaw >= first && $0.kindRaw <= last && $0.isHidden == false
        }
    }

    private func reloadPresets() {
        let order = [SortDescriptor(\SlideshowPreset.sortIndex), SortDescriptor(\SlideshowPreset.createdAt)]
        let all = (try? context.fetch(FetchDescriptor<SlideshowPreset>(sortBy: order))) ?? []
        presets = all.map {
            PresetSummary(id: $0.id, name: $0.name, folderIDs: $0.folderIDs, shuffle: $0.shuffle,
                          returnsToStart: $0.returnsToStart)
        }
    }

    /// Photos of one folder, in the folder's chosen order unless another one is asked for.
    func photos(in folderID: UUID, sort: PhotoSort? = nil) -> [PhotoRef] {
        let folder = folder(id: folderID)
        let source = folder?.source
        let shown = Self.shown(in: folderID, images: folder?.showsImages ?? true, videos: folder?.showsVideos ?? true,
                               online: source != nil)
        let order = sort ?? folder?.photoSort ?? .addedNewest
        if let source, source.isDevice { return devicePhotos(in: folderID, source: source, sort: order) }
        let descriptor = FetchDescriptor<Photo>(predicate: shown, sortBy: order.descriptors)
        return ((try? context.fetch(descriptor)) ?? []).map {
            PhotoRef($0, source: source, updatedAt: folder?.lastAddedAt)
        }
    }

    /// Photos of several folders, folder by folder (used by custom slideshows).
    func photos(inFolders folderIDs: [UUID]) -> [PhotoRef] {
        var seen = Set<UUID>()
        return folderIDs.filter { seen.insert($0).inserted }.flatMap { photos(in: $0) }
    }

    func editRecipe(for photoID: UUID) -> EditRecipe? {
        guard let data = photoModel(photoID)?.editRecipe else { return nil }
        return try? JSONDecoder().decode(EditRecipe.self, from: data)
    }

    // MARK: - Folders

    @discardableResult
    func createFolder(named rawName: String) -> UUID? {
        let name = Self.cleanName(rawName)
        guard !name.isEmpty else { return nil }
        let folder = Folder(name: name)
        // In the order "カスタム", a new folder comes first, like a new photo.
        folder.sortIndex = (folders.map(\.sortIndex).min() ?? 1) - 1
        context.insert(folder)
        commit()
        return folder.id
    }

    /// Keeps this order of the folders for "カスタム". Folders not listed follow, as they were.
    func setFolderOrder(_ ids: [UUID]) {
        let models = (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\Folder.sortIndex),
                                                                         SortDescriptor(\Folder.createdAt)]))) ?? []
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = models.enumerated().sorted { a, b in
            (rank[a.element.id] ?? ids.count + a.offset) < (rank[b.element.id] ?? ids.count + b.offset)
        }
        for (index, entry) in ordered.enumerated() where entry.element.sortIndex != Double(index) {
            entry.element.sortIndex = Double(index)
        }
        commit()
    }

    /// "サムネイルに設定": shows this photo of the folder on its tile. Nil goes back to the first photo.
    func setCover(_ photoID: UUID?, for folderID: UUID) {
        guard let folder = folderModel(folderID), folder.coverPhotoID != photoID else { return }
        if let photoID {
            guard photoModel(photoID)?.folderID == folderID || hasDevicePhoto(photoID, in: folderID) else { return }
        }
        folder.coverPhotoID = photoID
        commit()
    }

    /// Photos leaving their folder stop being its thumbnail.
    func releaseCovers(of photos: [Photo]) {
        let ids = Set(photos.map(\.id))
        guard !ids.isEmpty else { return }
        let pinned = (try? context.fetch(FetchDescriptor<Folder>(predicate: #Predicate<Folder> { $0.coverPhotoID != nil }))) ?? []
        for folder in pinned where folder.coverPhotoID.map(ids.contains) == true {
            folder.coverPhotoID = nil
        }
    }

    func renameFolder(_ id: UUID, to rawName: String) {
        let name = Self.cleanName(rawName)
        guard !name.isEmpty, let folder = folderModel(id), !folder.isSystemInbox, folder.sourceRaw.isEmpty else { return }
        folder.name = name
        commit()
    }

    /// Which kinds the folder shows: "画像" and "動画・GIF". The others stay in it, unseen.
    func setShownKinds(images: Bool, videos: Bool, for folderID: UUID) {
        guard let folder = folderModel(folderID), folder.showsImages != images || folder.showsVideos != videos else { return }
        folder.showsImages = images
        folder.showsVideos = videos
        commit()
    }

    /// Sets a folder's order. Choosing "ランダム" deals the photos a new order every time, also
    /// when it is already the folder's order. Switching to "カスタム" starts from the order shown
    /// until then, so the photos stay where they are until they are moved by hand.
    func setPhotoSort(_ sort: PhotoSort, for folderID: UUID) {
        guard let folder = folderModel(folderID), sort == .random || folder.photoSortRaw != sort.rawValue else { return }
        if OnlineSource(rawValue: folder.sourceRaw)?.isDevice == true {
            guard sort != .custom else { return }
            // Nothing is recorded photo by photo here: the random order follows from a number.
            if sort == .random {
                folder.shuffleSeed = .random(in: 1...Int.max)
                folder.shuffledAt = .now
            }
            folder.photoSortRaw = sort.rawValue
            return commit()
        }
        let id = folderID
        switch sort {
        case .random:
            let photos = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == id }))) ?? []
            for (photo, position) in zip(photos, Array(0..<photos.count).shuffled()) {
                photo.shuffleIndex = Double(position)
            }
        case .custom:
            let shown = PhotoSort(rawValue: folder.photoSortRaw) ?? .addedNewest
            let descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == id }, sortBy: shown.descriptors)
            for (position, photo) in ((try? context.fetch(descriptor)) ?? []).enumerated() {
                photo.sortIndex = Double(position)
            }
        case .addedNewest, .addedOldest, .takenNewest, .takenOldest:
            break
        }
        folder.photoSortRaw = sort.rawValue
        commit()
    }

    /// Deletes a folder, its photos and their files. "未分類" cannot be deleted, and an online folder
    /// only goes when it is turned off in Settings (`removeOnlineFolder`).
    func deleteFolder(_ id: UUID) {
        guard let folder = folderModel(id), !folder.isSystemInbox, folder.sourceRaw.isEmpty else { return }
        delete(folder)
    }

    func delete(_ folder: Folder) {
        let id = folder.id
        let photos = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == id }))) ?? []
        let files = photos.map { RemovedFile($0) }
        photos.forEach { context.delete($0) }
        context.delete(folder)
        device.contents[id] = nil
        // Photos saved from the Photos app are shown there again.
        device.shown = [:]
        let presetModels = (try? context.fetch(FetchDescriptor<SlideshowPreset>())) ?? []
        for preset in presetModels where preset.folderIDs.contains(id) {
            preset.folderIDs.removeAll { $0 == id }
        }
        if save() { Self.removeFiles(files) }
        reload()
    }

    // MARK: - Photos

    /// Records photos whose files are already in Originals. Returns whether they were saved; when not,
    /// the files are removed again so nothing is left without a record.
    @discardableResult
    func addPhotos(_ items: [PhotoFiles.Stored], to folderID: UUID, addedAt start: Date = .now) -> Bool {
        guard !items.isEmpty else { return true }
        guard let target = folderModel(folderID).flatMap({ $0.sourceRaw.isEmpty ? $0 : nil }) ?? inboxFolderModel() else {
            Self.removeAdopted(items)
            return false
        }
        // New photos come first in the "カスタム" and "ランダム" orders, newest first like the other orders.
        let front = lowest(\.sortIndex, in: target.id)
        let shuffleFront = lowest(\.shuffleIndex, in: target.id)
        for (offset, item) in items.enumerated() {
            let added = item.addedAt ?? start.addingTimeInterval(Double(offset) * 0.001)
            let photo = Photo(folderID: target.id, fileName: item.fileName, addedAt: added,
                              takenAt: item.info.captureDate ?? added,
                              pixelWidth: item.info.pixelWidth, pixelHeight: item.info.pixelHeight,
                              fileSize: item.fileSize)
            photo.kindRaw = item.info.kind.rawValue
            photo.duration = item.info.duration
            photo.sortIndex = front - Double(offset + 1)
            photo.shuffleIndex = shuffleFront - Double(offset + 1)
            context.insert(photo)
        }
        target.lastAddedAt = .now
        let saved = save()
        if !saved { Self.removeAdopted(items) }
        reload()
        return saved
    }

    static func removeAdopted(_ items: [PhotoFiles.Stored]) {
        for item in items {
            PhotoFiles.remove(fileName: item.fileName, editedFileName: nil)
        }
    }

    /// Deletes photos and their files. Those of online folders are not stored here: they are only hidden
    /// ("非表示"), until their folder is updated.
    func deletePhotos(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let all = photoModels(ids)
        for photo in all where photo.isOnline { photo.isHidden = true }
        hideDevicePhotos(ids)
        device.shown = [:]
        let models = all.filter { !$0.isOnline }
        let files = models.map { RemovedFile($0) }
        releaseCovers(of: models)
        models.forEach { context.delete($0) }
        if save() { Self.removeFiles(files) }
        reload()
    }

    /// Moves photos stored in Library to another folder (`OnlineLibrary.save` moves the others).
    func movePhotos(_ ids: Set<UUID>, to folderID: UUID) {
        guard !ids.isEmpty, let target = folderModel(folderID), target.sourceRaw.isEmpty else { return }
        // Moved photos are new to the target folder, so they come first in its "カスタム" and
        // "ランダム" orders.
        let front = lowest(\.sortIndex, in: target.id)
        let shuffleFront = lowest(\.shuffleIndex, in: target.id)
        let moving = photoModels(ids).filter { $0.folderID != target.id && !$0.isOnline }
            .sorted { $0.addedAt < $1.addedAt }
        releaseCovers(of: moving)
        for (offset, photo) in moving.enumerated() {
            photo.folderID = target.id
            photo.sortIndex = front - Double(offset + 1)
            photo.shuffleIndex = shuffleFront - Double(offset + 1)
        }
        target.lastAddedAt = .now
        commit()
    }

    /// Stores the "カスタム" order of a folder. `orderedIDs` lists the photos shown, from first to last;
    /// they share out the places they had, so photos missing from the list (added meanwhile, or of a
    /// kind the folder does not show) stay where they are.
    func setCustomOrder(_ orderedIDs: [UUID], in folderID: UUID) {
        let descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == folderID },
                                                sortBy: [SortDescriptor(\Photo.sortIndex), SortDescriptor(\Photo.addedAt, order: .reverse)])
        guard let photos = try? context.fetch(descriptor), !photos.isEmpty else { return }
        let byID = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var listed = Set<UUID>()
        var ordered = orderedIDs.filter { listed.insert($0).inserted }.compactMap { byID[$0] }.makeIterator()
        let arranged = photos.map { listed.contains($0.id) ? ordered.next() ?? $0 : $0 }
        let positions = photos.map(\.sortIndex)
        // With the positions they have, only the photos that changed place are written, not the whole
        // folder; positions that are not all different are dealt anew.
        let areDistinct = zip(positions, positions.dropFirst()).allSatisfy { $0 < $1 }
        var changed = false
        for (index, photo) in arranged.enumerated() {
            let position = areDistinct ? positions[index] : Double(index)
            guard photo.sortIndex != position else { continue }
            photo.sortIndex = position
            changed = true
        }
        if changed { commit() }
    }

    /// Records a rendered edit (or, with `renderedFileName == nil`, a return to the original).
    func applyEdit(photoID: UUID, renderedFileName: String?, recipe: EditRecipe?, pixelWidth: Int, pixelHeight: Int) {
        guard let photo = photoModel(photoID) else {
            if let renderedFileName { try? FileManager.default.removeItem(at: PhotoFiles.editedURL(renderedFileName)) }
            return
        }
        let previousEdited = photo.editedFileName
        let previousRevision = photo.revision
        photo.editedFileName = renderedFileName
        photo.editRecipe = recipe.flatMap { try? JSONEncoder().encode($0) }
        // An edited GIF (from before GIFs moved here) is a picture; without the edit it moves again.
        let kind = renderedFileName == nil ? ImageFile.inspect(PhotoFiles.originalURL(photo.fileName))?.kind : .image
        photo.kindRaw = (kind ?? .image).rawValue
        photo.pixelWidth = pixelWidth
        photo.pixelHeight = pixelHeight
        photo.revision = previousRevision + 1
        if save() {
            if let previousEdited, previousEdited != renderedFileName {
                try? FileManager.default.removeItem(at: PhotoFiles.editedURL(previousEdited))
            }
            Task.detached(priority: .utility) {
                ImagePipeline.shared.removeDiskThumbnails(for: photoID, upToRevision: previousRevision)
            }
        } else if let renderedFileName {
            try? FileManager.default.removeItem(at: PhotoFiles.editedURL(renderedFileName))
        }
        reload()
    }

    // MARK: - Slideshows

    func createPreset(name rawName: String, folderIDs: [UUID], shuffle: Bool, returnsToStart: Bool = false) {
        let name = Self.cleanName(rawName)
        guard !name.isEmpty, !folderIDs.isEmpty else { return }
        let preset = SlideshowPreset(name: name, folderIDs: folderIDs, shuffle: shuffle)
        preset.returnsToStart = returnsToStart
        // A new slideshow comes last.
        let last = ((try? context.fetch(FetchDescriptor<SlideshowPreset>())) ?? []).map(\.sortIndex).max()
        preset.sortIndex = last.map { $0 + 1 } ?? 0
        context.insert(preset)
        commit()
    }

    /// Moves custom slideshows in their list (Settings), as `onMove` reports it.
    func movePresets(fromOffsets source: IndexSet, toOffset destination: Int) {
        var ids = presets.map(\.id)
        let moving = source.sorted().filter { ids.indices.contains($0) }.map { ids[$0] }
        guard !moving.isEmpty else { return }
        let insertAt = destination - source.filter { $0 < destination }.count
        ids.removeAll { moving.contains($0) }
        ids.insert(contentsOf: moving, at: min(max(insertAt, 0), ids.count))
        let models = (try? context.fetch(FetchDescriptor<SlideshowPreset>())) ?? []
        for model in models {
            if let index = ids.firstIndex(of: model.id) { model.sortIndex = Double(index) }
        }
        commit()
    }

    func updatePreset(_ id: UUID, name rawName: String, folderIDs: [UUID], shuffle: Bool, returnsToStart: Bool = false) {
        let name = Self.cleanName(rawName)
        guard !name.isEmpty, !folderIDs.isEmpty, let preset = presetModel(id) else { return }
        preset.name = name
        preset.folderIDs = folderIDs
        preset.shuffle = shuffle
        preset.returnsToStart = returnsToStart
        commit()
    }

    func deletePreset(_ id: UUID) {
        guard let preset = presetModel(id) else { return }
        context.delete(preset)
        commit()
    }

    // MARK: - Backup

    struct RestoreSummary: Equatable {
        let photos: Int
        let folders: Int
        let presets: Int
    }

    /// The whole library as a backup manifest; `BackupService` adds the photo files. It reads every
    /// photo, so the app calls it off the main thread; what is not saved yet is not in it.
    nonisolated static func backupManifest(of container: ModelContainer, appVersion: String) throws -> BackupManifest {
        let context = ModelContext(container)
        // Online folders are not stored here, so they are not in it.
        let folders = try context.fetch(FetchDescriptor<Folder>(predicate: #Predicate<Folder> { $0.sourceRaw == "" },
                                                                sortBy: [SortDescriptor(\Folder.createdAt)]))
        let photos = try context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.isOnline == false },
                                                              sortBy: [SortDescriptor(\Photo.addedAt)]))
        let presets = try context.fetch(FetchDescriptor<SlideshowPreset>(sortBy: [SortDescriptor(\SlideshowPreset.createdAt)]))
        return BackupManifest(
            createdAt: .now,
            appVersion: appVersion,
            folders: folders.map {
                BackupManifest.FolderRecord(id: $0.id, name: $0.name, createdAt: $0.createdAt, lastAddedAt: $0.lastAddedAt,
                      isSystemInbox: $0.isSystemInbox, photoSort: $0.photoSortRaw, sortIndex: $0.sortIndex,
                      coverPhotoID: $0.coverPhotoID, showsImages: $0.showsImages, showsVideos: $0.showsVideos)
            },
            photos: photos.map {
                BackupManifest.PhotoRecord(id: $0.id, folderID: $0.folderID, fileName: $0.fileName, editedFileName: $0.editedFileName,
                      editRecipe: $0.editRecipe, addedAt: $0.addedAt, takenAt: $0.takenAt, pixelWidth: $0.pixelWidth,
                      pixelHeight: $0.pixelHeight, fileSize: $0.fileSize, revision: $0.revision, sortIndex: $0.sortIndex,
                      shuffleIndex: $0.shuffleIndex, sourceKey: $0.sourceKey)
            },
            presets: presets.map {
                BackupManifest.PresetRecord(id: $0.id, name: $0.name, folderIDs: $0.folderIDs, shuffle: $0.shuffle,
                                            createdAt: $0.createdAt, sortIndex: $0.sortIndex,
                                            returnsToStart: $0.returnsToStart)
            }
        )
    }

    func allPhotoIDs() -> Set<UUID> {
        var descriptor = FetchDescriptor<Photo>()
        descriptor.propertiesToFetch = [\.id]
        return Set(((try? context.fetch(descriptor)) ?? []).map(\.id))
    }

    /// Records photos copied out of a backup, with the folders and custom slideshows the library
    /// does not have yet. Nothing already in the library changes: the backup's "未分類" goes into
    /// this one, and a folder that exists keeps its name. If saving fails, the copied files are
    /// removed again and nil is returned.
    func applyRestore(_ restored: BackupService.Restored) -> RestoreSummary? {
        let manifest = restored.manifest
        let folderModels = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        let existingFolders = Set(folderModels.map(\.id))
        let inboxID = folderModels.first(where: \.isSystemInbox)?.id
        var targets: [UUID: UUID] = [:]
        var newFolders = 0
        for record in manifest.folders where targets[record.id] == nil {
            if record.isSystemInbox {
                if let inboxID { targets[record.id] = inboxID }
            } else if existingFolders.contains(record.id) {
                targets[record.id] = record.id
            } else {
                let name = Self.cleanName(record.name)
                let folder = Folder(id: record.id, name: name.isEmpty ? String(localized: "フォルダ") : name, createdAt: record.createdAt)
                folder.lastAddedAt = record.lastAddedAt
                folder.photoSortRaw = (PhotoSort(rawValue: record.photoSort) ?? .addedNewest).rawValue
                if let sortIndex = record.sortIndex, sortIndex.isFinite { folder.sortIndex = sortIndex }
                // Shown only while that photo is in the folder (it may not be in the backup).
                folder.coverPhotoID = record.coverPhotoID
                folder.showsImages = record.showsImages ?? true
                folder.showsVideos = record.showsVideos ?? true
                context.insert(folder)
                targets[record.id] = record.id
                newFolders += 1
            }
        }

        var existingPhotos = allPhotoIDs()
        var added = 0
        for item in restored.photos {
            let record = item.record
            guard existingPhotos.insert(record.id).inserted, let folderID = targets[record.folderID] ?? inboxID else {
                PhotoFiles.remove(fileName: item.fileName, editedFileName: item.editedFileName)
                continue
            }
            let edited = item.editedFileName != nil
            let photo = Photo(id: record.id, folderID: folderID, fileName: item.fileName, addedAt: record.addedAt,
                              takenAt: record.takenAt,
                              pixelWidth: max(1, item.pixelWidth), pixelHeight: max(1, item.pixelHeight),
                              fileSize: max(0, record.fileSize))
            photo.editedFileName = item.editedFileName
            photo.editRecipe = edited ? record.editRecipe : nil
            photo.revision = min(max(0, record.revision), Self.maxRevision)
            if record.sortIndex.isFinite { photo.sortIndex = record.sortIndex }
            if let shuffleIndex = record.shuffleIndex, shuffleIndex.isFinite { photo.shuffleIndex = shuffleIndex }
            photo.kindRaw = item.kind.rawValue
            photo.duration = item.duration
            photo.sourceKey = record.sourceKey ?? ""
            context.insert(photo)
            added += 1
        }

        var existingPresets = Set(((try? context.fetch(FetchDescriptor<SlideshowPreset>())) ?? []).map(\.id))
        var newPresets = 0
        for record in manifest.presets where existingPresets.insert(record.id).inserted {
            var seen = Set<UUID>()
            let folderIDs = record.folderIDs.compactMap { targets[$0] }.filter { seen.insert($0).inserted }
            let name = Self.cleanName(record.name)
            guard !folderIDs.isEmpty, !name.isEmpty else { continue }
            let preset = SlideshowPreset(id: record.id, name: name, folderIDs: folderIDs, shuffle: record.shuffle,
                                         createdAt: record.createdAt)
            if let sortIndex = record.sortIndex, sortIndex.isFinite { preset.sortIndex = sortIndex }
            preset.returnsToStart = record.returnsToStart ?? false
            context.insert(preset)
            newPresets += 1
        }

        device.shown = [:]
        guard save() else {
            for item in restored.photos {
                PhotoFiles.remove(fileName: item.fileName, editedFileName: item.editedFileName)
            }
            reload()
            return nil
        }
        reload()
        return RestoreSummary(photos: added, folders: newFolders, presets: newPresets)
    }

    // MARK: - Files without a record

    /// Removes the photo files that no photo uses, in the background. An import or a restore records
    /// its photos once all their files are copied, so ending the app in between leaves the files.
    func removeUnrecordedFiles() {
        let container = container
        let launch = Date.now
        Task.detached(priority: .utility) {
            Self.removeUnrecordedFiles(of: container, addedBefore: launch)
        }
    }

    /// Only files put in Library's folders before `date` (the launch), so nothing being copied now is
    /// touched, and nothing at all unless the records can be read and there are some.
    nonisolated static func removeUnrecordedFiles(of container: ModelContainer, addedBefore date: Date) {
        let key = URLResourceKey.addedToDirectoryDateKey
        func older(in directory: URL) -> [URL] {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [key])) ?? []
            return files.filter { file in
                guard let added = try? file.resourceValues(forKeys: [key]).addedToDirectoryDate else { return false }
                return added < date
            }
        }
        let originals = older(in: LibraryPaths.originals)
        let edited = older(in: LibraryPaths.edited)
        guard !originals.isEmpty || !edited.isEmpty else { return }

        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.isOnline == false })
        descriptor.propertiesToFetch = [\.fileName, \.editedFileName]
        guard let photos = try? ModelContext(container).fetch(descriptor), !photos.isEmpty else { return }
        let originalNames = Set(photos.map(\.fileName))
        let editedNames = Set(photos.compactMap(\.editedFileName))
        for file in originals where !originalNames.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        for file in edited where !editedNames.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - GIFs from before 1.1.0

    /// Before 1.1.0 every photo was recorded as a picture. The animations among them are looked for
    /// once, in the background.
    func findOlderAnimations() {
        guard !UserDefaults.standard.bool(forKey: SettingsKeys.foundOlderAnimations) else { return }
        let container = container
        Task {
            let searching = Task.detached(priority: .utility) { try? Self.olderAnimations(in: container) }
            guard let found = await searching.value else { return }
            let photos = photoModels(found)
            photos.forEach { $0.kindRaw = MediaKind.animation.rawValue }
            if !photos.isEmpty {
                guard save() else { return }
                reload()
            }
            UserDefaults.standard.set(true, forKey: SettingsKeys.foundOlderAnimations)
        }
    }

    /// The photos recorded as pictures whose files are animations. Edited ones stay pictures: what
    /// they show is the edit.
    nonisolated static func olderAnimations(in container: ModelContainer) throws -> Set<UUID> {
        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> {
            $0.kindRaw == 0 && $0.isOnline == false && $0.editedFileName == nil
        })
        descriptor.propertiesToFetch = [\.id, \.fileName]
        let photos = try ModelContext(container).fetch(descriptor)
        return Set(photos.filter { photo in
            let file = PhotoFiles.originalURL(photo.fileName)
            return ["gif", "webp"].contains(file.pathExtension.lowercased()) && ImageFile.inspect(file)?.kind == .animation
        }.map(\.id))
    }

    // MARK: - Shared inbox

    /// The folder chosen in Settings for images saved from other apps, while it exists.
    var shareDestination: UUID? {
        let raw = UserDefaults.standard.string(forKey: SettingsKeys.shareDestination) ?? ""
        guard let id = UUID(uuidString: raw), folders.contains(where: { $0.id == id && $0.source == nil }) else { return nil }
        return id
    }

    /// Moves images and videos saved by the share extension into "未分類". In the free version, those that have no
    /// room wait where they are.
    func importSharedInbox() {
        guard !isImportingInbox, SharedInbox.directoryURL != nil else { return }
        isImportingInbox = true
        let room = room
        Task {
            // Files are copied, and the inbox copies removed only once the records are saved,
            // so a failed save leaves them in the inbox for the next attempt.
            let (adopted, waiting) = await Task.detached(priority: .userInitiated) { () -> ([(URL, PhotoFiles.Stored)], Int) in
                SharedInbox.removeStaleTemporaryFiles()
                var adopted: [(URL, PhotoFiles.Stored)] = []
                var waiting = 0
                for url in SharedInbox.pendingFiles() {
                    guard adopted.count < room else {
                        waiting += 1
                        continue
                    }
                    let created = SharedInbox.creationDate(of: url)
                    do {
                        var item = try await PhotoFiles.adoptMedia(url, move: false)
                        item.addedAt = created == .distantPast ? nil : created
                        adopted.append((url, item))
                    } catch LibraryError.unreadableImage, LibraryError.tooLarge {
                        try? FileManager.default.removeItem(at: url)
                    } catch {}
                }
                return (adopted, waiting)
            }.value
            if !adopted.isEmpty, let inbox = inboxFolderID, addPhotos(adopted.map(\.1), to: shareDestination ?? inbox) {
                let imported = adopted.map(\.0)
                Task.detached(priority: .utility) {
                    for url in imported { try? FileManager.default.removeItem(at: url) }
                }
            } else if !adopted.isEmpty, inboxFolderID == nil {
                Self.removeAdopted(adopted.map(\.1))
            }
            if waiting > toldWaiting, let photoLimit {
                alert = .full(photoLimit, message: String(localized: "共有で届いた\(waiting)枚は、写真を減らすか Library Pro にすると取り込まれます。"))
            }
            toldWaiting = waiting
            isImportingInbox = false
        }
    }

    // MARK: - Helpers

    struct RemovedFile: Sendable {
        let id: UUID
        let name: String
        let edited: String?
        let revision: Int
        let isOnline: Bool

        init(_ photo: Photo) {
            id = photo.id
            isOnline = photo.isOnline
            name = photo.fileName
            edited = photo.editedFileName
            revision = photo.revision
        }
    }

    /// Deletes photo files and their thumbnails in the background once the records are gone.
    static func removeFiles(_ files: [RemovedFile]) {
        guard !files.isEmpty else { return }
        Task.detached(priority: .utility) {
            for file in files {
                if file.isOnline {
                    OnlineMedia.removeFiles(named: file.name)
                } else {
                    PhotoFiles.remove(fileName: file.name, editedFileName: file.edited)
                }
                ImagePipeline.shared.removeDiskThumbnails(for: file.id, upToRevision: file.revision)
            }
        }
    }

    nonisolated static func cleanName(_ raw: String) -> String {
        let visible = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let trimmed = visible.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxNameLength))
    }

    private func ensureInboxFolder() {
        let descriptor = FetchDescriptor<Folder>(predicate: #Predicate<Folder> { $0.isSystemInbox == true })
        guard ((try? context.fetchCount(descriptor)) ?? 0) == 0 else { return }
        context.insert(Folder(name: Self.inboxName, isSystemInbox: true))
        try? context.save()
    }

    /// The first position in the folder's "カスタム" (`\.sortIndex`) or "ランダム" (`\.shuffleIndex`)
    /// order (0 for an empty folder).
    func lowest(_ position: KeyPath<Photo, Double>, in folderID: UUID) -> Double {
        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == folderID },
                                                sortBy: [SortDescriptor(position)])
        descriptor.fetchLimit = 1
        return min((try? context.fetch(descriptor))?.first?[keyPath: position] ?? 0, 0)
    }

    func folderModel(_ id: UUID) -> Folder? {
        var descriptor = FetchDescriptor<Folder>(predicate: #Predicate<Folder> { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    func inboxFolderModel() -> Folder? {
        var descriptor = FetchDescriptor<Folder>(predicate: #Predicate<Folder> { $0.isSystemInbox == true })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func photoModel(_ id: UUID) -> Photo? {
        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    func photoModels(_ ids: Set<UUID>) -> [Photo] {
        // In slices, as a query can hold only so many values (all photos may be selected).
        let list = Array(ids)
        return stride(from: 0, to: list.count, by: 500).flatMap { start -> [Photo] in
            let slice = Array(list[start..<min(start + 500, list.count)])
            let descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { slice.contains($0.id) })
            return (try? context.fetch(descriptor)) ?? []
        }
    }

    private func presetModel(_ id: UUID) -> SlideshowPreset? {
        var descriptor = FetchDescriptor<SlideshowPreset>(predicate: #Predicate<SlideshowPreset> { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Saves, or rolls back and reports the error. Returns whether the change was kept.
    @discardableResult
    func save() -> Bool {
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            alert = AppAlert(title: String(localized: "保存できませんでした"), message: error.localizedDescription)
            return false
        }
    }

    func commit() {
        save()
        reload()
    }
}
