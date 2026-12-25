import Foundation
import Observation

/// The passcode lock (Settings › パスコードロック). The passcode is Library's own, not that of the iPhone, and is asked
/// for whenever Library was out of sight; Face ID can answer in its place. Without a passcode, Library can still be hidden
/// while something else is in front ("バックグラウンドで画面を隠す").
@MainActor
@Observable
final class AppLock {
    enum Answer { case right, wrong
        /// Not looked at: there were too many wrong ones, see `waitsUntil`.
        case tooSoon
    }

    /// Kept in the keychain of this iPhone.
    private struct Record: Codable {
        var passcode: Passcode
        /// Wrong passcodes in a row.
        var failures = 0
        var waitsUntil: Date?
        var usesBiometrics = false
        /// `Biometrics.state` when the passcode was last typed.
        var faces: Data?
    }

    static let shared = AppLock(keychain: AppLock.keychain, defaults: .standard, biometrics: DeviceBiometrics())
    nonisolated static let keychain = KeychainEntry(name: "passcode")
    /// Posted when Library can be used again.
    nonisolated static let unlocked = Notification.Name("LibraryUnlocked")

    private var record: Record?
    private(set) var isLocked = false
    /// Library is not in front but may still be seen, as in the app switcher: the lock screen is over it (without a
    /// passcode, a cover), though it is not locked. Waiting for the background would be too late: iOS showed the photos there.
    private(set) var isCovered = false
    /// Whether the lock screen shows its keys: not before Face ID was tried, nor in the app switcher.
    private(set) var asksPasscode = false
    /// The lock screen comes or goes.
    @ObservationIgnored var onChange: @MainActor () -> Void = {}

    /// There is a lock, but the keychain cannot be read, as just after the iPhone was locked.
    @ObservationIgnored private var isUnreadable = false
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var isAskingBiometrics = false
    @ObservationIgnored private let keychain: SecretStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let biometrics: Biometrics
    @ObservationIgnored private let now: () -> Date

    init(keychain: SecretStore, defaults: UserDefaults, biometrics: Biometrics, now: @escaping () -> Date = { .now }) {
        self.keychain = keychain
        self.defaults = defaults
        self.biometrics = biometrics
        self.now = now
    }

    var isOn: Bool { record != nil }
    /// "バックグラウンドで画面を隠す", which counts while there is no passcode: with one, Library is always hidden.
    private var hidesInBackground: Bool { defaults.bool(forKey: SettingsKeys.hidesInBackground) }
    /// How many digits the passcode has.
    var length: Int { record?.passcode.length ?? 6 }
    var failures: Int { record?.failures ?? 0 }

    // MARK: - Locking

    /// Library was opened: finds out whether there is a lock. It takes the setting as well as the keychain. The
    /// keychain outlives Library when it is deleted, and stays behind when a backup is restored on another iPhone:
    /// in neither case may Library come up with a lock that nobody can open.
    func start() {
        read()
        lock()
    }

    private func read() {
        isUnreadable = false
        record = nil
        guard defaults.bool(forKey: SettingsKeys.passcodeLock) else { return }
        do {
            guard let data = try keychain.load() else { return }
            record = try? JSONDecoder().decode(Record.self, from: data)
        } catch {
            isUnreadable = true
        }
    }

    /// Something else comes to the front, or Library is about to go out of sight. Not when Library itself asks for
    /// Face ID, which is also something else.
    func cover() {
        guard isOn || hidesInBackground, !isLocked, !isCovered, !isAskingBiometrics else { return }
        asksPasscode = false
        isCovered = true
        onChange()
    }

    /// Library goes out of sight, or comes back from there.
    func lock() {
        isInFront = false
        guard record != nil || isUnreadable else { return }
        asksPasscode = false
        guard !isLocked else { return }
        isLocked = true
        onChange()
    }

    /// Library is in front. What was only covered is seen again, and before anything else can happen: with the side
    /// button, iOS 26 says that Library is in front for a moment just before it goes out of sight.
    @discardableResult
    func appeared() -> Task<Void, Never> {
        isInFront = true
        if isCovered {
            isCovered = false
            onChange()
        }
        return Task { await askToUnlock() }
    }

    /// Face ID is tried, and if that is not enough, the passcode is asked for.
    private func askToUnlock() async {
        guard isInFront, isLocked, !asksPasscode else { return }
        if isUnreadable {
            read()
            guard !isUnreadable else { return }
            guard record != nil else { return unlock() }
        }
        shortenWait()
        await askBiometrics()
    }

    private func unlock() {
        guard isLocked else { return }
        isLocked = false
        onChange()
        NotificationCenter.default.post(name: Self.unlocked, object: self)
    }

    // MARK: - Passcode

    func unlock(with code: String) -> Answer {
        let answer = check(code)
        if answer == .right { unlock() }
        return answer
    }

    /// Whether `code` is the passcode. Wrong ones count until the right one is typed, however often Library is opened.
    func check(_ code: String) -> Answer {
        guard var record else { return .wrong }
        guard waitsUntil == nil else { return .tooSoon }
        let isRight = record.passcode.matches(code)
        if isRight {
            record.failures = 0
            record.waitsUntil = nil
            record.faces = biometrics.state ?? record.faces
        } else {
            record.failures += 1
            let wait = Self.wait(after: record.failures)
            record.waitsUntil = wait > 0 ? now() + wait : nil
        }
        // If that cannot be written, it still counts until Library is closed.
        try? save(record)
        self.record = record
        return isRight ? .right : .wrong
    }

    /// Until when no passcode is taken.
    var waitsUntil: Date? {
        guard let until = record?.waitsUntil, until > now() else { return nil }
        return until
    }

    /// Seconds to wait after so many wrong passcodes in a row, about as on the lock screen of iOS.
    static func wait(after failures: Int) -> TimeInterval {
        switch failures {
        case ..<5: return 0
        case 5: return 60
        case 6: return 5 * 60
        case 7, 8: return 15 * 60
        default: return 60 * 60
        }
    }

    /// The clock of the iPhone was set back: it is not to wait for longer than that.
    private func shortenWait() {
        guard var record, let until = record.waitsUntil else { return }
        let longest = now() + Self.wait(after: record.failures)
        guard until > longest else { return }
        record.waitsUntil = longest
        try? save(record)
        self.record = record
    }

    /// Turns the lock on, or changes the passcode.
    func setPasscode(_ code: String) throws {
        guard let passcode = Passcode(code) else { throw CocoaError(.coderInvalidValue) }
        var new = Record(passcode: passcode)
        new.usesBiometrics = record?.usesBiometrics ?? false
        new.faces = biometrics.state ?? record?.faces
        try save(new)
        defaults.set(true, forKey: SettingsKeys.passcodeLock)
        record = new
    }

    func turnOff() throws {
        try keychain.write(nil)
        defaults.removeObject(forKey: SettingsKeys.passcodeLock)
        record = nil
    }

    private func save(_ record: Record) throws {
        try keychain.write(JSONEncoder().encode(record))
    }

    // MARK: - Face ID

    var biometricsName: String? { biometrics.name }
    var biometricsSymbol: String { biometrics.symbol }
    var usesBiometrics: Bool { record?.usesBiometrics ?? false }

    /// Whether Face ID can unlock Library now. Someone who knows the passcode of the iPhone can add a face to it: after
    /// that, the passcode of Library is asked for once.
    var canAskBiometrics: Bool {
        guard let record, record.usesBiometrics, let state = biometrics.state else { return false }
        return state == record.faces
    }

    func askBiometrics() async {
        guard isLocked, !isAskingBiometrics else { return }
        guard canAskBiometrics else {
            asksPasscode = true
            return
        }
        isAskingBiometrics = true
        let answer = await biometrics.ask()
        isAskingBiometrics = false
        guard isLocked else { return }
        switch answer {
        case .yes: unlock()
        // Tried again when Library is in front again.
        case .interrupted where !isInFront: break
        default: asksPasscode = true
        }
    }

    /// Nil when it worked, or was called off; otherwise what to do about it.
    func setUsesBiometrics(_ uses: Bool) async -> String? {
        guard var record else { return nil }
        if uses {
            isAskingBiometrics = true
            let answer = await biometrics.ask()
            isAskingBiometrics = false
            switch answer {
            case .yes: break
            case .unavailable(let message): return message
            case .no, .interrupted: return nil
            }
            record.faces = biometrics.state
        }
        record.usesBiometrics = uses
        do {
            try save(record)
        } catch {
            return error.localizedDescription
        }
        self.record = record
        return nil
    }
}
