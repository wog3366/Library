import Foundation

/// The picture a web page names as its own: what other apps show with a link to it.
enum PagePicture {
    /// What it is called in the page, the best one first.
    private static let names = ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src", "image_src"]

    static func address(in html: String, of page: URL) -> URL? {
        var found: [String: String] = [:]
        for tag in html.matches(of: #/<(?:meta|link)\s[^>]*>/#.ignoresCase()) {
            var values: [String: String] = [:]
            for attribute in tag.output.matches(of: #/([a-z]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/#.ignoresCase()) {
                let (_, name, double, single, bare) = attribute.output
                values[name.lowercased()] = String(double ?? single ?? bare ?? "")
            }
            guard let name = (values["property"] ?? values["name"] ?? values["rel"])?.lowercased(), names.contains(name),
                  let address = values["content"] ?? values["href"], !address.isEmpty else { continue }
            // A page with several pictures names the main one first.
            if found[name] == nil { found[name] = address.replacingOccurrences(of: "&amp;", with: "&") }
        }
        return names.lazy.compactMap { found[$0] }
            .compactMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: page)?.absoluteURL }
            .first { $0.scheme == "https" || $0.scheme == "http" }
    }
}
