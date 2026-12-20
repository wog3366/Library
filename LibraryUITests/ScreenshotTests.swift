import XCTest

/// Walks through the main screens with the sample library (`-uiTestSeed`), checks that the
/// key flows work, and attaches screenshots in light and dark appearance for review.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        app = nil
    }

    @MainActor
    private func launch(_ appearance: XCUIDevice.Appearance, arguments: [String] = []) {
        XCUIDevice.shared.appearance = appearance
        app = XCUIApplication()
        app.launchArguments = ["-uiTestSeed"] + arguments
        app.launch()
    }

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func waitFor(_ identifier: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return target
    }

    @MainActor
    private func snap(_ name: String, settle: TimeInterval = 1) {
        if settle > 0 { Thread.sleep(forTimeInterval: settle) }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testLightAppearanceTour() {
        tour(.light, prefix: "light")
    }

    @MainActor
    func testDarkAppearanceTour() {
        tour(.dark, prefix: "dark")
    }

    @MainActor
    private func tour(_ appearance: XCUIDevice.Appearance, prefix: String) {
        launch(appearance)
        let travel = waitFor("folder.旅行", timeout: 20)
        snap("\(prefix)-01-home", settle: 2)

        waitFor("home.settings").tap()
        let done = waitFor("settings.done")
        snap("\(prefix)-02-settings")
        done.tap()

        travel.tap()
        let firstPhoto = waitFor("photo.0")
        snap("\(prefix)-03-grid")

        app.scrollViews.firstMatch.pinch(withScale: 0.45, velocity: -1.5)
        snap("\(prefix)-04-grid-pinched")
        app.scrollViews.firstMatch.pinch(withScale: 2.2, velocity: 1.5)
        Thread.sleep(forTimeInterval: 1)

        firstPhoto.tap()
        waitFor("viewer.close")
        snap("\(prefix)-05-viewer")

        waitFor("viewer.play").tap()
        let slideshow = waitFor("slideshow.view")
        snap("\(prefix)-06-slideshow-start", settle: 0.6)
        snap("\(prefix)-07-slideshow", settle: 2.5)
        slideshow.swipeDown(velocity: .fast)
        waitFor("viewer.close")
        XCTAssertFalse(element("slideshow.view").exists, "swiping down ends the slideshow")
        snap("\(prefix)-08-after-slideshow")

        waitFor("viewer.edit").tap()
        waitFor("editor.done")
        snap("\(prefix)-09-editor", settle: 1.5)
        app.buttons["切り取り"].firstMatch.tap()
        snap("\(prefix)-10-editor-crop")
        waitFor("editor.cancel").tap()

        waitFor("viewer.close").tap()
        XCTAssertTrue(firstPhoto.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        waitFor("preset.旅行と空").tap()
        let presetShow = waitFor("slideshow.view")
        Thread.sleep(forTimeInterval: 1)
        presetShow.swipeDown(velocity: .fast)
        waitFor("viewer.close")
        snap("\(prefix)-11-after-custom-slideshow")
    }

    /// Automatic advance, swiping and the return to the viewer, with a 1-second interval.
    @MainActor
    func testSlideshowAdvancesAndReturnsToViewer() {
        launch(.light, arguments: ["-slideshowInterval", "0"])
        waitFor("folder.猫", timeout: 20).tap()
        waitFor("photo.0")
        waitFor("grid.play").tap()

        let slideshow = waitFor("slideshow.view")
        let firstLabel = slideshow.label
        let advanced = NSPredicate(format: "label != %@", firstLabel)
        expectation(for: advanced, evaluatedWith: slideshow)
        waitForExpectations(timeout: 6)

        let beforeSwipe = slideshow.label
        slideshow.swipeLeft(velocity: .fast)
        XCTAssertNotEqual(slideshow.label, beforeSwipe, "swiping left shows another photo")

        slideshow.swipeDown(velocity: .fast)
        waitFor("viewer.close")
        XCTAssertFalse(element("slideshow.view").exists)
    }
}
