import Foundation

/// The picture a web page names as its own: what other apps show with a link to it.
enum PagePicture {
    /// What it is called in the page, the best one first.
    private static let names = ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src", "image_src"]

    static func isWebAddress(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    static func address(in html: String, of page: URL) -> URL? {
        var found: [String: URL] = [:]
        for tag in html.matches(of: #/<(?:meta|link)\s[^>]*>/#.ignoresCase()) {
            var values: [String: String] = [:]
            for attribute in tag.output.matches(of: #/\s([a-z]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/#.ignoresCase()) {
                let (_, name, double, single, bare) = attribute.output
                values[name.lowercased()] = String(double ?? single ?? bare ?? "")
            }
            guard let name = (values["property"] ?? values["name"] ?? values["rel"])?.lowercased(),
                  names.contains(name), found[name] == nil,
                  let raw = (values["content"] ?? values["href"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, !raw.hasPrefix("#"),
                  let url = URL(string: raw.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page)?.absoluteURL,
                  isWebAddress(url), url != page else { continue }
            // Keep the first usable picture of each kind in the page.
            found[name] = url
        }
        return names.lazy.compactMap { found[$0] }.first
    }
}
