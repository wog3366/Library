import SwiftUI

/// Only the padlock and keys are visible while Library is locked.
struct LockScreen: View {
    let lock: AppLock

    var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()
                .contentShape(.rect)
                // Without the keys, a touch asks again: Face ID was called off, or the iPhone was still locked.
                .onTapGesture { lock.appeared() }
            Image(systemName: lock.isLocked ? "lock.fill" : "lock.open.fill")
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
        .animation(lock.asksPasscode ? .easeOut(duration: 0.25) : nil, value: lock.asksPasscode)
        .animation(.default, value: lock.isLocked)
    }

    private var biometry: PasscodeEntry.Biometry? {
        guard lock.canAskBiometrics, let name = lock.biometricsName else { return nil }
        return PasscodeEntry.Biometry(name: name, symbol: lock.biometricsSymbol) {
            Task { await lock.askBiometrics() }
        }
    }
}
