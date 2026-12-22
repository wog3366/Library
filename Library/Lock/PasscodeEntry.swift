import SwiftUI

/// Asks for a passcode as the lock screen of iOS does: what it is for, a dot for each digit, and the keys. The lock
/// screen and the pages in Settings put it over a background of their own.
struct PasscodeEntry: View {
    /// The key at the lower left, with which Face ID answers in place of the passcode.
    struct Biometry {
        let name: String
        let symbol: String
        let ask: () -> Void
    }

    let title: String
    /// Under the dots, what was wrong with the one before.
    var message: String?
    let length: Int
    /// Until then no passcode is taken, and there are no keys.
    var waitsUntil: Date?
    var biometry: Biometry?
    /// Called with all the digits. False when that is not the passcode: the dots shake, and are empty again.
    let onEntered: (String) -> Bool

    @State private var typed = ""
    @State private var isRefused = false
    @State private var refusals = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: waitsUntil == nil)) { timeline in
            GeometryReader { proxy in
                let minutes = minutesLeft(at: max(timeline.date, .now))
                let isWide = proxy.size.width > proxy.size.height
                let key = max(44, min(80, (proxy.size.height - (isWide ? 46 : 282)) / 4))
                Group {
                    // On its side there is no room for the keys below the dots.
                    if isWide {
                        HStack(spacing: 0) {
                            head(minutes).frame(maxWidth: .infinity)
                            keypad(minutes, key: key, isWide: true).frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            head(minutes)
                            Spacer(minLength: 16).frame(maxHeight: 36)
                            keypad(minutes, key: key, isWide: false)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .animation(.easeOut(duration: 0.25), value: minutes == nil)
            }
        }
        // The keys stay as large as they are: they are read at a glance.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.error, trigger: refusals)
    }

    /// Nil when a passcode is taken now.
    private func minutesLeft(at date: Date) -> Int? {
        guard let waitsUntil, waitsUntil > date else { return nil }
        return Int((waitsUntil.timeIntervalSince(date) / 60).rounded(.up))
    }

    // MARK: - Title and dots

    private func head(_ minutes: Int?) -> some View {
        VStack(spacing: 22) {
            Text(minutes == nil ? title : String(localized: "Library は使用できません"))
                .font(.title3)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("passcode.title")
            if minutes == nil { dots }
            // Its lines are there from the start, so that nothing moves when there is something to say.
            Text(minutes.map { String(localized: "\($0)分後にやり直してください") } ?? message ?? " ")
                .font(.subheadline)
                .foregroundStyle(minutes == nil ? .secondary : .primary)
                .lineLimit(2, reservesSpace: true)
                .accessibilityHidden(minutes == nil && message == nil)
                .accessibilityIdentifier("passcode.message")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
    }

    private var dots: some View {
        HStack(spacing: 22) {
            ForEach(0..<length, id: \.self) { index in
                let isFilled = index < typed.count
                Circle()
                    .strokeBorder(.primary, lineWidth: 1.3)
                    .background { Circle().fill(.primary).opacity(isFilled ? 1 : 0) }
                    .frame(width: 13, height: 13)
                    // Filled at once, emptied softly.
                    .animation(isFilled ? nil : .easeOut(duration: 0.2), value: isFilled)
            }
        }
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: refusals) { dots, x in
            dots.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-26, duration: 0.06)
                CubicKeyframe(24, duration: 0.09)
                CubicKeyframe(-18, duration: 0.09)
                CubicKeyframe(10, duration: 0.08)
                CubicKeyframe(0, duration: 0.08)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: "\(typed.count) / \(length)"))
        .accessibilityIdentifier("passcode.dots")
    }

    // MARK: - Keys

    private func keypad(_ minutes: Int?, key: CGFloat, isWide: Bool) -> some View {
        GlassEffectContainer(spacing: 0) {
            Grid(horizontalSpacing: key * 0.32, verticalSpacing: isWide ? 10 : 16) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(1..<4, id: \.self) { digitKey(row * 3 + $0, minutes, size: key) }
                    }
                }
                // Face ID and "削除" are below the keys, as on iOS; beside the 0 where there is no room for that.
                GridRow {
                    if isWide { biometryKey(key, key) } else { gap(key, key) }
                    digitKey(0, minutes, size: key)
                    if isWide { deleteKey(key, key) } else { gap(key, key) }
                }
                if !isWide {
                    GridRow {
                        biometryKey(key, 44)
                        gap(key, 44)
                        deleteKey(key, 44)
                    }
                }
            }
        }
        .fixedSize()
    }

    private func gap(_ width: CGFloat, _ height: CGFloat) -> some View {
        Color.clear.frame(width: width, height: height)
    }

    @ViewBuilder
    private func digitKey(_ digit: Int, _ minutes: Int?, size: CGFloat) -> some View {
        if minutes == nil {
            PasscodeKey(digit: digit, size: size) { press(digit) }
        } else {
            gap(size, size)
        }
    }

    @ViewBuilder
    private func biometryKey(_ width: CGFloat, _ height: CGFloat) -> some View {
        if let biometry {
            Button(action: biometry.ask) {
                Image(systemName: biometry.symbol)
                    .font(.system(size: 28))
                    .frame(width: width, height: height)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(biometry.name)
            .accessibilityIdentifier("passcode.biometrics")
        } else {
            gap(width, height)
        }
    }

    private func deleteKey(_ width: CGFloat, _ height: CGFloat) -> some View {
        Button {
            if isRefused { empty() } else if !typed.isEmpty { typed.removeLast() }
        } label: {
            Text("削除")
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: width, height: height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(typed.isEmpty ? 0 : 1)
        .disabled(typed.isEmpty)
        .accessibilityHidden(typed.isEmpty)
        .accessibilityIdentifier("passcode.delete")
    }

    private func empty() {
        typed = ""
        isRefused = false
    }

    private func press(_ digit: Int) {
        if isRefused { empty() }
        guard typed.count < length else { return }
        typed += "\(digit)"
        guard typed.count == length else { return }
        let code = typed
        Task {
            // Once the last dot has been seen.
            try? await Task.sleep(for: .milliseconds(80))
            guard typed == code, !onEntered(code) else { return }
            isRefused = true
            refusals += 1
            try? await Task.sleep(for: .milliseconds(450))
            if isRefused { empty() }
        }
    }
}

/// A key with a digit, and the letters that belong to it. Typed as soon as it is touched, as on iOS: people are fast
/// at this.
private struct PasscodeKey: View {
    let digit: Int
    let size: CGFloat
    let action: () -> Void

    @State private var isDown = false
    /// Goes back to false also when iOS takes the finger away, which `onEnded` does not report.
    @GestureState private var isTouched = false

    private static let letters = ["", " ", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: "\(digit)")
                .font(.system(size: size * 0.45))
            let letters = Self.letters[digit]
            if !letters.isEmpty {
                Text(verbatim: letters)
                    .font(.system(size: size * 0.125, weight: .bold))
                    .tracking(size * 0.022)
                    // The space after the last letter does not count.
                    .padding(.leading, size * 0.022)
                    .padding(.top, -size * 0.03)
            }
        }
        .frame(width: size, height: size)
        .contentShape(.circle)
        .glassEffect(.regular.interactive(), in: .circle)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isTouched) { _, isTouched, _ in isTouched = true }
                .onChanged { _ in
                    guard !isDown else { return }
                    isDown = true
                    action()
                }
        )
        .onChange(of: isTouched) { _, isTouched in
            if !isTouched { isDown = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(digit)"))
        .accessibilityAddTraits([.isButton, .isKeyboardKey])
        .accessibilityAction(.default, action)
        .accessibilityIdentifier("passcode.key.\(digit)")
    }
}
