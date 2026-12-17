import Foundation

/// Plain words for what an extension asks to do, for the screen where the user
/// agrees to add it. Pure, so the tests can pin the wording.
public enum WebExtensionPermissionText {
    /// The permission an extension needs to talk to its own Mac app. Chorus can
    /// never grant it: macOS lets only Safari reach those apps.
    public static let nativeMessaging = "nativeMessaging"

    /// One line per permission worth telling the user about, in a fixed order.
    /// Permissions with no effect a user would notice (storage, alarms) are
    /// left out.
    public static func lines(forPermissions permissions: [String]) -> [String] {
        let known: [(String, String)] = [
            ("tabs", String(localized: "See the address and title of each page", bundle: .module)),
            ("activeTab", String(localized: "Read and change a page when you click its button", bundle: .module)),
            ("scripting", String(localized: "Run its own scripts in pages", bundle: .module)),
            ("webNavigation", String(localized: "See which pages you open", bundle: .module)),
            ("webRequest", String(localized: "See the requests pages make", bundle: .module)),
            ("declarativeNetRequest", String(localized: "Block or change what pages load", bundle: .module)),
            ("declarativeNetRequestWithHostAccess", String(localized: "Block or change what pages load", bundle: .module)),
            ("cookies", String(localized: "Read and change cookies", bundle: .module)),
            ("clipboardWrite", String(localized: "Copy text to the clipboard", bundle: .module)),
            ("clipboardRead", String(localized: "Read the clipboard", bundle: .module)),
            ("notifications", String(localized: "Show notifications", bundle: .module)),
            ("contextMenus", String(localized: "Add items to the menu you get with a right click", bundle: .module)),
            ("menus", String(localized: "Add items to the menu you get with a right click", bundle: .module)),
            ("downloads", String(localized: "Start downloads", bundle: .module)),
            ("history", String(localized: "Read your history", bundle: .module)),
            ("bookmarks", String(localized: "Read your bookmarks", bundle: .module)),
            ("idle", String(localized: "Tell when you step away from the Mac", bundle: .module)),
            ("privacy", String(localized: "Change privacy settings", bundle: .module)),
        ]
        let present = Set(permissions)
        var seen = Set<String>()
        return known
            .filter { present.contains($0.0) }
            .map(\.1)
            .filter { seen.insert($0).inserted }
    }

    /// One line for the sites an extension can read and change.
    public static func siteLine(forMatchPatterns patterns: [String]) -> String? {
        guard !patterns.isEmpty else { return nil }
        if patterns.contains(where: isEverySite) {
            return String(localized: "Read and change every site you open in Chorus", bundle: .module)
        }
        let hosts = patterns.compactMap(host(of:)).sortedUnique()
        guard !hosts.isEmpty else { return nil }
        let shown = listed(hosts.prefix(4))
        return hosts.count > 4
            ? String(localized: "Read and change pages on \(shown) and \(hosts.count - 4) more", bundle: .module)
            : String(localized: "Read and change pages on \(shown)", bundle: .module)
    }

    /// Site names with the separator of the language in use.
    static func listed(_ hosts: some Sequence<String>) -> String {
        hosts.joined(separator: String(localized: "list.separator", defaultValue: ", ", bundle: .module, comment: "Between site names in a list"))
    }

    /// Whether a match pattern covers every web page.
    static func isEverySite(_ pattern: String) -> Bool {
        if pattern == "<all_urls>" { return true }
        guard let host = host(of: pattern) else { return false }
        return host == "*"
    }

    /// The host part of `scheme://host/path`, or nil.
    static func host(of pattern: String) -> String? {
        guard let schemeEnd = pattern.range(of: "://") else { return nil }
        let rest = pattern[schemeEnd.upperBound...]
        let host = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return host.isEmpty ? nil : host
    }
}
