import SwiftUI

/// Settings › パスコードロック: turning it on and off, the passcode, and whether Face ID can answer in its place. Also
/// whether Library is hidden while something else is in front, which it always is with a passcode.
struct LockSettingsView: View {
    @Environment(AppLock.self) private var lock
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKeys.hidesInBackground) private var hidesInBackground = false
    @State private var purpose: PasscodeSheet.Purpose?
    /// Where the switch is while Face ID is being asked.
    @State private var wantsBiometrics: Bool?
    @State private var problem: String?

    var body: some View {
        Form {
            if lock.isOn {
                if let name = lock.biometricsName {
                    Section {
                        Toggle(name, isOn: usesBiometrics)
                            .accessibilityIdentifier("lock.biometrics")
                    }
                }
                Section {
                    Button("パスコードを変更") { purpose = .change }
                        .accessibilityIdentifier("lock.change")
                    Button("パスコードをオフにする", role: .destructive) { purpose = .turnOff }
                        .accessibilityIdentifier("lock.turnOff")
                }
            } else {
                Section {
                    Button("パスコードをオンにする") { purpose = .turnOn }
                        .accessibilityIdentifier("lock.turnOn")
                } footer: {
                    Text("パスコードを忘れると、Library を開けなくなります。")
                }
            }
            Section {
                Toggle("バックグラウンドで画面を隠す", isOn: lock.isOn ? .constant(true) : $hidesInBackground)
                    .disabled(lock.isOn)
                    .accessibilityIdentifier("lock.hides")
            }
        }
        .animation(.default, value: lock.isOn)
        .navigationTitle("パスコードロック")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $purpose) { PasscodeSheet(lock: lock, purpose: $0) }
        .alert(String(localized: "\(biometricsName) を使えません"), isPresented: hasProblem, presenting: problem) { _ in
            Button("設定アプリを開く") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text($0)
        }
    }

    private var biometricsName: String { lock.biometricsName ?? "Face ID" }

    private var usesBiometrics: Binding<Bool> {
        Binding(get: { wantsBiometrics ?? lock.usesBiometrics }, set: { uses in
            guard wantsBiometrics == nil else { return }
            wantsBiometrics = uses
            Task {
                problem = await lock.setUsesBiometrics(uses)
                wantsBiometrics = nil
            }
        })
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
    }
}

/// Sets, changes or turns off the passcode: one question after the other, as in the Settings app of iOS.
struct PasscodeSheet: View {
    enum Purpose: String, Identifiable {
        case turnOn, change, turnOff
        var id: String { rawValue }
    }

    private enum Step { case old, new, confirm }

    let lock: AppLock
    let purpose: Purpose
    @Environment(\.dismiss) private var dismiss
    @State private var step: Step
    @State private var length: Int
    @State private var chosen = ""
    @State private var message: String?
    @State private var error: String?

    init(lock: AppLock, purpose: Purpose) {
        self.lock = lock
        self.purpose = purpose
        _step = State(initialValue: purpose == .turnOn ? .new : .old)
        _length = State(initialValue: lock.length)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PasscodeEntry(title: question, message: message, length: step == .old ? lock.length : length,
                              waitsUntil: step == .old ? lock.waitsUntil : nil, onEntered: entered)
                    .id("\(step) \(length)")
                    .transition(.push(from: .trailing))
            }
            .safeAreaInset(edge: .bottom) { options }
            .background(Color(uiColor: .systemGroupedBackground), ignoresSafeAreaEdges: .all)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                        .accessibilityIdentifier("passcode.cancel")
                }
            }
        }
        .alert("保存できませんでした", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } }), presenting: error) { _ in
            Button("OK", role: .cancel) {}
        } message: {
            Text($0)
        }
    }

    private var title: LocalizedStringKey {
        switch purpose {
        case .turnOn: return "パスコードを設定"
        case .change: return "パスコードを変更"
        case .turnOff: return "パスコードをオフにする"
        }
    }

    private var question: String {
        switch step {
        case .old: return purpose == .turnOff ? String(localized: "パスコードを入力") : String(localized: "古いパスコードを入力")
        case .new: return String(localized: "新しいパスコードを入力")
        case .confirm: return String(localized: "新しいパスコードを確認")
        }
    }

    /// How long the new passcode is. Its place is kept in the other steps, so that the keys stay where they are.
    private var options: some View {
        Menu("パスコードオプション") {
            ForEach([6, 4], id: \.self) { count in
                Button(count == 6 ? "6桁の数字コード" : "4桁の数字コード") {
                    message = nil
                    withAnimation { length = count }
                }
            }
        }
        .accessibilityIdentifier("passcode.options")
        .padding(.vertical, 8)
        .opacity(step == .new ? 1 : 0)
        .disabled(step != .new)
        .accessibilityHidden(step != .new)
    }

    private func entered(_ code: String) -> Bool {
        switch step {
        case .old:
            guard lock.check(code) == .right else {
                message = lock.failures == 0 ? nil : String(localized: "パスコードの入力に\(lock.failures)回失敗しました")
                return false
            }
            if purpose == .turnOff { finish { try lock.turnOff() } } else { ask(.new) }
        case .new:
            chosen = code
            ask(.confirm)
        case .confirm where code == chosen:
            finish { try lock.setPasscode(code) }
        case .confirm:
            ask(.new, because: String(localized: "パスコードが一致しませんでした。もう一度お試しください。"))
        }
        return true
    }

    private func ask(_ next: Step, because reason: String? = nil) {
        withAnimation(.easeInOut(duration: 0.3)) {
            message = reason
            step = next
        }
    }

    private func finish(_ change: () throws -> Void) {
        do {
            try change()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
