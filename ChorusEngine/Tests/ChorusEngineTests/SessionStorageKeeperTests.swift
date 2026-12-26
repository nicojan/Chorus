import WebKit
import XCTest
@testable import ChorusEngine

/// Session storage through a hibernation, with real pages.
@MainActor
final class SessionStorageKeeperTests: XCTestCase {
    private let storeID = UUID()
    private let site = URL(string: "https://example.invalid/")!
    private var pool: WebViewPool!

    override func setUp() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Needs macOS 26") }
        pool = WebViewPool(dataStoreManager: DataStoreManager(), userScriptManager: UserScriptManager(), contentBlocker: ContentBlockerManager())
        pool.keepsSessionStorage = true
    }

    override func tearDown() async throws {
        // Runs after a skip too, and removing a store then crashes in WebKit.
        guard pool != nil else { return }
        pool = nil
        for _ in 0..<20 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: storeID)) != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func testAWokenPageFindsItsSessionStorageInItsFirstScript() async throws {
        let surface = makeSurface()
        try await writeDraft(in: pool.webView(for: surface))
        pool.hibernate(surface.id)
        try await waitForKeptData(surface.id)
        let seen = try await draftSeenOnLoad(in: pool.webView(for: surface))
        XCTAssertEqual(seen, "hello")
        XCTAssertNil(pool.sessionStorage.keptBytes(for: surface.id), "not held twice")
    }

    func testAPreloadedPageGetsItToo() async throws {
        let surface = makeSurface()
        try await writeDraft(in: pool.webView(for: surface))
        pool.hibernate(surface.id)
        try await waitForKeptData(surface.id)
        pool.preload(surface)
        let seen = try await draftSeenOnLoad(in: try XCTUnwrap(pool.liveWebView(for: surface.id)))
        XCTAssertEqual(seen, "hello")
    }

    /// The behavior before the trial, and the control for the tests above.
    func testOffItIsLost() async throws {
        pool.keepsSessionStorage = false
        let surface = makeSurface()
        try await writeDraft(in: pool.webView(for: surface))
        pool.hibernate(surface.id)
        try await Task.sleep(for: .milliseconds(300))
        let seen = try await draftSeenOnLoad(in: pool.webView(for: surface))
        XCTAssertEqual(seen, "none")
    }

    func testClearedDataStaysCleared() async throws {
        let surface = makeSurface()
        try await writeDraft(in: pool.webView(for: surface))
        pool.hibernate(surface.id)
        // At once, while WebKit's answer may still be on its way.
        pool.forgetSessionStorage(for: surface.id)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(pool.sessionStorage.keptBytes(for: surface.id))
        let seen = try await draftSeenOnLoad(in: pool.webView(for: surface))
        XCTAssertEqual(seen, "none")
    }

    func testAnotherSignInDoesNotGetIt() async throws {
        let surface = makeSurface()
        try await writeDraft(in: pool.webView(for: surface))
        pool.hibernate(surface.id)
        try await waitForKeptData(surface.id)
        let page = WKWebView()
        pool.sessionStorage.restore(into: page, for: surface.id, store: .persistent(UUID()))
        let seen = try await draftSeenOnLoad(in: page)
        XCTAssertEqual(seen, "none")
        XCTAssertNil(pool.sessionStorage.keptBytes(for: surface.id))
    }

    func testTheOldestGoesFirstPastTheTotal() async throws {
        let first = makeSurface(), second = makeSurface()
        try await writeDraft(in: pool.webView(for: first))
        try await writeDraft(in: pool.webView(for: second))
        pool.hibernate(first.id)
        try await waitForKeptData(first.id)
        let size = try XCTUnwrap(pool.sessionStorage.keptBytes(for: first.id))
        pool.sessionStorage.maxTotalBytes = size + size / 2
        pool.hibernate(second.id)
        try await waitForKeptData(second.id)
        XCTAssertNil(pool.sessionStorage.keptBytes(for: first.id))
    }

    // MARK: - Helpers

    private func makeSurface() -> WebSurface {
        WebSurface(id: UUID(), url: "about:blank", dataStore: .persistent(storeID), userAgent: nil, css: nil, darkThemed: false,
                   keepsLoaded: false, staysActiveInBackground: false, label: "Test")
    }

    private func writeDraft(in webView: WKWebView) async throws {
        try await load("<title>first</title>", titled: "first", in: webView)
        _ = try await webView.evaluateJavaScript("sessionStorage.setItem('draft', 'hello'); 1")
    }

    /// What the page's first inline script reads.
    private func draftSeenOnLoad(in webView: WKWebView) async throws -> String? {
        try await load("<script>window.seen = sessionStorage.getItem('draft') ?? 'none'</script><title>woken</title>", titled: "woken", in: webView)
        return try await webView.evaluateJavaScript("window.seen") as? String
    }

    private func load(_ html: String, titled title: String, in webView: WKWebView) async throws {
        webView.loadHTMLString(html, baseURL: site)
        for _ in 0..<100 {
            if try await webView.evaluateJavaScript("document.title") as? String == title { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("the page did not load")
    }

    private func waitForKeptData(_ id: UUID) async throws {
        for _ in 0..<60 {
            if pool.sessionStorage.keptBytes(for: id) != nil { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("nothing was kept")
    }
}
