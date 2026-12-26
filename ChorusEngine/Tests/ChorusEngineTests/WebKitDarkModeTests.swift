import AppKit
import WebKit
import XCTest
@testable import ChorusEngine

/// A service set to a dark theme, drawn by WebKit's own dark mode.
@MainActor
final class WebKitDarkModeTests: XCTestCase {
    private let light = "<body style='margin:0;background:#fff;color:#000'><iframe style='border:0;width:200px;height:200px' srcdoc=\"<body style='background:#fff'>\"></iframe></body>"

    private let storeID = UUID()

    override func tearDown() async throws {
        // WebKit refuses while a page still holds the store, so it retries.
        for _ in 0..<20 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: storeID)) != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    override func setUp() async throws {
        try XCTSkipUnless(WebKitDarkMode.isAvailable, "Needs macOS 27.3")
    }

    func testAnOpenPageFollowsTheAppsAppearance() async throws {
        let (pool, surface, webView) = makePage(darkThemed: true)
        try await load(light, in: webView)
        try await assertBrightness(of: webView, isDark: false)
        pool.applyDarkState(isDark: true) { _ in surface }
        try await assertBrightness(of: webView, isDark: true)
        let color = try await webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        XCTAssertEqual(color, "rgb(255, 255, 255)", "the site can't tell")
        let injected = try await webView.callAsyncJavaScript("return !!window.DarkReader", contentWorld: DarkReaderSupport.world) as? Bool
        XCTAssertEqual(injected, false, "one engine, not both")
        pool.applyDarkState(isDark: false) { _ in surface }
        try await assertBrightness(of: webView, isDark: false)
    }

    func testAServiceNotSetToDarkStaysLight() async throws {
        let (pool, surface, webView) = makePage(darkThemed: false)
        try await load(light, in: webView)
        pool.applyDarkState(isDark: true) { _ in surface }
        XCTAssertFalse(WebKitDarkMode.isOn(webView.configuration.preferences))
        try await assertBrightness(of: webView, isDark: false)
    }

    func testAPageBuiltWhileDarkStartsDark() {
        let pool = makePool()
        pool.applyDarkState(isDark: true) { _ in nil }
        let webView = pool.webView(for: makeSurface(darkThemed: true))
        XCTAssertTrue(WebKitDarkMode.isOn(webView.configuration.preferences))
    }

    func testDarkReaderCanBeAskedFor() {
        let pool = makePool()
        pool.prefersDarkReader = true
        pool.applyDarkState(isDark: true) { _ in nil }
        let webView = pool.webView(for: makeSurface(darkThemed: true))
        XCTAssertFalse(WebKitDarkMode.isOn(webView.configuration.preferences))
        XCTAssertTrue(webView.configuration.userContentController.userScripts.contains { $0.source == DarkReaderSupport.libraryJS })
    }

    // MARK: - Helpers

    private func makePool() -> WebViewPool {
        WebViewPool(dataStoreManager: DataStoreManager(), userScriptManager: UserScriptManager(), contentBlocker: ContentBlockerManager())
    }

    private func makeSurface(darkThemed: Bool) -> WebSurface {
        WebSurface(id: UUID(), url: "about:blank", dataStore: .persistent(storeID), userAgent: nil, css: nil, darkThemed: darkThemed,
                   keepsLoaded: false, staysActiveInBackground: false, label: "Test")
    }

    private func makePage(darkThemed: Bool) -> (WebViewPool, WebSurface, WKWebView) {
        let pool = makePool()
        let surface = makeSurface(darkThemed: darkThemed)
        let webView = pool.webView(for: surface)
        webView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        return (pool, surface, webView)
    }

    private func load(_ html: String, in webView: WKWebView) async throws {
        webView.loadHTMLString(html, baseURL: URL(string: "https://example.invalid/"))
        for _ in 0..<50 {
            if try await webView.evaluateJavaScript("document.readyState === 'complete' && !!document.querySelector('iframe')") as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the page did not load")
    }

    /// Checks a point on the page and one in its frame, for up to 5 s.
    private func assertBrightness(of webView: WKWebView, isDark: Bool, line: UInt = #line) async throws {
        var seen: [CGFloat] = []
        for _ in 0..<25 {
            let image = try await webView.takeSnapshot(configuration: nil)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            seen = [(0.9, 0.9), (0.25, 0.3)].compactMap { x, y in
                bitmap.colorAt(x: Int(x * Double(bitmap.pixelsWide)), y: Int(y * Double(bitmap.pixelsHigh)))?
                    .usingColorSpace(.sRGB)?.brightnessComponent
            }
            if seen.count == 2, seen.allSatisfy({ isDark ? $0 < 0.3 : $0 > 0.9 }) { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTFail("brightness \(seen), wanted \(isDark ? "dark" : "light")", line: line)
    }
}
