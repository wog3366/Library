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
        waitFor("folder.猫", timeout: 20).tap()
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
        waitFor("folder.猫", timeout: 20).tap()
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
        waitFor("folder.猫", timeout: 20).tap()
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
        waitFor("folder.猫", timeout: 20).tap()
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

    /// Scrolls the settings list until the row is on screen (rows below the screen do not exist yet).
    /// `swipeUp()` on the list did not scroll it (iOS 26), so this drags along the left margin, where
    /// there is no slider or switch. The row is looked up by identifier, or by its label as a button.
    @MainActor
    @discardableResult
    private func reveal(_ identifier: String, label: String) -> XCUIElement {
        let byIdentifier = element(identifier)
        let byLabel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        let list = app.collectionViews.firstMatch
        func found() -> XCUIElement? {
            [byIdentifier, byLabel].first { $0.exists && $0.isHittable }
        }
        var attempts = 0
        while found() == nil, attempts < 5 {
            _ = byIdentifier.waitForExistence(timeout: 1)
            if found() != nil { break }
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.85))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)))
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
        waitFor("folder.旅行", timeout: 20).tap()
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
        waitFor("folder.旅行", timeout: 20).tap()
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
        waitFor("folder.旅行", timeout: 20).tap()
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

        // Like a person: hold, move slowly and rest on the target so the drop lands there. The first
        // drag waits until the menu is fully shown; the second moves after a short press, before the
        // menu (the press that does not wait for it); the third waits for the menu again, which has to
        // work after a short-press drag too. The photo goes there and back, so each has to work.
        let moving = waitFor("photo.0").value as? String
        for (from, to, hold) in [(0, 2, 2.0), (2, 0, 0.4), (0, 2, 2.0)] {
            waitFor("photo.\(from)").press(forDuration: hold, thenDragTo: waitFor("photo.\(to)"),
                                           withVelocity: .slow, thenHoldForDuration: 1.0)
            Thread.sleep(forTimeInterval: 1.5)
            if to == 2 { snap("light-23-custom-drag", settle: 0) }
            attachGridEvents("events-photo-drag-\(from)-\(to)-\(hold)")
            XCTAssertEqual(waitFor("photo.\(to)").value as? String, moving,
                           "a long-press drag moves the photo from \(from) to \(to) "
                               + "(menu still open: \(app.buttons["共有"].exists); events: \(element("debug.grid").label))")
        }
    }

    /// "ランダム" deals a new order each time it is chosen, also when it is already the order, and
    /// "カスタム" then starts from it.
    @MainActor
    func testRandomOrder() {
        launch(dark: false)
        waitFor("folder.猫", timeout: 20).tap()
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

        reveal("settings.appearance", label: "外観モード").tap()
        app.buttons["ダーク"].firstMatch.tap()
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
        waitFor("folder.旅行", timeout: 20).tap()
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
            waitFor("folder.旅行").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: hold, thenDragTo: origin.withOffset(CGVector(dx: target.midX, dy: target.midY)),
                       withVelocity: .slow, thenHoldForDuration: 1.0)
            Thread.sleep(forTimeInterval: 1.5)
            if step == 0 { snap("light-35-folder-drag", settle: 0) }
            attachGridEvents("events-folder-drag-\(step + 1)")
            let menuOpen = app.buttons["名前を変更"].exists
            XCTAssertEqual(waitFor("folder.旅行").frame.midX, target.midX, accuracy: 2,
                           "drag \(step + 1) (press \(hold) s) puts 旅行 in place \(place + 2) "
                               + "(menu still open: \(menuOpen); events: \(element("debug.grid").label))")
            if menuOpen {
                // Closes the menu, so that the next drag starts as usual.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                Thread.sleep(forTimeInterval: 1)
            }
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

    /// "写真だけを表示" hides the bars (the slideshow buttons are in the middle of the bottom bar);
    /// tapping the folder's name, or opening a photo, brings them back.
    @MainActor
    func testGridHidesBars() {
        launch(dark: false)
        waitFor("folder.旅行", timeout: 20).tap()
        waitFor("photo.0")
        let play = waitFor("grid.play")
        let shuffle = waitFor("grid.shuffle")
        XCTAssertEqual((play.frame.minX + shuffle.frame.maxX) / 2, app.frame.midX, accuracy: 12,
                       "the slideshow buttons are in the middle")
        snap("light-47-grid-bars", settle: 0.5)
        waitFor("grid.hideChrome").tap()
        XCTAssertTrue(element("grid.select").waitForNonExistence(timeout: 3), "the bars are hidden")
        XCTAssertFalse(element("grid.play").exists, "the bottom bar too")
        XCTAssertTrue(waitFor("grid.header").exists, "the folder's name stays")
        snap("light-48-grid-photos-only", settle: 0.5)
        waitFor("grid.header").tap()
        XCTAssertTrue(waitFor("grid.select").exists, "tapping the name brings the bars back")

        waitFor("grid.hideChrome").tap()
        XCTAssertTrue(element("grid.select").waitForNonExistence(timeout: 3))
        waitFor("photo.0").tap()
        waitFor("viewer.close").tap()
        XCTAssertTrue(waitFor("grid.select").exists, "the bars are back after a photo was opened")

        // With the bars hidden, scrolling stays scrolling and a swipe to the right goes back: across the
        // photos and from the edge.
        waitFor("grid.hideChrome").tap()
        XCTAssertTrue(element("grid.select").waitForNonExistence(timeout: 3))
        app.swipeUp()
        app.swipeDown()
        XCTAssertFalse(element("home.newFolder").exists, "scrolling does not go back")
        XCTAssertTrue(goesBack { app.swipeRight() }, "swiping across the photos goes back")

        waitFor("folder.旅行").tap()
        waitFor("grid.hideChrome").tap()
        XCTAssertTrue(element("grid.select").waitForNonExistence(timeout: 3))
        XCTAssertTrue(goesBack {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                       withVelocity: .slow, thenHoldForDuration: 0)
        }, "swiping from the edge goes back")
        waitFor("folder.旅行").tap()
        XCTAssertTrue(waitFor("grid.select").exists, "the bars show when the folder is opened again")
        XCTAssertTrue(goesBack { app.swipeRight() }, "with the bars, the swipe is as before")
    }

    /// Whether the swipe leads to the home screen. Tried twice: the simulator now and then drops most of
    /// a swipe's movement, and UIKit then slides the screen back (also with the bars showing).
    @MainActor
    private func goesBack(_ swipe: () -> Void) -> Bool {
        for _ in 0..<2 {
            swipe()
            if element("home.newFolder").waitForExistence(timeout: 3) { return true }
        }
        return false
    }

    /// "未分類" leaves the home screen once it is empty.
    @MainActor
    func testEmptyInboxLeavesHome() {
        launch(dark: false)
        waitFor("folder.未分類", timeout: 20).tap()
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
        waitFor("folder.旅行", timeout: 20).tap()
        warmUpDragging()
        let before = (0..<4).map { waitFor("photo.\($0)").value as? String }
        // Moving soon after the press (before the menu), then from the open menu.
        for hold in [0.5, 2.0] {
            var events: [String] = []
            var isLifted: Bool { events.contains("sys") || events.contains("quick") }
            // The simulator sometimes does not start a drag, however long the finger moves: once more then.
            for _ in 0..<2 where !isLifted {
                waitFor("photo.0").press(forDuration: hold, thenDragTo: waitFor("photo.2"),
                                         withVelocity: .slow, thenHoldForDuration: 1.0)
                Thread.sleep(forTimeInterval: 1.5)
                attachGridEvents("events-drag-without-custom-order-\(hold)")
                events = lastPressEvents()
                let after = (0..<4).map { waitFor("photo.\($0)").value as? String }
                XCTAssertEqual(after, before, "the photo goes back and the order stays")
                if app.buttons["共有"].exists {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                    Thread.sleep(forTimeInterval: 1)
                }
            }
            XCTAssertTrue(isLifted, "holding \(hold) s and moving lifts the photo (events: \(events.joined(separator: " ")))")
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
        waitFor("folder.旅行", timeout: 20).tap()
        waitFor("photo.3").press(forDuration: 1.2)
        let pin = app.buttons["サムネイルに設定"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 3), "the photo menu offers サムネイルに設定")
        pin.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["BackButton"].firstMatch.tap()
        // Back on the home screen, a long press right away finds the folder (its frame is kept).
        Thread.sleep(forTimeInterval: 1)

        waitFor("folder.旅行").press(forDuration: 1.2)
        let release = app.buttons["使用中のサムネイルを解除"].firstMatch
        XCTAssertTrue(release.waitForExistence(timeout: 3), "a pinned thumbnail can be released")
        snap("light-49-folder-thumbnail-menu", settle: 0.5)
        release.tap()
        Thread.sleep(forTimeInterval: 1)

        waitFor("folder.旅行").press(forDuration: 1.2)
        let choose = app.buttons["サムネイル設定"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 3), "the folder menu offers サムネイル設定")
        XCTAssertFalse(app.buttons["使用中のサムネイルを解除"].exists, "nothing is pinned after releasing")
        choose.tap()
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
        waitFor("folder.旅行", timeout: 20).tap()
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

    // MARK: - GIFs, videos and Google (1.1.0)

    /// Opens a folder of the home screen, scrolling to it when it is below the screen.
    @MainActor
    private func openFolder(_ name: String) {
        waitFor("home.settings", timeout: 20)
        let folder = element("folder.\(name)")
        for _ in 0..<3 where !(folder.waitForExistence(timeout: 2) && folder.isHittable) {
            element("home.scroll").swipeUp()
        }
        waitFor("folder.\(name)").tap()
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
        let library = app.cells.matching(NSPredicate(format: "label == 'Library'")).firstMatch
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

    /// Opens Settings › Google and connects the account (`FakeGoogle` answers for Google).
    @MainActor
    private func connectGoogle(prefix: String) {
        waitFor("home.settings", timeout: 20).tap()
        waitFor("settings.done")
        reveal("settings.google", label: "Google").tap()
        let clientID = waitFor("google.clientID")
        XCTAssertFalse(waitFor("google.connect").isEnabled, "there is nothing to connect with yet")
        snap("\(prefix)-63-google-connect")
        clientID.tap()
        clientID.typeText("1-a.apps.googleusercontent.com\n")
        waitFor("google.connect").tap()
        // In a simulator that has just been started this took more than 10 seconds (CI, 2026-12-22).
        waitFor("google.source.google.drive", timeout: 60)
    }

    /// From a page of the settings back to the home screen.
    @MainActor
    private func leaveSettings() {
        app.buttons["BackButton"].firstMatch.tap()
        waitFor("settings.done").tap()
    }

    /// Google Drive: connected in Settings, its folder is on the home screen and its photos are read when
    /// they are shown. They are hidden until the next update, and stored when they are moved.
    @MainActor
    func testGoogleDriveFolder() {
        launch(dark: false)
        connectGoogle(prefix: "light")
        XCTAssertTrue(element("google.source.google.photos").exists && element("google.source.google.starred").exists)
        flip("google.source.google.drive")
        waitFor("google.span").tap()
        XCTAssertTrue(app.buttons["3か月"].firstMatch.waitForExistence(timeout: 3))
        snap("light-64-google-connected", settle: 0.5)
        app.buttons["すべて"].firstMatch.tap()
        leaveSettings()

        snap("light-65-home-google-drive", settle: 1.5)
        openFolder("Googleドライブ")
        waitFor("photo.11", timeout: 20)
        XCTAssertFalse(element("grid.import").exists, "nothing is brought in here")
        snap("light-66-google-drive", settle: 2)

        // A photo, then a video read from Google Drive.
        waitFor("photo.0").tap()
        waitFor("viewer.hide")
        XCTAssertFalse(element("viewer.delete").exists)
        XCTAssertFalse(element("viewer.edit").exists, "it is not stored here")
        snap("light-67-online-photo", settle: 1.5)
        app.swipeLeft()
        // The simulator lost this swipe once (CI, 2026-12-22); of 132 others none, here and in other folders.
        if !element("video.time").waitForExistence(timeout: 5) { app.swipeLeft() }
        waitForChange(of: waitFor("video.time"), from: "0:00", timeout: 20)
        snap("light-68-online-video", settle: 0)
        waitFor("viewer.hide").tap()
        XCTAssertTrue(element("video.time").waitForNonExistence(timeout: 5), "the next photo is shown")
        waitFor("viewer.close").tap()
        XCTAssertTrue(element("photo.11").waitForNonExistence(timeout: 5), "one of the twelve is hidden")

        // Several at once, and one with a long press.
        waitFor("grid.select").tap()
        waitFor("photo.0").tap()
        waitFor("photo.1").tap()
        XCTAssertFalse(element("grid.delete").exists)
        snap("light-69-online-selection", settle: 0.5)
        waitFor("grid.hide").tap()
        XCTAssertTrue(element("photo.9").waitForNonExistence(timeout: 5), "three of the twelve are hidden")
        waitFor("photo.0").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["非表示"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["削除"].exists)
        snap("light-70-online-menu", settle: 0.5)
        tapInMenu("非表示")
        XCTAssertTrue(element("photo.8").waitForNonExistence(timeout: 5), "four of the twelve are hidden")

        waitFor("grid.update").tap()
        waitFor("photo.11", timeout: 20)

        // Moved into a folder of Library, they are stored there and leave this one.
        waitFor("grid.select").tap()
        waitFor("photo.0").tap()
        waitFor("photo.1").tap()
        app.buttons["フォルダへ移動"].firstMatch.tap()
        let target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '猫、'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Googleドライブ、'")).firstMatch.exists)
        let before = target.label
        target.tap()
        XCTAssertTrue(element("photo.11").waitForNonExistence(timeout: 20))
        XCTAssertTrue(element("photo.10").waitForNonExistence(timeout: 20), "both are stored")
        waitFor("photo.9")
        app.buttons["BackButton"].firstMatch.tap()

        // The home screen: "更新" in the folder's menu, which offers no renaming or deleting.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNotEqual(waitFor("folder.猫").label, before, "the folder has them now")
        waitFor("folder.Googleドライブ").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["更新"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["削除"].exists)
        snap("light-71-online-folder-menu", settle: 0.5)
        tapInMenu("更新")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(waitFor("folder.Googleドライブ").label, "Googleドライブ、10枚", "what is stored does not come back")
    }

    /// Google Photos: what is chosen there is shown, and updating chooses anew. Disconnecting removes the folder.
    @MainActor
    func testGooglePhotosFolder() {
        launch(dark: true)
        connectGoogle(prefix: "dark")
        flip("google.source.google.photos")
        snap("dark-72-google-sources", settle: 2)
        leaveSettings()
        openFolder("Googleフォト")
        waitFor("photo.4", timeout: 20)
        snap("dark-73-google-photos", settle: 2)
        waitFor("grid.update").tap()
        XCTAssertTrue(element("photo.3").waitForNonExistence(timeout: 20), "three were chosen this time")
        waitFor("photo.2")
        app.buttons["BackButton"].firstMatch.tap()

        waitFor("home.settings").tap()
        waitFor("settings.done")
        reveal("settings.google", label: "Google").tap()
        waitFor("google.disconnect").tap()
        // The row behind the question has the same name.
        let confirm = app.sheets.buttons["連携を解除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        snap("dark-74-google-disconnect", settle: 0.5)
        confirm.tap()
        waitFor("google.clientID")
        leaveSettings()
        XCTAssertTrue(element("folder.Googleフォト").waitForNonExistence(timeout: 5))
    }
}
