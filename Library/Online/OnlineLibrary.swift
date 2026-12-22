import Observation
import UIKit

/// The connected Google account as Library shows it: connecting, which online folders there are, updating
/// them, and saving photos from them into folders of Library. Updating and saving go through here for the
/// folders of the Photos app too (`device`).
@MainActor
@Observable
final class OnlineLibrary {
    /// What the person allowed Library to read; nil while no account is connected.
    private(set) var scopes: Set<String>?
    private(set) var isConnecting = false
    /// Settings shows this while it is open; an alert behind it would not be seen.
    var alert: AppAlert?
    @ObservationIgnored var isSettingsOpen = false

    private struct Update {
        let id = UUID()
        var task: Task<Void, Never>?
    }

    let device: DeviceLibrary
    private var updates: [OnlineSource: Update] = [:]
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let api: GoogleAPI
    @ObservationIgnored private let media: OnlineMedia
    @ObservationIgnored private let web: WebPages

    init(library: LibraryStore, api: GoogleAPI = .shared, media: OnlineMedia = .shared, web: WebPages) {
        self.library = library
        self.api = api
        self.media = media
        self.web = web
        device = DeviceLibrary(library: library)
        Task { await refresh() }
    }

    // MARK: - The account

    /// Whether an account is connected can only be read while the iPhone is unlocked; iOS may start
    /// Library before that.
    func refresh() async {
        scopes = await api.account.scopes
    }

    /// Opens Google's page to sign in and allow reading. `clientID` is the one the person made for Library.
    func connect(clientID: String) {
        guard !isConnecting else { return }
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                let signIn = try GoogleSignIn(clientID: clientID)
                guard let callback = try await web.open(signIn.url, scheme: signIn.scheme) else { return }
                try await api.account.connect(signIn, callback: callback)
                await refresh()
                // Connected, but one of the permissions was left out.
                if !OnlineSource.google.allSatisfy({ canShow($0) }) { tell(OnlineError.permissionMissing, title: "Google") }
            } catch {
                tell(error, title: String(localized: "連携できませんでした"))
            }
        }
    }

    /// Forgets the account, its folders and everything read from it. Photos saved into other folders stay.
    func disconnect() {
        OnlineSource.google.forEach { stop($0) }
        scopes = nil
        let choice = PhotosChoice.current
        PhotosChoice.current = nil
        OnlineSource.google.forEach { library.removeOnlineFolder($0) }
        Task {
            if let choice { await api.endPicking(choice.session) }
            await api.account.disconnect()
            await media.removeEverything()
        }
    }

    // MARK: - The folders

    func canShow(_ source: OnlineSource) -> Bool { scopes?.contains(source.scope) == true }

    func isShown(_ source: OnlineSource) -> Bool { library.onlineFolder(source) != nil }

    /// Turning a source on makes its folder and fills it; turning it off takes the folder away.
    func setShown(_ isShown: Bool, for source: OnlineSource) {
        if isShown {
            library.addOnlineFolder(source)
            update(source)
            return
        }
        stop(source)
        library.removeOnlineFolder(source)
        if source == .photos, let choice = PhotosChoice.current {
            PhotosChoice.current = nil
            Task { await api.endPicking(choice.session) }
        }
    }

    /// "さかのぼる期間" was changed: the folders of Google Drive are read again.
    func spanChanged() {
        for source in [OnlineSource.drive, .driveStarred] where isShown(source) {
            stop(source)
            update(source)
        }
    }

    // MARK: - Updating

    func isUpdating(_ source: OnlineSource) -> Bool {
        source.isDevice ? device.isUpdating(source) : updates[source] != nil
    }

    /// Reads again what is in the folder. For Google Photos, the photos are chosen anew on Google's page.
    /// Hidden photos are shown again.
    func update(_ source: OnlineSource) {
        if source.isDevice { return device.update(source) }
        guard updates[source] == nil else { return }
        let update = Update()
        updates[source] = update
        updates[source]?.task = Task {
            do {
                if source == .photos { try await choosePhotos() } else { try await readDrive(source) }
            } catch {
                if !Task.isCancelled { tell(error, title: String(localized: "更新できませんでした")) }
            }
            if updates[source]?.id == update.id { updates[source] = nil }
        }
    }

    private func stop(_ source: OnlineSource) {
        updates[source]?.task?.cancel()
        updates[source] = nil
    }

    private func readDrive(_ source: OnlineSource) async throws {
        let (items, isCut) = try await api.driveItems(starred: source == .driveStarred, since: OnlineSpan.chosen.start())
        try Task.checkCancellation()
        await media.remember(items, from: source)
        await library.applyOnline(items, from: source)
        if isCut, !Task.isCancelled {
            tell(AppAlert(title: source.title ?? "", message: String(localized: "多いため、新しい方から\(items.count)件だけを表示します。")))
        }
    }

    private func choosePhotos() async throws {
        let session = try await api.startPicking()
        do {
            // The page closes itself after the choice where it can; `watch` closes it anyway.
            guard let page = session.pickerUri.flatMap({ URL(string: $0 + "/autoclose") }) else {
                throw OnlineError.refused(OnlineError.message(from: nil))
            }
            let watching = Task { await watch(session) }
            defer { watching.cancel() }
            _ = try await web.open(page, scheme: "library")
            watching.cancel()
            // Closed by hand: nothing changes, unless the choice had just been made.
            let chosen = try await api.picking(session.id)
            guard chosen.mediaItemsSet == true else { throw OnlineError.cancelled }
            let items = try await api.pickedItems(in: session.id)
            try Task.checkCancellation()
            let last = PhotosChoice.current
            PhotosChoice.current = PhotosChoice(session: session.id, expires: GoogleDate.parse(chosen.expireTime))
            await media.remember(items, from: .photos)
            await library.applyOnline(items, from: .photos)
            if let last { await api.endPicking(last.session) }
        } catch {
            await api.endPicking(session.id)
            throw error
        }
    }

    /// Closes Google's page once the choice is made, or when Google no longer waits for it.
    private func watch(_ session: PickerSession) async {
        var latest = session
        while true {
            try? await Task.sleep(for: .seconds(latest.pollSeconds))
            if Task.isCancelled { return }
            // Not reached now, Google is asked again.
            guard let answer = try? await api.picking(session.id), !Task.isCancelled else { continue }
            if answer.mediaItemsSet == true || answer.hasTimedOut { return web.close() }
            latest = answer
        }
    }

    // MARK: - Saving

    /// Reads the files of photos of online folders, and moves the photos into a folder of Library.
    func save(_ ids: Set<UUID>, to folderID: UUID) {
        let photos = library.onlinePhotos(ids)
        guard !photos.isEmpty else { return }
        let room = library.room
        if let limit = library.photoLimit, photos.count > room { return tell(.full(limit, room: room)) }
        library.beginProgress(photos.count)
        let awake = KeepAwake()
        Task {
            var failed = 0
            var reason: OnlineError?
            // A part at a time, so that what is done is kept if Library is ended meanwhile.
            for start in stride(from: 0, to: photos.count, by: 24) {
                let part = Array(photos[start..<min(start + 24, photos.count)])
                var files = [PhotoFiles.Stored?](repeating: nil, count: part.count)
                await withTaskGroup(of: (Int, Result<PhotoFiles.Stored, Error>).self) { group in
                    var next = 0
                    while next < min(part.count, 6) {
                        let index = next
                        group.addTask { [self] in (index, await stored(part[index])) }
                        next += 1
                    }
                    for await (done, result) in group {
                        library.advanceProgress()
                        switch result {
                        case .success(let file):
                            files[done] = file
                        case .failure(let error):
                            failed += 1
                            if reason == nil { reason = OnlineError(error) }
                        }
                        guard next < part.count else { continue }
                        let index = next
                        group.addTask { [self] in (index, await stored(part[index])) }
                        next += 1
                    }
                }
                let saved = zip(part, files).compactMap { ref, file in file.map { (id: ref.id, file: $0) } }
                if !saved.isEmpty { library.keepOnline(saved, in: folderID) }
            }
            library.endProgress(photos.count)
            awake.end()
            if failed > 0 {
                let lines = [String(localized: "\(failed)枚は保存できませんでした。"), reason?.errorDescription]
                tell(AppAlert(title: String(localized: "保存できなかった写真があります"),
                              message: lines.compactMap { $0 }.joined(separator: "\n")))
            }
        }
    }

    /// The photo's file, copied into Originals.
    private func stored(_ ref: PhotoRef) async -> Result<PhotoFiles.Stored, Error> {
        while true {
            do {
                return .success(try await PhotoFiles.adoptMedia(media.file(for: ref), move: false))
            } catch {
                // Files cannot be written while the iPhone is locked.
                guard !UIApplication.shared.isProtectedDataAvailable else { return .failure(error) }
                while !UIApplication.shared.isProtectedDataAvailable { try? await Task.sleep(for: .seconds(1)) }
            }
        }
    }

    // MARK: - Telling

    private func tell(_ error: Error, title: String) {
        guard let message = OnlineError(error).errorDescription else { return }
        tell(AppAlert(title: title, message: message))
    }

    private func tell(_ alert: AppAlert) {
        if isSettingsOpen { self.alert = alert } else { library.alert = alert }
    }
}
