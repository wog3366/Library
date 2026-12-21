import XCTest
@testable import Library

final class EditRecipeTests: XCTestCase {
    /// Maps a point of the displayed (rotated, mirrored) image back to the original image.
    private func originalPoint(_ point: CGPoint, recipe: EditRecipe) -> CGPoint {
        var p = point
        if recipe.flipped { p.x = 1 - p.x }
        let turns = ((recipe.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns { p = CGPoint(x: p.y, y: 1 - p.x) }  // undo one clockwise turn
        return p
    }

    private func originalRect(_ rect: CGRect, recipe: EditRecipe) -> CGRect {
        let a = originalPoint(CGPoint(x: rect.minX, y: rect.minY), recipe: recipe)
        let b = originalPoint(CGPoint(x: rect.maxX, y: rect.maxY), recipe: recipe)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    private func assertRectsEqual(_ lhs: CGRect, _ rhs: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.minX, rhs.minX, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(lhs.minY, rhs.minY, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(lhs.width, rhs.width, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(lhs.height, rhs.height, accuracy: 1e-9, file: file, line: line)
    }

    func testRotationAndMirroringKeepTheCropOnTheSameContent() {
        let start = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3)
        var recipe = EditRecipe()
        recipe.crop = start
        let operations: [(inout EditRecipe) -> Void] = [
            { $0.rotateCounterclockwise() }, { $0.flipHorizontally() }, { $0.rotateCounterclockwise() },
            { $0.rotateCounterclockwise() }, { $0.flipHorizontally() }, { $0.rotateCounterclockwise() },
            { $0.flipHorizontally() }, { $0.rotateCounterclockwise() },
        ]
        for operation in operations {
            operation(&recipe)
            assertRectsEqual(originalRect(recipe.crop, recipe: recipe), start)
        }
    }

    func testFourTurnsReturnToStart() {
        for flipped in [false, true] {
            var recipe = EditRecipe()
            recipe.flipped = flipped
            recipe.crop = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.6)
            recipe.aspect = .ratio4x3
            let start = recipe
            for _ in 0..<4 { recipe.rotateCounterclockwise() }
            XCTAssertEqual(recipe.quarterTurns % 4, start.quarterTurns % 4)
            assertRectsEqual(recipe.crop, start.crop)
            XCTAssertEqual(recipe.aspect, .ratio4x3)
        }
    }

    func testRotationSwapsAspect() {
        var recipe = EditRecipe()
        recipe.aspect = .ratio16x9
        recipe.rotateCounterclockwise()
        XCTAssertEqual(recipe.aspect, .ratio9x16)
        XCTAssertEqual(recipe.orientedSize(of: CGSize(width: 400, height: 300)), CGSize(width: 300, height: 400))
    }

    func testIdentity() {
        var recipe = EditRecipe()
        XCTAssertTrue(recipe.isIdentity)
        recipe.flipHorizontally()
        XCTAssertFalse(recipe.isIdentity)
        recipe.flipHorizontally()
        XCTAssertTrue(recipe.isIdentity)
        recipe.saturation = 1.2
        XCTAssertTrue(recipe.hasColorChange)
    }

    private let space = CropSpace(imageSize: CGSize(width: 400, height: 300), angle: 0)

    func testDraggingAHandleKeepsTheShapeAndStaysOnThePhoto() {
        let start = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let desired = space.dragged(start, handle: .bottomRight, by: CGSize(width: 0.4, height: 0.1), ratio: 1)
        let square = space.resized(from: start, to: desired, keepingShape: true)
        XCTAssertEqual(square.width * 400, square.height * 300, accuracy: 1e-3)
        XCTAssertTrue(space.isValid(square))
        XCTAssertEqual(square.minX, 0.25, accuracy: 1e-9, "the opposite corner stays put")

        let tiny = space.dragged(start, handle: .topLeft, by: CGSize(width: 0.9, height: 0.9), ratio: nil)
        XCTAssertGreaterThanOrEqual(tiny.width, space.minimumSize.width - 1e-9)
        XCTAssertGreaterThanOrEqual(tiny.height, space.minimumSize.height - 1e-9)

        // A side moves only its own edge; past the photo it stops at the edge.
        let side = space.resized(from: start, to: space.dragged(start, handle: .right, by: CGSize(width: 0.6, height: 0.3),
                                                                ratio: nil), keepingShape: false)
        XCTAssertEqual(side.maxX, 1, accuracy: 0.002)
        XCTAssertEqual(side.minY, 0.25, accuracy: 1e-9)
        XCTAssertEqual(side.height, 0.5, accuracy: 1e-9)

        // On screen the frame stops at the edge of the crop area, even where the photo goes on.
        let onScreen = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        let held = space.resized(from: start, to: space.dragged(start, handle: .right, by: CGSize(width: 0.3, height: 0), ratio: nil),
                                 keepingShape: false, within: onScreen)
        XCTAssertEqual(held.maxX, 0.8, accuracy: 0.002)
        XCTAssertEqual(held.minX, 0.25, accuracy: 1e-9)
    }

    /// Pinching zooms about the fingers, and the photo stops at its edges and at its whole size.
    func testPinchingZoomsAndStaysOnThePhoto() {
        let full = EditRecipe.fullCrop
        let zoomed = space.zoomed(full, scale: 2, anchor: CGPoint(x: 0.25, y: 0.5), offset: .zero, previous: full)
        XCTAssertEqual(zoomed.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(zoomed.minX, 0.125, accuracy: 1e-9, "the point under the fingers stays")
        let out = space.zoomed(zoomed, scale: 0.2, anchor: CGPoint(x: 0.5, y: 0.5), offset: .zero, previous: zoomed)
        XCTAssertEqual(out.width, 1, accuracy: 1e-9, "it cannot show more than the whole photo")
        XCTAssertEqual(out.minX, 0, accuracy: 0.002)
        XCTAssertEqual(out.minY, 0, accuracy: 0.002)
        let moved = space.zoomed(zoomed, scale: 1, anchor: .zero, offset: CGSize(width: 0.5, height: -0.9), previous: zoomed)
        XCTAssertTrue(space.isValid(moved))
        XCTAssertEqual(moved.minX, 0, accuracy: 0.002, "moving the photo right shows its left edge")
        XCTAssertEqual(moved.maxY, 1, accuracy: 0.002)
    }

    func testLargestUsesTheWholePhoto() {
        let square = space.largest(ratio: 1, around: EditRecipe.fullCrop)
        XCTAssertEqual(square.height, 1, accuracy: 1e-9)
        XCTAssertEqual(square.width * 400, 300, accuracy: 1e-6)
        XCTAssertEqual(square.midX, 0.5, accuracy: 1e-9)
        let original = space.largest(ratio: CropAspect.original.ratio(imageSize: space.imageSize)!, around: EditRecipe.fullCrop)
        XCTAssertEqual(original.width, 1, accuracy: 1e-9)
        XCTAssertEqual(original.height, 1, accuracy: 1e-9)
    }

    /// Straightened, the crop stays on the turned photo, and turning back gives the whole photo again.
    func testStraighteningKeepsTheCropOnThePhoto() {
        let turned = CropSpace(imageSize: space.imageSize, angle: 10)
        XCTAssertFalse(turned.isValid(EditRecipe.fullCrop), "the corners of the bounding box are off the photo")
        let largest = turned.largestSize(ratio: 4.0 / 3.0)
        let centred = CGRect(x: 0.5 - largest.width / 2, y: 0.5 - largest.height / 2, width: largest.width, height: largest.height)
        XCTAssertTrue(turned.isValid(centred))
        XCTAssertFalse(turned.isValid(centred.insetBy(dx: -0.01, dy: -0.01)), "it is the largest")

        let straightened = turned.straightened(EditRecipe.fullCrop, from: space)
        XCTAssertTrue(turned.isValid(straightened))
        XCTAssertEqual(straightened.width, largest.width, accuracy: 1e-4)
        let back = space.straightened(straightened, from: turned)
        XCTAssertEqual(back.width, 1, accuracy: 1e-4)
        XCTAssertEqual(back.height, 1, accuracy: 1e-4)

        var recipe = EditRecipe()
        recipe.angle = 10
        recipe.flipHorizontally()
        XCTAssertEqual(recipe.angle, -10, "mirrored, the photo is straightened the other way")
        XCTAssertFalse(recipe.isIdentity)
    }

    /// A recipe saved before 1.0.6 has none of the new values.
    func testRecipeFromBeforeStraighteningOpens() throws {
        let json = #"{"quarterTurns":1,"flipped":true,"crop":[[0.1,0.2],[0.5,0.6]],"aspect":"square","brightness":0.1,"contrast":1.2,"saturation":0.8}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        XCTAssertEqual(recipe.quarterTurns, 1)
        XCTAssertTrue(recipe.flipped)
        XCTAssertEqual(recipe.crop, CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6))
        XCTAssertEqual(recipe.aspect, .square)
        XCTAssertEqual(recipe.brightness, 0.1)
        XCTAssertEqual(recipe.angle, 0)
        XCTAssertEqual(recipe.exposure, 0)
        XCTAssertEqual(recipe.vignette, 0)
        // And it is written and read back whole.
        var edited = recipe
        edited.angle = 5
        edited.warmth = -0.3
        XCTAssertEqual(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)), edited)
    }

    /// Values no edit has (a damaged or made-up backup) are brought back into range.
    func testRecipeOutOfRangeIsBroughtBack() throws {
        let json = #"{"quarterTurns":9223372036854775807,"angle":1e300,"crop":[[-1e300,0],[1e300,0]],"exposure":-1e300,"contrast":0,"saturation":99,"sharpness":-1}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        XCTAssertEqual(recipe.quarterTurns, 3)
        XCTAssertEqual(recipe.angle, 45)
        XCTAssertEqual(recipe.crop, EditRecipe.fullCrop)
        XCTAssertEqual(recipe.exposure, -1)
        XCTAssertEqual(recipe.contrast, 0.6)
        XCTAssertEqual(recipe.saturation, 2)
        XCTAssertEqual(recipe.sharpness, 0)
        recipe.rotateCounterclockwise()
        XCTAssertEqual(recipe.quarterTurns, 2)
    }
}
