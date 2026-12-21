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

    func testEditorLayoutFitsTheCrop() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let space = CropSpace(imageSize: CGSize(width: 200, height: 100), angle: 0)
        let layout = EditorLayout.make(area: area, space: space, crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(layout.frame, area)
        XCTAssertEqual(layout.canvas, CGRect(x: -100, y: 0, width: 200, height: 100))
        XCTAssertEqual(layout.image, layout.canvas, "without straightening the canvas is the photo")

        let whole = EditorLayout.make(area: area, space: space, crop: EditRecipe.fullCrop)
        XCTAssertEqual(whole.frame, CGRect(x: 0, y: 25, width: 100, height: 50))
        XCTAssertEqual(whole.canvas, whole.frame)

        // While a side is dragged the photo stays and the frame follows the crop.
        let pinned = EditorLayout.make(canvas: whole.canvas, space: space, crop: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(pinned.frame, CGRect(x: 0, y: 25, width: 50, height: 50))
        XCTAssertEqual(pinned.canvas, whole.canvas)

        // Straightened, the photo is drawn in the middle of its larger bounding box.
        let turned = CropSpace(imageSize: CGSize(width: 200, height: 100), angle: 30)
        let layoutTurned = EditorLayout.make(area: area, space: turned, crop: EditRecipe.fullCrop)
        XCTAssertEqual(layoutTurned.image.midX, layoutTurned.canvas.midX, accuracy: 1e-9)
        XCTAssertLessThan(layoutTurned.image.width, layoutTurned.canvas.width)
    }
}
