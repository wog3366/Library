import LocalAuthentication

enum BiometricsAnswer: Equatable {
    case yes, no
    /// iOS took the question away, as when a call comes in.
    case interrupted
    /// Library may not use it, or no face is set up: `message` says what to do in the Settings app.
    case unavailable(message: String)
}

/// Face ID or Touch ID, whichever this iPhone has (tests answer in its place).
@MainActor
protocol Biometrics: AnyObject {
    /// Nil when this iPhone has neither.
    var name: String? { get }
    var symbol: String { get }
    /// Tells one set of faces from another. Nil while it cannot be used: turned off, or after too many tries.
    var state: Data? { get }
    func ask() async -> BiometricsAnswer
}

@MainActor
final class DeviceBiometrics: Biometrics {
    /// Asked each time: a face may have been added since, in the Settings app.
    private func look() -> (context: LAContext, error: LAError.Code?) {
        let context = LAContext()
        // In place of "Enter Password", which iOS offers when the face is not recognised.
        context.localizedFallbackTitle = String(localized: "パスコードを入力")
        var error: NSError?
        guard !context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return (context, nil) }
        return (context, error.flatMap { LAError.Code(rawValue: $0.code) } ?? .biometryNotAvailable)
    }

    private var type: LABiometryType { look().context.biometryType }

    var name: String? {
        switch type {
        case .faceID: return String(localized: "Face ID")
        case .touchID: return String(localized: "Touch ID")
        default: return nil
        }
    }

    var symbol: String { type == .touchID ? "touchid" : "faceid" }

    var state: Data? {
        let (context, error) = look()
        return error == nil ? context.domainState.biometry.stateHash ?? Data() : nil
    }

    func ask() async -> BiometricsAnswer {
        let (context, error) = look()
        if let error { return answer(to: error) }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                    localizedReason: String(localized: "ロックを解除")) ? .yes : .no
        } catch {
            return answer(to: (error as? LAError)?.code)
        }
    }

    private func answer(to error: LAError.Code?) -> BiometricsAnswer {
        let name = name ?? String(localized: "Face ID")
        switch error {
        case .systemCancel, .appCancel, .notInteractive:
            return .interrupted
        case .biometryNotAvailable:
            return .unavailable(message: String(localized: "設定アプリ › Library で \(name) をオンにしてください。"))
        case .biometryNotEnrolled:
            return .unavailable(message: String(localized: "設定アプリで \(name) を設定してください。"))
        default:
            return .no
        }
    }
}
