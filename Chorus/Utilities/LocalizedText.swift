import Foundation

/// Joins translated pieces the way the language in use does. English puts
/// ", ", "and" and a space between them; Chinese uses its own marks and no
/// spaces, so a hard-coded separator reads wrong there.
enum LocalizedText {
    /// "A", "A and B", "A, B and C".
    nonisolated static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        let rest = series(names.dropLast())
        return String(localized: "list.last", defaultValue: "\(rest) and \(last)", comment: "Joins the last name to a list: 'A, B' and 'C'")
    }

    /// "A, B, C", for a list that may go on.
    nonisolated static func series(_ names: some Sequence<String>) -> String {
        names.joined(separator: String(localized: "list.separator", defaultValue: ", ", comment: "Between names in a list"))
    }

    /// Short facts about one thing, as VoiceOver reads them: "Gmail, 3 unread, muted".
    nonisolated static func details(_ parts: [String]) -> String {
        parts.joined(separator: String(localized: "details.separator", defaultValue: ", ", comment: "Between facts about one thing, read by VoiceOver: 'Gmail, 3 unread, muted'"))
    }

    /// Whole sentences, one after another.
    nonisolated static func sentences(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { before, next in
            String(localized: "sentence.join", defaultValue: "\(before) \(next)", comment: "Two whole sentences, one after the other")
        }
    }
}
