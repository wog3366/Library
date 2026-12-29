import XCTest
@testable import Library

/// The passcode lock, with a keychain, a Face ID and a clock of its own.
@MainActor
final class AppLockTests: XCTestCase {
    private final class FakeBiometrics: Biometrics {
        var name: String? = "Face ID"
        let symbol = "faceid"
        /// The faces that are set up.
        var state: Data? = Data([1])
        var answer = BiometricsAnswer.yes
        /// What happens while it asks.
        var whileAsking: () -> Void = {}
        private(set) var asked = 0

        func ask() async -> BiometricsAnswer {
            asked += 1
            whileAsking()
            return answer
        }
    }

    private let suite = "AppLockTests"
    private var keychain = MemoryStore()
    private var defaults: UserDefaults!
    private var faceID: FakeBiometrics!
    private var time = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        keychain = MemoryStore()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        faceID = FakeBiometrics()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Library, just opened.
    private func open() -> AppLock {
        let lock = AppLock(keychain: keychain, defaults: defaults, biometrics: faceID!, now: { self.time })
        lock.start()
        return lock
    }

    /// Library with the passcode 123456, in use.
    private func openWithPasscode(faceID usesFaceID: Bool = false) async throws -> AppLock {
        let lock = open()
        XCTAssertFalse(lock.isOn)
        XCTAssertFalse(lock.isLocked)
        try lock.setPasscode("123456")
        XCTAssertTrue(lock.isOn)
        XCTAssertFalse(lock.isLocked, "it is locked the next time Library is out of sight")
        if usesFaceID {
            let problem = await lock.setUsesBiometrics(true)
            XCTAssertNil(problem)
            XCTAssertTrue(lock.usesBiometrics)
        }
        return lock
    }

    private func typeWrongPasscodes(_ count: Int, into lock: AppLock) {
        for _ in 0..<count { XCTAssertEqual(lock.unlock(with: "000000"), .wrong) }
    }

    func testAPasscodeOnlyMatchesItself() throws {
        let passcode = try XCTUnwrap(Passcode("012345", rounds: 1000))
        XCTAssertEqual(passcode.length, 6)
        XCTAssertTrue(passcode.matches("012345"))
        for other in ["012346", "12345", "0123450", ""] { XCTAssertFalse(passcode.matches(other), other) }
        XCTAssertNotEqual(passcode, Passcode("012345", rounds: 1000), "the same passcode is kept differently each time")
        let kept = try JSONEncoder().encode(passcode)
        XCTAssertFalse(String(decoding: kept, as: UTF8.self).contains("012345"))
        XCTAssertTrue(try JSONDecoder().decode(Passcode.self, from: kept).matches("012345"))
    }

    func testItLocksWhenLibraryIsOutOfSightAndAtTheStart() async throws {
        let lock = try await openWithPasscode()
        var changes = 0
        lock.onChange = { changes += 1 }
        lock.lock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(lock.asksPasscode, "no keys in the app switcher")
        lock.lock()
        XCTAssertEqual(changes, 1)
        await lock.appeared().value
        XCTAssertTrue(lock.asksPasscode)
        XCTAssertEqual(lock.unlock(with: "123455"), .wrong)
        XCTAssertTrue(lock.isLocked)
        XCTAssertEqual(lock.unlock(with: "123456"), .right)
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(faceID.asked, 0, "Face ID was not turned on")

        let next = open()
        XCTAssertTrue(next.isOn)
        XCTAssertTrue(next.isLocked)
        XCTAssertEqual(next.unlock(with: "123456"), .right)
    }

    func testItIsCoveredWhileSomethingElseIsInFront() async throws {
        let withoutLock = open()
        withoutLock.cover()
        XCTAssertFalse(withoutLock.isCovered)

        let lock = try await openWithPasscode(faceID: true)
        var seen: [String] = []
        lock.onChange = { seen.append(lock.isLocked ? "locked" : lock.isCovered ? "covered" : "open") }
        // The control center, or the app switcher, and back.
        lock.cover(inBackground: false)
        lock.cover()
        await lock.appeared().value
        XCTAssertEqual(seen, ["covered", "open"])
        XCTAssertEqual(faceID.asked, 1, "only when it was turned on: it was not locked")

        lock.cover()
        lock.lock()
        await lock.appeared().value
        XCTAssertEqual(seen, ["covered", "open", "covered", "locked", "locked", "open"])
        XCTAssertEqual(faceID.asked, 2)

        // The lock screen is covered as well.
        lock.lock()
        lock.cover()
        XCTAssertTrue(lock.isCovered)
        await lock.appeared().value
        XCTAssertFalse(lock.isCovered)
        XCTAssertFalse(lock.isLocked)
        seen = []

        // What asks for Face ID is in front as well, and is not a reason to hide what asked for it.
        faceID.whileAsking = { lock.cover() }
        let problem = await lock.setUsesBiometrics(true)
        XCTAssertNil(problem)
        XCTAssertEqual(faceID.asked, 4)
        XCTAssertEqual(seen, [])
        lock.cover()
        XCTAssertTrue(lock.isCovered)
    }

    /// "バックグラウンドで画面を隠す", without a passcode: it is covered in the same way, and there is nothing to open.
    func testItCanBeHiddenWithoutAPasscode() async throws {
        defaults.set(true, forKey: SettingsKeys.hidesInBackground)
        let lock = open()
        XCTAssertFalse(lock.isCovered, "not while it starts")
        lock.cover(inBackground: false)
        XCTAssertFalse(lock.isCovered, "the app switcher alone leaves the contents visible")
        await lock.appeared().value
        XCTAssertFalse(lock.isCovered)
        var seen: [Bool] = []
        lock.onChange = { seen.append(lock.isCovered) }
        lock.cover()
        lock.lock()
        lock.cover()
        XCTAssertFalse(lock.isLocked)
        XCTAssertFalse(lock.isOn)
        lock.lock()
        await lock.appeared().value
        XCTAssertFalse(lock.asksPasscode)
        XCTAssertEqual(seen, [true, false])

        // The side button: Library was in front for a moment, and is covered again before it goes out of sight.
        lock.lock()
        lock.cover()
        XCTAssertEqual(seen, [true, false, true])
        await lock.appeared().value

        defaults.removeObject(forKey: SettingsKeys.hidesInBackground)
        lock.cover()
        XCTAssertFalse(lock.isCovered)
    }

    func testAfterManyWrongPasscodesItWaits() async throws {
        let lock = try await openWithPasscode()
        lock.lock()
        await lock.appeared().value
        typeWrongPasscodes(4, into: lock)
        XCTAssertNil(lock.waitsUntil)
        typeWrongPasscodes(1, into: lock)
        XCTAssertEqual(lock.waitsUntil, time + 60)
        XCTAssertEqual(lock.unlock(with: "123456"), .tooSoon, "not even the right one")

        // Opening Library again does not help.
        let next = open()
        await next.appeared().value
        XCTAssertEqual(next.failures, 5)
        time += 59
        XCTAssertEqual(next.unlock(with: "123456"), .tooSoon)
        time += 1
        XCTAssertNil(next.waitsUntil)
        typeWrongPasscodes(1, into: next)
        XCTAssertEqual(next.waitsUntil, time + 5 * 60, "one more wrong one, and it waits longer")
        time += 5 * 60
        XCTAssertEqual(next.unlock(with: "123456"), .right)
        XCTAssertEqual(next.failures, 0)
        XCTAssertEqual(open().failures, 0)

        XCTAssertEqual((1...10).map { AppLock.wait(after: $0) / 60 }, [0, 0, 0, 0, 1, 5, 15, 15, 60, 60])
    }

    func testItDoesNotWaitLongerWhenTheClockIsSetBack() async throws {
        let lock = try await openWithPasscode()
        lock.lock()
        typeWrongPasscodes(5, into: lock)
        time -= 24 * 60 * 60
        let next = open()
        await next.appeared().value
        XCTAssertEqual(next.waitsUntil, time + 60)
    }

    /// The keychain stays when Library is deleted, and does not come along to another iPhone.
    func testNoLockWithoutItsOtherHalf() async throws {
        _ = try await openWithPasscode()
        defaults.removePersistentDomain(forName: suite)
        let again = open()
        XCTAssertFalse(again.isOn)
        XCTAssertFalse(again.isLocked)

        _ = try await openWithPasscode()
        keychain.write(nil)
        let elsewhere = open()
        XCTAssertFalse(elsewhere.isOn)
        XCTAssertFalse(elsewhere.isLocked)
    }

    /// iOS can start Library while the iPhone is locked: then nobody can say yet what the passcode is.
    func testItIsLockedWhileTheKeychainCannotBeRead() async throws {
        _ = try await openWithPasscode()
        keychain.isUnreadable = true
        let lock = open()
        XCTAssertTrue(lock.isLocked)
        await lock.appeared().value
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(lock.asksPasscode)
        keychain.isUnreadable = false
        await lock.appeared().value
        XCTAssertTrue(lock.asksPasscode)
        XCTAssertEqual(lock.unlock(with: "123456"), .right)

        // There was no passcode after all.
        keychain.isUnreadable = true
        let other = open()
        XCTAssertTrue(other.isLocked)
        keychain.isUnreadable = false
        keychain.write(nil)
        await other.appeared().value
        XCTAssertFalse(other.isLocked)
    }

    func testFaceIDUnlocks() async throws {
        let lock = try await openWithPasscode(faceID: true)
        XCTAssertEqual(faceID.asked, 1, "it is tried out when it is turned on")
        lock.lock()
        await lock.appeared().value
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(faceID.asked, 2)

        // Not recognised: the keys come, and it is not asked again by itself.
        faceID.answer = .no
        lock.lock()
        await lock.appeared().value
        XCTAssertTrue(lock.isLocked)
        XCTAssertTrue(lock.asksPasscode)
        await lock.appeared().value
        XCTAssertEqual(faceID.asked, 3)

        // With its key, it can be tried again.
        faceID.answer = .yes
        await lock.askBiometrics()
        XCTAssertFalse(lock.isLocked)
    }

    /// The side button: iOS 26 says that Library is in front once more, just before it goes out of sight.
    func testItGoesOutOfSightRightAfterItAppeared() async throws {
        let lock = try await openWithPasscode()
        lock.cover()
        let first = lock.appeared()
        XCTAssertFalse(lock.isCovered)
        lock.cover()
        await first.value
        XCTAssertTrue(lock.isCovered)

        lock.lock()
        let second = lock.appeared()
        lock.lock()
        await second.value
        XCTAssertFalse(lock.asksPasscode, "no keys in the app switcher")
        await lock.appeared().value
        XCTAssertTrue(lock.asksPasscode)
    }

    func testFaceIDIsAskedAgainWhenItWasInterrupted() async throws {
        let lock = try await openWithPasscode(faceID: true)
        lock.lock()
        // Library goes out of sight while it is asked.
        faceID.answer = .interrupted
        faceID.whileAsking = { lock.lock() }
        await lock.appeared().value
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(lock.asksPasscode)
        faceID.answer = .yes
        faceID.whileAsking = {}
        await lock.appeared().value
        XCTAssertFalse(lock.isLocked)
    }

    /// Whoever knows the passcode of the iPhone can add a face to it.
    func testAfterAFaceWasAddedThePasscodeIsNeededOnce() async throws {
        let lock = try await openWithPasscode(faceID: true)
        faceID.state = Data([1, 2])
        lock.lock()
        await lock.appeared().value
        XCTAssertEqual(faceID.asked, 1)
        XCTAssertFalse(lock.canAskBiometrics)
        XCTAssertTrue(lock.asksPasscode)
        XCTAssertEqual(lock.unlock(with: "123456"), .right)
        lock.lock()
        await lock.appeared().value
        XCTAssertEqual(faceID.asked, 2)
        XCTAssertFalse(lock.isLocked)
    }

    func testFaceIDHasToBeAllowed() async throws {
        let lock = try await openWithPasscode()
        faceID.answer = .unavailable(message: "Turn it on in Settings")
        let problem = await lock.setUsesBiometrics(true)
        XCTAssertEqual(problem, "Turn it on in Settings")
        XCTAssertFalse(lock.usesBiometrics)
        faceID.answer = .no
        let nothing = await lock.setUsesBiometrics(true)
        XCTAssertNil(nothing)
        XCTAssertFalse(lock.usesBiometrics)
    }

    func testPasscodeDefaultsToFourDigitsUnlessAlreadySet() throws {
        let lock = open()
        XCTAssertEqual(lock.length, 4)
        try lock.setPasscode("123456")
        XCTAssertEqual(open().length, 6)
        try lock.turnOff()
        XCTAssertEqual(open().length, 4)
    }

    func testChangingThePasscodeAndTurningItOff() async throws {
        let lock = try await openWithPasscode(faceID: true)
        XCTAssertEqual(lock.check("000000"), .wrong)
        XCTAssertEqual(lock.failures, 1)
        XCTAssertEqual(lock.check("123456"), .right)
        try lock.setPasscode("2580")
        XCTAssertEqual(lock.length, 4)
        XCTAssertTrue(lock.usesBiometrics, "Face ID stays as it was")
        XCTAssertEqual(open().unlock(with: "123456"), .wrong)
        XCTAssertEqual(open().unlock(with: "2580"), .right)

        let off = await lock.setUsesBiometrics(false)
        XCTAssertNil(off)
        XCTAssertFalse(open().usesBiometrics)
        try lock.turnOff()
        XCTAssertFalse(lock.isOn)
        XCTAssertNil(try keychain.load())
        lock.lock()
        XCTAssertFalse(lock.isLocked)
        XCTAssertFalse(open().isLocked)
    }
}
