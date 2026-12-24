import WebKit
import XCTest
@testable import Chorus

/// Slack's page title carries no count, so a Slack service never had a badge
/// (issue #69). Slack stays loaded in the background like every chat service,
/// so the poll that reads a loaded page runs this script, which reads the
/// counts from Slack's sidebar. The markup here follows the class names Ferdium's Slack recipe reads.
@MainActor
final class SlackBadgeTests: XCTestCase {
    private func row(_ name: String, unread: Bool = false, muted: Bool = false, badge: String? = nil) -> String {
        let classes = ["p-channel_sidebar__channel"]
            + (unread ? ["p-channel_sidebar__channel--unread"] : [])
            + (muted ? ["p-channel_sidebar__channel--muted"] : [])
        let count = badge.map { "<span class='c-mention_badge p-channel_sidebar__badge'>\($0)</span>" } ?? ""
        return "<div class='\(classes.joined(separator: " "))'><span class='p-channel_sidebar__name'>\(name)</span>\(count)</div>"
    }

    private func read(_ body: String, title: String = "general (Channel) - Acme - Slack") async throws -> Int? {
        let script = try XCTUnwrap(ServiceCatalog.shared.entry(for: "slack")?.badgeJS, "Slack needs a script: its title has no count")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 700))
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
}
