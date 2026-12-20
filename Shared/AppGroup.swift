import Foundation

/// Finds the App Group shared by the app and the share extension.
///
/// SideStore re-signs the app with the user's own team and renames the group
/// (`group.<id>` becomes `group.<id>.<TEAMID>`), so the final name is only known at run time.
/// It is read from the provisioning profile SideStore embeds in each bundle, then guessed from the
/// bundle identifier, and finally the unmodified name is tried (simulator and development builds).
enum AppGroup {
    static let baseIdentifier = "group.io.github.wog3366.library"
    static let baseBundleIdentifier = "io.github.wog3366.library"

    /// The shared container, or nil when no App Group is usable (sharing is then unavailable).
    static let containerURL: URL? = resolveContainerURL()

    static func resolveContainerURL() -> URL? {
        for identifier in candidateIdentifiers() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return url
            }
        }
        return nil
    }

    static func candidateIdentifiers(bundle: Bundle = .main) -> [String] {
        var result: [String] = []
        func add(_ identifier: String) {
            if !result.contains(identifier) { result.append(identifier) }
        }
        if let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url) {
            for group in applicationGroups(fromProvisioningProfile: data) where group.hasPrefix(baseIdentifier) {
                add(group)
            }
        }
        if let bundleIdentifier = bundle.bundleIdentifier, let team = teamSuffix(in: bundleIdentifier) {
            add(baseIdentifier + "." + team)
        }
        add(baseIdentifier)
        return result
    }

    /// Reads `Entitlements › com.apple.security.application-groups` from a provisioning profile.
    /// The profile is a signed CMS message whose payload is a plain XML property list.
    static func applicationGroups(fromProvisioningProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex) else {
            return []
        }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups
    }

    /// `io.github.wog3366.library.ABCDE12345` or `….ABCDE12345.share` → `ABCDE12345`.
    static func teamSuffix(in bundleIdentifier: String) -> String? {
        let prefix = baseBundleIdentifier + "."
        guard bundleIdentifier.hasPrefix(prefix) else { return nil }
        let rest = bundleIdentifier.dropFirst(prefix.count)
        guard let first = rest.split(separator: ".").first else { return nil }
        let candidate = String(first)
        guard candidate.count == 10,
              candidate.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else {
            return nil
        }
        return candidate
    }
}
