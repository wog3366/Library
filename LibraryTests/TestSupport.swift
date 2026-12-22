import SwiftData
import XCTest
@testable import Library

/// Answers requests in place of Google. Each test says how, and sees afterwards what was asked.
final class StubServer: URLProtocol {
    struct Request {
        let url: URL
        let method: String
        /// The key the request was sent with ("Bearer …").
        let key: String?
        let body: Data

        var host: String { url.host() ?? "" }
        var path: String { url.path() }

        var query: [String: String] { Self.fields(url.query(percentEncoded: true) ?? "") }
        var form: [String: String] { Self.fields(String(decoding: body, as: UTF8.self)) }

        private static func fields(_ text: String) -> [String: String] {
            var parts = URLComponents()
            parts.percentEncodedQuery = text
            return Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
    }

    struct Answer {
        var status = 200
        var type = "application/json"
        var body = Data()
        /// Seconds until it answers.
        var delay: Double = 0

        static func json(_ text: String, status: Int = 200, delay: Double = 0) -> Answer {
            Answer(status: status, body: Data(text.utf8), delay: delay)
        }

        static func picture(bytes: Int = 1000, delay: Double = 0) -> Answer {
            Answer(type: "image/jpeg", body: Data(count: bytes), delay: delay)
        }
    }

    private static let lock = NSLock()
    private static var answer: (Request) -> Answer = { _ in Answer(status: 404) }
    private static var asked: [Request] = []

    /// A connection on which `answer` answers everything.
    static func session(_ answer: @escaping (Request) -> Answer) -> URLSession {
        lock.withLock {
            self.answer = answer
            asked = []
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }

    /// What was asked since the last `session`.
    static var requests: [Request] { lock.withLock { asked } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let asked = Request(url: request.url!, method: request.httpMethod ?? "GET",
                            key: request.value(forHTTPHeaderField: "Authorization"), body: body())
        let respond = Self.lock.withLock {
            Self.asked.append(asked)
            return Self.answer
        }
        let answer = respond(asked)
        if answer.delay > 0 { Thread.sleep(forTimeInterval: answer.delay) }
        let response = HTTPURLResponse(url: asked.url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": answer.type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// Here the body only comes as a stream.
    private func body() -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        let size = 4096
        var buffer = [UInt8](repeating: 0, count: size)
        while case let count = stream.read(&buffer, maxLength: size), count > 0 { body.append(buffer, count: count) }
        return body
    }
}

/// Keeps the key to the account, or the passcode, in memory.
final class MemoryStore: SecretStore, @unchecked Sendable {
    /// As Library keeps it in the keychain, also from one version to the next.
    static let grant = Data(#"""
        {"clientID": "1-a.apps.googleusercontent.com", "refreshToken": "refresh",
         "scopes": ["https://www.googleapis.com/auth/drive.readonly",
                    "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"]}
        """#.utf8)

    private let lock = NSLock()
    private var data: Data?
    /// As while the iPhone is locked.
    var isUnreadable = false

    init(_ data: Data? = nil) { self.data = data }

    func load() throws -> Data? {
        if isUnreadable { throw CocoaError(.fileReadNoPermission) }
        return lock.withLock { data }
    }
    func write(_ data: Data?) { lock.withLock { self.data = data } }
}

extension GoogleAPI {
    /// Connected to an account that `answer` answers for. The keys for reading it gives out are "key1", "key2" and so on.
    static func stub(_ answer: @escaping (StubServer.Request) -> StubServer.Answer) -> GoogleAPI {
        var keys = 0
        let session = StubServer.session { request in
            guard request.host == "oauth2.googleapis.com" else { return answer(request) }
            keys += 1
            return .json(#"{"access_token": "key\#(keys)", "expires_in": 3599}"#)
        }
        return GoogleAPI(account: GoogleAccount(store: MemoryStore(MemoryStore.grant), session: session), session: session)
    }
}

@MainActor
func makeMemoryStore() throws -> LibraryStore {
    let schema = Schema([Folder.self, Photo.self, SlideshowPreset.self])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    return LibraryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
}

/// Waits until `condition` holds, and fails the test when it does not come to that.
@MainActor
func waitUntil(_ what: String, seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line,
               _ condition: () -> Bool) async {
    let end = Date.now + seconds
    while !condition() {
        guard Date.now < end else { return XCTFail("Not in time: \(what)", file: file, line: line) }
        try? await Task.sleep(for: .milliseconds(50))
    }
}
