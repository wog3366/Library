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

    func testResizeKeepsRatioAndBounds() {
        let imageSize = CGSize(width: 400, height: 300)
        let start = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let square = CropMath.resize(start, corner: .bottomRight, dx: 0.4, dy: 0.1, ratio: 1, imageSize: imageSize)
        XCTAssertEqual(square.width * imageSize.width, square.height * imageSize.height, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(square.maxX, 1 + 1e-9)
        XCTAssertLessThanOrEqual(square.maxY, 1 + 1e-9)
        XCTAssertEqual(square.minX, 0.25, accuracy: 1e-9, "the opposite corner stays put")

        let tiny = CropMath.resize(start, corner: .topLeft, dx: 0.9, dy: 0.9, ratio: nil, imageSize: imageSize)
        XCTAssertGreaterThanOrEqual(tiny.width, CropMath.minimumSide - 1e-9)
        XCTAssertGreaterThanOrEqual(tiny.height, CropMath.minimumSide - 1e-9)
    }

    func testMoveStaysInside() {
        let moved = CropMath.move(CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4), dx: 0.5, dy: -0.9)
        assertRectsEqual(moved, CGRect(x: 0.6, y: 0, width: 0.4, height: 0.4))
    }

    func testFitUsesLargestRectangle() {
        let imageSize = CGSize(width: 400, height: 300)
        let fitted = CropMath.fit(ratio: 1, imageSize: imageSize, around: EditRecipe.fullCrop)
        XCTAssertEqual(fitted.height, 1, accuracy: 1e-9)
        XCTAssertEqual(fitted.width * imageSize.width, imageSize.height, accuracy: 1e-6)
        XCTAssertEqual(fitted.midX, 0.5, accuracy: 1e-9)
        let original = CropMath.fit(ratio: CropAspect.original.ratio(imageSize: imageSize), imageSize: imageSize,
                                    around: EditRecipe.fullCrop)
        assertRectsEqual(original, EditRecipe.fullCrop)
    }
}
