import Foundation

/// Why something could not be read from Google.
enum OnlineError: LocalizedError, Equatable {
    /// The person closed the page. Nothing to tell.
    case cancelled
    case badClientID
    case notConnected
    /// Google no longer accepts the key: the access was removed in the Google account, or not used for months.
    case disconnected
    /// The person left out one of the two permissions.
    case permissionMissing
    /// The API is not turned on in the person's Google Cloud project.
    case apiDisabled(String)
    /// What was chosen in Google Photos can no longer be read.
    case selectionExpired
    case notFound
    case busy
    case offline
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return nil
        case .badClientID:
            return String(localized: "クライアントIDを確かめてください。末尾が .apps.googleusercontent.com の文字列です。")
        case .notConnected:
            return String(localized: "Googleと連携していません。設定から連携してください。")
        case .disconnected:
            return String(localized: "Googleとの連携が切れています。設定からもう一度連携してください。")
        case .permissionMissing:
            return String(localized: "Googleでの許可が足りません。設定で連携を解除し、もう一度連携して、すべてにチェックを入れてください。")
        case .apiDisabled(let name):
            return String(localized: "Google Cloud で \(name) が有効になっていません。")
        case .selectionExpired:
            return String(localized: "Googleフォトで選んだ写真の期限が切れました。更新して、もう一度選んでください。")
        case .notFound:
            return String(localized: "Googleに見つかりませんでした。")
        case .busy:
            return String(localized: "Googleが混み合っています。しばらくしてからお試しください。")
        case .offline:
            return String(localized: "インターネットに接続できませんでした。")
        case .refused(let message):
            return message
        }
    }

    /// Links to pictures stop working after a while; with a new one it may work.
    var mayBeStaleLink: Bool {
        switch self {
        case .notFound, .refused: return true
        default: return false
        }
    }
}

extension OnlineError {
    /// What Google answered (`body`) when it did not do what was asked.
    init(status: Int, body: Data?, host: String?) {
        let failure = body.flatMap { try? JSONDecoder().decode(GoogleFailure.self, from: $0) }?.error
        let reasons = Set((failure?.errors ?? []).compactMap(\.reason) + (failure?.details ?? []).compactMap(\.reason))
        if !reasons.isDisjoint(with: ["SERVICE_DISABLED", "accessNotConfigured"]) {
            self = .apiDisabled(host?.hasPrefix("photospicker") == true ? "Google Photos Picker API" : "Google Drive API")
        } else if !reasons.isDisjoint(with: ["ACCESS_TOKEN_SCOPE_INSUFFICIENT", "insufficientPermissions", "insufficientScopes"]) {
            self = .permissionMissing
        } else if status == 429 || status >= 500
                    || !reasons.isDisjoint(with: ["rateLimitExceeded", "userRateLimitExceeded", "RATE_LIMIT_EXCEEDED"]) {
            self = .busy
        } else if status == 404 || status == 410 {
            self = .notFound
        } else {
            self = .refused(Self.message(from: failure?.message ?? "HTTP \(status)"))
        }
    }

    /// Says that Google refused, with what it said.
    static func message(from said: String?) -> String {
        guard let said else { return String(localized: "Googleから読み込めませんでした。") }
        return String(localized: "Googleから読み込めませんでした（\(said)）。")
    }

    /// `error` as one of the reasons above.
    init(_ error: Error) {
        switch error {
        case let error as OnlineError:
            self = error
        case is CancellationError:
            self = .cancelled
        case let error as URLError:
            switch error.code {
            case .cancelled:
                self = .cancelled
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive, .secureConnectionFailed:
                self = .offline
            default:
                self = .refused(error.localizedDescription)
            }
        default:
            self = .refused(error.localizedDescription)
        }
    }
}

/// `{"error": {"message": …, "errors": [{"reason": …}], "details": [{"reason": …}]}}`
private struct GoogleFailure: Decodable {
    struct Body: Decodable {
        struct Item: Decodable {
            let reason: String?
        }

        let message: String?
        let errors: [Item]?
        let details: [Item]?
    }

    let error: Body
}
