import XCTest
@testable import Library

final class SlideshowOptionsTests: XCTestCase {
    private let portraitScreen = CGSize(width: 390, height: 844)
    private let landscapeScreen = CGSize(width: 844, height: 390)

    func testTransitionLabels() {
        XCTAssertEqual(SlideshowTransition.label(at: 0), "すぐ")
        XCTAssertEqual(SlideshowTransition.seconds(at: 0), 0)
        XCTAssertEqual(SlideshowTransition.label(at: 1), "0.3秒")
        XCTAssertEqual(SlideshowTransition.label(at: SlideshowTransition.options.count - 1), "3秒")
        XCTAssertEqual(SlideshowTransition.seconds(at: SlideshowTransition.defaultIndex), 0.8)
        XCTAssertEqual(SlideshowTransition.clamped(99), SlideshowTransition.options.count - 1)
        XCTAssertEqual(SlideshowTransition.clamped(-3), 0)
    }

    func testZoomAtFullFillsTheScreen() {
        // A 4:3 landscape photo on a portrait screen.
        let photo = CGSize(width: 4000, height: 3000)
        let scale = SlideshowZoom.scale(imageSize: photo, containerSize: portraitScreen, tenths: 10)
        let fit: CGFloat = min(390.0 / 4000.0, 844.0 / 3000.0)
        let fill: CGFloat = max(390.0 / 4000.0, 844.0 / 3000.0)
        XCTAssertEqual(scale, fill / fit, accuracy: 0.0001)
    }

    func testZoomReachesTheTargetShare() {
        let photo = CGSize(width: 4000, height: 3000)
        let scale = SlideshowZoom.scale(imageSize: photo, containerSize: portraitScreen, tenths: 6)
        let fittedHeight: CGFloat = 3000 * min(390.0 / 4000.0, 844.0 / 3000.0)
        XCTAssertEqual(fittedHeight * scale / 844, 0.6, accuracy: 0.0001)
    }

    func testZoomNeverShrinks() {
        // A photo shaped like the screen already fills it, so it is never enlarged or shrunk.
        let photo = CGSize(width: 1688, height: 780)
        XCTAssertEqual(SlideshowZoom.scale(imageSize: photo, containerSize: landscapeScreen, tenths: 4), 1)
        XCTAssertEqual(SlideshowZoom.scale(imageSize: photo, containerSize: landscapeScreen, tenths: 10), 1, accuracy: 0.0001)
    }

    func testZoomUsesTheGivenOrientation() {
        let portraitPhoto = CGSize(width: 3000, height: 4000)
        let scale = SlideshowZoom.scale(imageSize: portraitPhoto, containerSize: landscapeScreen, tenths: 8)
        let fittedWidth: CGFloat = 3000 * min(844.0 / 3000.0, 390.0 / 4000.0)
        XCTAssertEqual(fittedWidth * scale / 844, 0.8, accuracy: 0.0001)
    }

    func testZoomIgnoresEmptySizes() {
        XCTAssertEqual(SlideshowZoom.scale(imageSize: .zero, containerSize: portraitScreen, tenths: 8), 1)
        XCTAssertEqual(SlideshowZoom.scale(imageSize: CGSize(width: 10, height: 10), containerSize: .zero, tenths: 8), 1)
        XCTAssertEqual(SlideshowZoom.label(3), "4割")
        XCTAssertEqual(SlideshowZoom.label(12), "10割")
    }

    func testCustomSortComesLastInTheMenu() {
        XCTAssertEqual(PhotoSort.allCases.suffix(2), [.random, .custom])
        XCTAssertEqual(PhotoSort.random.title, "ランダム")
        XCTAssertEqual(PhotoSort.custom.title, "カスタム")
    }
}
