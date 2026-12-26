import WebKit

/// The engine behind Safari 27.3's Adaptive Dark Mode, for a service set to a
/// dark theme. It recolors a light page as it draws. Pages with a dark theme or
/// a dark background stay as they are, frames are covered, and a script that
/// reads a color gets the site's own.
///
/// WebKit has no public switch for it (checked in the 27.3 SDK and the WebKit
/// posts of 2026-11-03 and 2026-12-14), only the preference
/// `AXCustomColorModeEnabled`. So every step is probed, and where one is
/// missing, Dark Reader does the job as before. The preference darkens whatever
/// the appearance is, so the caller turns it off when the app is light. An open
/// page follows it at once, both ways (measured on 27.3.1).
@MainActor
enum WebKitDarkMode {
    private static let featureKey = "AXCustomColorModeEnabled"
    private static let listSelector = Selector(("_features"))
    private static let setSelector = Selector(("_setEnabled:forFeature:"))
    private static let getSelector = Selector(("_isEnabledForFeature:"))

    private typealias Setter = @convention(c) (AnyObject, Selector, ObjCBool, AnyObject) -> Void
    private typealias Getter = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool

    /// Earlier systems may carry an unfinished engine under the same key, so
    /// the version Safari shipped it in is the floor.
    static let isAvailable: Bool = {
        guard #available(macOS 27.3, *) else { return false }
        guard feature != nil,
              class_getInstanceMethod(WKPreferences.self, setSelector) != nil,
              class_getInstanceMethod(WKPreferences.self, getSelector) != nil else {
            AppLogger.webView.warning("WebKit's dark mode switch is gone; using Dark Reader")
            return false
        }
        return true
    }()

    private static let feature: NSObject? = {
        let preferences: AnyObject = WKPreferences.self
        guard preferences.responds(to: listSelector),
              let features = preferences.perform(listSelector)?.takeUnretainedValue() as? [NSObject] else { return nil }
        let key = Selector(("key"))
        return features.first { $0.responds(to: key) && $0.value(forKey: "key") as? String == featureKey }
    }()

    static func set(_ isOn: Bool, on preferences: WKPreferences) {
        guard isAvailable, let feature, let method = class_getInstanceMethod(WKPreferences.self, setSelector) else { return }
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(preferences, setSelector, ObjCBool(isOn), feature)
    }

    static func isOn(_ preferences: WKPreferences) -> Bool {
        guard isAvailable, let feature, let method = class_getInstanceMethod(WKPreferences.self, getSelector) else { return false }
        return unsafeBitCast(method_getImplementation(method), to: Getter.self)(preferences, getSelector, feature).boolValue
    }
}
