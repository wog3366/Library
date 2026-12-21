import CoreGraphics
import XCTest
@testable import Library

/// The slideshow's swipe arithmetic (`SlidePaging`), in the order `SlideshowPagerView` uses it.
final class SlidePagingTests: XCTestCase {
    private let width: CGFloat = 400

    /// Like `SlideshowPagerView`: a swipe from `start` that drags by `drag` points (less than a
    /// screen) and lifts at `velocity`. Returns the photos moved while dragging and settling.
    private func swipe(from start: CGFloat, by drag: CGFloat, velocity: CGFloat) -> Int {
        var offset = start + drag
        // Past a whole photo, the pager counts from the next one.
        let dragged = SlidePaging.steps(offset: offset, pageWidth: width, limit: width)
        offset += CGFloat(dragged) * width
        let target = SlidePaging.target(offset: offset, startOffset: start + CGFloat(dragged) * width,
                                        startPage: -dragged, velocity: velocity, pageWidth: width)
        return dragged + SlidePaging.steps(offset: target, pageWidth: width, limit: width / 2)
    }

    /// Like a touch on photos settling to `target`, stopped when `share` of the way there.
    private func caught(_ target: CGFloat, at share: CGFloat) -> (steps: Int, offset: CGFloat) {
        SlidePaging.caught(presented: target * share, target: target, pageWidth: width)
    }

    func testFlickTurnsOnePage() {
        // A short fast flick is enough either way.
        XCTAssertEqual(swipe(from: 0, by: -30, velocity: -900), 1)
        XCTAssertEqual(swipe(from: 0, by: 30, velocity: 900), -1)
        // A slow, short drag goes back; a slow drag past a fifth of the screen goes on.
        XCTAssertEqual(swipe(from: 0, by: -60, velocity: -100), 0)
        XCTAssertEqual(swipe(from: 0, by: -120, velocity: -100), 1)
        XCTAssertEqual(swipe(from: 0, by: 120, velocity: 100), -1)
        // Dragged one way and flicked back: it only undoes the drag.
        XCTAssertEqual(swipe(from: 0, by: -200, velocity: 900), 0)
        XCTAssertEqual(swipe(from: 0, by: 200, velocity: -900), 0)
    }

    /// Flicks in quick succession each move a photo, however early one catches the one before.
    func testQuickFlicksAddUp() {
        for share: CGFloat in [0.02, 0.05, 0.3, 0.5, 0.8, 0.98] {
            // The first flick sends the photos to the upcoming one; a touch stops them on the way.
            let first = SlidePaging.target(offset: -30, startOffset: 0, velocity: -1200, pageWidth: width)
            XCTAssertEqual(first, -width)
            let stop = caught(first, at: share)
            XCTAssertEqual(stop.steps, 1, "the photo on its way becomes the current one")
            XCTAssertEqual(stop.offset, width * (1 - share), accuracy: 0.001, "nothing moves on screen")

            XCTAssertEqual(stop.steps + swipe(from: stop.offset, by: -25, velocity: -1200), 2,
                           "two flicks on, two photos on (caught at \(share))")
            XCTAssertEqual(stop.steps + swipe(from: stop.offset, by: 25, velocity: 1200), 0,
                           "a flick on and a flick back return to the first photo (caught at \(share))")
            XCTAssertEqual(stop.steps + swipe(from: stop.offset, by: 80, velocity: 1200), 0,
                           "also when the flick back drags past it (caught at \(share))")

            // The same going back.
            let back = caught(-first, at: share)
            XCTAssertEqual(back.steps, -1)
            XCTAssertEqual(back.steps + swipe(from: back.offset, by: 25, velocity: 1200), -2)
            XCTAssertEqual(back.steps + swipe(from: back.offset, by: -25, velocity: -1200), 0)
            XCTAssertEqual(back.steps + swipe(from: back.offset, by: -80, velocity: -1200), 0)
        }
    }

    func testCatchingWithoutSwipingLetsThePhotoArrive() {
        // The pager then settles at offset 0: the photo the movement was going to.
        let caught = SlidePaging.caught(presented: 150, target: width, pageWidth: width)
        XCTAssertEqual(caught.steps, -1, "going back, the preceding photo becomes the current one")
        XCTAssertEqual(caught.offset, 150 - width)
        // Photos springing back to where they were (target 0) stay on the same photo.
        let snapBack = SlidePaging.caught(presented: -40, target: 0, pageWidth: width)
        XCTAssertEqual(snapBack.steps, 0)
        XCTAssertEqual(snapBack.offset, -40)
    }

    func testSteps() {
        XCTAssertEqual(SlidePaging.steps(offset: 0, pageWidth: width, limit: width / 2), 0)
        XCTAssertEqual(SlidePaging.steps(offset: -width, pageWidth: width, limit: width / 2), 1)
        XCTAssertEqual(SlidePaging.steps(offset: width, pageWidth: width, limit: width / 2), -1)
        XCTAssertEqual(SlidePaging.steps(offset: -190, pageWidth: width, limit: width / 2), 0)
        XCTAssertEqual(SlidePaging.steps(offset: -210, pageWidth: width, limit: width / 2), 1)
        // While dragging, the count moves on only past a whole photo.
        XCTAssertEqual(SlidePaging.steps(offset: -390, pageWidth: width, limit: width), 0)
        XCTAssertEqual(SlidePaging.steps(offset: -410, pageWidth: width, limit: width), 1)
        XCTAssertEqual(SlidePaging.steps(offset: 820, pageWidth: width, limit: width), -2)
        // A limit below half a photo could never be met; it is taken as half.
        XCTAssertEqual(SlidePaging.steps(offset: 200, pageWidth: width, limit: 0), 0)
        XCTAssertEqual(SlidePaging.steps(offset: 0, pageWidth: 0, limit: 0), 0)
    }

    func testSwipingDownEndsTheSlideshow() {
        XCTAssertTrue(SlidePaging.endsSlideshow(distance: 150, velocity: 0))
        XCTAssertTrue(SlidePaging.endsSlideshow(distance: 115, velocity: 0))
        XCTAssertFalse(SlidePaging.endsSlideshow(distance: 100, velocity: 0))
        XCTAssertTrue(SlidePaging.endsSlideshow(distance: 100, velocity: 1000), "a fast short swipe")
        XCTAssertFalse(SlidePaging.endsSlideshow(distance: 60, velocity: 300))
        XCTAssertTrue(SlidePaging.endsSlideshow(distance: 40, velocity: 600), "a quick flick")
        XCTAssertFalse(SlidePaging.endsSlideshow(distance: 120, velocity: -800), "pulled down, then flicked back up")
        XCTAssertFalse(SlidePaging.endsSlideshow(distance: 300, velocity: -400), "pulled far, then flicked back up")
    }

    func testDirectionOfADragThatJustStarted() {
        XCTAssertFalse(SlidePaging.isSideways(translation: CGPoint(x: 2, y: 30), velocity: .zero))
        XCTAssertTrue(SlidePaging.isSideways(translation: CGPoint(x: -30, y: 8), velocity: .zero))
        // Hardly moved yet: the direction of movement decides.
        XCTAssertFalse(SlidePaging.isSideways(translation: .zero, velocity: CGPoint(x: 0, y: 1500)))
        XCTAssertTrue(SlidePaging.isSideways(translation: CGPoint(x: 1, y: 0), velocity: CGPoint(x: 900, y: 100)))
        XCTAssertEqual(SlidePaging.dismissProgress(distance: 200, height: 800), 0.5)
        XCTAssertEqual(SlidePaging.dismissProgress(distance: -50, height: 800), 0)
        XCTAssertEqual(SlidePaging.dismissProgress(distance: 900, height: 800), 1)
    }

    // MARK: - Zoom (`SlideZoom`)

    func testZoomedPhotoMovesWithinItsEdges() {
        // A 400×300 photo on a 400×800 screen, twice as large: 800×600.
        let limit = SlideZoom.limit(content: CGSize(width: 800, height: 600), container: CGSize(width: 400, height: 800))
        XCTAssertEqual(limit, CGSize(width: 200, height: 0), "sideways only: it is still shorter than the screen")
        XCTAssertEqual(SlideZoom.clamp(CGPoint(x: -350, y: 40), to: limit), CGPoint(x: -200, y: 0))
        // Dragged past its edge, the rest turns the page.
        let move = SlideZoom.split(-260, limit: 200)
        XCTAssertEqual(move.pan, -200)
        XCTAssertEqual(move.overflow, -60)
        XCTAssertEqual(SlideZoom.split(120, limit: 200).overflow, 0)
        // Let go fast, it glides on to its edge.
        XCTAssertEqual(SlideZoom.glide(from: CGPoint(x: -100, y: 0), velocity: CGPoint(x: -2000, y: 300),
                                       limit: CGSize(width: 200, height: 50)), CGPoint(x: -200, y: 50))
    }

    func testPinchKeepsThePointUnderTheFingers() {
        let focus = CGPoint(x: 50, y: -80)
        let point = SlideZoom.photoPoint(under: focus, pan: CGPoint(x: 10, y: 20), scale: 1.5)
        let pan = SlideZoom.pan(keeping: point, under: focus, scale: 3)
        XCTAssertEqual(pan.x + point.x * 3, focus.x, accuracy: 0.001)
        XCTAssertEqual(pan.y + point.y * 3, focus.y, accuracy: 0.001)
    }

    func testZoomLimits() {
        XCTAssertEqual(SlideZoom.rubberBand(2, maximum: 4), 2)
        XCTAssertEqual(SlideZoom.rubberBand(0.6, maximum: 4), 0.8, accuracy: 0.001, "below the normal size it gives less")
        XCTAssertEqual(SlideZoom.rubberBand(6, maximum: 4), 4.5, accuracy: 0.001, "and above the largest size")
        // At least 3×; more for photos with many pixels (a 48-megapixel photo on a 3× screen).
        XCTAssertEqual(SlideZoom.maximum(pixelLongSide: 1000, fittedLongSide: 400, base: 1, screenScale: 3), 3)
        XCTAssertEqual(SlideZoom.maximum(pixelLongSide: 8064, fittedLongSide: 400, base: 1, screenScale: 3),
                       4096 / 1200 * 1.5, accuracy: 0.001)
    }
}
