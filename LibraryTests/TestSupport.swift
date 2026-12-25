import SwiftData
import XCTest
@testable import Library

/// Keeps the passcode in memory.
final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    /// As while the iPhone is locked.
    var isUnreadable = false

    init(_ data: Data? = nil) { self.data = data }

    func load() throws -> Data? {
        if isUnreadable { throw CocoaError(.fileReadNoPermission) }
        return lock.withLock { data }
    }
    func write(_ data: Data?) { lock.withLock { self.data = data } }
}

@MainActor
func makeMemoryStore() throws -> LibraryStore {
    let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
}

/// Waits until `condition` holds, and fails the test when it does not come to that.
@MainActor
func waitUntil(_ what: String, seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line,
               _ condition: () -> Bool) async {
    let end = Date.now + seconds
    while !condition() {
        guard Date.now < end else { return XCTFail("Not in time: \(what)", file: file, line: line) }
        try? await Task.sleep(for: .milliseconds(50))
    }
}
