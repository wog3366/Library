#if DEBUG
import Foundation
import os
import UIKit

/// Answers in place of Google while UI tests run (`GoogleAPI`): a small Google Drive, and photos that are
/// chosen at once in Google Photos. Nothing goes out to the network. Compiled into Debug builds only.
final class FakeGoogle: URLProtocol {
    struct File {
        let id: String
        let mimeType: String
        /// When it was added.
        let daysAgo: Double
        let size: CGSize
        var isStarred = false

        /// Tells which picture is drawn, and the color of a GIF or a video.
        var number: Int { Int(id.filter(\.isNumber)) ?? 0 }
        var hue: CGFloat { CGFloat(number * 37 % 100) / 100 }
    }

    private static let wide = CGSize(width: 1280, height: 960)
    private static let tall = CGSize(width: 960, height: 1280)
    private static let clip = CGSize(width: 640, height: 360)

    static let drive = [
        File(id: "file1", mimeType: "image/jpeg", daysAgo: 1, size: wide, isStarred: true),
        File(id: "file2", mimeType: "video/mp4", daysAgo: 2, size: clip, isStarred: true),
        File(id: "file3", mimeType: "image/jpeg", daysAgo: 3, size: tall),
        File(id: "file4", mimeType: "image/gif", daysAgo: 4, size: CGSize(width: 480, height: 480), isStarred: true),
        File(id: "file5", mimeType: "image/jpeg", daysAgo: 6, size: wide),
        File(id: "file6", mimeType: "image/jpeg", daysAgo: 20, size: wide),
        File(id: "file7", mimeType: "image/jpeg", daysAgo: 25, size: tall, isStarred: true),
        File(id: "file8", mimeType: "image/jpeg", daysAgo: 70, size: wide),
        File(id: "file9", mimeType: "video/mp4", daysAgo: 150, size: CGSize(width: 360, height: 640)),
        File(id: "file10", mimeType: "image/jpeg", daysAgo: 300, size: wide),
        File(id: "file11", mimeType: "image/jpeg", daysAgo: 500, size: tall),
        File(id: "file12", mimeType: "image/jpeg", daysAgo: 800, size: wide)
    ]

    /// What is chosen in Google Photos: these the first time, the last three of them after that.
    static let photos = [
        File(id: "photo21", mimeType: "image/jpeg", daysAgo: 5, size: tall),
        File(id: "photo22", mimeType: "image/jpeg", daysAgo: 12, size: wide),
        File(id: "photo23", mimeType: "video/mp4", daysAgo: 13, size: clip),
        File(id: "photo24", mimeType: "image/jpeg", daysAgo: 40, size: wide),
        File(id: "photo25", mimeType: "image/gif", daysAgo: 41, size: CGSize(width: 480, height: 480))
    ]

    private static let choices = OSAllocatedUnfairLock(initialState: 0)
    private static let videos = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let client, let url = request.url else { return }
        let (type, body) = Self.answer(url, method: request.httpMethod ?? "GET") ?? ("application/json", nil)
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": type, "Content-Length": "\(body?.count ?? 0)"
        ])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body ?? Data())
        client.urlProtocolDidFinishLoading(self)
    }

    private static func answer(_ url: URL, method: String) -> (String, Data?)? {
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                               uniquingKeysWith: { first, _ in first })
        switch (url.host(), url.path()) {
        case ("oauth2.googleapis.com", "/token"):
            return json(["access_token": "fake", "expires_in": 3599, "refresh_token": "fake", "token_type": "Bearer",
                         "scope": GoogleSignIn.driveScope + " " + GoogleSignIn.photosScope])
        case ("oauth2.googleapis.com", _):
            return json([:])
        case ("www.googleapis.com", "/drive/v3/files"):
            let search = query["q"] ?? ""
            var files = drive
            if search.contains("starred = true") { files = files.filter(\.isStarred) }
            if let start = search.firstMatch(of: #/createdTime > '([^']+)'/#), let date = GoogleDate.parse(String(start.1)) {
                files = files.filter { added($0) > date }
            }
            return json(["files": files.map { driveFile($0) }])
        case ("www.googleapis.com", let path):
            guard let file = drive.first(where: { path.hasSuffix("/" + $0.id) }) else { return nil }
            return query["alt"] == "media" ? content(of: file) : json(driveFile(file))
        case ("photospicker.googleapis.com", "/v1/sessions"):
            return json(session("choice\(choices.withLock { $0 += 1; return $0 })", isMade: false))
        case ("photospicker.googleapis.com", "/v1/mediaItems"):
            let chosen = query["sessionId"] == "choice1" ? photos : Array(photos.suffix(3))
            return json(["mediaItems": chosen.map { pickedItem($0) }])
        case ("photospicker.googleapis.com", let path):
            return json(method == "DELETE" ? [:] : session((path as NSString).lastPathComponent, isMade: true))
        case ("lh3.googleusercontent.com", let path):
            // "/file1=s640", "/photo21=w640-h640-no", "/photo21=d"
            let parts = (path as NSString).lastPathComponent.split(separator: "=")
            guard parts.count == 2, let file = (drive + photos).first(where: { $0.id == parts[0] }) else { return nil }
            if parts[1].hasPrefix("d") { return content(of: file) }
            let side = parts[1].split(separator: "-").first.flatMap { Double($0.dropFirst()) } ?? 640
            return ("image/jpeg", SampleMedia.jpeg(picture(of: file, side: side)))
        default:
            return nil
        }
    }

    // MARK: - As Google writes it

    private static func added(_ file: File) -> Date { .now.addingTimeInterval(-file.daysAgo * 86_400) }

    private static func driveFile(_ file: File) -> [String: Any] {
        var fields: [String: Any] = [
            "id": file.id, "name": file.id, "mimeType": file.mimeType, "size": "1000",
            "createdTime": added(file).formatted(.iso8601), "thumbnailLink": "https://lh3.googleusercontent.com/\(file.id)=s220"
        ]
        let size: [String: Any] = ["width": Int(file.size.width), "height": Int(file.size.height)]
        if file.mimeType.hasPrefix("video/") {
            fields["videoMediaMetadata"] = size.merging(["durationMillis": "4000"]) { $1 }
        } else {
            fields["imageMediaMetadata"] = size
        }
        return fields
    }

    private static func pickedItem(_ file: File) -> [String: Any] {
        [
            "id": file.id, "createTime": added(file).formatted(.iso8601),
            "type": file.mimeType.hasPrefix("video/") ? "VIDEO" : "PHOTO",
            "mediaFile": [
                "baseUrl": "https://lh3.googleusercontent.com/" + file.id, "mimeType": file.mimeType, "filename": file.id,
                "mediaFileMetadata": ["width": Int(file.size.width), "height": Int(file.size.height)]
            ]
        ]
    }

    private static func session(_ id: String, isMade: Bool) -> [String: Any] {
        [
            "id": id, "pickerUri": "https://photos.google.com/picker/" + id, "mediaItemsSet": isMade,
            "pollingConfig": ["pollInterval": "0.5s", "timeoutIn": "1800s"],
            "expireTime": Date.now.addingTimeInterval(86_400).formatted(.iso8601)
        ]
    }

    private static func json(_ value: [String: Any]) -> (String, Data?) {
        ("application/json; charset=UTF-8", try? JSONSerialization.data(withJSONObject: value))
    }

    // MARK: - What is in the files

    private static func content(of file: File) -> (String, Data?) {
        switch file.mimeType {
        case "image/gif":
            return (file.mimeType, SampleMedia.gif(size: file.size, hue: file.hue))
        case "video/mp4":
            if let made = videos.withLock({ $0[file.id] }) { return (file.mimeType, made) }
            guard let url = try? SampleMedia.video(size: file.size, seconds: 4, hue: file.hue) else { return (file.mimeType, nil) }
            let data = try? Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)
            videos.withLock { $0[file.id] = data }
            return (file.mimeType, data)
        default:
            return (file.mimeType, SampleMedia.jpeg(picture(of: file, side: max(file.size.width, file.size.height))))
        }
    }

    private static func picture(of file: File, side: Double) -> CGImage {
        let scale = min(side / max(file.size.width, file.size.height), 1)
        let size = CGSize(width: (file.size.width * scale).rounded(), height: (file.size.height * scale).rounded())
        if file.mimeType == "image/jpeg", let picture = DebugSeeder.picture(number: file.number, size: size) { return picture }
        return SampleMedia.frame(0, of: 12, size: size, hue: file.hue)
    }
}

/// Google's pages while UI tests run: signing in is allowed at once, and photos are chosen as soon as
/// Library asks whether they were.
@MainActor
final class FakePages: WebPages {
    private var closing: CheckedContinuation<Void, Never>?

    func open(_ url: URL, scheme: String) async throws -> URL? {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let state = query.first(where: { $0.name == "state" })?.value {
            return URL(string: "\(scheme):/oauth2redirect?state=\(state)&code=fake")
        }
        await withCheckedContinuation { closing = $0 }
        return nil
    }

    func close() {
        closing?.resume()
        closing = nil
    }
}
#endif
