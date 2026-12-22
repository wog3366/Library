import Foundation

/// Reads from Google Drive and Google Photos with the key of the connected account. Library only reads:
/// nothing in the account is ever changed.
struct GoogleAPI: Sendable {
    static let shared = GoogleAPI(account: GoogleAccount(store: GoogleAccount.keychain, session: connection),
                                  session: connection)

    /// iOS keeps nothing of what is read (`OnlineMedia` keeps pictures in Caches), and there are no cookies.
    private static let connection: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 30
        #if DEBUG
        // UI tests never ask the real Google.
        if DebugSeeder.isRequested { configuration.protocolClasses = [FakeGoogle.self] }
        #endif
        return URLSession(configuration: configuration)
    }()

    let account: GoogleAccount
    let session: URLSession

    // MARK: - Google Drive

    /// More than this many pictures and videos are not listed, the newest coming first.
    static let driveLimit = 10_000

    /// The pictures and videos in Google Drive, the latest first: all the person owns, or (also those
    /// shared with them) the ones they gave a star. `isCut` when there are more than `driveLimit`.
    func driveItems(starred: Bool, since start: Date?, limit: Int = driveLimit) async throws -> (items: [OnlineItem], isCut: Bool) {
        struct Page: Decodable {
            let nextPageToken: String?
            let files: [DriveFile]?
        }

        var conditions = ["(mimeType contains 'image/' or mimeType contains 'video/')", "trashed = false",
                          starred ? "starred = true" : "'me' in owners"]
        if let start { conditions.append("createdTime > '\(start.formatted(.iso8601))'") }
        var items: [OnlineItem] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "q", value: conditions.joined(separator: " and ")),
                URLQueryItem(name: "fields", value: "nextPageToken,files(\(DriveFile.fields))"),
                URLQueryItem(name: "pageSize", value: "1000"),
                // Google asks not to sort large accounts by `createdTime`.
                URLQueryItem(name: "orderBy", value: "modifiedTime desc")
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: Page = try await json(URLRequest(url: Self.address(Self.drive, query)))
            items += (page.files ?? []).compactMap { OnlineItem($0) }
            pageToken = page.nextPageToken
            if items.count >= limit, pageToken != nil || items.count > limit { return (Array(items.prefix(limit)), true) }
        } while pageToken != nil
        return (items, false)
    }

    /// One file as it is now, with a new link to its pictures.
    func driveItem(_ id: String) async throws -> OnlineItem? {
        let url = Self.address(Self.drive + "/" + id, [URLQueryItem(name: "fields", value: DriveFile.fields)])
        let file: DriveFile = try await json(URLRequest(url: url))
        return OnlineItem(file)
    }

    /// The address of a file's content. It does not run out.
    static func driveFileURL(_ id: String) -> URL {
        address(drive + "/" + id, [URLQueryItem(name: "alt", value: "media")])
    }

    private static let drive = "https://www.googleapis.com/drive/v3/files"

    // MARK: - Google Photos

    /// Google Photos lets no app list a library: the person chooses the photos on a page of Google's
    /// (`pickerUri`), which are then listed through the session made here.
    func startPicking() async throws -> PickerSession {
        var request = URLRequest(url: URL(string: Self.picker + "/sessions")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await json(request)
    }

    func picking(_ id: String) async throws -> PickerSession {
        try await json(URLRequest(url: Self.address(Self.picker + "/sessions/" + id, [])))
    }

    /// Lets go of a session that is no longer needed.
    func endPicking(_ id: String) async {
        var request = URLRequest(url: Self.address(Self.picker + "/sessions/" + id, []))
        request.httpMethod = "DELETE"
        _ = try? await data(request)
    }

    /// One page of the photos chosen in a session, and where the next one begins.
    func pickedItems(in session: String, page: String?) async throws -> (items: [OnlineItem], next: String?) {
        struct Page: Decodable {
            let mediaItems: [PickedItem]?
            let nextPageToken: String?
        }

        var query = [URLQueryItem(name: "sessionId", value: session), URLQueryItem(name: "pageSize", value: "100")]
        if let page { query.append(URLQueryItem(name: "pageToken", value: page)) }
        do {
            let page: Page = try await json(URLRequest(url: Self.address(Self.picker + "/mediaItems", query)))
            return ((page.mediaItems ?? []).compactMap { OnlineItem($0) }, page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 })
        } catch OnlineError.notFound {
            throw OnlineError.selectionExpired
        }
    }

    func pickedItems(in session: String) async throws -> [OnlineItem] {
        var items: [OnlineItem] = []
        var next: String?
        repeat {
            let page = try await pickedItems(in: session, page: next)
            items += page.items
            next = page.next
        } while next != nil
        return items
    }

    private static let picker = "https://photospicker.googleapis.com/v1"

    // MARK: - Asking

    /// Reads what is at `url` into a file, which is then the caller's.
    func download(_ url: URL) async throws -> (file: URL, mimeType: String?) {
        let result: (URL, String?) = try await perform(URLRequest(url: url)) { request in
            let (file, response) = try await session.download(for: request)
            return ((file, response.mimeType), response)
        } refusal: { result in
            defer { try? FileManager.default.removeItem(at: result.0) }
            return try? Data(contentsOf: result.0)
        }
        return (result.0, result.1)
    }

    private func json<Value: Decodable>(_ request: URLRequest) async throws -> Value {
        let data = try await data(request)
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw OnlineError.refused(OnlineError.message(from: nil))
        }
    }

    private func data(_ request: URLRequest) async throws -> Data {
        try await perform(request) { try await session.data(for: $0) } refusal: { $0 }
    }

    /// Sends `request` with the account's key. A key that is refused is replaced once, and when Google is
    /// busy, or the connection broke (as when Library was in the background), it is asked again after a while.
    private func perform<Value>(_ request: URLRequest, send: (URLRequest) async throws -> (Value, URLResponse),
                                refusal: (Value) -> Data?) async throws -> Value {
        var refusedKey: String?
        var waits = [1.0, 3.0]
        do {
            while true {
                let key = try await account.accessToken(insteadOf: refusedKey)
                var request = request
                request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
                let value: Value
                let response: URLResponse
                do {
                    (value, response) = try await send(request)
                } catch let error as URLError where error.code == .networkConnectionLost && !waits.isEmpty {
                    try await Task.sleep(for: .seconds(waits.removeFirst()))
                    continue
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(status) { return value }
                let body = refusal(value)
                if status == 401, refusedKey == nil {
                    refusedKey = key
                    continue
                }
                let error = OnlineError(status: status, body: body, host: request.url?.host())
                guard error == .busy, !waits.isEmpty else { throw error }
                try await Task.sleep(for: .seconds(waits.removeFirst()))
            }
        } catch {
            throw OnlineError(error)
        }
    }

    private static func address(_ base: String, _ query: [URLQueryItem]) -> URL {
        var parts = URLComponents(string: base)!
        if !query.isEmpty { parts.queryItems = query }
        // A "+" in a query would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}
