import Foundation

struct ServiceCatalogEntry: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let url: String
    let category: String
    let badgeJS: String?
    let userAgent: String?
    let description: String
    /// True for services that already render dark on their own when the app is
    /// dark — always-dark web apps, dark-by-default ones, or ones that follow
    /// `prefers-color-scheme` by default. Dark Reader is kept off for these in
    /// `.auto` mode so it doesn't double-darken and break them. Optional so
    /// entries without the key still decode (nil → not native-dark).
    let nativeDark: Bool?
    /// True for services that broadcast a presence/availability status and flip it
    /// to "away" when their window loses focus (Microsoft Teams). Adding one of
    /// these offers to turn on "always appear active" so backgrounding Chorus
    /// doesn't make the user look away. Optional so entries without the key still
    /// decode (nil → not presence-sensitive).
    let presenceSensitive: Bool?
    /// True when `badgeJS` reads the page title rather than what is on screen
    /// (Slack). A title stays right in the background, so a zero read there may
    /// clear the badge. Optional so entries without the key still decode.
    let badgeReadsTitle: Bool?

    /// The category and the description in the language in use. They come from
    /// ServiceCatalog.json, so the compiler never sees them: their translations
    /// are in their own table, ServiceCatalog.xcstrings, keyed by the English.
    /// `category` itself stays English, since code compares it.
    var localizedCategory: String { Self.localized(category) }
    var localizedDescription: String { Self.localized(description) }

    static func localized(_ text: String) -> String {
        Bundle.main.localizedString(forKey: text, value: text, table: "ServiceCatalog")
    }
}
