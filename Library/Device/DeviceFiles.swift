import Foundation

/// Copies of files in the Photos app, which only shows pictures and plays videos itself: a GIF is played from a copy, and
/// what is shared, or moved into a folder of Library, is one. They are kept in Caches for a while, as a file may have to
/// come from iCloud first.
actor DeviceFiles {
    static let shared = DeviceFiles()

    /// How much is kept, in bytes.
    private let limit: Int

    init(limit: Int = 500_000_000) {
        self.limit = limit
    }

    /// The photo's file, as it was edited in the Photos app.
    func file(for ref: PhotoRef) async throws -> URL {
        guard let source = DeviceMedia.shared.file(of: ref) else { throw LibraryError.unreadableImage }
        return try await file(named: "\(ref.cacheKey).\(source.pathExtension)") { copy in
            try await DeviceMedia.shared.write(source, to: copy)
        }
    }

    /// The copy called `name`, which `write` makes when there is none.
    func file(named name: String, write: @escaping @Sendable (URL) async throws -> Void) async throws -> URL {
        let file = LibraryPaths.device.appendingPathComponent(name, isDirectory: false)
        if FileManager.default.fileExists(atPath: file.path) { return touch(file) }
        return try await once(file) { [self] in
            let copy = PhotoFiles.incomingURL(like: file)
            do {
                try await write(copy)
                return try await keep(copy, as: file)
            } catch {
                try? FileManager.default.removeItem(at: copy)
                throw error
            }
        }
    }

    // MARK: - Copying the same file once

    /// A file being copied. Several views may wait for it; when all have given up (scrolled away), it stops.
    private struct Job {
        let task: Task<URL, Error>
        var waiting: Set<UUID>
    }

    private var jobs: [URL: Job] = [:]
    private let turns = Turns(8)

    private func once(_ file: URL, _ copy: @escaping @Sendable () async throws -> URL) async throws -> URL {
        let waiter = UUID()
        let task: Task<URL, Error>
        if let running = jobs[file] {
            task = running.task
            jobs[file]?.waiting.insert(waiter)
        } else {
            task = Task { [turns] in try await turns.during(copy) }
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

    /// Bytes in Caches/Device; counted when it is first needed.
    private var total: Int?

    /// What was used last is kept longest.
    private func touch(_ file: URL) -> URL {
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
        return file
    }

    private func keep(_ copy: URL, as file: URL) throws -> URL {
        let directory = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: copy, to: file)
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
