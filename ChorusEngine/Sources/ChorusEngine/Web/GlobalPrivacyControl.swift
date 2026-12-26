import WebKit

/// Global Privacy Control: a page load tells the site not to sell or share the
/// visitor's data, with a `Sec-GPC: 1` header on every request it makes and
/// `navigator.globalPrivacyControl` for scripts.
///
/// One switch for the whole app, since pages live in the pool, in link windows
/// and in views of the app's own. `WebViewPool.setGlobalPrivacyControl(_:)`
/// flips it.
///
/// The property is public from macOS 27, but CI compiles against the macOS 26
/// SDK, which does not name it. So it is set by key, behind a probe.
@MainActor
public enum GlobalPrivacyControl {
    private static let key = "globalPrivacyControlEnabled"

    public static let isAvailable: Bool = {
        guard #available(macOS 27, *) else { return false }
        return WKWebpagePreferences.instancesRespond(to: Selector(("setGlobalPrivacyControlEnabled:")))
    }()

    static var isOn = false

    /// Puts the app's choice on a new page's preferences.
    public static func apply(to preferences: WKWebpagePreferences) {
        guard isAvailable else { return }
        preferences.setValue(isOn, forKey: key)
    }

    /// Puts it on an open page. The page as it stands keeps what it loaded
    /// with; its next load follows the choice (measured on 27.3).
    static func apply(to webView: WKWebView) {
        apply(to: webView.configuration.defaultWebpagePreferences)
    }
}
