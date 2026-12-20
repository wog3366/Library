import XCTest
@testable import Library

final class GeometryTests: XCTestCase {
    func testGridFramesAndHitTesting() {
        let metrics = GridMetrics(columns: 4, spacing: 2, width: 398)
        XCTAssertEqual(metrics.itemSide, 98, accuracy: 0.001)
        XCTAssertEqual(metrics.frame(at: 5, origin: .zero), CGRect(x: 100, y: 100, width: 98, height: 98))
        XCTAssertEqual(metrics.index(at: CGPoint(x: 150, y: 150), origin: .zero, count: 20), 5)
        XCTAssertNil(metrics.index(at: CGPoint(x: 10, y: 600), origin: .zero, count: 20), "past the last photo")
        XCTAssertNil(metrics.index(at: CGPoint(x: -1, y: 10), origin: .zero, count: 20))
    }

    func testFitRectCentresAndKeepsAspect() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(ViewerGeometry.fitRect(aspect: 2, in: bounds), CGRect(x: 0, y: 25, width: 100, height: 50))
        XCTAssertEqual(ViewerGeometry.fitRect(aspect: 0.5, in: bounds), CGRect(x: 25, y: 0, width: 50, height: 100))
    }

    func testDisplayPixelSizeIsRoundedAndCapped() {
        XCTAssertEqual(ViewerGeometry.displayPixelSize(for: CGSize(width: 402, height: 874), scale: 3), 2816)
        XCTAssertEqual(ViewerGeometry.displayPixelSize(for: CGSize(width: 100, height: 100), scale: 1), 1024)
        XCTAssertEqual(ViewerGeometry.displayPixelSize(for: CGSize(width: 2000, height: 2000), scale: 3), 4096)
    }

    func testEditorLayoutShowsOnlyTheCrop() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let layout = EditorLayout.make(area: area, imageSize: CGSize(width: 200, height: 100),
                                       crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), showingWhole: false)
        XCTAssertEqual(layout.visible, area)
        XCTAssertEqual(layout.image, CGRect(x: -100, y: 0, width: 200, height: 100))

        let whole = EditorLayout.make(area: area, imageSize: CGSize(width: 200, height: 100),
                                      crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), showingWhole: true)
        XCTAssertEqual(whole.image, CGRect(x: 0, y: 25, width: 100, height: 50))
        XCTAssertEqual(whole.visible, whole.image)
    }
}
