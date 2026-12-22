import Foundation
import SwiftData

/// The records of online folders: what the connected account has, without the files.
extension LibraryStore {
    func onlineFolder(_ source: OnlineSource) -> FolderSummary? { folders.first { $0.source == source } }

    /// Makes the (still empty) folder of a source that was turned on, first on the home screen. `name` is
    /// given for an album of the Photos app.
    func addOnlineFolder(_ source: OnlineSource, name: String? = nil) {
        guard onlineFolder(source) == nil else { return }
        let folder = Folder(name: name ?? source.title ?? "")
        folder.sourceRaw = source.rawValue
        folder.sortIndex = (folders.map(\.sortIndex).min() ?? 1) - 1
        context.insert(folder)
        commit()
    }

    /// Takes away the folder of a source that was turned off. Photos saved from it into other folders stay.
    func removeOnlineFolder(_ source: OnlineSource) {
        guard let id = onlineFolder(source)?.id, let folder = folderModel(id) else { return }
        delete(folder)
    }

    /// Makes the folder show `items`, the latest first: new ones are added, those no longer in the account
    /// are taken away, and hidden ones are shown again. What was saved into a folder of Library is only there.
    func applyOnline(_ items: [OnlineItem], from source: OnlineSource) async {
        guard let folderID = onlineFolder(source)?.id else { return }
        let saved = savedKeys()
        var listed = Set<String>()
        let items = items.filter { !saved.contains($0.key) && listed.insert($0.key).inserted }

        // In slices with pauses between them, so that a large account does not freeze the screen. Anything
        // may happen in a pause (the folder turned off, photos saved from it), so nothing is held across it.
        let now = Date.now
        var front = lowest(\.sortIndex, in: folderID)
        var shuffleFront = lowest(\.shuffleIndex, in: folderID)
        for start in stride(from: 0, to: items.count, by: 500).reversed() {
            guard !Task.isCancelled, folderModel(folderID) != nil else { return }
            let slice = items[start..<min(start + 500, items.count)]
            let keys = slice.map(\.key)
            let known = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> {
                $0.folderID == folderID && keys.contains($0.sourceKey)
            }))) ?? []
            let byKey = Dictionary(known.map { ($0.sourceKey, $0) }, uniquingKeysWith: { first, _ in first })
            for (index, item) in zip(slice.indices, slice).reversed() {
                if let photo = byKey[item.key] {
                    update(photo, with: item)
                    continue
                }
                // Google Photos does not say when: the photos chosen are new, in the order they are listed.
                let added = item.addedAt ?? now.addingTimeInterval(-Double(index) * 0.001)
                let photo = Photo(folderID: folderID, fileName: UUID().uuidString + "." + item.fileExtension, addedAt: added,
                                  takenAt: item.takenAt ?? added, pixelWidth: item.pixelWidth, pixelHeight: item.pixelHeight,
                                  fileSize: item.fileSize)
                photo.isOnline = true
                photo.sourceKey = item.key
                photo.kindRaw = item.kind.rawValue
                photo.duration = item.duration
                front -= 1
                shuffleFront -= 1
                photo.sortIndex = front
                photo.shuffleIndex = shuffleFront
                context.insert(photo)
            }
            guard save() else { return reload() }
            await Task.yield()
        }

        guard !Task.isCancelled, let folder = folderModel(folderID) else { return }
        let all = (try? context.fetch(FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.folderID == folderID }))) ?? []
        let gone = all.filter { !listed.contains($0.sourceKey) }
        let files = gone.map { RemovedFile($0) }
        releaseCovers(of: gone)
        gone.forEach { context.delete($0) }
        folder.lastAddedAt = .now
        if save() { Self.removeFiles(files) }
        reload()
    }

    /// Only what changed is written: most of a large folder is as it was.
    private func update(_ photo: Photo, with item: OnlineItem) {
        func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<Photo, Value>, _ value: Value) {
            if photo[keyPath: path] != value { photo[keyPath: path] = value }
        }

        // Another picture was put in its place: what was read of the old one is no longer right.
        if photo.fileSize != item.fileSize {
            Self.removeFiles([RemovedFile(photo)])
            photo.revision += 1
            photo.fileSize = item.fileSize
        }
        set(\.isHidden, false)
        set(\.kindRaw, item.kind.rawValue)
        set(\.pixelWidth, item.pixelWidth)
        set(\.pixelHeight, item.pixelHeight)
        set(\.duration, item.duration)
        if let addedAt = item.addedAt { set(\.addedAt, addedAt) }
        if let takenAt = item.takenAt { set(\.takenAt, takenAt) }
    }

    /// What was saved from the account, or from the Photos app, into folders of Library and is still there.
    func savedKeys() -> Set<String> {
        var descriptor = FetchDescriptor<Photo>(predicate: #Predicate<Photo> { $0.isOnline == false && $0.sourceKey != "" })
        descriptor.propertiesToFetch = [\.sourceKey]
        return Set(((try? context.fetch(descriptor)) ?? []).map(\.sourceKey))
    }

    /// The photos of online folders among `ids`, the one added first in front.
    func onlinePhotos(_ ids: Set<UUID>) -> [PhotoRef] {
        let sources = Dictionary(folders.compactMap { folder in folder.source.map { (folder.id, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        let recorded = photoModels(ids).filter(\.isOnline).sorted { $0.addedAt < $1.addedAt }
            .compactMap { photo in sources[photo.folderID].map { PhotoRef(photo, source: $0) } }
        return recorded + devicePhotos(ids).compactMap { folder, photo in
            folder.source.map { PhotoRef(photo, folderID: folder.id, source: $0, updatedAt: nil) }
        }
    }

    /// Photos of online folders whose files are now in Originals move into a folder of Library, where they
    /// are new and come first. Those of the Photos app stay there, but are only shown here from then on.
    /// Returns whether they were recorded; when not, the files are removed again.
    @discardableResult
    func keepOnline(_ saved: [(id: UUID, file: PhotoFiles.Stored)], in folderID: UUID) -> Bool {
        let models = Dictionary(photoModels(Set(saved.map(\.id))).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let target = folderModel(folderID).flatMap({ $0.sourceRaw.isEmpty ? $0 : nil }) ?? inboxFolderModel() else {
            Self.removeAdopted(saved.map(\.file))
            return false
        }
        let onDevice = Dictionary(devicePhotos(Set(saved.map(\.id))).map { ($0.photo.id, $0.photo) },
                                  uniquingKeysWith: { first, _ in first })
        var front = lowest(\.sortIndex, in: target.id)
        var shuffleFront = lowest(\.shuffleIndex, in: target.id)
        var cached: [String] = []
        for (offset, (id, file)) in saved.enumerated() {
            let photo: Photo
            let taken: Date?
            if let known = models[id], known.isOnline {
                photo = known
                taken = file.info.captureDate
                cached.append(photo.fileName)
                releaseCovers(of: [photo])
            } else if let known = onDevice[id] {
                photo = Photo(folderID: target.id, fileName: file.fileName, addedAt: .now, takenAt: known.takenAt,
                              pixelWidth: known.pixelWidth, pixelHeight: known.pixelHeight, fileSize: file.fileSize)
                photo.sourceKey = known.key
                context.insert(photo)
                // The Photos app knows better: the date can be corrected there.
                taken = known.takenAt
            } else {
                // Its folder was turned off meanwhile, or it was saved already.
                Self.removeAdopted([file])
                continue
            }
            photo.isOnline = false
            photo.isHidden = false
            photo.folderID = target.id
            photo.fileName = file.fileName
            photo.fileSize = file.fileSize
            photo.pixelWidth = file.info.pixelWidth
            photo.pixelHeight = file.info.pixelHeight
            photo.kindRaw = file.info.kind.rawValue
            photo.duration = file.info.duration
            photo.addedAt = Date.now.addingTimeInterval(Double(offset) * 0.001)
            if let taken { photo.takenAt = taken }
            front -= 1
            shuffleFront -= 1
            photo.sortIndex = front
            photo.shuffleIndex = shuffleFront
        }
        target.lastAddedAt = .now
        device.shown = [:]
        let kept = save()
        if kept {
            Task.detached(priority: .utility) { cached.forEach { OnlineMedia.removeFiles(named: $0) } }
        } else {
            Self.removeAdopted(saved.map(\.file))
        }
        reload()
        return kept
    }
}
