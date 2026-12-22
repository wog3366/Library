import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Reads the pictures and files of online folders, and keeps them for a while in Caches so that they are
/// not read again each time they are shown.
actor OnlineMedia {
    static let shared = OnlineMedia(api: .shared)

    /// Pictures are asked for in these sizes (the longest side), so that one serves several uses.
    private static let sizes = [320, 480, 640, 960, 1440, 2048, 3072, 4096]
    /// Google Drive makes pictures of its files, but to look closer the file itself is better.
    private static let largestDrivePicture = 3072
    /// Google's links work for an hour (Google Photos) or some hours (Google Drive).
    private static let linkLifetime: TimeInterval = 50 * 60

    private let api: GoogleAPI
    /// How much is kept in Caches, in bytes.
    private let limit: Int

    init(api: GoogleAPI, limit: Int = 500_000_000) {
        self.api = api
        self.limit = limit
    }

    // MARK: - Reading

    /// A picture of the photo at least `size` pixels long, or as large as there is. Nil when it cannot
    /// be read.
    func picture(for ref: PhotoRef, size: Int) async -> URL? {
        guard let origin = ref.online else { return nil }
        let size = Self.sizes.first { $0 >= size } ?? Self.sizes[Self.sizes.count - 1]
        let kept = Self.sizes.filter { $0 >= size }.map { Self.pictureURL(ref.fileURL, size: $0) } + [ref.fileURL]
        if let kept = kept.first(where: { Self.exists($0) }) { return touch(kept) }

        let isDrive = origin.source != .photos
        if !isDrive || size <= Self.largestDrivePicture || ref.kind == .video {
            let file = Self.pictureURL(ref.fileURL, size: size)
            do {
                return try await once(file) { [self] in
                    try await read(origin, as: file) { Self.pictureAddress($0, of: ref, size: size) }
                }
            } catch {
                // Google Drive has no picture of some files.
                guard isDrive, ref.kind != .video, OnlineError(error).mayBeStaleLink else { return nil }
            }
        }
        return try? await file(for: ref)
    }

    /// The file itself, as it is in the account (a video in Google Photos: as Google plays it).
    func file(for ref: PhotoRef) async throws -> URL {
        guard let origin = ref.online else { return ref.fileURL }
        if origin.source.isDevice { return try await copyFromDevice(ref) }
        let file = ref.fileURL
        if Self.exists(file) { return touch(file) }
        return try await once(file) { [self] in
            if origin.source == .photos {
                return try await read(origin, as: file) { Self.photosFileAddress($0, of: ref) }
            }
            return try await read(GoogleAPI.driveFileURL(OnlineItem.name(in: origin.key)), as: file)
        }
    }

    /// The Photos app only shows pictures and plays videos: a GIF is played from a copy of its file, and
    /// what is shared or saved is a copy.
    private func copyFromDevice(_ ref: PhotoRef) async throws -> URL {
        guard let source = DeviceMedia.shared.file(of: ref) else { throw LibraryError.unreadableImage }
        let file = PhotoFiles.onlineURL("device-\(ref.cacheKey).\(source.pathExtension)")
        if Self.exists(file) { return touch(file) }
        return try await once(file) { [self] in
            let copy = PhotoFiles.incomingURL(like: file)
            try await DeviceMedia.shared.write(source, to: copy)
            do {
                return try await keep(copy, as: file)
            } catch {
                try? FileManager.default.removeItem(at: copy)
                throw error
            }
        }
    }

    /// For playing a video while it is still being read. Nil when it has to be read whole first.
    func stream(of ref: PhotoRef) async -> AVAsset? {
        guard let origin = ref.online else { return AVURLAsset(url: ref.fileURL) }
        if origin.source.isDevice { return await DeviceMedia.shared.video(of: ref) }
        if Self.exists(ref.fileURL) { return AVURLAsset(url: touch(ref.fileURL)) }
        #if DEBUG
        // AVFoundation would ask the real Google.
        if DebugSeeder.isRequested { return nil }
        #endif
        let address: URL?
        if origin.source == .photos {
            address = (try? await link(for: origin))?.address.flatMap { Self.photosFileAddress($0, of: ref) }
        } else {
            address = GoogleAPI.driveFileURL(OnlineItem.name(in: origin.key))
        }
        guard let address, let key = try? await api.account.accessToken() else { return nil }
        var options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer " + key]]
        // The address has no extension to tell the type by.
        if let type = UTType(filenameExtension: ref.fileURL.pathExtension)?.preferredMIMEType {
            options[AVURLAssetOverrideMIMETypeKey] = type
        }
        return AVURLAsset(url: address, options: options)
    }

    /// Reads what the photo's link leads to. A link that no longer works is replaced once.
    private func read(_ origin: OnlineOrigin, as file: URL, address: @Sendable (String) -> URL?) async throws -> URL {
        let first = try await link(for: origin)
        do {
            guard let url = first.address.flatMap(address) else { throw OnlineError.notFound }
            return try await read(url, as: file)
        } catch let error as OnlineError where error.mayBeStaleLink && first.readAt.timeIntervalSinceNow < -60 {
            guard let url = try await link(for: origin, newerThan: first).address.flatMap(address) else { throw error }
            return try await read(url, as: file)
        }
    }

    private func read(_ url: URL, as file: URL) async throws -> URL {
        let (download, mimeType) = try await api.download(url)
        // A page saying that something went wrong is not a picture.
        if mimeType?.hasPrefix("text/") == true || mimeType == "application/json" {
            try? FileManager.default.removeItem(at: download)
            throw OnlineError.notFound
        }
        do {
            return try keep(download, as: file)
        } catch {
            try? FileManager.default.removeItem(at: download)
            throw OnlineError(error)
        }
    }

    // MARK: - Links

    /// The address of a photo's pictures (in Google Photos also of its file), and when Google gave it.
    private struct Link {
        let address: String?
        let readAt: Date
    }

    private var links: [String: Link] = [:]

    /// Keeps the links that came with a list of the account just read.
    func remember(_ items: [OnlineItem], from source: OnlineSource, readAt: Date = .now) {
        for item in items { links[item.key] = Link(address: item.link, readAt: readAt) }
        if source == .photos { listing = nil }
    }

    /// The photo's link, read again when it is too old, or newer than `old`, which did not work.
    private func link(for origin: OnlineOrigin, newerThan old: Link? = nil) async throws -> Link {
        if let link = goodLink(for: origin.key, newerThan: old) { return link }
        if origin.source != .photos {
            guard let item = try await api.driveItem(OnlineItem.name(in: origin.key)) else { throw OnlineError.notFound }
            let link = Link(address: item.link, readAt: .now)
            links[origin.key] = link
            return link
        }
        // Google Photos cannot be asked for a single photo: the choice is listed again, as far as needed.
        let asked = Date.now
        while true {
            if let listing, listing.next == nil, listing.startedAt >= asked { throw OnlineError.notFound }
            try await listNextPage()
            if let link = goodLink(for: origin.key, newerThan: old) { return link }
        }
    }

    private func goodLink(for key: String, newerThan old: Link?) -> Link? {
        guard let link = links[key], link.readAt.timeIntervalSinceNow > -Self.linkLifetime,
              link.readAt > old?.readAt ?? .distantPast else { return nil }
        return link
    }

    /// The photos chosen in Google Photos being listed again, a page at a time.
    private struct Listing {
        enum Next {
            case first
            case page(String)
        }

        let startedAt = Date.now
        /// Nil once all have been listed.
        var next: Next? = .first
    }

    private var listing: Listing?
    private var pageBeingRead: Task<Void, Error>?

    private func listNextPage() async throws {
        if let pageBeingRead { return try await pageBeingRead.value }
        let task = Task {
            defer { pageBeingRead = nil }
            guard let choice = PhotosChoice.current else { throw OnlineError.selectionExpired }
            if listing?.next == nil { listing = Listing() }
            var page: String?
            if case .page(let token)? = listing?.next { page = token }
            let read = try await api.pickedItems(in: choice.session, page: page)
            for item in read.items { links[item.key] = Link(address: item.link, readAt: .now) }
            listing?.next = read.next.map { Listing.Next.page($0) }
        }
        pageBeingRead = task
        try await task.value
    }

    private static func pictureAddress(_ link: String, of ref: PhotoRef, size: Int) -> URL? {
        if ref.online?.source == .photos {
            // "-no" leaves out the play button Google draws on videos.
            return URL(string: link + "=w\(size)-h\(size)" + (ref.kind == .video ? "-no" : ""))
        }
        // Google Drive's links end in the size: "=s220".
        guard let end = link.range(of: "=s[0-9]+$", options: .regularExpression) else { return URL(string: link) }
        return URL(string: String(link[..<end.lowerBound]) + "=s\(size)")
    }

    private static func photosFileAddress(_ link: String, of ref: PhotoRef) -> URL? {
        URL(string: link + (ref.kind == .video ? "=dv" : "=d"))
    }

    // MARK: - Reading the same thing once

    /// A file being read. Several views may wait for it; when all have given up (scrolled away), reading
    /// it stops.
    private struct Job {
        let task: Task<URL, Error>
        var waiting: Set<UUID>
    }

    private var jobs: [URL: Job] = [:]
    private let turns = Turns(8)

    private func once(_ file: URL, _ read: @escaping @Sendable () async throws -> URL) async throws -> URL {
        let waiter = UUID()
        let task: Task<URL, Error>
        if let running = jobs[file] {
            task = running.task
            jobs[file]?.waiting.insert(waiter)
        } else {
            task = Task { [turns] in try await turns.during(read) }
            jobs[file] = Job(task: task, waiting: [waiter])
        }
        defer { leave(file, waiter) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.leave(file, waiter) }
        }
    }

    private func leave(_ file: URL, _ waiter: UUID) {
        guard jobs[file]?.waiting.remove(waiter) != nil, jobs[file]?.waiting.isEmpty == true else { return }
        jobs[file]?.task.cancel()
        jobs[file] = nil
    }

    // MARK: - What is kept

    /// Bytes in Caches/Online; counted when it is first needed.
    private var total: Int?

    /// Pictures have the name of the file with their size after it.
    private static func pictureURL(_ file: URL, size: Int) -> URL {
        file.deletingLastPathComponent()
            .appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-\(size)", isDirectory: false)
    }

    private static func exists(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    /// What was used last is kept longest.
    private func touch(_ file: URL) -> URL {
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
        return file
    }

    private func keep(_ download: URL, as file: URL) throws -> URL {
        let directory = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: download, to: file)
        PhotoFiles.protect(file)
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let total {
            self.total = total + size
        } else {
            total = Self.contents(of: directory).reduce(0) { $0 + $1.size }
        }
        if let total, total > limit { trim(directory, keeping: file) }
        return touch(file)
    }

    private static func contents(of directory: URL) -> [(file: URL, size: Int, usedAt: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return files.map { file in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return (file, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }
    }

    /// Makes room for more, letting go of what was not used for the longest time.
    private func trim(_ directory: URL, keeping newest: URL) {
        let files = Self.contents(of: directory).sorted { $0.usedAt < $1.usedAt }
        var total = files.reduce(0) { $0 + $1.size }
        for (file, size, _) in files where file.lastPathComponent != newest.lastPathComponent {
            guard total > limit / 4 * 3 else { break }
            if (try? FileManager.default.removeItem(at: file)) != nil { total -= size }
        }
        self.total = total
    }

    /// Removes what is kept of one photo.
    nonisolated static func removeFiles(named fileName: String) {
        let file = PhotoFiles.onlineURL(fileName)
        for url in [file] + sizes.map({ pictureURL(file, size: $0) }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes everything that came from the account.
    func removeEverything() {
        links = [:]
        listing = nil
        total = nil
        for (file, _, _) in Self.contents(of: LibraryPaths.online) { try? FileManager.default.removeItem(at: file) }
    }
}

/// Lets only so many work at a time; the others wait in line.
actor Turns {
    private var free: Int
    private var line: [(id: UUID, turn: CheckedContinuation<Void, Error>)] = []

    init(_ count: Int) {
        free = count
    }

    func during<Value: Sendable>(_ work: @Sendable () async throws -> Value) async throws -> Value {
        try await wait()
        do {
            let value = try await work()
            next()
            return value
        } catch {
            next()
            throw error
        }
    }

    private func wait() async throws {
        if free > 0 {
            free -= 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    turn.resume(throwing: CancellationError())
                } else {
                    line.append((id, turn))
                }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    private func next() {
        if line.isEmpty {
            free += 1
        } else {
            line.removeFirst().turn.resume()
        }
    }

    private func giveUp(_ id: UUID) {
        guard let index = line.firstIndex(where: { $0.id == id }) else { return }
        line.remove(at: index).turn.resume(throwing: CancellationError())
    }
}

/// The choice made in Google Photos last. Its photos can be read until Google lets go of it.
struct PhotosChoice: Codable, Equatable {
    let session: String
    let expires: Date?

    static var current: PhotosChoice? {
        get {
            guard let data = UserDefaults.standard.data(forKey: SettingsKeys.googlePhotosChoice),
                  let choice = try? JSONDecoder().decode(PhotosChoice.self, from: data),
                  choice.expires ?? .distantFuture > .now else { return nil }
            return choice
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: SettingsKeys.googlePhotosChoice)
        }
    }
}
