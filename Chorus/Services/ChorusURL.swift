import Foundation

/// The `chorus://` links that let another app, a script or a launcher such as
/// Raycast pick a service or a space:
///
/// - `chorus://service/<name or id>` opens a service, switching to its space.
/// - `chorus://service/<name or id>?space=<name or id>` picks among services
///   that share a name, by the space they are in.
/// - `chorus://space/<name or id>` switches to a space.
///
/// This type only reads links and matches names, so tests can pin both; the
/// selecting is `AppState.open(_:)`.
enum ChorusURL {
    static let scheme = "chorus"

    enum Command: Equatable {
        /// `space` narrows the match to services in that space.
        case service(String, space: String?)
        case space(String)
    }

    /// Whether the link is one of ours, whatever it asks for. Chorus comes
    /// forward for any of them, even one it cannot read.
    static func isChorusURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme
    }

    /// The command a link asks for, or nil when the link is not ours, names no
    /// kind Chorus knows, or names nothing.
    static func command(from url: URL) -> Command? {
        guard isChorusURL(url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let kind = components.host?.lowercased()
        else { return nil }
        // `path` comes back decoded, so "Side%20Projects" reads as written.
        let name = components.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        switch kind {
        case "service":
            let space = components.queryItems?
                .first { $0.name.lowercased() == "space" }?
                .value?
                .trimmingCharacters(in: .whitespaces)
            return .service(name, space: space?.isEmpty == false ? space : nil)
        case "space":
            return .space(name)
        default:
            return nil
        }
    }

    struct Candidate: Equatable {
        let id: UUID
        let name: String
    }

    enum Match: Equatable {
        case found(UUID)
        case notFound
        /// More than one thing answers to the name.
        case ambiguous
    }

    /// Finds the one candidate a link names. An id wins outright. Otherwise a
    /// whole name wins over a part of one, the way you would read the link:
    /// "teams" opens Teams even when there is also a Teams Work, while "tea"
    /// fits both and opens neither. Case and accents do not count, and the
    /// part match is the Quick Switcher's. The same id twice (a service in two
    /// spaces) is one match, not two.
    static func match(_ query: String, in candidates: [Candidate]) -> Match {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return .notFound }
        if let id = UUID(uuidString: query), candidates.contains(where: { $0.id == id }) {
            return .found(id)
        }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let whole = Set(candidates.filter { $0.name.compare(query, options: options) == .orderedSame }.map(\.id))
        if let result = single(whole) { return result }
        let part = Set(candidates.filter { $0.name.range(of: query, options: options) != nil }.map(\.id))
        return single(part) ?? .notFound
    }

    private static func single(_ ids: Set<UUID>) -> Match? {
        switch ids.count {
        case 0: nil
        case 1: .found(ids.first!)
        default: .ambiguous
        }
    }
}
