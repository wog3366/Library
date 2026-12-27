import Foundation

/// Candidate media explicitly identified by a shared web page.
enum PagePicture {
    /// What it is called in the page, the best one first.
    private static let movies = ["og:video:secure_url", "og:video", "og:video:url", "twitter:player:stream", "video_src", "video"]
    private static let names = ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src", "image_src"]

    static func isWebAddress(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    static func address(in html: String, of page: URL) -> URL? {
        candidates(in: html, of: page).first
    }

    static func candidates(in html: String, of page: URL) -> [URL] {
        var found: [String: URL] = [:]
        for match in html.matches(of: #/<(meta|link|video|source)\s[^>]*>/#.ignoresCase()) {
            let tag = match.output.0
            let element = match.output.1.lowercased()
            var values: [String: String] = [:]
            for attribute in tag.matches(of: #/\s([a-z]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/#.ignoresCase()) {
                let (_, name, double, single, bare) = attribute.output
                values[name.lowercased()] = String(double ?? single ?? bare ?? "")
            }
            let video = element == "video" || element == "source"
            let key = video ? "video" : (values["property"] ?? values["name"] ?? values["rel"])?.lowercased()
            let address = video ? values["src"] : values["content"] ?? values["href"]
            guard let name = key, names.contains(name) || movies.contains(name), found[name] == nil,
                  let raw = address?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, !raw.hasPrefix("#"),
                  let url = URL(string: raw.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page)?.absoluteURL,
                  isWebAddress(url), url != page else { continue }
            // Keep the first usable picture of each kind in the page.
            if element == "source", values["type"]?.lowercased().hasPrefix("video/") != true,
               !["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) { continue }
            if ["m3u8", "mpd"].contains(url.pathExtension.lowercased()) { continue }
            found[name] = url
        }
        var seen = Set<URL>()
        let clips = movies.compactMap { found[$0] }.filter { seen.insert($0).inserted }
        let pictures = names.compactMap { found[$0] }
        // Do not report success for a video's still poster if its actual file was unavailable.
        if !clips.isEmpty {
            let animations = pictures.filter { $0.pathExtension.lowercased() == "gif" }
            return Array((animations + clips).prefix(3))
        }
        return Array(pictures.prefix(1))
    }
}
