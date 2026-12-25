import Foundation
import SwiftData

/// What is known of the Photos app. In the database are only the folders that show it, and a record of each
/// photo that was hidden in them or saved from them; the rest is read again at every start (`DeviceLibrary`).
struct DeviceShelf {
    /// Library may read everything in the Photos app. While it may not, the folders are kept but not shown.
    var canRead = false
    /// What was read, in every folder the photo added last first.
    var contents: [UUID: [DevicePhoto]] = [:]
    /// When the folder was updated: what could not be shown before is tried again after that.
    var updatedAt: [UUID: Date] = [:]
    /// Folders whose album is no longer in the Photos app.
    var missing: Set<UUID> = []
    /// `contents` without what was hidden or saved. Worked out when it is asked for, and again after the
    /// records of such photos changed.
    var shown: [UUID: [DevicePhoto]] = [:]
}

extension LibraryStore {
    func deviceFolder(_ source: DeviceSource) -> FolderSummary? { folders.first { $0.source == source } }

    /// Makes the folder of a source that was turned on, first on the home screen. `name` is given for an album.
    func addDeviceFolder(_ source: DeviceSource, name: String? = nil) {
        guard deviceFolder(source) == nil else { return }
        let folder = Folder(name: name ?? source.title ?? "")
        folder.sourceRaw = source.rawValue
        folder.sortIndex = (folders.map(\.sortIndex).min() ?? 1) - 1
        context.insert(folder)
        commit()
    }

    /// Takes away the folder of a source that was turned off. Photos saved from it into other folders stay.
    func removeDeviceFolder(_ source: DeviceSource) {
        guard let id = deviceFolder(source)?.id, let folder = folderModel(id) else { return }
        delete(folder)
    }

    /// The folders of the Photos app are there only while Library may read all of it.
    func setDeviceAccess(_ canRead: Bool) {
        guard device.canRead != canRead else { return }
        device = DeviceShelf(canRead: canRead)
        reload()
    }

    func hasReadDevice(_ folderID: UUID) -> Bool { device.contents[folderID] != nil }

    /// What a folder of the Photos app holds now, and what its album is called. Nothing happens when that is
    /// what it held before.
    func setDevicePhotos(_ photos: [DevicePhoto], title: String?, in folderID: UUID) {
        guard let folder = folderModel(folderID) else { return }
        let title = title ?? folder.name
        guard device.contents[folderID] != photos || title != folder.name else { return }
        device.contents[folderID] = photos
        device.shown[folderID] = nil
        device.missing.remove(folderID)
        if device.updatedAt[folderID] == nil { device.updatedAt[folderID] = .now }
        if title != folder.name {
            folder.name = title
            save()
        }
        reload()
    }

    /// The album is no longer in the Photos app: its folder is not shown until it is there again.
    func setDeviceAlbumMissing(_ folderID: UUID) {
        guard device.missing.insert(folderID).inserted else { return }
        device.contents[folderID] = nil
        device.shown[folderID] = nil
        reload()
    }

    /// "更新": the photos hidden in the folder are shown again.
    func showHiddenDevicePhotos(in folderID: UUID) {
        let hidden = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == folderID }))) ?? []
        hidden.forEach { context.delete($0) }
        device.shown[folderID] = nil
        device.updatedAt[folderID] = .now
        commit()
    }

    /// Hides photos of the Photos app until their folder is updated. Nothing is changed in the Photos app.
    func hideDevicePhotos(_ ids: Set<UUID>) {
        for (folder, photo) in devicePhotos(ids) {
            let record = Photo(folderID: folder.id, fileName: UUID().uuidString, addedAt: photo.addedAt, takenAt: photo.takenAt,
                               pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight, fileSize: 0)
            record.isOnline = true
            record.isHidden = true
            record.sourceKey = photo.key
            context.insert(record)
        }
    }

    /// Photos of the Photos app whose files are now in Originals are in a folder of Library, where they are new and come
    /// first. They stay in the Photos app, but are only shown here from then on. Returns whether they were recorded; when
    /// not, the files are removed again.
    @discardableResult
    func keepDevicePhotos(_ copied: [(id: UUID, file: PhotoFiles.Stored)], in folderID: UUID) -> Bool {
        guard let target = folderModel(folderID).flatMap({ $0.sourceRaw.isEmpty ? $0 : nil }) ?? inboxFolderModel() else {
            Self.removeAdopted(copied.map(\.file))
            return false
        }
        let known = Dictionary(devicePhotos(Set(copied.map(\.id))).map { ($0.photo.id, $0.photo) },
                               uniquingKeysWith: { first, _ in first })
        var front = lowest(\.sortIndex, in: target.id)
        var shuffleFront = lowest(\.shuffleIndex, in: target.id)
        for (offset, (id, file)) in copied.enumerated() {
            guard let shown = known[id] else {
                // Its folder was turned off meanwhile, or it was saved already.
                Self.removeAdopted([file])
                continue
            }
            // The Photos app knows better than the file when it was taken: that can be corrected there.
            let photo = Photo(folderID: target.id, fileName: file.fileName,
                              addedAt: Date.now.addingTimeInterval(Double(offset) * 0.001), takenAt: shown.takenAt,
                              pixelWidth: file.info.pixelWidth, pixelHeight: file.info.pixelHeight, fileSize: file.fileSize)
            photo.sourceKey = shown.key
            photo.kindRaw = file.info.kind.rawValue
            photo.duration = file.info.duration
            front -= 1
            shuffleFront -= 1
            photo.sortIndex = front
            photo.shuffleIndex = shuffleFront
            context.insert(photo)
        }
        target.lastAddedAt = .now
        device.shown = [:]
        let kept = save()
        if !kept { Self.removeAdopted(copied.map(\.file)) }
        reload()
        return kept
    }

    // MARK: - Reading

    /// What was saved from the Photos app into folders of Library and is still there.
    private func savedKeys() -> Set<String> {
        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.isOnline == false && $0.sourceKey != "" })
        descriptor.propertiesToFetch = [\.sourceKey]
        return Set(((try? context.fetch(descriptor)) ?? []).map(\.sourceKey))
    }

    /// The photos a folder has to show, of all kinds: without those hidden in it, and those saved in Library.
    private func shownOnDevice(_ folderID: UUID) -> [DevicePhoto] {
        if let shown = device.shown[folderID] { return shown }
        guard let all = device.contents[folderID] else { return [] }
        let hidden = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == folderID }))) ?? []
        let out = savedKeys().union(hidden.map(\.sourceKey))
        let shown = out.isEmpty ? all : all.filter { !out.contains($0.key) }
        device.shown[folderID] = shown
        return shown
    }

    private func shownOnDevice(in folder: Folder) -> [DevicePhoto] {
        let all = shownOnDevice(folder.id)
        let (images, videos) = (folder.showsImages, folder.showsVideos)
        return images && videos ? all : all.filter { $0.kind == .image ? images : videos }
    }

    /// `FolderSummary` of a folder of the Photos app.
    func deviceSummary(of folder: Folder, source: DeviceSource) -> FolderSummary {
        let id = folder.id
        let photos = shownOnDevice(in: folder)
        let sort = PhotoSort(rawValue: folder.photoSortRaw) ?? .addedNewest
        let pinned = folder.coverPhotoID.flatMap { id in photos.first { $0.id == id } }
        let updatedAt = device.updatedAt[id]
        let cover = pinned ?? DevicePhoto.first(of: photos, by: sort, shuffle: folder.shuffle)
        let isMissing = device.missing.contains(id)
        return FolderSummary(id: id, name: source.title ?? folder.name, createdAt: folder.createdAt,
                             lastAddedAt: updatedAt, isInbox: false, count: photos.count,
                             cover: cover.map { PhotoRef($0, folderID: id, updatedAt: updatedAt) },
                             hasPinnedCover: pinned != nil, photoSort: sort, sortIndex: folder.sortIndex, source: source,
                             showsImages: folder.showsImages, showsVideos: folder.showsVideos,
                             totalCount: shownOnDevice(id).count, isAvailable: device.canRead && !isMissing,
                             isReading: !hasReadDevice(id) && !isMissing)
    }

    /// The photos of a folder of the Photos app in an order (`photos(in:sort:)`).
    func devicePhotos(in folderID: UUID, sort: PhotoSort) -> [PhotoRef] {
        guard let folder = folderModel(folderID) else { return [] }
        let updatedAt = device.updatedAt[folderID]
        return DevicePhoto.sorted(shownOnDevice(in: folder), by: sort, shuffle: folder.shuffle).map {
            PhotoRef($0, folderID: folderID, updatedAt: updatedAt)
        }
    }

    /// The photos of the Photos app among `ids`, the one added first in front.
    func devicePhotos(_ ids: Set<UUID>) -> [(folder: FolderSummary, photo: DevicePhoto)] {
        folders.filter { $0.source != nil }.flatMap { folder in
            shownOnDevice(folder.id).reversed().filter { ids.contains($0.id) }.map { (folder, $0) }
        }
    }

    func hasDevicePhoto(_ id: UUID, in folderID: UUID) -> Bool {
        shownOnDevice(folderID).contains { $0.id == id }
    }
}

private extension Folder {
    /// The order "ランダム" of a folder of the Photos app.
    var shuffle: DevicePhoto.Shuffle? {
        shuffledAt.map { DevicePhoto.Shuffle(seed: shuffleSeed, at: $0) }
    }
}
