import UIKit
import XCTest

/// Walks through the main screens with the sample library (`-uiTestSeed`), checks that the
/// key flows work, and attaches screenshots in light and dark appearance for review.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    /// Starts Library with the sample library, in Japanese whatever the simulator's language is.
    @MainActor
    private func launch(dark: Bool, arguments: [String] = []) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-uiTestSeed", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
            + (dark ? ["-uiTestDark"] : []) + arguments
        app.launch()
    }

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Keeps what the grid interactions did (`debug.grid`), to compare drags that worked with
    /// ones that did not.
    @MainActor
    private func attachGridEvents(_ name: String) {
        let attachment = XCTAttachment(string: element("debug.grid").label)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// In the simulator the first drag sometimes does not begin: the photo lifts, but moving the
    /// finger does nothing, or the menu comes seconds late (CI, 2026-12-22: in the first test of a
    /// job that drags, while the drags after it began). Drags once in the photos on screen, which
    /// without the "カスタム" order are not rearranged, before a test checks dragging.
    @MainActor
    private func warmUpDragging() {
        waitFor("photo.1").press(forDuration: 0.5, thenDragTo: waitFor("photo.3"),
                                 withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 2)
        if app.buttons["共有"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
    }

    /// Holds a photo, moves it slowly to another place and rests there, so that the drop lands there. The simulator
    /// sometimes does not start a drag, however long the finger moves: once more then. Gives back what the grid did
    /// in the last one ("sys" or "quick": the photo was dragged).
    @MainActor
    private func dragPhoto(from: Int, to: Int, hold: TimeInterval, record: String) -> [String] {
        var events: [String] = []
        for _ in 0..<2 where !Self.isDragged(events) {
            waitFor("photo.\(from)").press(forDuration: hold, thenDragTo: waitFor("photo.\(to)"),
                                           withVelocity: .slow, thenHoldForDuration: 1.0)
            Thread.sleep(forTimeInterval: 1.5)
            attachGridEvents(record)
            events = lastPressEvents()
            if app.buttons["共有"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                Thread.sleep(forTimeInterval: 1)
            }
        }
        return events
    }

    private static func isDragged(_ events: [String]) -> Bool { events.contains("sys") || events.contains("quick") }

    @MainActor
    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 20,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return target
    }

    /// Chooses an item of the menu that is open. The simulator sometimes loses the tap (CI, 2026-12-22:
    /// the menu was still open 3 seconds later), so it is then tapped once more.
    @MainActor
    private func tapInMenu(_ label: String) {
        let item = app.buttons[label].firstMatch
        item.tap()
        if !item.waitForNonExistence(timeout: 3), item.isHittable { item.tap() }
    }

    /// Swipes the slideshow down and checks that it ended; on failure, says what the swipe did.
    @MainActor
    private func swipeDownToEnd(_ slideshow: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        slideshow.swipeDown(velocity: .fast)
        guard !element("slideshow.view").waitForNonExistence(timeout: 3) else { return }
        let info = element("debug.gesture")
        XCTFail("swiping down ends the slideshow: \(info.exists ? info.label : "no gesture info")", file: file, line: line)
    }

    /// Presses the slideshow's play button until it is the button `label` names. The buttons hide 2 seconds
    /// after a tap, and a slow runner took that long to press one (CI, 2026-12-22).
    @MainActor
    private func pressPlay(in slideshow: XCUIElement, until label: String, file: StaticString = #filePath, line: UInt = #line) {
        let play = element("slideshow.play")
        for _ in 0..<6 {
            guard let button = try? play.snapshot() else {
                slideshow.tap()
                continue
            }
            if button.label == label { return }
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: button.frame.midX, dy: button.frame.midY)).tap()
            // Its name changes at once.
            for _ in 0..<4 {
                if (try? play.snapshot())?.label == label { return }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        XCTFail("the play button did not become \(label)", file: file, line: line)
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

    /// How bright a part of the screen is, from 0 to 1. `part` is in parts of the screen.
    private func brightness(of part: CGRect) throws -> CGFloat {
        let screen = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let (width, height) = (CGFloat(screen.width), CGFloat(screen.height))
        let piece = try XCTUnwrap(screen.cropping(to: CGRect(x: part.minX * width, y: part.minY * height,
                                                             width: part.width * width, height: part.height * height)))
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.3 * CGFloat(pixel[0]) + 0.59 * CGFloat(pixel[1]) + 0.11 * CGFloat(pixel[2])) / 255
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
        // A tap shows the buttons (they hide again after 2 seconds).
        slideshow.tap()
        waitFor("slideshow.play")
        snap("\(prefix)-05b-slideshow-buttons", settle: 0.3)
        swipeDownToEnd(slideshow)
        waitFor("viewer.close")
        snap("\(prefix)-06-after-slideshow")

        waitFor("viewer.edit").tap()
        waitFor("editor.done")
        XCTAssertTrue(app.buttons["切り取り"].firstMatch.isSelected, "the editor opens on crop")
        snap("\(prefix)-07-editor-crop", settle: 1.5)
        app.buttons["調整"].firstMatch.tap()
        snap("\(prefix)-08-editor-adjust")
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
        swipeDownToEnd(presetShow)
        waitFor("viewer.close")
        snap("\(prefix)-11-after-custom-slideshow")
    }

    /// Automatic advance, swiping and the return to the viewer, with a 1-second interval.
    @MainActor
    func testSlideshowAdvancesAndReturnsToViewer() {
        launch(dark: false, arguments: ["-slideshowInterval", "0"])
        openFolder("猫")
        waitFor("photo.0")
        waitFor("grid.play").tap()

        let slideshow = waitFor("slideshow.view")
        waitForChange(of: slideshow, from: slideshow.label, timeout: 6)

        // The button of the order playing pauses the slideshow, and pressed again plays it on.
        pressPlay(in: slideshow, until: "スライドショー")
        let paused = slideshow.label
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(slideshow.label, paused, "the paused 1-second slideshow stays on its photo")
        pressPlay(in: slideshow, until: "一時停止")
        waitForChange(of: slideshow, from: paused, timeout: 4)

        swipeDownToEnd(slideshow)
        waitFor("viewer.close")
    }

    /// Swiping moves between photos (automatic advance off, so only the swipe can change it).
    @MainActor
    func testSlideshowSwipes() {
        launch(dark: false, arguments: ["-slideshowInterval", "10"])
        openFolder("猫")
        waitFor("photo.0")
        waitFor("grid.play").tap()

        // The slideshow starts without its buttons; holding the photo only stops it, and a tap shows
        // the buttons with the interval slider, which hide again after 2 seconds.
        let interval = element("slideshow.interval")
        let slideshow = waitFor("slideshow.view")
        XCTAssertFalse(element("slideshow.play").waitForExistence(timeout: 1.5), "the slideshow starts without buttons")
        XCTAssertFalse(interval.exists, "and without the interval slider")
        slideshow.press(forDuration: 1)
        XCTAssertFalse(interval.exists, "holding the photo does not show the buttons")
        slideshow.tap()
        XCTAssertTrue(interval.waitForExistence(timeout: 2), "a tap shows the buttons and the interval slider")
        XCTAssertTrue(element("slideshow.share").exists)
        XCTAssertTrue(element("slideshow.delete").exists)
        XCTAssertTrue(interval.waitForNonExistence(timeout: 6), "and they hide again")
        let first = slideshow.label
        slideshow.swipeLeft(velocity: .fast)
        waitForChange(of: slideshow, from: first, timeout: 3)
        slideshow.swipeRight(velocity: .fast)
        let back = NSPredicate(format: "label == %@", first)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: back, evaluatedWith: slideshow)], timeout: 3), .completed,
                       "swiping right returns to the previous photo")
    }

    /// Pinching zooms the photo and the slideshow waits meanwhile; the next photo is at its normal size.
    @MainActor
    func testSlideshowZoom() {
        launch(dark: false, arguments: ["-slideshowInterval", "0"])
        openFolder("猫")
        waitFor("photo.0")
        waitFor("grid.play").tap()
        let slideshow = waitFor("slideshow.view")

        slideshow.pinch(withScale: 2.5, velocity: 2)
        XCTAssertGreaterThan(Double(slideshow.value as? String ?? "") ?? 1, 1.5, "pinching out zooms the photo")
        snap("light-34-slideshow-zoom", settle: 0.3)
        let shown = slideshow.label
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(slideshow.label, shown, "the 1-second slideshow waits while the photo is zoomed")

        // A swipe moves the zoomed photo to its edge, and past it on to the next photo.
        for _ in 0..<4 where slideshow.label == shown {
            slideshow.swipeLeft(velocity: .fast)
        }
        XCTAssertNotEqual(slideshow.label, shown, "swiping past the photo's edge shows the next photo")
        XCTAssertEqual(slideshow.value as? String, "1.00", "the next photo is at its normal size")
        waitForChange(of: slideshow, from: slideshow.label, timeout: 4)
    }

    /// Leaving the app ends the slideshow on its photo, as swiping down does.
    @MainActor
    func testSlideshowEndsInBackground() {
        launch(dark: false, arguments: ["-slideshowInterval", "10"])
        openFolder("猫")
        waitFor("photo.0")
        waitFor("grid.play").tap()
        waitFor("slideshow.view")

        XCUIDevice.shared.press(.home)
        // Suspended a few seconds after leaving.
        _ = app.wait(for: .runningBackgroundSuspended, timeout: 10)
        XCTAssertNotEqual(app.state, .runningForeground)
        app.activate()
        waitFor("viewer.close")
        XCTAssertFalse(element("slideshow.view").exists, "leaving the app ends the slideshow")
    }

    /// Pinching out shows fewer, larger photos; pinching in shows more, smaller ones.
    @MainActor
    func testPinchChangesColumns() {
        launch(dark: false)
        openFolder("旅行")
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
        openFolder("旅行")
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
        swipeDownToEnd(slideshow)
        waitFor("viewer.close").tap()
        waitFor("photo.0")
        snap("light-15-grid-landscape")

        XCUIDevice.shared.orientation = .portrait
        waitFor("photo.0")
        snap("light-16-grid-portrait-again")
    }

    // MARK: - Added with the 2026-12 review

    /// Closes a confirmation dialog without choosing anything (iOS 26 shows it as a popover).
    @MainActor
    private func dismissDialog() {
        let region = app.otherElements["PopoverDismissRegion"]
        if region.waitForExistence(timeout: 1) {
            region.tap()
        } else if app.sheets.buttons["キャンセル"].exists {
            app.sheets.buttons["キャンセル"].tap()
        } else {
            app.buttons["キャンセル"].firstMatch.tap()
        }
    }

    /// Scrolls the settings list until the row is on screen (rows below or above the screen do not exist).
    /// `swipeUp()` on the list did not scroll it (iOS 26), so this drags along the left margin, where
    /// there is no slider or switch. The row is looked up by identifier, or by its label as a button.
    @MainActor
    @discardableResult
    private func reveal(_ identifier: String, label: String, isAbove: Bool = false) -> XCUIElement {
        let byIdentifier = element(identifier)
        let byLabel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        let list = app.collectionViews.firstMatch
        // With the longer form, the first scroll back can leave the appearance picker
        // under the sheet's navigation bar. XCTest still calls that row hittable.
        let top = isAbove ? waitFor("settings.done").frame.maxY : 0
        func found() -> XCUIElement? {
            [byIdentifier, byLabel].first { $0.exists && $0.isHittable && (!isAbove || $0.frame.minY > top) }
        }
        let (start, end) = isAbove ? (0.3, 0.85) : (0.85, 0.3)
        var attempts = 0
        while found() == nil, attempts < 5 {
            _ = byIdentifier.waitForExistence(timeout: 1)
            if found() != nil { break }
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: start))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: end)))
            attempts += 1
        }
        let target = found()
        XCTAssertNotNil(target, "\(identifier) did not appear (first text in the list: \(list.staticTexts.firstMatch.label))")
        return target ?? byIdentifier
    }

    /// Taps the switch of a settings toggle (tapping the middle of the row would hit the label).
    @MainActor
    private func flip(_ identifier: String) {
        let toggle = waitFor(identifier)
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertNotEqual(toggle.value as? String, before, "\(identifier) changed")
    }

    /// Swiping the viewer away leaves the grid where it was (no empty band above the photos).
    @MainActor
    func testClosingViewerKeepsGridInPlace() {
        launch(dark: false)
        openFolder("旅行")
        for index in [0, 5] {
            let top = waitFor("photo.0").frame.minY
            waitFor("photo.\(index)").tap()
            waitFor("viewer.close")
            Thread.sleep(forTimeInterval: 0.6)
            app.swipeDown(velocity: .fast)
            XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 4), "swiping down closes the viewer")
            Thread.sleep(forTimeInterval: 0.8)
            XCTAssertEqual(waitFor("photo.0").frame.minY, top, accuracy: 1,
                           "the grid stays in place after closing photo.\(index)")
        }
        snap("light-17-grid-after-swipe-close", settle: 0)
    }

    /// A long press offers share / move / delete; deleting asks first. In selection mode a sideways
    /// drag selects every photo it passes.
    @MainActor
    func testPhotoMenuAndDragSelection() {
        launch(dark: false)
        openFolder("旅行")
        waitFor("photo.0").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["共有"].waitForExistence(timeout: 3), "a long press shows the photo menu")
        XCTAssertTrue(app.buttons["フォルダへ移動"].exists)
        snap("light-18-photo-menu", settle: 0.5)
        tapInMenu("削除")
        XCTAssertTrue(app.buttons["写真を削除"].waitForExistence(timeout: 3), "deleting asks first")
        snap("light-19-photo-delete", settle: 0.5)
        dismissDialog()
        XCTAssertTrue(app.buttons["写真を削除"].waitForNonExistence(timeout: 3))

        waitFor("grid.select").tap()
        waitFor("photo.0").press(forDuration: 0.05, thenDragTo: waitFor("photo.3"))
        XCTAssertTrue(app.navigationBars["4枚を選択"].waitForExistence(timeout: 3), "dragging across selects four photos")
        snap("light-20-drag-select", settle: 0.5)
        waitFor("grid.delete").tap()
        XCTAssertTrue(app.buttons["4枚を削除"].waitForExistence(timeout: 3), "deleting the selection asks first")
        snap("light-21-selection-delete", settle: 0.5)
        dismissDialog()
        XCTAssertTrue(app.buttons["4枚を削除"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["4枚を選択"].exists, "nothing was deleted")
    }

    /// "カスタム": "最初に移動" puts the selected photos first, in the order they were selected;
    /// a long-press drag moves a photo.
    @MainActor
    func testCustomOrder() {
        launch(dark: false)
        openFolder("旅行")
        warmUpDragging()
        let third = waitFor("photo.3").value as? String
        let second = waitFor("photo.1").value as? String
        XCTAssertNotNil(third)
        waitFor("grid.sort").tap()
        app.buttons["カスタム"].firstMatch.tap()
        waitFor("grid.select").tap()
        waitFor("photo.3").tap()
        waitFor("photo.1").tap()
        waitFor("grid.moveFirst").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(waitFor("photo.0").value as? String, third, "the first selected photo comes first")
        XCTAssertEqual(waitFor("photo.1").value as? String, second, "then the second selected photo")
        snap("light-22-custom-order", settle: 0)

        // The first drag waits until the menu is fully shown; the second moves after a short press,
        // before the menu (the press that does not wait for it); the third waits for the menu again, which
        // has to work after a short-press drag too. The photo goes there and back, so each has to work.
        let moving = waitFor("photo.0").value as? String
        for (from, to, hold) in [(0, 2, 2.0), (2, 0, 0.4), (0, 2, 2.0)] {
            let events = dragPhoto(from: from, to: to, hold: hold, record: "events-photo-drag-\(from)-\(to)-\(hold)")
            if to == 2 { snap("light-23-custom-drag", settle: 0) }
            XCTAssertEqual(waitFor("photo.\(to)").value as? String, moving,
                           "a long-press drag moves the photo from \(from) to \(to) (events: \(events.joined(separator: " ")))")
        }
    }

    /// "ランダム" deals a new order each time it is chosen, also when it is already the order, and
    /// "カスタム" then starts from it.
    @MainActor
    func testRandomOrder() {
        launch(dark: false)
        openFolder("猫")
        waitFor("photo.8")
        let start = photoOrder(count: 9)
        XCTAssertEqual(Set(start).count, 9, "nine photos are shown")

        waitFor("grid.sort").tap()
        let random = app.buttons["ランダム"].firstMatch
        XCTAssertTrue(random.waitForExistence(timeout: 3), "the order menu offers ランダム")
        snap("light-32-sort-menu", settle: 0.5)
        random.tap()
        let first = waitForOrder(count: 9, differentFrom: start)
        XCTAssertEqual(Set(first), Set(start), "the same photos in another order")
        snap("light-33-random-order", settle: 0.5)

        // Chosen again while it is checked: another new order.
        waitFor("grid.sort").tap()
        app.buttons["ランダム"].firstMatch.tap()
        let second = waitForOrder(count: 9, differentFrom: first)
        XCTAssertEqual(Set(second), Set(start))

        // "カスタム" starts from the order shown until then.
        waitFor("grid.sort").tap()
        app.buttons["カスタム"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(photoOrder(count: 9), second, "カスタム keeps the order shown before")
    }

    /// The IDs of the first `count` photos of the grid, in order.
    @MainActor
    private func photoOrder(count: Int) -> [String] {
        (0..<count).map { waitFor("photo.\($0)").value as? String ?? "" }
    }

    /// The grid's order once it differs from `previous`. A new random order of nine photos repeats
    /// the previous one only by a 1 in 362,880 chance.
    @MainActor
    private func waitForOrder(count: Int, differentFrom previous: [String],
                              file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let deadline = Date().addingTimeInterval(5)
        var order = photoOrder(count: count)
        while order == previous, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            order = photoOrder(count: count)
        }
        XCTAssertNotEqual(order, previous, "the order changed", file: file, line: line)
        return order
    }

    /// Settings: no buttons during slideshows, automatic zoom and the appearance choice.
    @MainActor
    func testSettingsOptions() {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        // The slideshow's sliders are on a page of their own.
        reveal("settings.slideshow", label: "スライドショー").tap()
        XCTAssertFalse(element("zoom.portrait").exists)
        flip("settings.showsChrome")
        flip("settings.autoZoom")
        XCTAssertTrue(waitFor("zoom.portrait").exists, "zoom settings appear when it is turned on")
        snap("light-24-settings-options")
        // The sheet's own back button (the home screen's bar behind the sheet has buttons too).
        app.navigationBars.buttons["BackButton"].firstMatch.tap()

        reveal("settings.appearance", label: "外観モード", isAbove: true).tap()
        let dark = app.buttons["ダーク"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        dark.tap()
        snap("light-25-settings-dark")
        waitFor("settings.done").tap()
        snap("light-26-home-dark")

        waitFor("preset.旅行と空").tap()
        let slideshow = waitFor("slideshow.view")
        slideshow.tap()
        XCTAssertFalse(element("slideshow.play").waitForExistence(timeout: 1.5), "a tap shows no buttons when they are off")
        XCTAssertFalse(element("slideshow.interval").exists)
        snap("light-27-slideshow-zoomed", settle: 0.5)
        swipeDownToEnd(slideshow)
        waitFor("viewer.close").tap()
        // A custom slideshow ends on its photo in that photo's folder; go back to the folders.
        app.navigationBars.buttons.element(boundBy: 0).tap()

        waitFor("home.settings").tap()
        reveal("settings.appearance", label: "外観モード").tap()
        app.buttons["iPhone と同じ"].firstMatch.tap()
        waitFor("settings.done").tap()
        snap("light-28-home-system")
    }

    /// Settings › 表示 › 言語: after choosing Deutsch and quitting from the alert, Library opens in
    /// German (the simulator itself is in English, so the German comes from the setting).
    @MainActor
    func testLanguageSetting() {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        reveal("settings.language", label: "言語").tap()
        app.buttons["Deutsch"].firstMatch.tap()
        let alert = app.alerts["言語を変更しました"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the change is confirmed")
        snap("light-38-language-changed")
        alert.buttons["Library を終了"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "Library quits")

        // Started again without the tests' own language: Library is in the one it was given.
        app.launchArguments = []
        app.launch()
        if !element("folder.Unsortiert").waitForExistence(timeout: 20) {
            let folders = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'folder.'")).allElementsBoundByIndex.map(\.identifier)
            XCTFail("Library did not open in German: \(folders)")
            return
        }
        snap("light-39-home-german")
        waitFor("home.settings").tap()
        waitFor("settings.done")
        let picker = waitFor("settings.language")
        XCTAssertTrue("\(picker.label) \(picker.value as? String ?? "")".contains("Deutsch"), "the setting shows the language")
        snap("light-40-settings-german")
    }

    /// Settings › バックアップ: the sample library is written to a backup without an error, and the
    /// screen for choosing where to save it comes up.
    @MainActor
    func testBackupFromSettings() {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        let create = reveal("backup.create", label: "バックアップを作成")
        snap("light-30-settings-backup")
        create.tap()
        let finished = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element("backup.progress"))
        XCTAssertEqual(XCTWaiter().wait(for: [finished], timeout: 60), .completed, "the backup is written")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2),
                       "no error (\(app.alerts.firstMatch.label))")
        snap("light-31-backup-save", settle: 2)
    }

    /// Folders move with a long-press drag on the home screen: after a short press, and from the
    /// menu that a longer press opens, each also after the other. The folder order then is "カスタム".
    @MainActor
    func testFolderDrag() {
        launch(dark: false)
        openFolder("旅行")
        warmUpDragging()
        app.buttons["BackButton"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        // Every drag is checked, so that a failure shows which ways of dragging work.
        continueAfterFailure = true
        // "新しい追加順": 未分類, 旅行, 猫, 空, …
        let places = ["旅行", "猫", "空"].map { waitFor("folder.\($0)", timeout: 20).frame }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // A short press moves 旅行 onto the place of 空, the menu's longer press brings it back, and
        // both once more.
        for (step, (place, hold)) in [(2, 0.4), (0, 2.0), (2, 0.4), (0, 2.0)].enumerated() {
            let target = places[place]
            var events: [String] = []
            // Once more if the simulator did not start it, as with the photos (`dragPhoto`).
            for _ in 0..<2 where !Self.isDragged(events) {
                waitFor("folder.旅行").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .press(forDuration: hold, thenDragTo: origin.withOffset(CGVector(dx: target.midX, dy: target.midY)),
                           withVelocity: .slow, thenHoldForDuration: 1.0)
                Thread.sleep(forTimeInterval: 1.5)
                if step == 0 { snap("light-35-folder-drag", settle: 0) }
                attachGridEvents("events-folder-drag-\(step + 1)")
                events = lastPressEvents()
                if app.buttons["名前を変更"].exists {
                    // Closes the menu, so that the next drag starts as usual.
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                    Thread.sleep(forTimeInterval: 1)
                }
            }
            XCTAssertEqual(waitFor("folder.旅行").frame.midX, target.midX, accuracy: 2,
                           "drag \(step + 1) (press \(hold) s) puts 旅行 in place \(place + 2) "
                               + "(events: \(element("debug.grid").label))")
        }
        XCTAssertEqual(waitFor("folder.猫").frame.midX, places[1].midX, accuracy: 2, "猫 is back in its place")
    }

    /// Settings › カスタムスライドショー: the handles change the order, and the delete confirmation
    /// points at its button.
    @MainActor
    func testPresetOrderAndDelete() {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        let first = waitFor("settings.preset.旅行と空")
        let second = waitFor("settings.preset.ぜんぶ")
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        waitFor("settings.reorderPresets").tap()
        Thread.sleep(forTimeInterval: 0.8)
        // The handle is at the right end of the row.
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
            .press(forDuration: 0.3, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.1)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 0.8)
        snap("light-36-preset-order", settle: 0)
        XCTAssertLessThan(waitFor("settings.preset.ぜんぶ").frame.minY, waitFor("settings.preset.旅行と空").frame.minY,
                          "the handle moves ぜんぶ above 旅行と空")
        waitFor("settings.reorderPresets").tap()

        waitFor("settings.preset.ぜんぶ").tap()
        reveal("preset.delete", label: "このスライドショーを削除").tap()
        snap("light-37-preset-delete", settle: 1)
        // In iOS 26 the confirmation is a bubble on its button, without a cancel button: tap outside it.
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        XCTAssertTrue(outside.waitForExistence(timeout: 3), "the confirmation is shown")
        outside.tap()
        XCTAssertTrue(waitFor("preset.name").exists, "cancelling keeps the slideshow")
    }

    /// The folder tiles also change size with a pinch.
    @MainActor
    func testHomePinchChangesColumns() {
        launch(dark: false)
        let start = waitFor("folder.旅行", timeout: 20).frame.width
        waitFor("home.scroll").pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        let larger = waitFor("folder.旅行").frame.width
        XCTAssertGreaterThan(larger, start * 1.3, "pinching out shows fewer folder columns")
        XCTAssertTrue(element("home.settings").exists, "pinching does not open a folder")
        waitFor("folder.旅行").pinch(withScale: 0.4, velocity: -2)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThan(waitFor("folder.旅行").frame.width, larger * 0.8, "pinching in shows more folder columns")
        snap("light-29-home-pinched", settle: 0)
    }

    /// A photo of the vertical scroll.
    private struct ReaderPhoto {
        let identifier: String
        let frame: CGRect
        /// The one it has in the grid, too.
        let value: String
    }

    /// The photos of the vertical scroll that are there now, from the top.
    @MainActor
    private func readerPhotos() -> [ReaderPhoto] {
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'reader.photo.'"))
        return photos.allElementsBoundByIndex.compactMap { photo in
            guard let found = try? photo.snapshot() else { return nil }
            return ReaderPhoto(identifier: found.identifier, frame: found.frame, value: found.value as? String ?? "")
        }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// The one in the middle of the screen.
    @MainActor
    private func middleReaderPhoto(file: StaticString = #filePath, line: UInt = #line) throws -> ReaderPhoto {
        let middle = CGPoint(x: app.frame.midX, y: app.frame.midY)
        return try XCTUnwrap(readerPhotos().first { $0.frame.insetBy(dx: 0, dy: -5).contains(middle) }, file: file, line: line)
    }

    /// The first photos of the vertical scroll, by the value they have in the grid.
    @MainActor
    private func readerOrder(_ count: Int) -> [String] {
        (0..<count).map { waitFor("reader.photo.\($0)").value as? String ?? "" }
    }

    /// "縦スクロール": the photos of a folder in one column, whole and a little apart. The buttons go on the way down the
    /// photos and come back on the way up, and a tap does both. Zooming takes all the photos along, but leaves none
    /// narrower than the screen. The order chosen there is only its own.
    @MainActor
    func testVerticalScroll() throws {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        launch(dark: false)
        openFolder("旅行")
        waitFor("photo.0")
        let play = waitFor("grid.play")
        let shuffle = waitFor("grid.shuffle")
        XCTAssertEqual((play.frame.minX + shuffle.frame.maxX) / 2, app.frame.midX, accuracy: 12,
                       "the slideshow buttons are in the middle")
        snap("light-47-grid-bars", settle: 0.5)
        let order = photoOrder(count: 12)

        waitFor("grid.reader").tap()
        waitFor("reader.photo.0")
        Thread.sleep(forTimeInterval: 1)
        var photos = readerPhotos()
        XCTAssertGreaterThan(photos.count, 2)
        XCTAssertEqual(photos.map(\.value), Array(order.prefix(photos.count)), "in the order of the grid")
        // 1200 × 900, then 960 × 1280 (the order of the sample library).
        for (photo, shape) in zip(photos, [4.0 / 3, 3.0 / 4]) {
            XCTAssertEqual(photo.frame.width, app.frame.width, accuracy: 1, "as wide as the screen")
            XCTAssertEqual(photo.frame.width / photo.frame.height, shape, accuracy: 0.01, "whole")
        }
        XCTAssertEqual(photos[1].frame.minY - photos[0].frame.maxY, 8, accuracy: 1, "a little apart")
        snap("light-77-reader", settle: 0.5)

        // The buttons go on the way down, and come back on the way up. The photos do not jump meanwhile: they stay under the
        // finger, which moves them no further than it goes itself (and a little less: it takes some points to begin).
        let scroll = waitFor("reader.scroll")
        let begin = waitFor("reader.photo.1").frame.minY
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3), "scrolling down hides the buttons")
        XCTAssertFalse(app.buttons["BackButton"].exists)
        let (moved, finger) = (begin - waitFor("reader.photo.1").frame.minY, app.frame.height * 0.3)
        XCTAssertLessThanOrEqual(moved, finger + 1)
        XCTAssertGreaterThan(moved, finger - 40)
        app.swipeUp()
        app.swipeUp()
        snap("light-78-reader-scrolled-down")
        app.swipeDown(velocity: .slow)
        waitFor("reader.sort", timeout: 3)
        snap("light-78b-reader-scrolled-up")

        // A tap hides them, another brings them back. The photos stay where they are.
        let place = try middleReaderPhoto()
        scroll.tap()
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3), "the buttons are hidden")
        XCTAssertFalse(app.buttons["BackButton"].exists)
        snap("light-79-reader-photos-only", settle: 0.7)
        XCTAssertEqual(try middleReaderPhoto().frame.minY, place.frame.minY, accuracy: 0.5)
        scroll.tap()
        waitFor("reader.sort")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(try middleReaderPhoto().frame.minY, place.frame.minY, accuracy: 0.5)

        // Zooming takes all the photos along. Once more if nothing came of it: only 3 to 7 steps of a pinch arrive in the
        // simulator of the CI, and once it was none (2026-12-22; 84 others worked).
        for _ in 0..<2 where readerPhotos()[0].frame.width < app.frame.width * 1.3 {
            scroll.pinch(withScale: 5, velocity: 4)
            Thread.sleep(forTimeInterval: 1)
        }
        photos = readerPhotos()
        XCTAssertGreaterThan(photos[0].frame.width, app.frame.width * 1.3)
        XCTAssertEqual(photos.map(\.frame.width).min()!, photos.map(\.frame.width).max()!, accuracy: 1, "all the photos are zoomed")
        snap("light-81-reader-large", settle: 0.3)
        // While there is more to see on the left, a swipe to the right goes there.
        app.swipeRight(velocity: .slow)
        XCTAssertFalse(element("grid.reader").waitForExistence(timeout: 1), "still in the vertical scroll")
        scroll.doubleTap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(readerPhotos()[0].frame.width, app.frame.width, accuracy: 1, "a double tap brings the normal size back")
        XCTAssertTrue(element("reader.sort").exists, "a double tap does not hide the buttons")

        // Pinched smaller, they are as wide as the screen again once the fingers are gone. Without the buttons: with one of the
        // fingers on them, the other scrolls.
        scroll.tap()
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3))
        let pinched = try middleReaderPhoto()
        waitFor(pinched.identifier).pinch(withScale: 0.4, velocity: -1.5)
        Thread.sleep(forTimeInterval: 1)
        for photo in readerPhotos() {
            XCTAssertEqual(photo.frame.width, app.frame.width, accuracy: 1, "\(photo.identifier) is as wide as the screen")
            XCTAssertEqual(photo.frame.minX, 0, accuracy: 1, "\(photo.identifier) begins at its edge")
        }
        XCTAssertTrue(readerPhotos().contains { $0.value == pinched.value }, "it is still there")
        snap("light-80-reader-pinched", settle: 0.3)
        XCTAssertFalse(element("reader.sort").exists, "zooming does not bring the buttons back")
        scroll.tap()
        waitFor("reader.sort")

        // Turned, it stays at the photo it was at.
        let before = try middleReaderPhoto().value
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(try middleReaderPhoto().value, before)
        snap("light-82-reader-landscape", settle: 0)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1.5)

        // Another order begins at its first photo. The folder keeps its own.
        waitFor("reader.sort").tap()
        XCTAssertTrue(app.buttons["カスタム"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["ランダム"].exists, "there is a button for that")
        XCTAssertFalse(app.buttons["画面内すべての動画を再生"].exists, "playback is set in Settings")
        snap("light-83-reader-sort", settle: 0.5)
        tapInMenu("追加日が古い順")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(readerOrder(2), Array(order.reversed().prefix(2)))
        // One order in 132 begins with the same two photos.
        var shuffled = readerOrder(2)
        for _ in 0..<3 where shuffled == Array(order.reversed().prefix(2)) {
            waitFor("reader.shuffle").tap()
            Thread.sleep(forTimeInterval: 1)
            shuffled = readerOrder(2)
        }
        XCTAssertNotEqual(shuffled, Array(order.reversed().prefix(2)), "the photos were shuffled")
        XCTAssertTrue(goesBack(to: "grid.reader") { app.swipeRight() }, "swiping across the photos goes back")
        XCTAssertEqual(photoOrder(count: 12), order, "the folder keeps its order")
    }

    /// Back in the grid, the photo last seen in the vertical scroll is in view; the swipe back also works
    /// from the edge and while the buttons are hidden, as the scroll does.
    @MainActor
    func testVerticalScrollGoesBack() {
        launch(dark: true)
        openFolder("旅行")
        // So few columns that the last photos are below the screen.
        for _ in 0..<3 where element("photo.11").exists && element("photo.11").isHittable {
            waitFor("photo.4").pinch(withScale: 2.5, velocity: 2)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertFalse(element("photo.11").exists && element("photo.11").isHittable, "the last photo is below the screen")
        waitFor("grid.reader").tap()
        waitFor("reader.scroll")
        for _ in 0..<12 where !(element("reader.photo.11").exists && element("reader.photo.11").frame.midY < app.frame.maxY) {
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3), "scrolling down hides the buttons")
        snap("dark-84-reader-end")
        app.swipeDown(velocity: .slow)
        waitFor("reader.sort", timeout: 3)
        snap("dark-85-reader-scrolled-up")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3))
        XCTAssertFalse(element("grid.reader").exists, "scrolling does not go back")
        XCTAssertTrue(goesBack(to: "grid.reader") { app.swipeRight() }, "also while the buttons are hidden")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(waitFor("photo.11").isHittable, "the grid is where the vertical scroll was")
        snap("dark-86-grid-after-reader", settle: 0)

        // It begins at the first photo that shows in the grid.
        waitFor("grid.reader").tap()
        waitFor("reader.sort")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(element("reader.photo.0").exists)
        waitFor("reader.scroll").tap()
        XCTAssertTrue(element("reader.sort").waitForNonExistence(timeout: 3))
        XCTAssertTrue(goesBack(to: "grid.reader") {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                       withVelocity: .slow, thenHoldForDuration: 0)
        }, "swiping from the edge goes back")
        XCTAssertTrue(waitFor("grid.select").exists)
        XCTAssertTrue(goesBack(to: "home.newFolder") { app.swipeRight() }, "in the grid the swipe is as before")

        // The button does too.
        openFolder("旅行")
        waitFor("grid.reader").tap()
        waitFor("reader.sort")
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("grid.reader")
    }

    /// Whether the swipe leads back to the screen with the element `identifier`. Tried twice: the simulator
    /// now and then drops most of a swipe's movement, and UIKit then slides the screen back.
    @MainActor
    private func goesBack(to identifier: String, _ swipe: () -> Void) -> Bool {
        for _ in 0..<2 {
            swipe()
            if element(identifier).waitForExistence(timeout: 3) { return true }
        }
        return false
    }

    /// "未分類" leaves the home screen once it is empty.
    @MainActor
    func testEmptyInboxLeavesHome() {
        launch(dark: false)
        openFolder("未分類")
        waitFor("grid.select").tap()
        app.buttons["すべて選択"].firstMatch.tap()
        waitFor("grid.delete").tap()
        let confirm = app.buttons["3枚を削除"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(element("photo.0").waitForNonExistence(timeout: 5))
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("folder.旅行")
        XCTAssertFalse(element("folder.未分類").exists, "an empty 未分類 is not shown")
        snap("light-52-home-without-inbox", settle: 0.5)
    }

    /// Without the "カスタム" order a long-pressed photo can be dragged, but it goes back and the
    /// order stays.
    @MainActor
    func testDragWithoutCustomOrder() {
        launch(dark: false)
        openFolder("旅行")
        warmUpDragging()
        let before = (0..<4).map { waitFor("photo.\($0)").value as? String }
        // Moving soon after the press (before the menu), then from the open menu.
        for hold in [0.5, 2.0] {
            let events = dragPhoto(from: 0, to: 2, hold: hold, record: "events-drag-without-custom-order-\(hold)")
            XCTAssertTrue(Self.isDragged(events),
                          "holding \(hold) s and moving lifts the photo (events: \(events.joined(separator: " ")))")
            let after = (0..<4).map { waitFor("photo.\($0)").value as? String }
            XCTAssertEqual(after, before, "the photo goes back and the order stays")
        }
    }

    /// The names of the grid events since the last touch down ("sys", "quick", "menu" and so on).
    @MainActor
    private func lastPressEvents() -> [String] {
        let words = element("debug.grid").label.split(separator: " ").map(String.init)
        let start = words.lastIndex { $0.hasPrefix("rx(") } ?? 0
        return words[start...].map { String($0.split(separator: "@").first ?? "") }
    }

    /// "サムネイルに設定" pins a photo as the folder's thumbnail; on the home screen the folder's menu
    /// then offers to release it, and "サムネイル設定" picks another one.
    @MainActor
    func testFolderThumbnail() {
        launch(dark: false)
        openFolder("旅行")
        warmUpDragging()
        waitFor("photo.3").press(forDuration: 1.2)
        let pin = app.buttons["サムネイルに設定"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 3),
                      "the photo menu offers サムネイルに設定 (events: \(lastPressEvents().joined(separator: " ")))")
        tapInMenu("サムネイルに設定")
        Thread.sleep(forTimeInterval: 1)
        app.buttons["BackButton"].firstMatch.tap()
        // Back on the home screen, a long press right away finds the folder (its frame is kept).
        Thread.sleep(forTimeInterval: 1)

        waitFor("folder.旅行").press(forDuration: 1.2)
        let release = app.buttons["使用中のサムネイルを解除"].firstMatch
        XCTAssertTrue(release.waitForExistence(timeout: 3), "a pinned thumbnail can be released")
        snap("light-49-folder-thumbnail-menu", settle: 0.5)
        tapInMenu("使用中のサムネイルを解除")
        Thread.sleep(forTimeInterval: 1)

        waitFor("folder.旅行").press(forDuration: 1.2)
        let choose = app.buttons["サムネイル設定"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 3), "the folder menu offers サムネイル設定")
        XCTAssertFalse(app.buttons["使用中のサムネイルを解除"].exists, "nothing is pinned after releasing")
        tapInMenu("サムネイル設定")
        waitFor("cover.5").tap()
        Thread.sleep(forTimeInterval: 1)
        snap("light-50-folder-thumbnail-chosen", settle: 0.5)
        waitFor("folder.旅行").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["使用中のサムネイルを解除"].firstMatch.waitForExistence(timeout: 3),
                      "the photo chosen in the list is pinned")
    }

    /// A custom slideshow set to "元の画面に戻る" ends on the home screen instead of its last photo.
    @MainActor
    func testPresetReturnsToStart() {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.preset.旅行と空").tap()
        waitFor("preset.whenEnded").tap()
        app.buttons["元の画面に戻る"].firstMatch.tap()
        snap("light-42-preset-when-ended", settle: 0.5)
        waitFor("preset.save").tap()
        waitFor("settings.done").tap()

        waitFor("preset.旅行と空").tap()
        let slideshow = waitFor("slideshow.view")
        Thread.sleep(forTimeInterval: 1)
        swipeDownToEnd(slideshow)
        XCTAssertTrue(waitFor("folder.旅行").exists, "the slideshow went back to the home screen")
        XCTAssertFalse(element("viewer.close").exists, "no photo was opened")
    }

    /// The editor: pinching the photo under the frame keeps less of it, straightening turns it, and
    /// the vignette darkens the edges. Leaving asks before discarding.
    @MainActor
    func testEditorCropAndAdjust() {
        launch(dark: false)
        openFolder("旅行")
        waitFor("photo.0").tap()
        waitFor("viewer.edit").tap()
        let crop = waitFor("editor.crop")
        let before = crop.value as? String ?? ""
        crop.pinch(withScale: 2, velocity: 1)
        Thread.sleep(forTimeInterval: 0.5)
        let after = crop.value as? String ?? ""
        XCTAssertNotEqual(after, before, "pinching zooms the photo in the frame: \(before) → \(after)")
        snap("light-43-editor-zoomed", settle: 0.5)

        waitFor("editor.straighten").adjust(toNormalizedSliderPosition: 0.62)
        snap("light-44-editor-straightened", settle: 0.8)

        app.buttons["調整"].firstMatch.tap()
        // The last of the tools: the strip scrolls sideways.
        let vignette = waitFor("editor.tool.vignette")
        for _ in 0..<4 where !vignette.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        vignette.tap()
        waitFor("editor.slider").adjust(toNormalizedSliderPosition: 1)
        snap("light-45-editor-vignette", settle: 3)

        waitFor("editor.cancel").tap()
        let discard = app.buttons["変更を破棄"].firstMatch
        let asked = discard.waitForExistence(timeout: 5)
        snap("light-46-editor-discard", settle: 0.3)
        XCTAssertTrue(asked, "leaving asks before discarding the changes")
        discard.tap()
        waitFor("viewer.close")
    }

    // MARK: - GIFs and videos (1.1.0)

    /// Opens a folder of the home screen, scrolling to it when it is below the screen. A slow simulator now and then takes
    /// the tap for a long press (CI, 2026-12-25): the menu of the folder is closed then, and the folder tapped once more.
    @MainActor
    private func openFolder(_ name: String) {
        waitFor("home.settings", timeout: 20)
        let folder = element("folder.\(name)")
        for _ in 0..<3 where !(folder.waitForExistence(timeout: 2) && folder.isHittable) {
            element("home.scroll").swipeUp()
        }
        waitFor("folder.\(name)").tap()
        guard !element("grid.scroll").waitForExistence(timeout: 5) else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        Thread.sleep(forTimeInterval: 1)
        waitFor("folder.\(name)").tap()
    }

    @MainActor
    func testVerticalPresetAndReaderSettings() {
        launch(dark: false)
        waitFor("home.settings").tap()
        waitFor("settings.preset.旅行と空").tap()
        waitFor("preset.whenEnded")
        flip("preset.verticalScroll")
        XCTAssertTrue(element("preset.whenEnded").waitForNonExistence(timeout: 5))
        snap("light-135-vertical-preset")
        waitFor("preset.save").tap()
        waitFor("settings.done")
        reveal("settings.readerPlayAll", label: "画面内すべての動画を再生")
        flip("settings.readerPlayAll")
        snap("light-134-reader-play-all")
        waitFor("settings.done").tap()
        waitFor("preset.旅行と空").tap()
        waitFor("reader.scroll")
        waitFor("reader.photo.0")
        XCTAssertFalse(element("slideshow.view").exists)
        snap("light-136-preset-reader")
    }

    @MainActor
    func testReaderMenuAndMove() {
        launch(dark: false)
        openFolder("旅行")
        waitFor("photo.0").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["編集"].firstMatch.waitForExistence(timeout: 8))
        tapInMenu("編集")
        waitFor("editor.crop")
        waitFor("editor.cancel").tap()
        XCTAssertTrue(element("editor.cancel").waitForNonExistence(timeout: 8))
        waitFor("grid.reader").tap()
        let page = waitFor("reader.photo.0")
        page.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["編集"].firstMatch.waitForExistence(timeout: 8))
        tapInMenu("編集")
        waitFor("editor.crop")
        waitFor("editor.cancel").tap()
        XCTAssertTrue(element("editor.cancel").waitForNonExistence(timeout: 8))
        waitFor("reader.scroll")
        let first = page.value as? String
        page.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["フォルダへ移動"].firstMatch.waitForExistence(timeout: 8))
        snap("light-131-reader-menu")
        // UIKit exposes the menu's preview by its system label, without the image's identifier.
        waitFor("プレビュー").tap()
        let move = waitFor("viewer.move")
        let trash = waitFor("viewer.delete")
        XCTAssertEqual(move.frame.maxX, trash.frame.minX, accuracy: 1)
        XCTAssertEqual(move.frame.midY, trash.frame.midY, accuracy: 1)
        for button in [move, trash] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        snap("light-132-viewer-move")
        move.tap()
        waitFor("move.destination").tap()
        XCTAssertTrue(element("move.destination").waitForNonExistence(timeout: 8))
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 8))
        waitFor("reader.scroll")
        XCTAssertNotEqual(waitFor("reader.photo.0").value as? String, first)
    }

    @MainActor
    func testEditVideosAndGIFs() {
        launch(dark: false, arguments: ["-uiTestMedia"])
        openFolder("動画とGIF")
        waitFor("photo.6", timeout: 60)
        for (index, name) in [(0, "movie"), (4, "gif")] {
            waitFor("photo.\(index)").tap()
            waitFor("viewer.edit").tap()
            let start = waitFor("editor.start")
            let end = waitFor("editor.end")
            XCTAssertFalse(element("editor.size").exists)
            let preview = waitFor("editor.preview")
            preview.tap()
            waitForLabel("一時停止", of: preview)
            start.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
                .press(forDuration: 0.2, thenDragTo: start.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
            end.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
                .press(forDuration: 0.2, thenDragTo: end.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
            waitFor("editor.revert")
            XCTAssertEqual(preview.label, "一時停止", "trimming does not pause the preview")
            snap("light-133-\(name)-editor", settle: 0.3)
            preview.tap()
            waitForLabel("再生", of: preview)
            app.buttons["切り取り"].firstMatch.tap()
            waitFor("editor.crop")
            waitFor("editor.done").tap()
            XCTAssertTrue(element("editor.done").waitForNonExistence(timeout: 60))
            if index == 0 { waitFor("video.play") }
            waitFor("viewer.edit").tap()
            waitFor("editor.revert").tap()
            waitFor("editor.done").tap()
            XCTAssertTrue(element("editor.done").waitForNonExistence(timeout: 20))
            waitFor("viewer.close").tap()
            XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 8))
        }
    }

    /// GIFs and videos are marked in the grid, where they stand still; in the viewer they move. The menu
    /// of the order also chooses the kinds that are shown.
    @MainActor
    func testVideosAndGIFs() {
        launch(dark: false, arguments: ["-uiTestMedia"])
        openFolder("動画とGIF")
        // The last one brought in comes first: three videos, two GIFs, two pictures.
        waitFor("photo.6", timeout: 60)
        snap("light-53-media-grid", settle: 2)

        waitFor("photo.4").tap()
        waitFor("viewer.close")
        Thread.sleep(forTimeInterval: 1)
        let frame = XCUIScreen.main.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNotEqual(XCUIScreen.main.screenshot().pngRepresentation, frame, "a GIF moves")
        XCTAssertFalse(element("video.play").exists)
        snap("light-54-gif", settle: 0)

        app.swipeRight()
        app.swipeRight()
        let time = waitFor("video.time")
        let play = waitFor("video.play")
        waitForChange(of: time, from: "0:00", timeout: 15)
        XCTAssertEqual(play.label, "一時停止", "a video starts by itself")
        snap("light-55-video", settle: 0)
        play.tap()
        XCTAssertEqual(play.label, "再生")
        let stopped = time.label
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(time.label, stopped, "it stands still")
        play.tap()
        waitForEnd(of: play)
        XCTAssertEqual(time.label, "0:05")
        // At the end the thumb is all the way to the right; it is dragged back from there. (`adjust` does
        // not know where the thumb is: the value of this slider is a time.)
        let position = waitFor("video.position")
        position.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: position.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)))
        XCTAssertTrue(["0:01", "0:02"].contains(time.label), "dragged to \(time.label)")
        XCTAssertEqual(play.label, "再生", "it still stands")
        snap("light-56-video-paused", settle: 0.5)
        let sound = waitFor("video.sound")
        XCTAssertEqual(sound.label, "音を出す", "videos are silent at first")
        sound.tap()
        XCTAssertEqual(sound.label, "消音")
        sound.tap()
        play.tap()
        waitForEnd(of: play)

        // The next ones: lying and without sound (it goes round), and held upright while it was recorded.
        app.swipeRight()
        snap("light-57-video-wide", settle: 1)
        XCTAssertFalse(waitFor("video.sound").isEnabled, "there is nothing to hear")
        app.swipeRight()
        XCTAssertEqual(waitFor("video.play").label, "一時停止")
        snap("light-58-video-turned", settle: 1)
        waitFor("viewer.play").tap()
        waitFor("slideshow.view")
        snap("light-59-slideshow-video", settle: 1.5)
        swipeDownToEnd(element("slideshow.view"))
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 4))
        snap("light-60-media-grid-after-viewer", settle: 0.5)

        // Only the videos and GIFs, then nothing, then all again.
        waitFor("grid.sort").tap()
        XCTAssertTrue(app.buttons["動画・GIF"].firstMatch.waitForExistence(timeout: 3))
        snap("light-61-kinds-menu", settle: 0.5)
        app.buttons["画像"].firstMatch.tap()
        XCTAssertTrue(element("photo.5").waitForNonExistence(timeout: 5), "the pictures are left out")
        waitFor("photo.4")
        waitFor("grid.sort").tap()
        app.buttons["動画・GIF"].firstMatch.tap()
        let showAll = waitFor("grid.showAll")
        snap("light-62-no-kinds", settle: 0.5)
        showAll.tap()
        waitFor("photo.6")
    }

    /// The play button of a video that plays to its end offers to play it again.
    @MainActor
    private func waitForEnd(of play: XCUIElement, line: UInt = #line) {
        let ended = expectation(for: NSPredicate(format: "label == '再生'"), evaluatedWith: play)
        XCTAssertEqual(XCTWaiter().wait(for: [ended], timeout: 15), .completed, "it stops at its end", line: line)
    }

    /// Videos come in from the share sheet and from the photo picker. The share sheet of a video in Library
    /// leads to both: it offers Library's own share extension, and saving to the Photos app.
    @MainActor
    func testVideosComeIn() {
        launch(dark: false, arguments: ["-uiTestMedia"])
        openFolder("動画とGIF")
        waitFor("photo.6", timeout: 60)
        waitFor("photo.0").tap()

        // The extension keeps it for Library, which takes it in when it comes to the front.
        waitFor("viewer.export").tap()
        let library = libraryEntry(in: app)
        XCTAssertTrue(library.waitForExistence(timeout: 20), "videos can be shared to Library")
        library.tap()
        XCTAssertTrue(library.waitForNonExistence(timeout: 30), "the extension ends by itself")
        XCUIDevice.shared.press(.home)
        app.activate()

        waitFor("viewer.export").tap()
        let save = app.cells["ビデオを保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        save.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        XCTAssertTrue(save.waitForNonExistence(timeout: 20))
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 5))
        app.buttons["BackButton"].firstMatch.tap()

        let unsorted = waitFor("folder.未分類")
        for _ in 0..<3 where !unsorted.isHittable { element("home.scroll").swipeDown() }
        XCTAssertEqual(unsorted.label, "未分類、4枚", "the shared video is there")
        unsorted.tap()
        XCTAssertTrue(waitFor("photo.0").label.hasPrefix("動画"), "photo.0 is \(element("photo.0").label)")

        waitFor("grid.import").tap()
        // The newest comes first. What the picker shows says it cannot be tapped, but its place can.
        let video = app.images.matching(NSPredicate(format: "label BEGINSWITH 'ビデオ'")).firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 60), "videos are offered")
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        snap("light-75-picker", settle: 1)
        app.buttons["完了"].firstMatch.tap()
        waitFor("photo.4", timeout: 30)
        XCTAssertTrue(waitFor("photo.0").label.hasPrefix("動画"), "photo.0 is \(element("photo.0").label)")
        waitFor("photo.0").tap()
        waitForChange(of: waitFor("video.time"), from: "0:00", timeout: 15)
        snap("light-76-video-came-in", settle: 0)
    }

    /// iOS can show the app name instead of the extension name. The back button also says "Library".
    @MainActor
    private func libraryEntry(in other: XCUIApplication) -> XCUIElement {
        let entry = NSPredicate(format: "identifier IN {'shareCell', 'cellTitleLabel'} AND label IN {'Library', '“Library”に保存', 'Save to Library'}")
        return other.descendants(matching: .any).matching(entry).firstMatch
    }

    /// Live test, opt in with [test-x]. The public posts contain a video alongside
    /// a photo and a silent looping MP4 respectively. The host supplies just a URL.
    @MainActor
    func testXPostShareExtension() {
        for (kind, id) in [("video", "1577855540407197696"), ("gif", "1182059967408271361")] {
            launch(dark: false, arguments: ["-uiTestXPost", "https://x.com/i/status/\(id)?s=46"])
            waitFor("debug.sharePost").tap()
            let entry = libraryEntry(in: app)
            XCTAssertTrue(entry.waitForExistence(timeout: 25))
            entry.tap()
            guard entry.waitForNonExistence(timeout: 65) else {
                snap("x-\(kind)-error")
                XCTFail("The share extension did not finish for \(kind)")
                return
            }
            XCUIDevice.shared.press(.home)
            app.activate()
            waitForLabel("未分類、4枚", of: waitFor("folder.未分類"))
            openFolder("未分類")
            let item = waitFor("photo.0")
            XCTAssertTrue(item.label.hasPrefix("動画"), item.label)
            item.tap()
            waitForChange(of: waitFor("video.time"), from: "0:00", timeout: 20)
            snap("x-\(kind)-playing", settle: 0)
            app.terminate()
        }
    }

    /// Safari shares a picture as its address, and one that is a link as the page it leads to: the picture comes from there.
    @MainActor
    func testPicturesComeInFromSafari() throws {
        func picture(_ color: UIColor) -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).jpegData(withCompressionQuality: 0.9) { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            }
        }
        let site = try PictureSite(pages: [
            "/": ("text/html", Data("""
                <!doctype html><html><head><meta name="viewport" content="width=device-width"><title>Pictures</title></head><body>
                <p><img src="/red.jpg" alt="picture" width="300"></p><p><a href="/post"><img src="/gray.jpg" alt="link" width="300"></a></p>
                <button onclick="navigator.share({url: document.images[0].src})">Send picture</button>
                <button onclick="navigator.share({url: document.links[0].href})">Send link</button>
                </body></html>
                """.utf8)),
            "/post": ("text/html", Data("<!doctype html><meta property='og:image' content='/blue.jpg'><p>Post</p>".utf8)),
            "/red.jpg": ("image/jpeg", picture(.red)),
            "/gray.jpg": ("image/jpeg", picture(.gray)),
            "/blue.jpg": ("image/jpeg", picture(.blue)),
        ])
        defer { site.close() }
        launch(dark: false)
        waitFor("home.settings")

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        // The first time it is opened, Safari shows its start page instead.
        let first = safari.images["picture"].firstMatch
        for _ in 0..<4 {
            XCUIDevice.shared.system.open(site.address(of: "/"))
            if first.waitForExistence(timeout: 10) { break }
        }
        // Safari's first-run tip can take the first long press for itself.
        let closeTip = safari.otherElements["TipView"].buttons["xmark.circle.fill"].firstMatch
        if closeTip.waitForExistence(timeout: 4) { closeTip.tap() }
        for name in ["picture", "link"] {
            let image = safari.images[name].firstMatch
            XCTAssertTrue(image.waitForExistence(timeout: 10), "Safari shows \(name)")
            // A press on the WebKit element itself selected the text above the picture on iOS 26 and 27.
            let frame = image.frame
            safari.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).press(forDuration: 1.3)
            snap("light-127-safari-\(name)-menu", settle: 0.5)
            let share = safari.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share' OR label BEGINSWITH '共有'")).firstMatch
            if share.waitForExistence(timeout: 5) {
                share.tap()
            } else {
                // Some simulators only select the image. Share the same URL from the page in Safari.
                if closeTip.exists { closeTip.tap() }
                safari.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.65)).tap()
                let send = safari.buttons["Send \(name)"].firstMatch
                XCTAssertTrue(send.waitForExistence(timeout: 5))
                send.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            let library = libraryEntry(in: safari)
            let available = library.waitForExistence(timeout: 20)
            snap("light-128-safari-\(name)-sheet")
            XCTAssertTrue(available, "Library is there for \(name)")
            library.tap()
            snap("light-129-safari-\(name)-saved", settle: 0.5)
            XCTAssertTrue(library.waitForNonExistence(timeout: 30), "it ends by itself")
            Thread.sleep(forTimeInterval: 2)
        }

        app.activate()
        waitForLabel("未分類、5枚", of: waitFor("folder.未分類"))
        openFolder("未分類")
        waitFor("photo.1")
        snap("light-130-from-safari")
        // The newest comes first: that of the page, not the small one that led there.
        XCTAssertEqual(try color(of: "photo.0"), [0, 0, 1])
        XCTAssertEqual(try color(of: "photo.1"), [1, 0, 0])
    }

    /// Red, green and blue in the middle of something on the screen, each 0 or 1.
    @MainActor
    private func color(of identifier: String) throws -> [Int] {
        let picture = try XCTUnwrap(waitFor(identifier).screenshot().image.cgImage)
        let middle = try XCTUnwrap(picture.cropping(to: CGRect(x: picture.width / 2, y: picture.height / 2, width: 1, height: 1)))
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(middle, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel.prefix(3).map { $0 > 127 ? 1 : 0 }
    }

    /// From a page of the settings back to the home screen.
    @MainActor
    private func leaveSettings() {
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("settings.done").tap()
    }

    @MainActor
    private func waitForLabel(_ label: String, of target: XCUIElement, timeout: TimeInterval = 20,
                              file: StaticString = #filePath, line: UInt = #line) {
        let changed = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: target)
        let result = XCTWaiter().wait(for: [changed], timeout: timeout)
        XCTAssertEqual(result, .completed, "it is “\(target.label)”, not “\(label)”", file: file, line: line)
    }

    /// The Photos app: once Library may read all of it, everything in it is a folder, and so are the favourites
    /// and the albums that are turned on. They follow the Photos app, and nothing is changed there.
    @MainActor
    func testPhotosApp() {
        XCUIApplication().resetAuthorizationStatus(for: .photos)
        launch(dark: false, arguments: ["-uiTestDevicePhotos"])
        waitFor("home.settings", timeout: 20)
        XCTAssertFalse(element("folder.写真").exists, "not before Library is allowed to")
        waitFor("home.settings").tap()
        waitFor("settings.done")
        reveal("settings.device", label: "写真").tap()
        let access = waitFor("device.allow")
        snap("light-87-device-access", settle: 0.5)
        access.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 60), "iOS asks for access")
        allow.tap()
        // While the question still moves in, it takes no answer.
        if !allow.waitForNonExistence(timeout: 5) { allow.tap() }
        XCTAssertEqual(waitFor("device.all", timeout: 60).value as? String, "1", "everything is shown from the start")
        waitFor("device.album.旅のアルバム", timeout: 60)
        flip("device.favorites")
        flip("device.album.旅のアルバム")
        snap("light-88-device-folders", settle: 0.5)
        leaveSettings()

        waitForLabel("旅のアルバム、6枚", of: waitFor("folder.旅のアルバム"))
        waitForLabel("お気に入り、1枚", of: waitFor("folder.お気に入り"))
        // The six that were just added are among everything; the simulator came with six of its own.
        let everything = waitFor("folder.写真")
        var all = 0
        for _ in 0..<60 {
            all = Int(everything.label.filter(\.isNumber)) ?? 0
            if all >= 12 { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertGreaterThanOrEqual(all, 12, everything.label)
        snap("light-89-home-device", settle: 0.5)
        openFolder("旅のアルバム")
        waitFor("photo.5")
        XCTAssertFalse(element("grid.import").exists, "nothing is brought in here")
        snap("light-90-device-album", settle: 1)

        // The video, the GIF, and the last picture, which is then hidden.
        XCTAssertTrue(waitFor("photo.0").label.hasPrefix("動画"), "photo.0 is \(element("photo.0").label)")
        waitFor("photo.0").tap()
        waitForChange(of: waitFor("video.time"), from: "0:00", timeout: 20)
        XCTAssertFalse(element("viewer.delete").exists)
        XCTAssertFalse(element("viewer.edit").exists, "it is not stored here")
        snap("light-91-device-video", settle: 0)
        app.swipeLeft()
        if !element("video.time").waitForNonExistence(timeout: 5) { app.swipeLeft() }
        XCTAssertTrue(element("video.time").waitForNonExistence(timeout: 5), "the GIF is next")
        Thread.sleep(forTimeInterval: 1.5)
        let frame = XCUIScreen.main.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNotEqual(XCUIScreen.main.screenshot().pngRepresentation, frame, "it moves")
        app.swipeLeft()
        snap("light-92-device-picture", settle: 1.5)
        waitFor("viewer.hide").tap()
        Thread.sleep(forTimeInterval: 1)
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("photo.5").waitForNonExistence(timeout: 5), "one of the six is hidden")
        waitFor("grid.update").tap()
        waitFor("photo.5", timeout: 20)

        // Several at once, and one with a long press.
        waitFor("grid.select").tap()
        waitFor("photo.0").tap()
        waitFor("photo.1").tap()
        XCTAssertFalse(element("grid.delete").exists)
        snap("light-92b-device-selection", settle: 0.5)
        waitFor("grid.hide").tap()
        XCTAssertTrue(element("photo.4").waitForNonExistence(timeout: 5), "two of the six are hidden")
        waitFor("photo.0").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["非表示"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["削除"].exists)
        snap("light-92c-device-menu", settle: 0.5)
        tapInMenu("非表示")
        XCTAssertTrue(element("photo.3").waitForNonExistence(timeout: 5), "three of the six are hidden")
        app.buttons["BackButton"].firstMatch.tap()

        // The home screen: "更新" in the folder's menu, which offers no renaming or deleting.
        waitForLabel("旅のアルバム、3枚", of: waitFor("folder.旅のアルバム"))
        waitFor("folder.旅のアルバム").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["更新"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["削除"].exists)
        snap("light-92d-device-folder-menu", settle: 0.5)
        tapInMenu("更新")
        waitForLabel("旅のアルバム、6枚", of: waitFor("folder.旅のアルバム"))

        // Moved into a folder of Library, it is stored there and shown only there.
        openFolder("旅のアルバム")
        waitFor("photo.5")
        waitFor("grid.select").tap()
        waitFor("photo.3").tap()
        app.buttons["フォルダへ移動"].firstMatch.tap()
        let target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '猫、'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        // The photos themselves are called "写真、" and their date.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label MATCHES '写真、[0-9]+枚'")).firstMatch.exists)
        target.tap()
        XCTAssertTrue(element("photo.5").waitForNonExistence(timeout: 20), "it is stored in Library")
        app.buttons["BackButton"].firstMatch.tap()
        waitForLabel("写真、\(all - 1)枚", of: waitFor("folder.写真"))

        // Deleted there, it is shown here again: it never left the Photos app.
        openFolder("猫")
        waitFor("photo.9")
        warmUpDragging()
        waitFor("photo.0").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["削除"].firstMatch.waitForExistence(timeout: 5))
        tapInMenu("削除")
        let delete = app.buttons["写真を削除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(element("photo.9").waitForNonExistence(timeout: 5))
        app.buttons["BackButton"].firstMatch.tap()
        waitForLabel("旅のアルバム、6枚", of: waitFor("folder.旅のアルバム"))

        // The next start shows everything by itself. Turned off, it is gone.
        launch(dark: true, arguments: ["-uiTestDevicePhotos"])
        openFolder("写真")
        waitFor("photo.5", timeout: 30)
        snap("dark-93-device-everything", settle: 1.5)
        waitFor("grid.reader").tap()
        waitFor("reader.photo.0")
        snap("dark-94-device-reader", settle: 1.5)
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("photo.0")
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("home.settings").tap()
        waitFor("settings.done")
        reveal("settings.device", label: "写真").tap()
        flip("device.all")
        leaveSettings()
        XCTAssertTrue(element("folder.写真").waitForNonExistence(timeout: 5))
    }

    // MARK: - Passcode lock (1.2.0)

    @MainActor
    private func typePasscode(_ code: String) {
        for digit in code { waitFor("passcode.key.\(digit)", timeout: 5).tap() }
    }

    /// Library goes out of sight and comes back.
    @MainActor
    private func leaveAndReturn() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
    }

    /// The passcode: set in Settings, asked for over everything when Library comes back and when it is opened, and
    /// after five wrong ones not taken for a while.
    @MainActor
    func testPasscodeLock() throws {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        reveal("settings.lock", label: "パスコードロック").tap()
        waitFor("lock.turnOn")
        snap("light-95-lock-off", settle: 0.5)
        element("lock.turnOn").tap()
        waitForLabel("新しいパスコードを入力", of: waitFor("passcode.title"))
        XCTAssertEqual(waitFor("passcode.dots").value as? String, "0 / 4")
        snap("light-96-passcode-new")
        waitFor("passcode.options").tap()
        tapInMenu("6桁の数字コード")
        let six = expectation(for: NSPredicate(format: "value == '0 / 6'"), evaluatedWith: element("passcode.dots"))
        XCTAssertEqual(XCTWaiter().wait(for: [six], timeout: 5), .completed)
        typePasscode("123456")
        waitForLabel("新しいパスコードを確認", of: element("passcode.title"))
        typePasscode("123450")
        waitForLabel("新しいパスコードを入力", of: element("passcode.title"))
        waitForLabel("パスコードが一致しませんでした。もう一度お試しください。", of: element("passcode.message"))
        typePasscode("12")
        waitFor("passcode.delete").tap()
        XCTAssertEqual(element("passcode.dots").value as? String, "1 / 6")
        snap("light-97-passcode-mismatch", settle: 0.5)
        typePasscode("23456")
        waitForLabel("新しいパスコードを確認", of: element("passcode.title"))
        typePasscode("123456")
        let change = waitFor("lock.change")
        XCTAssertEqual(waitFor("lock.hides").value as? String, "1", "with a passcode Library is always hidden")
        XCTAssertFalse(element("lock.hides").isEnabled)
        snap("light-98-lock-on")

        // In the app switcher only the lock is seen, straight from Library and later; back again, it is over the settings.
        for start in ["Library", "the home screen"] {
            XCTAssertTrue(try isCoveredInAppSwitcher(), "from \(start)")
            snap(start == "Library" ? "light-99-app-switcher" : "light-99b-app-switcher-later")
            leaveAppSwitcher()
        }
        app.activate()
        waitForLabel("パスコードを入力", of: waitFor("passcode.title"))
        XCTAssertFalse(change.isHittable, "the settings are behind the lock")
        snap("light-100-locked")
        XCTAssertGreaterThan(try brightness(of: CGRect(x: 0.03, y: 0.15, width: 0.16, height: 0.12)), 0.85)
        typePasscode("000000")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(element("passcode.dots").value as? String, "0 / 6", "a wrong passcode is emptied")
        XCUIDevice.shared.orientation = .landscapeLeft
        snap("light-101-locked-landscape", settle: 1.5)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1)
        typePasscode("123456")
        XCTAssertTrue(element("lock.screen").waitForNonExistence(timeout: 5), "it is unlocked")
        XCTAssertTrue(change.isHittable)
        XCTAssertTrue(try isCoveredInAppSwitcher(), "after the passcode")
        snap("light-100b-app-switcher-after-passcode")

        // Opened anew, without the start that sets everything back.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-uiTestSeed" }
        app.launch()
        waitFor("passcode.dots")
        for _ in 0..<5 {
            typePasscode("111111")
            Thread.sleep(forTimeInterval: 0.8)
        }
        waitForLabel("Library は使用できません", of: element("passcode.title"))
        waitForLabel("1分後にやり直してください", of: element("passcode.message"))
        XCTAssertFalse(element("passcode.key.1").exists)
        snap("light-102-lock-waits", settle: 0.5)
    }

    /// Without a passcode the cover waits for the trip home, and fades out on return.
    @MainActor
    func testHiddenInBackground() throws {
        launch(dark: false)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        reveal("settings.lock", label: "パスコードロック").tap()
        let passcode = waitFor("lock.turnOn")
        XCTAssertFalse(try isCoveredInAppSwitcher(), "it is off at first")
        snap("light-120-app-switcher-not-hidden", settle: 0)
        leaveAppSwitcher()
        app.activate()
        waitFor("lock.hides")
        flip("lock.hides")
        snap("light-121-hidden-in-background", settle: 0.5)

        XCTAssertFalse(try isCoveredInAppSwitcher(), "still deciding whether to leave Library")
        snap("light-122-app-switcher-visible", settle: 0)
        leaveAppSwitcher()
        XCTAssertTrue(try isCoveredInAppSwitcher(), "hidden after returning home")
        snap("light-122b-app-switcher-hidden-later", settle: 0)
        leaveAppSwitcher()
        app.activate()
        XCTAssertTrue(element("lock.cover").waitForNonExistence(timeout: 5))
        XCTAssertFalse(element("lock.screen").exists, "there is nothing to open")
        XCTAssertTrue(passcode.isHittable, "it goes on where it was")
        snap("light-123-in-front-again")
    }

    /// Goes to the home screen. From the app switcher the first press may lead back to Library, which was only covered.
    @MainActor
    private func leaveAppSwitcher() {
        for _ in 0..<2 where app.state == .runningForeground {
            XCUIDevice.shared.press(.home)
            if app.wait(for: .runningBackground, timeout: 6) { return }
        }
        // On the first exit the simulator can stop for 50 seconds, then deliver the presses together (CI, 2026-12-26).
        // Let Library finish going into the background before bringing it back.
        if app.state == .runningForeground {
            _ = app.wait(for: .runningBackgroundSuspended, timeout: 60)
        }
        let state = app.state
        XCTAssertTrue(state == .runningBackground || state == .runningBackgroundSuspended, "it is out of sight: \(state)")
    }

    /// Opens the app switcher from the settings and waits for their white page to be covered. The simulator takes up to
    /// 2 seconds for its first swipe (CI, 2026-12-22), and shows Library as it was until then.
    @MainActor
    private func isCoveredInAppSwitcher() throws -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
            .press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)),
                   withVelocity: .slow, thenHoldForDuration: 1.2)
        for _ in 0..<12 {
            if try brightness(of: CGRect(x: 0.35, y: 0.5, width: 0.3, height: 0.2)) < 0.5 { return true }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return false
    }

    /// Face ID in the simulator: the system in it takes these as the menu Features › Face ID of the Simulator app.
    private enum SimulatedFaceID {
        static func enroll() {
            var token: Int32 = 0
            _ = notifyRegisterCheck("com.apple.BiometricKit.enrollmentChanged", &token)
            _ = notifySetState(token, 1)
            _ = notifyPost("com.apple.BiometricKit.enrollmentChanged")
        }

        static func show(_ isRightFace: Bool) {
            _ = notifyPost("com.apple.BiometricKit_Sim.pearl." + (isRightFace ? "match" : "nomatch"))
        }
    }

    /// Face ID unlocks Library by itself; when it does not know the face, there is the passcode.
    @MainActor
    func testFaceID() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        SimulatedFaceID.enroll()
        launch(dark: true)
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        reveal("settings.lock", label: "パスコードロック").tap()
        waitFor("lock.turnOn").tap()
        XCTAssertEqual(waitFor("passcode.dots").value as? String, "0 / 4")
        snap("dark-103-passcode-new")
        typePasscode("2580")
        waitForLabel("新しいパスコードを確認", of: element("passcode.title"))
        typePasscode("2580")

        // On from the tap, while Face ID is still being asked. Once in some 60 runs it stayed off (CI, 2026-12-22), as if
        // the simulator had lost the tap: it is then tapped once more, unless Library says why.
        let toggle = waitFor("lock.biometrics")
        let turnsOn = NSPredicate(format: "value == '1'")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        if XCTWaiter().wait(for: [expectation(for: turnsOn, evaluatedWith: toggle)], timeout: 5) != .completed {
            XCTAssertFalse(app.alerts.firstMatch.exists, "Face ID can be used")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow' OR label == 'OK'")).firstMatch
        if allow.waitForExistence(timeout: 10) {
            snap("dark-104-face-id-access", settle: 0.3)
            allow.tap()
        }
        Thread.sleep(forTimeInterval: 1.5)
        SimulatedFaceID.show(true)
        let isOn = expectation(for: turnsOn, evaluatedWith: toggle)
        XCTAssertEqual(XCTWaiter().wait(for: [isOn], timeout: 10), .completed, "Face ID is on")
        snap("dark-105-lock-with-face-id", settle: 0.5)

        leaveAndReturn()
        waitFor("lock.screen")
        // The padlock is already there while the simulator is still starting Face ID. An earlier match is lost.
        let face = springboard.staticTexts["Face ID"].firstMatch
        _ = face.waitForExistence(timeout: 15)
        snap("dark-106-face-id", settle: 0.5)
        SimulatedFaceID.show(true)
        XCTAssertTrue(element("lock.screen").waitForNonExistence(timeout: 10), "the face is enough")

        leaveAndReturn()
        waitFor("lock.screen")
        _ = face.waitForExistence(timeout: 15)
        SimulatedFaceID.show(false)
        let passcode = springboard.buttons["パスコードを入力"].firstMatch
        if passcode.waitForExistence(timeout: 5) { passcode.tap() } else { springboard.buttons["Cancel"].firstMatch.tap() }
        waitFor("passcode.dots")
        XCTAssertTrue(element("passcode.biometrics").exists, "Face ID can be tried again")
        snap("dark-107-after-face-id")
        XCTAssertLessThan(try brightness(of: CGRect(x: 0.03, y: 0.15, width: 0.16, height: 0.12)), 0.10)
        typePasscode("2580")
        XCTAssertTrue(element("lock.screen").waitForNonExistence(timeout: 5))

        // Turned off again.
        waitFor("lock.turnOff").tap()
        typePasscode("2580")
        waitFor("lock.turnOn")
        leaveAndReturn()
        waitFor("lock.turnOn")
        XCTAssertFalse(element("lock.screen").exists)
    }

    /// Buys Library Pro on its page. What stands in for the App Store (`PretendShop`) asks first.
    @MainActor
    private func buyPro(snapped name: String? = nil) {
        waitForLabel("¥500で購入（買い切り）", of: waitFor("pro.buy"))
        waitFor("pro.buy").tap()
        let buy = app.alerts.buttons["購入"].firstMatch
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
        if let name { snap(name, settle: 0.5) }
        buy.tap()
        waitFor("pro.owned")
    }

    /// Waits for an alert, and closes it.
    @MainActor
    private func closeAlert(_ title: String, snapped name: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts[title]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "“\(title)” did not appear", file: file, line: line)
        snap(name, settle: 0.5)
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    /// The free version: its banner, the photos it keeps, and Library Pro, which is bought from a stand-in for the
    /// App Store. It is full with the sample photos.
    @MainActor
    func testFreeVersion() {
        launch(dark: false, arguments: ["-uiTestFree"])
        let banner = waitFor("banner")
        waitFor("folder.旅行")
        snap("light-108-free-home")
        openFolder("旅行")
        waitFor("grid.import")
        XCTAssertTrue(banner.isHittable, "the photos have the banner, too")
        snap("light-109-free-grid")

        // Only those two have it.
        waitFor("photo.3").tap()
        waitFor("viewer.close")
        XCTAssertFalse(banner.exists && banner.isHittable, "no banner over a photo")
        snap("light-110-free-viewer")
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("viewer.close").waitForNonExistence(timeout: 5))
        waitFor("grid.reader").tap()
        waitFor("reader.sort")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 3), "no banner in the vertical scroll")
        snap("light-111-free-reader")
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("banner")

        // It is full. The way out is Library Pro.
        waitFor("grid.import").tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertEqual(alert.label, "無料版で保存できるのは38枚までです")
        snap("light-112-free-full")
        alert.buttons["Library Pro を見る"].tap()
        waitForLabel("¥500で購入（買い切り）", of: waitFor("pro.buy"))
        snap("light-113-pro")
        waitFor("pro.restore").tap()
        closeAlert("購入を復元できませんでした", snapped: "light-113b-nothing-to-restore")
        waitFor("pro.close").tap()
        XCTAssertTrue(element("pro.close").waitForNonExistence(timeout: 5))

        // The banner leads there, too. Bought, there is no banner and no limit.
        waitFor("banner").tap()
        buyPro(snapped: "light-113c-pretend-purchase")
        snap("light-114-pro-owned")
        waitFor("pro.close").tap()
        XCTAssertTrue(element("pro.close").waitForNonExistence(timeout: 5))
        XCTAssertFalse(banner.exists)
        waitFor("grid.import").tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN {'キャンセル', '閉じる', 'Cancel', 'Close'}")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 60), "photos can be picked")
        snap("light-115-pro-picker", settle: 3)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("home.settings").tap()
        XCTAssertTrue(waitFor("settings.pro").label.contains("購入済み"), waitFor("settings.pro").label)
        snap("light-116-pro-settings")

        // Dark, and bought in the settings.
        launch(dark: true, arguments: ["-uiTestFree"])
        waitFor("banner")
        waitFor("folder.旅行")
        snap("dark-117-free-home")
        waitFor("home.settings").tap()
        waitFor("settings.pro").tap()
        waitForLabel("¥500で購入（買い切り）", of: waitFor("pro.buy"))
        snap("dark-118-pro")
        XCUIDevice.shared.orientation = .landscapeLeft
        snap("dark-119-pro-landscape", settle: 2)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1)
        buyPro()
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("settings.done").tap()
        XCTAssertTrue(element("banner").waitForNonExistence(timeout: 5))
    }
}

// Darwin notifications (notify.h), which Swift has no module for.
@_silgen_name("notify_post") private func notifyPost(_ name: UnsafePointer<CChar>) -> UInt32
@_silgen_name("notify_register_check") private func notifyRegisterCheck(_ name: UnsafePointer<CChar>, _ token: UnsafeMutablePointer<Int32>) -> UInt32
@_silgen_name("notify_set_state") private func notifySetState(_ token: Int32, _ state: UInt64) -> UInt32
