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
        return SlideshowSession(photos: refs, startIndex: 0, shuffle: false, intervalIndex: 0, origin: .preset(returnsToStart: false))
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

    func testTouchPreservesTheRemainingInterval() {
        let session = makeSession()
        XCTAssertFalse(session.tick(0.7))
        session.isTouching = true
        XCTAssertFalse(session.tick(15))
        session.isTouching = false
        XCTAssertFalse(session.tick(0.2))
        XCTAssertTrue(session.tick(0.2))
        session.moveForward()
        XCTAssertFalse(session.tick(0.9))
    }

    /// The button of the order playing pauses; pressed again the slideshow plays on.
    func testPauseStopsTheClock() {
        let session = makeSession()
        XCTAssertFalse(session.tick(0.6))
        XCTAssertTrue(session.showsPause(shuffle: false))
        XCTAssertFalse(session.showsPause(shuffle: true))
        session.pressPlay(shuffle: false)
        XCTAssertTrue(session.isPaused)
        XCTAssertFalse(session.showsPause(shuffle: false), "paused, it shows play again")
        XCTAssertFalse(session.tick(30), "nothing is due while paused")
        session.pressPlay(shuffle: false)
        XCTAssertFalse(session.isPaused)
        XCTAssertTrue(session.tick(0.5))
    }

    /// Sharing or deleting keeps the photo without pausing; afterwards it stays a whole interval.
    func testHoldKeepsThePhotoWithoutPausing() {
        let session = makeSession()
        session.setHeld(true)
        XCTAssertFalse(session.tick(30))
        XCTAssertFalse(session.isPaused)
        session.setHeld(false)
        XCTAssertFalse(session.tick(0.6))
        XCTAssertTrue(session.tick(0.6))
    }

    /// A video that ends when the next photo is due stays on its last frame; otherwise it starts over.
    func testAVideoEndingWhenTheNextPhotoIsDueStaysAtItsEnd() {
        let session = makeSession()
        XCTAssertFalse(session.video.staysAtEnd())
        XCTAssertFalse(session.tick(0.8))
        XCTAssertTrue(session.video.staysAtEnd())
        session.isTouching = true
        XCTAssertFalse(session.video.staysAtEnd(), "the clock waits, and the video goes on")
        session.isTouching = false
        session.moveForward()
        XCTAssertFalse(session.video.staysAtEnd())
    }

    /// The other order's button plays in that order from the photo shown.
    func testSwitchingOrderKeepsThePhoto() {
        let session = makeSession()
        session.pressPlay(shuffle: false)
        session.moveForward()
        let shown = session.current.id
        session.pressPlay(shuffle: true)
        XCTAssertTrue(session.shuffle)
        XCTAssertFalse(session.isPaused, "the other order plays at once")
        XCTAssertEqual(session.current.id, shown)
        XCTAssertTrue(session.showsPause(shuffle: true))
    }

    /// Deleting the photo shown goes on with the next one; the last photo is not taken out.
    func testRemovingTheCurrentPhoto() {
        let session = makeSession()
        let removed = session.current.id
        let next = session.upcoming.id
        XCTAssertTrue(session.removeCurrent())
        XCTAssertEqual(session.current.id, next)
        XCTAssertFalse(session.photos.contains { $0.id == removed })
        XCTAssertTrue(session.removeCurrent())
        XCTAssertEqual(session.photos.count, 1)
        XCTAssertFalse(session.removeCurrent(), "the last photo ends the slideshow instead")
        XCTAssertEqual(session.photos.count, 1)
    }

    /// The buttons start hidden; a tap shows them and the next one hides them.
    func testTapTogglesTheButtons() {
        let session = makeSession()
        XCTAssertFalse(session.chromeVisible)
        session.toggleChrome()
        XCTAssertTrue(session.chromeVisible)
        session.toggleChrome()
        XCTAssertFalse(session.chromeVisible)
    }
}
