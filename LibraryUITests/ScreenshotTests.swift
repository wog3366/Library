import XCTest

/// Walks through the main screens with the sample library (`-uiTestSeed`), checks that the
/// key flows work, and attaches screenshots in light and dark appearance for review.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(dark: Bool, arguments: [String] = []) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-uiTestSeed"] + (dark ? ["-uiTestDark"] : []) + arguments
        app.launch()
    }

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return target
    }

    @MainActor
    private func waitForChange(of target: XCUIElement, from label: String, timeout: TimeInterval,
                               file: StaticString = #filePath, line: UInt = #line) {
        let changed = expectation(for: NSPredicate(format: "label != %@", label), evaluatedWith: target)
        let result = XCTWaiter().wait(for: [changed], timeout: timeout)
        XCTAssertEqual(result, .completed, "the photo did not change", file: file, line: line)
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
        tour(dark: false, prefix: "light")
    }

    @MainActor
    func testDarkAppearanceTour() {
        tour(dark: true, prefix: "dark")
    }

    @MainActor
    private func tour(dark: Bool, prefix: String) {
        launch(dark: dark)
        let travel = waitFor("folder.旅行", timeout: 20)
        snap("\(prefix)-01-home", settle: 2)

        waitFor("home.settings").tap()
        let done = waitFor("settings.done")
        snap("\(prefix)-02-settings")
        done.tap()

        travel.tap()
        waitFor("photo.0").tap()
        waitFor("viewer.close")
        snap("\(prefix)-03-viewer")

        waitFor("viewer.play").tap()
        snap("\(prefix)-04-slideshow-start", settle: 0)
        let slideshow = waitFor("slideshow.view")
        snap("\(prefix)-05-slideshow", settle: 2.5)
        slideshow.swipeDown(velocity: .fast)
        waitFor("viewer.close")
        XCTAssertFalse(element("slideshow.view").exists, "swiping down ends the slideshow")
        snap("\(prefix)-06-after-slideshow")

        waitFor("viewer.edit").tap()
        waitFor("editor.done")
        snap("\(prefix)-07-editor", settle: 1.5)
        app.buttons["切り取り"].firstMatch.tap()
        snap("\(prefix)-08-editor-crop")
        waitFor("editor.cancel").tap()

        waitFor("viewer.close").tap()
        waitFor("photo.0")
        snap("\(prefix)-09-grid")

        let grid = waitFor("grid.scroll")
        grid.pinch(withScale: 2.5, velocity: 2)
        snap("\(prefix)-10-grid-pinched")
        XCTAssertFalse(element("viewer.close").exists, "pinching does not open a photo")
        // Pinch in on one photo so that both fingers start on the grid, not on the bars.
        waitFor("photo.4").pinch(withScale: 0.4, velocity: -2)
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
        launch(dark: false, arguments: ["-slideshowInterval", "0"])
        waitFor("folder.猫", timeout: 20).tap()
        waitFor("photo.0")
        waitFor("grid.play").tap()

        let slideshow = waitFor("slideshow.view")
        waitForChange(of: slideshow, from: slideshow.label, timeout: 6)

        slideshow.swipeDown(velocity: .fast)
        waitFor("viewer.close")
        XCTAssertFalse(element("slideshow.view").exists)
    }

    /// Swiping moves between photos (automatic advance off, so only the swipe can change it).
    @MainActor
    func testSlideshowSwipes() {
        launch(dark: false, arguments: ["-slideshowInterval", "10"])
        waitFor("folder.猫", timeout: 20).tap()
        waitFor("photo.0")
        waitFor("grid.play").tap()

        // Checked straight after the tap: the slider is only shown for the first 2 seconds.
        let interval = element("slideshow.interval")
        XCTAssertTrue(interval.waitForExistence(timeout: 3), "the interval slider shows when the slideshow starts")
        let slideshow = waitFor("slideshow.view")
        XCTAssertTrue(interval.waitForNonExistence(timeout: 6), "the interval slider hides after 2 seconds")
        let first = slideshow.label
        slideshow.swipeLeft(velocity: .fast)
        waitForChange(of: slideshow, from: first, timeout: 3)
        slideshow.swipeRight(velocity: .fast)
        let back = NSPredicate(format: "label == %@", first)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: back, evaluatedWith: slideshow)], timeout: 3), .completed,
                       "swiping right returns to the previous photo")
    }

    /// Pinching out shows fewer, larger photos; pinching in shows more, smaller ones.
    @MainActor
    func testPinchChangesColumns() {
        launch(dark: false)
        waitFor("folder.旅行", timeout: 20).tap()
        let start = waitFor("photo.0").frame.width
        let grid = waitFor("grid.scroll")

        grid.pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(element("viewer.close").exists, "pinching does not open a photo")
        let larger = waitFor("photo.0").frame.width
        XCTAssertGreaterThan(larger, start * 1.3, "pinching out shows fewer columns")

        // Pinch in on one photo so that both fingers start on the grid, not on the bars.
        waitFor("photo.4").pinch(withScale: 0.4, velocity: -2)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(element("viewer.close").exists, "pinching does not open a photo")
        XCTAssertLessThan(waitFor("photo.0").frame.width, larger * 0.8, "pinching in shows more columns")
    }

    /// The viewer, the slideshow and the grid also work in landscape.
    @MainActor
    func testLandscape() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        launch(dark: false)
        waitFor("folder.旅行", timeout: 20).tap()
        waitFor("photo.0").tap()
        waitFor("viewer.close")

        XCUIDevice.shared.orientation = .landscapeLeft
        snap("light-12-viewer-landscape", settle: 1.5)
        app.swipeLeft()
        waitFor("viewer.close")
        snap("light-13-viewer-landscape-next")

        waitFor("viewer.play").tap()
        let slideshow = waitFor("slideshow.view")
        snap("light-14-slideshow-landscape", settle: 0.3)
        slideshow.swipeDown(velocity: .fast)
        waitFor("viewer.close").tap()
        waitFor("photo.0")
        snap("light-15-grid-landscape")

        XCUIDevice.shared.orientation = .portrait
        waitFor("photo.0")
        snap("light-16-grid-portrait-again")
    }
}
