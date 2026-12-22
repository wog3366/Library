import Foundation

/// The Google account Library is connected to. The key Google gave for it (the refresh token) is kept in
/// the keychain; with it, keys for reading that last about an hour are fetched as they are needed.
actor GoogleAccount {
    private struct Grant: Codable {
        let clientID: String
        var refreshToken: String
        var scopes: Set<String>
    }

    static let keychain = KeychainEntry(name: "google")

    private let store: SecretStore
    private let session: URLSession
    private var known: Grant?
    private var key: (token: String, expires: Date)?
    private var renewal: Task<String, Error>?

    init(store: SecretStore, session: URLSession) {
        self.store = store
        self.session = session
    }

    private var grant: Grant? {
        if known == nil { known = store.read().flatMap { try? JSONDecoder().decode(Grant.self, from: $0) } }
        return known
    }

    /// What the person allowed Library to read; nil while no account is connected.
    var scopes: Set<String>? { grant?.scopes }

    /// Ends a sign-in with the address Google's page went back to.
    func connect(_ signIn: GoogleSignIn, callback: URL) async throws {
        let code = try signIn.code(from: callback)
        let reply = try await requestKey([
            "client_id": signIn.clientID,
            "code": code,
            "code_verifier": signIn.verifier,
            "grant_type": "authorization_code",
            "redirect_uri": signIn.redirect
        ])
        guard let refreshToken = reply.refreshToken else { throw OnlineError.refused(OnlineError.message(from: nil)) }
        let grant = Grant(clientID: signIn.clientID, refreshToken: refreshToken, scopes: reply.scopes ?? [])
        try keep(grant)
        key = reply.key
    }

    /// Takes back Library's access to the account and forgets the key.
    func disconnect() async {
        guard let grant else { return }
        forget()
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        request.httpMethod = "POST"
        request.httpBody = Self.form(["token": grant.refreshToken])
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await session.data(for: request)
    }

    /// A key for reading. `refused` is one Google did not accept, though it should still have been good.
    func accessToken(insteadOf refused: String? = nil) async throws -> String {
        if let key, key.token != refused, key.expires > .now { return key.token }
        if let renewal { return try await renewal.value }
        guard let grant else { throw OnlineError.notConnected }
        let task = Task {
            defer { renewal = nil }
            return try await renew(grant)
        }
        renewal = task
        return try await task.value
    }

    private func renew(_ grant: Grant) async throws -> String {
        let reply: Reply
        do {
            reply = try await requestKey([
                "client_id": grant.clientID,
                "refresh_token": grant.refreshToken,
                "grant_type": "refresh_token"
            ])
        } catch OnlineError.disconnected {
            if known?.refreshToken == grant.refreshToken { forget() }
            throw OnlineError.disconnected
        }
        // Disconnected, or connected anew, in the meantime.
        guard known?.refreshToken == grant.refreshToken else { throw OnlineError.notConnected }
        if reply.refreshToken != nil || reply.scopes != nil {
            var renewed = grant
            renewed.refreshToken = reply.refreshToken ?? grant.refreshToken
            renewed.scopes = reply.scopes ?? grant.scopes
            if renewed.refreshToken != grant.refreshToken || renewed.scopes != grant.scopes { try? keep(renewed) }
        }
        key = reply.key
        return reply.key.token
    }

    private func keep(_ grant: Grant) throws {
        try store.write(JSONEncoder().encode(grant))
        known = grant
    }

    private func forget() {
        try? store.write(nil)
        known = nil
        key = nil
    }

    // MARK: - Asking Google for a key

    private struct Reply: Decodable {
        let accessToken: String
        let expiresIn: Double?
        let refreshToken: String?
        let scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", expiresIn = "expires_in", refreshToken = "refresh_token", scope
        }

        /// Given up a minute early, so that it does not run out on the way.
        var key: (token: String, expires: Date) { (accessToken, .now + max((expiresIn ?? 3600) - 60, 0)) }
        var scopes: Set<String>? { scope.map { Set($0.split(separator: " ").map(String.init)) } }
    }

    private struct Refusal: Decodable {
        let error: String
        let error_description: String?
    }

    private func requestKey(_ fields: [String: String]) async throws -> Reply {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.httpBody = Self.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OnlineError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) { return reply }
        if status == 429 || status >= 500 { throw OnlineError.busy }
        let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
        switch refusal?.error {
        case "invalid_grant" where fields["refresh_token"] != nil:
            throw OnlineError.disconnected
        case "invalid_client", "unauthorized_client":
            throw OnlineError.badClientID
        default:
            throw OnlineError.refused(OnlineError.message(from: refusal?.error_description ?? refusal?.error ?? "HTTP \(status)"))
        }
    }

    private static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let pairs = fields.sorted { $0.key < $1.key }.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }
        return Data(pairs.joined(separator: "&").utf8)
    }
}
