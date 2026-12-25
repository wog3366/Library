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

    /// The share sheet of `other`: what is in it, and what it hands to the probe.
    @MainActor
    private func lookAtSheet(_ name: String, in other: XCUIApplication) {
        Thread.sleep(forTimeInterval: 4)
        list("sheet-\(name)", in: other)
        let probe = other.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Library' AND label CONTAINS '保存'")).firstMatch
        if !probe.exists {
            // Farther along the row of apps.
            let row = other.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.72))
            row.press(forDuration: 0.05, thenDragTo: other.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.72)))
            Thread.sleep(forTimeInterval: 1.5)
            list("sheet-\(name)-row", in: other)
        }
        if probe.exists {
            probe.tap()
            Thread.sleep(forTimeInterval: 5)
            list("probe-\(name)", in: other)
            other.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
            Thread.sleep(forTimeInterval: 2)
        } else {
            say("no probe for \(name)")
            other.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            Thread.sleep(forTimeInterval: 2)
        }
    }

    @MainActor
    func testShare() {
        launch()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8123/index.html")!)
        _ = safari.wait(for: .runningForeground, timeout: 60)
        Thread.sleep(forTimeInterval: 6)
        list("safari-first", in: safari)
        for label in ["続ける", "あとで", "今はしない", "閉じる", "スキップ"] {
            let button = safari.buttons[label].firstMatch
            if button.exists { button.tap(); Thread.sleep(forTimeInterval: 1.5) }
        }
        if !safari.webViews.images["plain"].firstMatch.waitForExistence(timeout: 20) { list("safari-no-image", in: safari) }
        for name in ["plain", "linked", "thumb", "inline"] {
            mark("long press \(name)")
            safari.webViews.images[name].firstMatch.press(forDuration: 1.3)
            Thread.sleep(forTimeInterval: 2)
            list("menu-\(name)", in: safari)
            let share = safari.buttons.matching(NSPredicate(format: "label BEGINSWITH '共有'")).firstMatch
            guard share.waitForExistence(timeout: 3) else {
                say("no share in the menu of \(name)")
                safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            mark("share \(name)")
            share.tap()
            lookAtSheet(name, in: safari)
        }

        mark("save to Photos from the menu")
        safari.webViews.images["plain"].firstMatch.press(forDuration: 1.3)
        Thread.sleep(forTimeInterval: 2)
        let save = safari.buttons.matching(NSPredicate(format: "label CONTAINS '保存'")).firstMatch
        if save.exists {
            say("saves with '\(save.label)'")
            save.tap()
            for index in 0..<8 { snap("saved-\(index)") }
            Thread.sleep(forTimeInterval: 2)
            list("saved-later", in: safari)
        }

        mark("page")
        sharePage("page", of: safari)
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8123/plain.jpg")!)
        Thread.sleep(forTimeInterval: 4)
        mark("picture page")
        sharePage("picture", of: safari)
        mark("end")
    }

    @MainActor
    private func sharePage(_ name: String, of safari: XCUIApplication) {
        list("bar-\(name)", in: safari)
        let direct = safari.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label == '共有'")).firstMatch
        if direct.exists, direct.isHittable {
            direct.tap()
        } else {
            let more = safari.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'more' OR label CONTAINS 'その他' OR label CONTAINS 'ページメニュー' OR label CONTAINS 'More'")).firstMatch
            guard more.exists else { return say("no way to share the page") }
            say("more is '\(more.identifier)' '\(more.label)'")
            more.tap()
            Thread.sleep(forTimeInterval: 2)
            list("more-\(name)", in: safari)
            let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '共有'")).firstMatch
            guard share.exists else { return say("no share in that menu") }
            share.tap()
        }
        lookAtSheet(name, in: safari)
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

    // MARK: - The vertical scroll

    @MainActor
    func testReaderHitch() {
        launch()
        element("folder.旅行").tap()
        XCTAssertTrue(element("photo.0").waitForExistence(timeout: 20))
        element("grid.reader").tap()
        XCTAssertTrue(element("reader.photo.0").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        func flick(_ fingers: DiagTouches, at time: Double, down: Bool) {
            let (start, end) = down ? (360.0, 640.0) : (640.0, 360.0)
            fingers.finger([[time, 201, start], [time + 0.12, 201, end]].map { $0.map { NSNumber(value: $0) } })
        }
        for pass in 1...3 {
            let flicks = DiagTouches()
            for (index, down) in [false, false, true, false, true, false, true, true].enumerated() {
                flick(flicks, at: Double(index) * 1.6, down: down)
            }
            mark("flicks \(pass)")
            say("PLAY flicks \(pass)")
            if let error = flicks.play() { say("could not play: \(error)") }
            Thread.sleep(forTimeInterval: 1.5)
            let slow = DiagTouches()
            for index in 0..<4 {
                let time = Double(index) * 2
                let (start, end) = index % 2 == 0 ? (650.0, 250.0) : (250.0, 650.0)
                slow.finger([[time, 201, start], [time + 1.1, 201, end], [time + 1.3, 201, end]].map { $0.map { NSNumber(value: $0) } })
            }
            mark("slow \(pass)")
            say("PLAY slow \(pass)")
            if let error = slow.play() { say("could not play: \(error)") }
            Thread.sleep(forTimeInterval: 1.5)
        }
        mark("end")
    }
}
