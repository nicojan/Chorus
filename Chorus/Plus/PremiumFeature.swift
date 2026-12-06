import Foundation

/// A Chorus Plus feature. Each can be bought alone or with the "all" bundle,
/// and each has its own 14-day trial. The raw values are the feature ids in
/// licenses (docs/internal/PLUS-LICENSE.md): never rename one.
enum PremiumFeature: String, CaseIterable, Codable, Sendable, Identifiable {
    case extensions
    case customJavaScript
    case everySpace
    case macApps

    var id: String { rawValue }

    /// The name shown in the Plus sheet and in Settings.
    var title: String {
        switch self {
        case .extensions: "Extensions"
        case .customJavaScript: "Custom JavaScript"
        case .everySpace: "Services in Every Space"
        case .macApps: "Mac Apps in the Rail"
        }
    }

    /// One line on what the feature does, for the Plus sheet.
    var summary: String {
        switch self {
        case .extensions: "Add web extensions to your services, from the catalog or from a file."
        case .customJavaScript: "Run your own script in a service's page."
        case .everySpace: "Keep a service in the rail of every space."
        case .macApps: "Put Mac apps in the rail beside your services."
        }
    }

    var systemImage: String {
        switch self {
        case .extensions: "puzzlepiece.extension"
        case .customJavaScript: "curlybraces"
        case .everySpace: "square.stack.3d.up"
        case .macApps: "macwindow"
        }
    }
}
