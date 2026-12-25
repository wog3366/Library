import Observation
import Photos
import UIKit

/// The folders that show the Photos app of this iPhone: which there are, keeping them as the Photos app is, and
/// copying photos from them into folders of Library. That takes full access, which the person gives Library here, for
/// "読み込み後に「写真」から削除", or in the Settings app. With full access there is a folder with everything unless it
/// was turned off.
@MainActor
@Observable
final class DeviceLibrary {
    /// Library may read everything in the Photos app.
    private(set) var canRead = false
    /// The albums there are, for Settings.
    private(set) var albums: [DeviceAlbum] = []
    /// iOS asks only once; after that, access is given in the Settings app.
    var needsSettingsApp = false

    /// The folders that are read because the person asked for it.
    private var updating: Set<UUID> = []
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let files: DeviceFiles
    @ObservationIgnored private var changes: DeviceChanges!
    @ObservationIgnored private var readings: [UUID: Task<Void, Never>] = [:]
    /// Something changed in the Photos app since the folders were read, or may have.
    @ObservationIgnored private var mayHaveChanged = false
    @ObservationIgnored private var isCatchingUp = false
    @ObservationIgnored private var lastCatchingUp = Duration.zero

    init(library: LibraryStore, files: DeviceFiles = .shared) {
        self.library = library
        self.files = files
        changes = DeviceChanges { [weak self] in
            Task { @MainActor in self?.catchUp() }
        }
    }

    // MARK: - Access

    /// Called whenever Library comes to the front. Never asks for access.
    func refresh() {
        let isAllowed = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        if canRead != isAllowed { canRead = isAllowed }
        library.setDeviceAccess(isAllowed)
        guard isAllowed else { return }
        if Self.makesFolder { library.addDeviceFolder(.everything) }
        readNewFolders()
        catchUp(atOnce: true)
    }

    private static var makesFolder: Bool {
        #if DEBUG
        // In the UI tests only for the one that is about it: the home screen stays the same in all others.
        if DebugSeeder.isRequested, !DebugSeeder.showsPhotosApp { return false }
        #endif
        return !UserDefaults.standard.bool(forKey: SettingsKeys.devicePhotosOff)
    }

    /// Asks for access. Once it is given, the folder with everything is there.
    func connect() async {
        guard await PhotoLibraryCleaner.requestAccess() == .authorized else {
            needsSettingsApp = true
            return
        }
        refresh()
        setShown(true, for: .everything)
        #if DEBUG
        // Once the folder is there, so that the UI test sees it follow the Photos app.
        if DebugSeeder.showsPhotosApp {
            await DebugSeeder.fillPhotosApp()
            await loadAlbums()
        }
        #endif
    }

    // MARK: - The folders

    func isShown(_ source: DeviceSource) -> Bool { library.deviceFolder(source) != nil }

    /// `name` is what an album is called.
    func setShown(_ isShown: Bool, for source: DeviceSource, name: String? = nil) {
        if source == .everything {
            UserDefaults.standard.set(!isShown, forKey: SettingsKeys.devicePhotosOff)
        }
        if isShown {
            library.addDeviceFolder(source, name: name)
            readNewFolders()
        } else if let id = library.deviceFolder(source)?.id {
            library.removeDeviceFolder(source)
            changes.forget(id)
        }
    }

    func loadAlbums() async {
        guard canRead else { return }
        albums = await Task.detached(priority: .userInitiated) { DeviceReader.albums() }.value
    }

    // MARK: - Reading

    func isUpdating(_ source: DeviceSource) -> Bool {
        library.deviceFolder(source).map { updating.contains($0.id) } ?? false
    }

    /// Shows hidden photos again, and what is in the Photos app now.
    func update(_ source: DeviceSource) {
        guard canRead, let id = library.deviceFolder(source)?.id, updating.insert(id).inserted else { return }
        library.showHiddenDevicePhotos(in: id)
        Task {
            await read(id).value
            updating.remove(id)
        }
    }

    private func readNewFolders() {
        for folder in library.folders
        where folder.source != nil && !library.hasReadDevice(folder.id) && readings[folder.id] == nil {
            read(folder.id)
        }
    }

    /// Reads the folders again that changed. Changes often come in a row, and for a while when iCloud brings
    /// photos: they are waited for, longer when reading takes long, but never so long that Library looks out of date.
    private func catchUp(atOnce: Bool = false) {
        mayHaveChanged = true
        guard !isCatchingUp, let changes else { return }
        isCatchingUp = true
        Task {
            var waits = !atOnce
            while mayHaveChanged {
                if waits { try? await Task.sleep(for: min(max(.milliseconds(300), lastCatchingUp * 3), .seconds(5))) }
                waits = true
                mayHaveChanged = false
                let start = ContinuousClock.now
                let folderIDs = await Task.detached(priority: .utility) { changes.changedFolders() }.value
                for id in folderIDs { await read(id).value }
                lastCatchingUp = ContinuousClock.now - start
            }
            isCatchingUp = false
        }
    }

    /// One reading of a folder after the other, so that the last one counts.
    @discardableResult
    private func read(_ folderID: UUID) -> Task<Void, Never> {
        let previous = readings[folderID]
        let reading = Task {
            await previous?.value
            await readNow(folderID)
        }
        readings[folderID] = reading
        Task {
            await reading.value
            if readings[folderID] == reading { readings[folderID] = nil }
        }
        return reading
    }

    private func readNow(_ folderID: UUID) async {
        guard canRead, let changes, let source = library.folder(id: folderID)?.source else { return }
        let contents = await Task.detached(priority: .userInitiated) {
            DeviceReader.contents(of: source.album, for: folderID, watchedBy: changes)
        }.value
        // It may have been turned off meanwhile.
        guard canRead, library.folder(id: folderID) != nil else { return changes.forget(folderID) }
        if let contents {
            library.setDevicePhotos(contents.photos, title: contents.title, in: folderID)
        } else {
            library.setDeviceAlbumMissing(folderID)
        }
    }

    // MARK: - Saving

    /// Copies photos of the Photos app into a folder of Library. From then on they are only shown there.
    func save(_ ids: Set<UUID>, to folderID: UUID) {
        let photos = library.devicePhotos(ids).map { folder, photo in PhotoRef(photo, folderID: folder.id, updatedAt: nil) }
        guard !photos.isEmpty else { return }
        let room = library.room
        if let limit = library.photoLimit, photos.count > room {
            library.alert = .full(limit, room: room)
            return
        }
        library.beginProgress(photos.count)
        library.coming += photos.count
        let awake = KeepAwake()
        Task {
            var failed = 0
            var reason: String?
            // A part at a time, so that what is done is kept if Library is ended meanwhile.
            for start in stride(from: 0, to: photos.count, by: 24) {
                let part = Array(photos[start..<min(start + 24, photos.count)])
                var copies = [PhotoFiles.Stored?](repeating: nil, count: part.count)
                await withTaskGroup(of: (Int, Result<PhotoFiles.Stored, Error>).self) { group in
                    var next = 0
                    while next < min(part.count, 6) {
                        let index = next
                        group.addTask { [self] in (index, await copy(part[index])) }
                        next += 1
                    }
                    for await (done, result) in group {
                        library.advanceProgress()
                        switch result {
                        case .success(let file):
                            copies[done] = file
                        case .failure(let error):
                            failed += 1
                            if reason == nil { reason = Self.reason(for: error) }
                        }
                        guard next < part.count else { continue }
                        let index = next
                        group.addTask { [self] in (index, await copy(part[index])) }
                        next += 1
                    }
                }
                let copied = zip(part, copies).compactMap { ref, file in file.map { (id: ref.id, file: $0) } }
                if !copied.isEmpty { library.keepDevicePhotos(copied, in: folderID) }
                library.coming -= part.count
            }
            library.endProgress(photos.count)
            awake.end()
            if failed > 0 {
                let lines = [String(localized: "\(failed)枚は保存できませんでした。"), reason]
                library.alert = AppAlert(title: String(localized: "保存できなかった写真があります"),
                                         message: lines.compactMap { $0 }.joined(separator: "\n"))
            }
        }
    }

    /// The photo's file, copied into Originals.
    private func copy(_ ref: PhotoRef) async -> Result<PhotoFiles.Stored, Error> {
        while true {
            do {
                return .success(try await PhotoFiles.adoptMedia(files.file(for: ref), move: false))
            } catch {
                // Files cannot be written while the iPhone is locked.
                guard !UIApplication.shared.isProtectedDataAvailable else { return .failure(error) }
                while !UIApplication.shared.isProtectedDataAvailable { try? await Task.sleep(for: .seconds(1)) }
            }
        }
    }

    /// Why a photo could not be copied. PhotoKit itself says nothing one could understand about iCloud.
    private static func reason(for error: Error) -> String {
        let needsNetwork: [PHPhotosError.Code] = [.networkAccessRequired, .networkError]
        if let error = error as? PHPhotosError, needsNetwork.contains(error.code) {
            return String(localized: "インターネットに接続できませんでした。")
        }
        return error.localizedDescription
    }
}
