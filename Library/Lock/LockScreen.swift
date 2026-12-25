import SwiftUI

/// What is seen of Library while it is locked: nothing of its photos, also in the app switcher. Over a background of
/// its own is what the lock screen of iOS has, the padlock and the keys.
struct LockScreen: View {
    let lock: AppLock
    /// There is no passcode, and nothing to open: Library is hidden while something else is in front.
    let onlyHides: Bool

    var body: some View {
        ZStack(alignment: .top) {
            background
                .ignoresSafeArea()
                .contentShape(.rect)
                // Without the keys, a touch asks again: Face ID was called off, or the iPhone was still locked.
                .onTapGesture { lock.appeared() }
            if onlyHides {
                LibraryMark()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            } else {
                Image(systemName: isShut ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 24, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.top, 14)
                    .accessibilityElement()
                    .accessibilityLabel("ロック中")
                    .accessibilityIdentifier("lock.screen")
            }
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

/// The three photos of the app icon.
private struct LibraryMark: View {
    /// Of the whole icon, whose shapes these are.
    private static let side: CGFloat = 260

    var body: some View {
        ZStack {
            photo(Color(red: 0.13, green: 0.78, blue: 0.72), x: -0.092, y: -0.109, turned: -16)
            photo(Color(red: 0.55, green: 0.36, blue: 0.96), x: 0, y: 0, turned: -2)
            photo(Color(red: 1, green: 0.48, blue: 0.42), x: 0.092, y: 0.109, turned: 12)
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Library"))
        .accessibilityIdentifier("lock.cover")
    }

    private func photo(_ color: Color, x: CGFloat, y: CGFloat, turned degrees: Double) -> some View {
        RoundedRectangle(cornerRadius: 0.105 * Self.side, style: .continuous)
            .fill(color.opacity(0.92))
            .strokeBorder(.white.opacity(0.4), lineWidth: 1.5)
            .frame(width: 0.41 * Self.side, height: 0.41 * Self.side)
            .rotationEffect(.degrees(degrees))
            .offset(x: x * Self.side, y: y * Self.side)
    }
}
