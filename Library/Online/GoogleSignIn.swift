import CryptoKit
import Foundation

/// One sign-in on Google's own page (OAuth 2.0 for iPhone apps, with PKCE): the address to open, and
/// what proves that the answer belongs to it. Library never sees the password.
struct GoogleSignIn: Sendable {
    /// Reading the files in Google Drive.
    static let driveScope = "https://www.googleapis.com/auth/drive.readonly"
    /// Reading the photos chosen in Google Photos.
    static let photosScope = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"

    let clientID: String
    let verifier: String
    let state: String

    /// `clientID` is the one made for an iOS app in the person's own Google Cloud project, as they typed it.
    init(clientID raw: String) throws {
        clientID = try Self.checked(raw)
        verifier = Self.random()
        state = Self.random()
    }

    /// The client ID without the spaces copying it may add. Throws when it cannot be one; its first part
    /// becomes the end of a URL scheme, which takes no other characters than these.
    static func checked(_ raw: String) throws -> String {
        let clientID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = clientID.hasSuffix(suffix) ? clientID.dropLast(suffix.count) : ""
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard !name.isEmpty, name.unicodeScalars.allSatisfy(allowed.contains) else { throw OnlineError.badClientID }
        return clientID
    }

    private static let suffix = ".apps.googleusercontent.com"

    /// Google's page goes back to an iPhone app through its client ID turned around.
    var scheme: String { "com.googleusercontent.apps." + clientID.dropLast(Self.suffix.count) }

    var redirect: String { scheme + ":/oauth2redirect" }

    var url: URL {
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.driveScope + " " + Self.photosScope),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        return parts.url!
    }

    /// The code in the address Google's page went back to.
    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else {
            throw OnlineError.refused(String(localized: "Googleからの返事を確かめられませんでした。もう一度お試しください。"))
        }
        if let error = value("error") {
            throw error == "access_denied" ? OnlineError.cancelled : OnlineError.refused(OnlineError.message(from: error))
        }
        guard let code = value("code"), !code.isEmpty else { throw OnlineError.refused(OnlineError.message(from: nil)) }
        return code
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// 32 bytes that cannot be guessed, as text for an address.
    private static func random() -> String {
        base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
