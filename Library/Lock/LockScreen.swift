import SwiftUI

/// What is seen of Library while it is locked: nothing of its photos, also in the app switcher. Over a background of
/// its own is what the lock screen of iOS has, the padlock and the keys.
struct LockScreen: View {
    let lock: AppLock

    var body: some View {
        ZStack(alignment: .top) {
            background
                .ignoresSafeArea()
                .contentShape(.rect)
                // Without the keys, a touch asks again: Face ID was called off, or the iPhone was still locked.
                .onTapGesture { lock.appeared() }
            Image(systemName: isShut ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 24, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .padding(.top, 14)
                .accessibilityElement()
                .accessibilityLabel("ロック中")
                .accessibilityIdentifier("lock.screen")
            if lock.asksPasscode {
                PasscodeEntry(title: String(localized: "パスコードを入力"), length: lock.length,
                              waitsUntil: lock.waitsUntil, biometry: biometry) { lock.unlock(with: $0) == .right }
                    .padding(.top, 44)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        // Gone at once: iOS takes the picture for the app switcher then.
        .animation(lock.asksPasscode ? .easeOut(duration: 0.25) : nil, value: lock.asksPasscode)
        .animation(.default, value: isShut)
    }

    private var isShut: Bool { lock.isLocked || lock.isCovered }

    private var biometry: PasscodeEntry.Biometry? {
        guard lock.canAskBiometrics, let name = lock.biometricsName else { return nil }
        return PasscodeEntry.Biometry(name: name, symbol: lock.biometricsSymbol) {
            Task { await lock.askBiometrics() }
        }
    }

    /// The violet of Library, as at night.
    private var background: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.45], [0.6, 0.4], [1, 0.55],
            [0, 1], [0.45, 1], [1, 1],
        ], colors: [
            Color(red: 0.10, green: 0.08, blue: 0.24), Color(red: 0.17, green: 0.13, blue: 0.40), Color(red: 0.09, green: 0.10, blue: 0.27),
            Color(red: 0.24, green: 0.16, blue: 0.50), Color(red: 0.31, green: 0.25, blue: 0.68), Color(red: 0.14, green: 0.17, blue: 0.44),
            Color(red: 0.07, green: 0.05, blue: 0.17), Color(red: 0.15, green: 0.10, blue: 0.33), Color(red: 0.06, green: 0.06, blue: 0.16),
        ])
    }
}
