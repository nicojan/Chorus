import WebKit
import XCTest
@testable import ChorusEngine

/// The app-wide Global Privacy Control switch, read back from the page.
@MainActor
final class GlobalPrivacyControlTests: XCTestCase {
    private let storeID = UUID()

    override func setUp() async throws {
        try XCTSkipUnless(GlobalPrivacyControl.isAvailable, "Needs macOS 27")
    }

    override func tearDown() async throws {
        // This runs after a skip too. Removing a store crashes in WebKit when
        // nothing in the process has used WebKit yet (macOS 15 and 26).
        guard GlobalPrivacyControl.isAvailable else { return }
        GlobalPrivacyControl.isOn = false
        pools = []
        // WebKit refuses while a page still holds the store, so it retries.
        for _ in 0..<20 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: storeID)) != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func testOffUnlessAskedFor() async throws {
        let pool = makePool()
        let signal = try await signalAfterLoad(in: pool.webView(for: makeSurface()))
        XCTAssertNotEqual(signal, true)
    }

    func testAPageBuiltWhileOnSendsIt() async throws {
        let pool = makePool()
        pool.setGlobalPrivacyControl(true)
        let signal = try await signalAfterLoad(in: pool.webView(for: makeSurface()))
        XCTAssertEqual(signal, true)
    }

    func testAnOpenPageFollowsTheSwitchAtItsNextLoad() async throws {
        let pool = makePool()
        let webView = pool.webView(for: makeSurface())
        _ = try await signalAfterLoad(in: webView)
        pool.setGlobalPrivacyControl(true)
        let on = try await signalAfterLoad(in: webView)
        XCTAssertEqual(on, true)
        pool.setGlobalPrivacyControl(false)
        let off = try await signalAfterLoad(in: webView)
        XCTAssertNotEqual(off, true)
    }

    // MARK: - Helpers

    private var loads = 0
    private var pools: [WebViewPool] = []

    private func makePool() -> WebViewPool {
        let pool = WebViewPool(dataStoreManager: DataStoreManager(), userScriptManager: UserScriptManager(), contentBlocker: ContentBlockerManager())
        pools = pools + [pool]
        return pool
    }

    private func makeSurface() -> WebSurface {
        WebSurface(id: UUID(), url: "about:blank", dataStore: .persistent(storeID), userAgent: nil, css: nil, darkThemed: false,
                   keepsLoaded: false, staysActiveInBackground: false, label: "Test")
    }

    /// Loads a fresh page and returns its `navigator.globalPrivacyControl`, nil
    /// when the page has none.
    private func signalAfterLoad(in webView: WKWebView) async throws -> Bool? {
        loads += 1
        webView.loadHTMLString("<title>load \(loads)</title>", baseURL: URL(string: "https://example.invalid/"))
        for _ in 0..<50 {
            if try await webView.evaluateJavaScript("document.title") as? String == "load \(loads)" {
                return try await webView.evaluateJavaScript("navigator.globalPrivacyControl ?? null") as? Bool
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the page did not load")
        return nil
    }
}
