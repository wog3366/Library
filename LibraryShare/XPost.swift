import Foundation
import WebKit

/// A shared public post. The ordinary page has no video links in its HTML.
struct XPost {
    let id: String
    private let position: Int?
    let wantsVideo: Bool

    init?(_ url: URL) {
        guard PagePicture.isWebAddress(url), let host = url.host?.lowercased(),
              ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host)
        else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        let status = path.starts(with: ["i", "web"]) ? 2 : 1
        guard path.indices.contains(status + 1), ["status", "statuses"].contains(path[status]),
              path[status + 1].wholeMatch(of: #/[0-9]{1,20}/#) != nil else { return nil }
        id = path[status + 1]
        let suffix = path.dropFirst(status + 2)
        wantsVideo = suffix.first == "video"
        if let kind = suffix.first, ["photo", "video"].contains(kind) {
            guard let n = suffix.dropFirst().first.flatMap({ Int($0) }), (1...4).contains(n) else { return nil }
            position = n - 1
        } else {
            position = nil
        }
    }

    /// Some shares contain text and the post link together.
    static func link(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap(\.url).first { XPost($0) != nil }
    }

    private struct Post: Decodable {
        let id_str: String
        let mediaDetails: [Media]
    }

    private struct Media: Decodable {
        let type: String
        let media_url_https: URL?
        let video_info: Video?
        var moves: Bool { type == "video" || type == "animated_gif" }
    }

    private struct Video: Decodable {
        let variants: [Variant]
    }

    private struct Variant: Decodable {
        let content_type: String
        let url: URL
        let bitrate: Int?
    }

    /// One shared item, with lower bitrates to try if the largest MP4 is unavailable.
    /// A GIF on X is a silent MP4. Its media_url_https is only the poster.
    func candidates(in data: Data) -> [URL] {
        guard let post = try? JSONDecoder().decode(Post.self, from: data), post.id_str == id else { return [] }
        let items = post.mediaDetails
        let item: Media?
        if let position {
            let atPosition = items.indices.contains(position) ? items[position] : nil
            if wantsVideo, atPosition?.moves != true {
                item = items.filter(\.moves).dropFirst(position).first
            } else {
                item = atPosition
            }
        } else {
            item = items.first(where: \.moves) ?? items.first
        }
        guard let item else { return [] }
        if item.type == "photo", let photo = item.media_url_https, valid(photo, host: "pbs.twimg.com") {
            return [photo]
        }
        guard item.moves, let video = item.video_info else { return [] }
        let files = video.variants.filter {
            $0.content_type == "video/mp4" && valid($0.url, host: "video.twimg.com") && $0.url.pathExtension.lowercased() == "mp4"
        }.sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
        var seen = Set<URL>()
        return Array(files.map(\.url).filter { seen.insert($0).inserted }.prefix(3))
    }

    private func valid(_ url: URL, host: String) -> Bool {
        PagePicture.isWebAddress(url) && url.scheme == "https" && url.host == host && url.port == nil
    }

    /// Let X's own widget load the post. It only receives the numeric ID, in a fresh session
    /// without the user's login. Read the public media list from the widget's cached response.
    @MainActor
    func candidates() async throws -> [URL] {
        guard let embed = URL(string: "https://platform.twitter.com/embed/Tweet.html?dnt=true&id=\(id)&lang=ja") else { return [] }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 480), configuration: configuration)
        defer { view.stopLoading() }
        view.load(URLRequest(url: embed, timeoutInterval: 12))
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(250))
            guard let page = view.url, valid(page, host: "platform.twitter.com"), page.path == embed.path else { continue }
            let result = try? await view.callAsyncJavaScript(Self.readMedia, arguments: [:], in: nil, contentWorld: .page)
            if let json = result as? String { return candidates(in: Data(json.utf8)) }
        }
        return []
    }

    static let readMedia = """
    const resource = performance.getEntriesByType('resource').find(entry =>
        entry.name.startsWith('https://cdn.syndication.twimg.com/tweet-result?'));
    if (!resource) return null;
    const response = await fetch(resource.name, {
        credentials: 'omit', cache: 'force-cache', signal: AbortSignal.timeout(5000)
    }).catch(() => null);
    if (!response?.ok) return '{}';
    const post = await response.json();
    return JSON.stringify({ id_str: post.id_str, mediaDetails: post.mediaDetails });
    """
}
