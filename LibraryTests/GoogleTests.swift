import XCTest
@testable import Library

/// Signing in, the key to the account, and what Google Drive and Google Photos answer.
final class GoogleTests: XCTestCase {
    private let clientID = "1234-ab5c.apps.googleusercontent.com"

    private func assertThrows<Value>(_ expected: OnlineError, file: StaticString = #filePath, line: UInt = #line,
                                     _ work: () async throws -> Value) async {
        do {
            _ = try await work()
            XCTFail("Nothing was thrown", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? OnlineError, expected, file: file, line: line)
        }
    }

    // MARK: - Signing in

    func testClientIDIsCheckedBeforeGoogleIsAsked() throws {
        XCTAssertEqual(try GoogleSignIn(clientID: "  \(clientID)\n").clientID, clientID)
        for wrong in ["", ".apps.googleusercontent.com", "1234-abc", "1234-abc.apps.googleusercontent.com.example.com",
                      "https://example.com/.apps.googleusercontent.com", "1234 abc.apps.googleusercontent.com",
                      "1234-a_c.apps.googleusercontent.com"] {
            XCTAssertThrowsError(try GoogleSignIn(clientID: wrong), wrong) { XCTAssertEqual($0 as? OnlineError, .badClientID) }
        }
    }

    func testTheAddressAsksForReadingOnly() throws {
        let signIn = try GoogleSignIn(clientID: clientID)
        let parts = try XCTUnwrap(URLComponents(url: signIn.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "accounts.google.com")
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["client_id"], clientID)
        XCTAssertEqual(query["redirect_uri"], "com.googleusercontent.apps.1234-ab5c:/oauth2redirect")
        XCTAssertEqual(query["scope"], "https://www.googleapis.com/auth/drive.readonly "
                       + "https://www.googleapis.com/auth/photospicker.mediaitems.readonly")
        XCTAssertEqual(query["code_challenge"], GoogleSignIn.challenge(for: signIn.verifier))
        XCTAssertGreaterThanOrEqual(signIn.verifier.count, 43, "RFC 7636")
        XCTAssertNotEqual(signIn.state, try GoogleSignIn(clientID: clientID).state)
        // The example of RFC 7636.
        XCTAssertEqual(GoogleSignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testAnAnswerOfAnotherSignInIsRefused() throws {
        let signIn = try GoogleSignIn(clientID: clientID)
        func code(_ query: String) throws -> String { try signIn.code(from: URL(string: signIn.redirect + "?" + query)!) }
        XCTAssertEqual(try code("state=\(signIn.state)&code=4/0Ab"), "4/0Ab")
        XCTAssertThrowsError(try code("state=other&code=4/0Ab"))
        XCTAssertThrowsError(try code("code=4/0Ab"))
        XCTAssertThrowsError(try code("state=\(signIn.state)"))
        XCTAssertThrowsError(try code("state=\(signIn.state)&error=access_denied")) {
            XCTAssertEqual($0 as? OnlineError, .cancelled, "the person said no: nothing to tell")
        }
    }

    // MARK: - The key

    func testConnectingKeepsTheKeyForTheNextStart() async throws {
        let session = StubServer.session { _ in
            .json(#"{"access_token": "a", "expires_in": 3599, "refresh_token": "r/+=", "scope": "one two"}"#)
        }
        let store = MemoryStore()
        let account = GoogleAccount(store: store, session: session)
        var scopes = await account.scopes
        XCTAssertNil(scopes)
        await assertThrows(.notConnected) { try await account.accessToken() }

        let signIn = try GoogleSignIn(clientID: clientID)
        try await account.connect(signIn, callback: URL(string: signIn.redirect + "?state=\(signIn.state)&code=4%2F0Ab")!)
        scopes = await account.scopes
        XCTAssertEqual(scopes, ["one", "two"])
        let asked = try XCTUnwrap(StubServer.requests.last?.form)
        XCTAssertEqual(asked["code"], "4/0Ab")
        XCTAssertEqual(asked["code_verifier"], signIn.verifier)
        XCTAssertEqual(asked["redirect_uri"], signIn.redirect)
        XCTAssertNil(asked["client_secret"], "an iPhone app has none")
        let key = try await account.accessToken()
        XCTAssertEqual(key, "a")
        XCTAssertEqual(StubServer.requests.count, 1, "the key that came along is used first")

        // Started again, there is only what was kept.
        let next = GoogleAccount(store: store, session: session)
        scopes = await next.scopes
        XCTAssertEqual(scopes, ["one", "two"])
        _ = try await next.accessToken()
        XCTAssertEqual(StubServer.requests.last?.form["refresh_token"], "r/+=")
    }

    func testAKeyIsRenewedOnceForEverybodyWaiting() async throws {
        var given = 0
        let session = StubServer.session { _ in
            given += 1
            return .json(#"{"access_token": "key\#(given)", "expires_in": 3599}"#, delay: 0.2)
        }
        let account = GoogleAccount(store: MemoryStore(MemoryStore.grant), session: session)
        let keys = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await account.accessToken() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        XCTAssertEqual(keys, ["key1"])
        // One that Google did not accept is replaced; asked about it again, the new one is given.
        for _ in 0..<2 {
            let key = try await account.accessToken(insteadOf: "key1")
            XCTAssertEqual(key, "key2")
        }
        XCTAssertEqual(StubServer.requests.count, 2)
    }

    func testAccessTakenBackInTheGoogleAccountDisconnects() async {
        let session = StubServer.session { _ in
            .json(#"{"error": "invalid_grant", "error_description": "Token has been expired or revoked."}"#, status: 400)
        }
        let store = MemoryStore(MemoryStore.grant)
        let account = GoogleAccount(store: store, session: session)
        await assertThrows(.disconnected) { try await account.accessToken() }
        let scopes = await account.scopes
        XCTAssertNil(scopes)
        XCTAssertNil(store.read())
    }

    func testDisconnectingGivesTheAccessBack() async {
        let session = StubServer.session { _ in .json("{}") }
        let store = MemoryStore(MemoryStore.grant)
        await GoogleAccount(store: store, session: session).disconnect()
        XCTAssertNil(store.read())
        XCTAssertEqual(StubServer.requests.last?.path, "/revoke")
        XCTAssertEqual(StubServer.requests.last?.form, ["token": "refresh"])
    }

    /// The keychain of this simulator (or iPhone) takes the key and gives it back.
    func testTheKeychainKeepsTheKey() throws {
        let entry = KeychainEntry(name: "test-\(UUID().uuidString)")
        XCTAssertNil(entry.read())
        try entry.write(Data("one".utf8))
        try entry.write(Data("two".utf8))
        XCTAssertEqual(entry.read(), Data("two".utf8))
        try entry.write(nil)
        XCTAssertNil(entry.read())
    }

    // MARK: - Google Drive

    func testDriveIsListedPageByPage() async throws {
        let api = GoogleAPI.stub { request in
            request.query["pageToken"] == nil
                ? .json(#"""
                    {"nextPageToken": "two+/=", "files": [
                        {"id": "a", "name": "a.jpg", "mimeType": "image/jpeg", "createdTime": "2026-01-02T03:04:05.678Z", "size": "12"},
                        {"id": "b", "name": "b.svg", "mimeType": "image/svg+xml"}]}
                    """#)
                : .json(#"{"files": [{"id": "c", "name": "c.mp4", "mimeType": "video/mp4"}]}"#)
        }
        let (items, isCut) = try await api.driveItems(starred: false, since: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(items.map(\.key), ["drive:a", "drive:c"], "a drawing (SVG) cannot be shown")
        XCTAssertFalse(isCut)
        let asked = StubServer.requests.filter { $0.path == "/drive/v3/files" }
        XCTAssertEqual(asked.map { $0.query["pageToken"] }, [nil, "two+/="])
        XCTAssertEqual(asked.map(\.key), ["Bearer key1", "Bearer key1"])
        let search = try XCTUnwrap(asked.first?.query["q"])
        XCTAssertTrue(search.contains("'me' in owners"), search)
        XCTAssertTrue(search.contains("createdTime > '2023-11-14T22:13:20Z'"), search)

        _ = try await api.driveItems(starred: true, since: nil)
        let starred = try XCTUnwrap(StubServer.requests.last { $0.query["q"] != nil }?.query["q"])
        XCTAssertTrue(starred.contains("starred = true"), starred)
        XCTAssertFalse(starred.contains("createdTime"), starred)
    }

    func testALargeDriveIsCut() async throws {
        let api = GoogleAPI.stub { _ in
            .json(#"{"nextPageToken": "more", "files": [{"id": "a", "mimeType": "image/png"}, {"id": "b", "mimeType": "image/png"}]}"#)
        }
        let (items, isCut) = try await api.driveItems(starred: false, since: nil, limit: 3)
        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(isCut)
        XCTAssertEqual(StubServer.requests.filter { $0.path == "/drive/v3/files" }.count, 2)
    }

    func testAKeyThatIsRefusedIsReplacedOnce() async throws {
        let api = GoogleAPI.stub { request in
            request.key == "Bearer key1" ? .json("{}", status: 401) : .json(#"{"id": "a", "mimeType": "image/png"}"#)
        }
        let item = try await api.driveItem("a")
        XCTAssertEqual(item?.key, "drive:a")

        let refusing = GoogleAPI.stub { _ in .json(#"{"error": {"code": 401, "message": "No"}}"#, status: 401) }
        await assertThrows(.refused(OnlineError.message(from: "No"))) { try await refusing.driveItem("a") }
        XCTAssertEqual(StubServer.requests.filter { $0.host == "oauth2.googleapis.com" }.count, 2)
    }

    func testABusyGoogleIsAskedAgain() async throws {
        var asked = 0
        let api = GoogleAPI.stub { _ in
            asked += 1
            return asked == 1 ? .json("{}", status: 429) : .json(#"{"id": "a", "mimeType": "image/png"}"#)
        }
        let item = try await api.driveItem("a")
        XCTAssertNotNil(item)
        XCTAssertEqual(asked, 2)
    }

    func testWhatGoogleRefusesIsTold() {
        func reason(_ status: Int, _ body: String, host: String = "www.googleapis.com") -> OnlineError {
            OnlineError(status: status, body: Data(body.utf8), host: host)
        }
        let disabled = #"{"error": {"code": 403, "message": "…", "details": [{"@type": "…", "reason": "SERVICE_DISABLED"}]}}"#
        XCTAssertEqual(reason(403, disabled), .apiDisabled("Google Drive API"))
        XCTAssertEqual(reason(403, disabled, host: "photospicker.googleapis.com"), .apiDisabled("Google Photos Picker API"))
        XCTAssertEqual(reason(403, #"{"error": {"errors": [{"reason": "accessNotConfigured"}]}}"#), .apiDisabled("Google Drive API"))
        XCTAssertEqual(reason(403, #"{"error": {"errors": [{"reason": "insufficientPermissions"}]}}"#), .permissionMissing)
        XCTAssertEqual(reason(403, #"{"error": {"errors": [{"reason": "userRateLimitExceeded"}]}}"#), .busy)
        XCTAssertEqual(reason(503, ""), .busy)
        XCTAssertEqual(reason(404, "{}"), .notFound)
        XCTAssertEqual(reason(400, #"{"error": {"message": "Bad"}}"#), .refused(OnlineError.message(from: "Bad")))
        XCTAssertEqual(reason(400, "<html>"), .refused(OnlineError.message(from: "HTTP 400")))
        XCTAssertEqual(OnlineError(URLError(.notConnectedToInternet)), .offline)
        XCTAssertNil(OnlineError(CancellationError()).errorDescription)
    }

    func testAFileIsReadWithTheKey() async throws {
        let api = GoogleAPI.stub { _ in .picture(bytes: 123) }
        let (file, mimeType) = try await api.download(GoogleAPI.driveFileURL("a"))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try Data(contentsOf: file).count, 123)
        XCTAssertEqual(mimeType, "image/jpeg")
        XCTAssertEqual(StubServer.requests.last?.query, ["alt": "media"])
        XCTAssertEqual(StubServer.requests.last?.key, "Bearer key1")
    }

    // MARK: - Google Photos

    func testChosenPhotosAreListed() async throws {
        let api = GoogleAPI.stub { request in
            switch (request.method, request.path) {
            case ("POST", "/v1/sessions"):
                return .json(#"""
                    {"id": "s", "pickerUri": "https://photos.google.com/picker/s", "expireTime": "2026-12-23T00:00:00Z",
                     "pollingConfig": {"pollInterval": "3.5s", "timeoutIn": "1799.9s"}}
                    """#)
            case ("GET", "/v1/mediaItems") where request.query["pageToken"] == nil:
                return .json(#"""
                    {"nextPageToken": "2", "mediaItems": [
                        {"id": "p", "createTime": "2025-05-06T07:08:09Z", "type": "PHOTO", "mediaFile": {
                            "baseUrl": "https://lh3.googleusercontent.com/p", "mimeType": "image/heif", "filename": "IMG_1.HEIC",
                            "mediaFileMetadata": {"width": 4032, "height": 3024}}},
                        {"id": "?", "type": "TYPE_UNSPECIFIED"}]}
                    """#)
            case ("GET", "/v1/mediaItems"):
                return .json(#"""
                    {"mediaItems": [{"id": "v", "type": "VIDEO", "mediaFile": {
                        "baseUrl": "https://lh3.googleusercontent.com/v", "mimeType": "video/quicktime", "filename": "IMG_2.MOV"}}]}
                    """#)
            default:
                return .json("{}", status: 404)
            }
        }
        let session = try await api.startPicking()
        XCTAssertEqual(session.pollSeconds, 3.5)
        XCTAssertFalse(session.hasTimedOut)
        XCTAssertNil(session.mediaItemsSet)
        let items = try await api.pickedItems(in: session.id)
        XCTAssertEqual(items.map(\.key), ["photos:p", "photos:v"])
        XCTAssertEqual(items.map(\.kind), [.image, .video])
        XCTAssertEqual(items.map(\.fileExtension), ["heif", "mp4"], "Google gives every video as an MP4")
        XCTAssertEqual(items[0].pixelWidth, 4032)
        XCTAssertEqual(items[0].takenAt, Date(timeIntervalSince1970: 1_746_515_289))
        XCTAssertNil(items[0].addedAt)
        await assertThrows(.notFound) { try await api.picking("gone") }

        let expired = GoogleAPI.stub { _ in .json("{}", status: 404) }
        await assertThrows(.selectionExpired) { try await expired.pickedItems(in: "s") }
    }

    // MARK: - What a file is

    private func driveItem(_ json: String) throws -> OnlineItem? {
        OnlineItem(try JSONDecoder().decode(DriveFile.self, from: Data(json.utf8)))
    }

    func testDriveFilesAreUnderstood() throws {
        let picture = try XCTUnwrap(try driveItem(#"""
            {"id": "a", "name": "IMG.JPG", "mimeType": "image/jpeg", "createdTime": "2026-01-02T03:04:05.500Z", "size": "1234",
             "thumbnailLink": "https://lh3.googleusercontent.com/x=s220",
             "imageMediaMetadata": {"width": 4032, "height": 3024, "rotation": 1, "time": "2025:12:31 23:59:58"}}
            """#))
        XCTAssertEqual(picture.kind, .image)
        XCTAssertEqual(picture.fileExtension, "jpeg")
        XCTAssertEqual([picture.pixelWidth, picture.pixelHeight], [3024, 4032], "a quarter turn swaps the sides")
        XCTAssertEqual(picture.fileSize, 1234)
        XCTAssertEqual(picture.addedAt, Date(timeIntervalSince1970: 1_767_323_045.5))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        XCTAssertEqual(picture.takenAt, calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 59, second: 58)))

        let video = try XCTUnwrap(try driveItem(#"""
            {"id": "b", "name": "clip.mov", "mimeType": "video/quicktime",
             "videoMediaMetadata": {"width": 1920, "height": 1080, "durationMillis": "12345"}}
            """#))
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.fileExtension, "mov")
        XCTAssertEqual(video.duration, 12.345, accuracy: 0.0001)

        XCTAssertEqual(try driveItem(#"{"id": "c", "mimeType": "image/gif"}"#)?.kind, .animation)
        XCTAssertNil(try driveItem(#"{"id": "d", "mimeType": "application/pdf"}"#))
        // A type iOS does not know: the name says it, if it is a plain one.
        XCTAssertEqual(OnlineItem.fileExtension(for: "image/x-unknown-thing", named: "a.CR9"), "cr9")
        XCTAssertEqual(OnlineItem.fileExtension(for: "image/x-unknown-thing", named: "a.b/../c"), "jpg")
        XCTAssertEqual(OnlineItem.name(in: "drive:a:b"), "a:b")
    }

    func testDatesAsGoogleWritesThem() {
        let whole = Date(timeIntervalSince1970: 1_767_323_045)
        XCTAssertEqual(GoogleDate.parse("2026-01-02T03:04:05Z"), whole)
        XCTAssertEqual(GoogleDate.parse("2026-01-02T12:04:05+09:00"), whole)
        XCTAssertEqual(try XCTUnwrap(GoogleDate.parse("2026-01-02T03:04:05.123456789Z")).timeIntervalSince(whole), 0.123456789, accuracy: 0.0001)
        XCTAssertNil(GoogleDate.parse("yesterday"))
        XCTAssertNil(GoogleDate.parse(nil))
        XCTAssertEqual(GoogleDate.seconds("0s"), 0)
        XCTAssertNil(GoogleDate.seconds("soon"))
    }
}
