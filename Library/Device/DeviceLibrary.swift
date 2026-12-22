import Observation
import Photos
import UIKit

/// The folders that show the Photos app of this iPhone: which there are, and keeping them as the Photos app
/// is. That takes full access, which the person gives Library here, for "読み込み後に写真アプリから削除", or in
/// the Settings app. With full access there is a folder with everything unless it was turned off.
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
    @ObservationIgnored private var changes: DeviceChanges!
    @ObservationIgnored private var readings: [UUID: Task<Void, Never>] = [:]
    /// Something changed in the Photos app since the folders were read, or may have.
    @ObservationIgnored private var mayHaveChanged = false
    @ObservationIgnored private var isCatchingUp = false
    @ObservationIgnored private var lastCatchingUp = Duration.zero

    init(library: LibraryStore) {
        self.library = library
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
        if Self.makesFolder { library.addOnlineFolder(.device(album: nil)) }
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
        setShown(true, for: .device(album: nil))
        #if DEBUG
        // Once the folder is there, so that the UI test sees it follow the Photos app.
        if DebugSeeder.showsPhotosApp {
            await DebugSeeder.fillPhotosApp()
            await loadAlbums()
        }
        #endif
    }

    // MARK: - The folders

    func isShown(_ source: OnlineSource) -> Bool { library.onlineFolder(source) != nil }

    /// `name` is what an album is called.
    func setShown(_ isShown: Bool, for source: OnlineSource, name: String? = nil) {
        if source == .device(album: nil) {
            UserDefaults.standard.set(!isShown, forKey: SettingsKeys.devicePhotosOff)
        }
        if isShown {
            library.addOnlineFolder(source, name: name)
            readNewFolders()
        } else if let id = library.onlineFolder(source)?.id {
            library.removeOnlineFolder(source)
            changes.forget(id)
        }
    }

    func loadAlbums() async {
        guard canRead else { return }
        albums = await Task.detached(priority: .userInitiated) { DeviceReader.albums() }.value
    }

    // MARK: - Reading

    func isUpdating(_ source: OnlineSource) -> Bool {
        library.onlineFolder(source).map { updating.contains($0.id) } ?? false
    }

    /// Shows hidden photos again, and what is in the Photos app now.
    func update(_ source: OnlineSource) {
        guard canRead, let id = library.onlineFolder(source)?.id, updating.insert(id).inserted else { return }
        library.showHiddenDevicePhotos(in: id)
        Task {
            await read(id).value
            updating.remove(id)
        }
    }

    private func readNewFolders() {
        for folder in library.folders
        where folder.source?.isDevice == true && !library.hasReadDevice(folder.id) && readings[folder.id] == nil {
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
        guard canRead, let changes, case .device(let album)? = library.folder(id: folderID)?.source else { return }
        let contents = await Task.detached(priority: .userInitiated) {
            DeviceReader.contents(of: album, for: folderID, watchedBy: changes)
        }.value
        // It may have been turned off meanwhile.
        guard canRead, library.folder(id: folderID) != nil else { return changes.forget(folderID) }
        if let contents {
            library.setDevicePhotos(contents.photos, title: contents.title, in: folderID)
        } else {
            library.setDeviceAlbumMissing(folderID)
        }
    }
}
