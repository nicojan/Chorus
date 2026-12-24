import ChorusEngine
import WebKit
import XCTest
@testable import Chorus

/// Slack's page title carries no count, so a Slack service never had a badge
/// (issue #69). The catalog now reads the counts from Slack's sidebar. The
/// markup here follows the class names Ferdium's Slack recipe reads.
@MainActor
final class SlackBadgeTests: XCTestCase {
    private func row(_ name: String, unread: Bool = false, muted: Bool = false, badge: String? = nil) -> String {
        let classes = ["p-channel_sidebar__channel"]
            + (unread ? ["p-channel_sidebar__channel--unread"] : [])
            + (muted ? ["p-channel_sidebar__channel--muted"] : [])
        let count = badge.map { "<span class='c-mention_badge p-channel_sidebar__badge'>\($0)</span>" } ?? ""
        return "<div class='\(classes.joined(separator: " "))'><span class='p-channel_sidebar__name'>\(name)</span>\(count)</div>"
    }

    private func read(_ body: String, title: String = "general (Channel) - Acme - Slack", frame: NSRect = .zero) async throws -> Int? {
        let script = try XCTUnwrap(ServiceCatalog.shared.entry(for: "slack")?.badgeJS, "Slack needs a script: its title has no count")
        let webView = WKWebView(frame: frame)
        webView.loadHTMLString("<title>\(title)</title><body>\(body)<i id='end'></i></body>", baseURL: URL(string: "https://app.slack.com/client"))
        let deadline = Date().addingTimeInterval(20)
        while (try? await webView.evaluateJavaScript("!!document.getElementById('end')")) as? Bool != true {
            guard Date() < deadline else { XCTFail("the page never loaded"); return nil }
            try await Task.sleep(for: .milliseconds(50))
        }
        return try await webView.evaluateJavaScript(script) as? Int
    }

    func testAddsUpTheMentionCounts() async throws {
        let count = try await read(
            row("general", unread: true) + row("design", unread: true, badge: "2") + row("Ana", unread: true, badge: "1,003") + row("random"))
        XCTAssertEqual(count, 1005, "an unread channel with no mention adds nothing")
    }

    func testAMutedChannelAddsNothing() async throws {
        let count = try await read(row("noisy", unread: true, muted: true, badge: "9") + row("Ana", unread: true, badge: "1"))
        XCTAssertEqual(count, 1)
    }

    func testABadgeWithNoNumberCountsOnce() async throws {
        let count = try await read(row("Ana", unread: true, badge: "") + row("Ben", unread: true, badge: "9+"))
        XCTAssertEqual(count, 10)
    }

    func testAllReadIsZero() async throws {
        let count = try await read(row("general") + row("random"))
        XCTAssertEqual(count, 0)
    }

    /// Before the sidebar is there, and on Slack's sign-in page, the answer is
    /// "don't know", which leaves the badge as it was.
    func testNoSidebarIsNoReading() async throws {
        let count = try await read("<h1>Sign in to Slack</h1>")
        XCTAssertNil(count)
    }

    /// Slack draws only the sidebar rows that fit, so a page with no height
    /// has none to read. The sweep has to give its hidden page a size.
    func testTheSweepReadsASidebarThatDrawsOnlyWhatFits() async throws {
        let script = """
            <title>general (Channel) - Acme - Slack</title><style>html,body,#list{height:100%;margin:0}</style><div id=list></div><script>
            const rows = Array.from({length: 12}, (_, i) => i === 11 ? `\(row("Ana", unread: true, badge: "4"))` : `\(row("general"))`);
            new ResizeObserver(([e]) => { list.innerHTML = rows.slice(0, Math.floor(e.contentRect.height / 28)).join('') }).observe(list);
            </script>
            """
        let port = try await LocalPageServer.freePort()
        let server = LocalPageServer(port: port, body: script)
        try await server.start()
        defer { server.stop() }
        let badges = BadgeManager()
        let fetcher = TransientBadgeFetcher(badgeManager: badges, dataStoreManager: DataStoreManager())
        let target = TransientBadgeFetcher.Target(
            id: UUID(), url: "http://127.0.0.1:\(port.rawValue)/", dataStoreIdentifier: UUID(),
            userAgent: nil, badgeJS: ServiceCatalog.shared.entry(for: "slack")?.badgeJS)
        fetcher.targetsProvider = { [target] }
        fetcher.currentBadgeParams = { _ in (isMuted: false, showBadge: true) }
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }

        let deadline = Date().addingTimeInterval(25)
        while badges.badgeCount(for: target.id) == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        XCTAssertEqual(badges.badgeCount(for: target.id), 4)
        try? await WKWebsiteDataStore.remove(forIdentifier: target.dataStoreIdentifier)
    }
}
