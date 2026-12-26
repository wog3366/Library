import XCTest

/// Not for main: what cannot be seen in single pictures, and what other apps do.
final class DiagTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }

    private func mark(_ what: String) { print("FILM \(Date().timeIntervalSince1970) \(what)") }

    private func say(_ what: String) { print("SAY \(String(format: "%.3f", Date().timeIntervalSince1970)) \(what)") }

    @MainActor
    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func write(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A picture of the screen, and everything in `other` that has a name.
    @MainActor
    private func list(_ name: String, in other: XCUIApplication) {
        snap(name)
        guard let tree = try? other.snapshot() else { return say("\(name): no tree") }
        var lines: [String] = []
        func walk(_ item: XCUIElementSnapshot, _ depth: Int) {
            if !item.label.isEmpty || !item.identifier.isEmpty {
                lines.append(String(repeating: " ", count: depth) + "\(item.elementType.rawValue) id '\(item.identifier)' label '\(item.label)' \(item.frame)")
            }
            item.children.forEach { walk($0, depth + 1) }
        }
        walk(tree, 0)
        write("tree-\(name).txt", lines.joined(separator: "\n"))
        say("\(name): \(lines.count) things")
    }

    @MainActor
    private func launch(_ arguments: [String] = []) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-uiTestSeed", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + arguments
        app.launch()
        XCTAssertTrue(element("folder.旅行").waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func brightness(of part: CGRect) -> CGFloat {
        guard let screen = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        let (width, height) = (CGFloat(screen.width), CGFloat(screen.height))
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let piece = screen.cropping(to: CGRect(x: part.minX * width, y: part.minY * height,
                                                     width: part.width * width, height: part.height * height)),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.3 * CGFloat(pixel[0]) + 0.59 * CGFloat(pixel[1]) + 0.11 * CGFloat(pixel[2])) / 255
    }

    // MARK: - Sharing

    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    /// An entry of the share sheet. iOS 26 names the cell, iOS 27 only the text in it.
    @MainActor
    private func entry(_ label: String) -> XCUIElement {
        safari.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Brings the row of apps along until `label` is there to be tapped.
    @MainActor
    private func inRow(_ label: String) -> XCUIElement? {
        let cell = entry(label)
        for _ in 0..<3 {
            if cell.exists, cell.isHittable, cell.frame.midX < 370, cell.frame.midX > 20 { return cell }
            let y = cell.exists ? cell.frame.midY / safari.frame.height : 0.72
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
                .press(forDuration: 0.05, thenDragTo: safari.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)))
            Thread.sleep(forTimeInterval: 1.2)
        }
        return cell.exists ? cell : nil
    }

    @MainActor
    private func closeSheet() {
        for label in ["閉じる", "Close"] {
            let button = safari.buttons[label].firstMatch
            if button.exists, button.isHittable { button.tap(); Thread.sleep(forTimeInterval: 1.5); return }
        }
        safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// Opens the share sheet with `open` twice: for the probe, which says what is handed over, and for Library, which saves it.
    @MainActor
    private func lookAtSheet(_ name: String, open: () -> Bool) {
        guard open() else { return say("no share sheet for \(name)") }
        Thread.sleep(forTimeInterval: 3)
        list("sheet-\(name)", in: safari)
        say("RULES \(name): old \(entry("前の規則").exists) new \(entry("“Library”に保存").exists) probe \(entry("Probe").exists)")
        if let probe = inRow("Probe") {
            list("row-\(name)", in: safari)
            probe.tap()
            Thread.sleep(forTimeInterval: 3)
            list("probe-\(name)", in: safari)
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
            Thread.sleep(forTimeInterval: 1.5)
        } else {
            say("no probe for \(name)")
            closeSheet()
        }
        guard open() else { return say("no second share sheet for \(name)") }
        Thread.sleep(forTimeInterval: 2.5)
        guard let cell = inRow("“Library”に保存") else {
            say("no Library for \(name)")
            return closeSheet()
        }
        mark("Library saves \(name)")
        cell.tap()
        for index in 0..<6 { snap("saves-\(name)-\(index)") }
        Thread.sleep(forTimeInterval: 2.5)
        list("saved-\(name)", in: safari)
        // It stays when something went wrong, until it is tapped.
        safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1.5)
    }

    @MainActor
    private func show(_ address: String, until isThere: () -> Bool) {
        for attempt in 0..<4 where !isThere() {
            XCUIDevice.shared.system.open(URL(string: address)!)
            _ = safari.wait(for: .runningForeground, timeout: 30)
            Thread.sleep(forTimeInterval: 4)
            for label in ["あとで設定", "続ける", "あとで", "今はしない"] {
                let button = safari.buttons[label].firstMatch
                if button.exists, button.isHittable { button.tap(); Thread.sleep(forTimeInterval: 1.5) }
            }
            say("attempt \(attempt) \(isThere())")
        }
    }

    @MainActor
    func testShare() {
        launch()
        show("http://localhost:8123/index.html") { safari.images["plain"].firstMatch.exists }
        list("safari-page", in: safari)
        for name in ["plain", "linked", "thumb", "inline"] {
            mark("long press \(name)")
            var isFirst = true
            lookAtSheet(name) {
                let picture = safari.images[name].firstMatch
                guard picture.waitForExistence(timeout: 5) else { return false }
                picture.press(forDuration: 1.3)
                Thread.sleep(forTimeInterval: 1.5)
                if isFirst { list("menu-\(name)", in: safari) }
                isFirst = false
                let share = safari.buttons.matching(NSPredicate(format: "label BEGINSWITH '共有'")).firstMatch
                guard share.waitForExistence(timeout: 3) else {
                    safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                    Thread.sleep(forTimeInterval: 1.5)
                    return false
                }
                share.tap()
                return true
            }
        }

        mark("save to Photos from the menu")
        safari.images["plain"].firstMatch.press(forDuration: 1.3)
        Thread.sleep(forTimeInterval: 1.5)
        let save = safari.buttons.matching(NSPredicate(format: "label CONTAINS '写真'")).firstMatch
        if save.exists {
            say("saves with '\(save.label)'")
            save.tap()
            for index in 0..<8 { snap("photos-saved-\(index)") }
            Thread.sleep(forTimeInterval: 1.5)
            list("photos-saved-later", in: safari)
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
            Thread.sleep(forTimeInterval: 1.5)
        }

        mark("page")
        lookAtSheet("page") { sharePage("page") }
        show("http://localhost:8123/plain.jpg") { !safari.images["plain"].firstMatch.exists }
        mark("picture page")
        lookAtSheet("picture") { sharePage("picture") }

        mark("Library again")
        app.activate()
        Thread.sleep(forTimeInterval: 4)
        list("library-after", in: app)
        element("folder.未分類").tap()
        Thread.sleep(forTimeInterval: 3)
        list("library-unsorted", in: app)
        mark("end")
    }

    @MainActor
    private func sharePage(_ name: String) -> Bool {
        let direct = safari.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label == '共有'")).firstMatch
        if direct.exists, direct.isHittable {
            direct.tap()
            return true
        }
        list("bar-\(name)", in: safari)
        let more = safari.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'more' OR label CONTAINS 'その他' OR label CONTAINS 'ページメニュー' OR label CONTAINS 'More'")).firstMatch
        guard more.exists else { return false }
        more.tap()
        Thread.sleep(forTimeInterval: 1.5)
        list("more-\(name)", in: safari)
        let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '共有'")).firstMatch
        guard share.exists else { return false }
        share.tap()
        return true
    }

    /// How iOS words saving a picture to Photos when an app shares it, and what it shows afterwards.
    @MainActor
    func testSaveToPhotos() {
        launch()
        element("folder.旅行").tap()
        XCTAssertTrue(element("photo.0").waitForExistence(timeout: 20))
        element("photo.0").tap()
        XCTAssertTrue(element("viewer.export").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        element("viewer.export").tap()
        Thread.sleep(forTimeInterval: 4)
        list("own-sheet", in: app)
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '保存' AND NOT label CONTAINS 'Library' AND NOT label CONTAINS 'ファイル'")).firstMatch
        guard save.exists else { return say("nothing saves") }
        say("saves with '\(save.label)'")
        mark("save to Photos")
        save.tap()
        for index in 0..<8 { snap("own-saved-\(index)") }
        Thread.sleep(forTimeInterval: 1)
        list("own-saved-later", in: app)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["許可", "OK", "フルアクセスを許可", "写真の追加のみを許可"] {
            let button = springboard.buttons[label].firstMatch
            if button.exists {
                mark("allow")
                button.tap()
                for index in 0..<8 { snap("own-allowed-\(index)") }
                break
            }
        }
        mark("end")
    }

    // MARK: - The cover

    @MainActor
    private func turnOnHiding() {
        element("home.settings").tap()
        XCTAssertTrue(element("settings.done").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        for _ in 0..<5 where !(element("settings.lock").exists && element("settings.lock").isHittable) {
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.85))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)))
        }
        element("settings.lock").tap()
        XCTAssertTrue(element("lock.hides").waitForExistence(timeout: 10))
        element("lock.hides").coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["BackButton"].firstMatch.tap()
        element("settings.done").tap()
    }

    /// Up from the bottom edge as to the app switcher, and rests there. Gives back when the finger leaves.
    private func up(_ fingers: DiagTouches, at time: Double, to height: Double = 470, in duration: Double = 0.25, hold: Double = 0.5) -> Double {
        fingers.finger([[time, 201, 872], [time + duration, 201, height], [time + duration + hold, 201, height]].map { $0.map { NSNumber(value: $0) } })
        return time + duration + hold
    }

    private func tap(_ fingers: DiagTouches, at time: Double) -> Double {
        fingers.finger([[time, 201, 430], [time + 0.05, 201, 430]].map { $0.map { NSNumber(value: $0) } })
        return time + 0.05
    }

    private static let page = CGRect(x: 0.38, y: 0.5, width: 0.24, height: 0.14)

    /// Plays `fingers`, which end in the app switcher, and tells how bright Library is there: dark when it is covered.
    @MainActor
    private func check(_ name: String, _ fingers: DiagTouches) {
        mark(name)
        say("PLAY \(name)")
        if let error = fingers.play() { say("could not play: \(error)") }
        say("PLAYED \(name)")
        var seen: [String] = []
        var isSeen = false
        for _ in 0..<4 {
            let light = brightness(of: Self.page)
            isSeen = light > 0.5
            seen.append(String(format: "%.2f", light))
            Thread.sleep(forTimeInterval: 0.25)
        }
        say("COVER \(isSeen ? "SEEN" : "dark") \(name): \(seen.joined(separator: " ")) state \(app.state.rawValue)")
        if isSeen { snap("seen-\(name.replacingOccurrences(of: " ", with: "-"))") }
        app.activate()
        for _ in 0..<20 where brightness(of: Self.page) < 0.5 { Thread.sleep(forTimeInterval: 0.2) }
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    func testCoverMany() {
        launch()
        turnOnHiding()
        element("folder.旅行").tap()
        XCTAssertTrue(element("photo.0").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        for pass in 1...2 {
            for hold in [0.15, 0.6] {
                let once = DiagTouches()
                _ = up(once, at: 0, hold: hold)
                check("once \(hold) \(pass)", once)
            }
            // Into the app switcher, back with a tap, and up again soon after.
            for wait in [0.1, 0.2, 0.3, 0.4, 0.5, 0.65, 0.8, 1.0, 1.4] {
                let fingers = DiagTouches()
                var time = up(fingers, at: 0)
                time = tap(fingers, at: time + 0.7)
                _ = up(fingers, at: time + wait)
                check("tap \(wait) \(pass)", fingers)
            }
            // Up and down again without letting go, and up again soon after.
            for wait in [0.05, 0.15, 0.25, 0.35, 0.5, 0.7, 0.9, 1.2] {
                let fingers = DiagTouches()
                fingers.finger([[0, 201, 872], [0.2, 201, 470], [0.5, 201, 470], [0.7, 201, 866]].map { $0.map { NSNumber(value: $0) } })
                _ = up(fingers, at: 0.7 + wait)
                check("down \(wait) \(pass)", fingers)
            }
            // The same several times in a row.
            for wait in [0.35, 0.7] {
                let fingers = DiagTouches()
                var time = 0.0
                for _ in 0..<4 {
                    time = tap(fingers, at: up(fingers, at: time, hold: 0.3) + 0.5) + wait
                }
                _ = up(fingers, at: time)
                check("four taps \(wait) \(pass)", fingers)
            }
            for wait in [0.2, 0.5] {
                let fingers = DiagTouches()
                var time = 0.0
                for _ in 0..<4 {
                    fingers.finger([[time, 201, 872], [time + 0.2, 201, 470], [time + 0.4, 201, 470], [time + 0.6, 201, 866]].map { $0.map { NSNumber(value: $0) } })
                    time += 0.6 + wait
                }
                _ = up(fingers, at: time)
                check("four times down \(wait) \(pass)", fingers)
            }
        }
        mark("end")
    }

    /// As a person does it: into the app switcher, back with a tap, and up again, each a gesture of its own.
    @MainActor
    func testCoverByHand() {
        launch()
        turnOnHiding()
        element("folder.旅行").tap()
        XCTAssertTrue(element("photo.0").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        func light() -> String { String(format: "%.2f", brightness(of: Self.page)) }
        for pass in 1...2 {
            for wait in [0.0, 0.3, 0.6, 1.2] {
                mark("by hand \(wait) \(pass)")
                var seen: [String] = []
                for _ in 0..<4 {
                    let there = DiagTouches()
                    _ = up(there, at: 0, hold: 0.35)
                    say("PLAY up")
                    _ = there.play()
                    say("PLAYED up")
                    seen.append("switcher " + light())
                    let back = DiagTouches()
                    _ = tap(back, at: 0)
                    say("PLAY tap")
                    _ = back.play()
                    say("PLAYED tap")
                    Thread.sleep(forTimeInterval: wait)
                }
                Thread.sleep(forTimeInterval: 1.5)
                say("HAND \(wait) \(pass): \(seen.joined(separator: ", ")), at the end \(light()) state \(app.state.rawValue)")
                app.activate()
                Thread.sleep(forTimeInterval: 1.5)
            }
            // Home and back, with the icon.
            mark("home \(pass)")
            for _ in 0..<3 {
                let home = DiagTouches()
                home.finger([[0, 201, 872], [0.12, 201, 420]].map { $0.map { NSNumber(value: $0) } })
                say("PLAY home")
                _ = home.play()
                say("PLAYED home")
                Thread.sleep(forTimeInterval: 1.2)
                say("ACTIVATE")
                app.activate()
                say("ACTIVATED \(light())")
                Thread.sleep(forTimeInterval: 1.2)
            }
        }
        mark("end")
    }

    // MARK: - The vertical scroll

    @MainActor
    func testReaderHitch() {
        launch()
        element("folder.旅行").tap()
        XCTAssertTrue(element("photo.0").waitForExistence(timeout: 20))
        element("grid.reader").tap()
        XCTAssertTrue(element("reader.photo.0").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        // One finger at a time: XCTest leaves out the time between two fingers of one event.
        func drag(_ start: Double, _ end: Double, in duration: Double, rest: Double) {
            let finger = DiagTouches()
            finger.finger([[0, 201, start], [duration, 201, end], [duration + rest, 201, end]].map { $0.map { NSNumber(value: $0) } })
            if let error = finger.play() { say("could not play: \(error)") }
        }
        for pass in 1...3 {
            mark("flicks \(pass)")
            for down in [false, false, true, false, true, false, true, true] {
                say("PLAY flick \(down ? "down" : "up")")
                drag(down ? 360 : 640, down ? 640 : 360, in: 0.12, rest: 0)
                Thread.sleep(forTimeInterval: 1.2)
            }
            mark("slow \(pass)")
            for index in 0..<4 {
                say("PLAY slow")
                drag(index % 2 == 0 ? 650 : 250, index % 2 == 0 ? 250 : 650, in: 1.1, rest: 0.2)
                Thread.sleep(forTimeInterval: 0.8)
            }
        }
        mark("end")
    }
}
