import XCTest
@testable import Library

/// The slideshow's clock: when the next photo is due.
@MainActor
final class SlideshowClockTests: XCTestCase {
    /// Three photos, 1 second each.
    private func makeSession() -> SlideshowSession {
        let refs = (0..<3).map { _ in
            PhotoRef(id: UUID(), folderID: UUID(), fileURL: URL(fileURLWithPath: "/a"), originalURL: URL(fileURLWithPath: "/a"),
                     revision: 0, pixelWidth: 4, pixelHeight: 3, addedAt: .now, takenAt: .now, hasEdit: false)
        }
        return SlideshowSession(photos: refs, startIndex: 0, shuffle: false, intervalIndex: 0, origin: .preset)
    }

    func testNextPhotoIsDueAfterTheInterval() {
        let session = makeSession()
        XCTAssertFalse(session.tick(0.6))
        XCTAssertTrue(session.tick(0.6))
    }

    /// Out of sight (the app switcher, Control Center) the clock waits, then goes on from where it stood.
    func testClockWaitsWhileTheAppIsNotInFront() {
        let session = makeSession()
        XCTAssertFalse(session.tick(0.6))
        session.isAppActive = false
        XCTAssertFalse(session.tick(30), "no photo is due while the app is not in front")
        session.isAppActive = true
        XCTAssertTrue(session.tick(0.6), "the interval goes on from where it stood")
    }
}
