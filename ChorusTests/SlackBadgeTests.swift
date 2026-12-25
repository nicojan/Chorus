import WebKit
import XCTest
@testable import Chorus

/// Slack keeps its own unread total in the page title, next to last:
/// "general (Channel) - Acme - 3 new items - Slack" (issue #69). Chorus read
/// only a "(3)" at the start of a title, so Slack never had a badge. The
/// wordings here are the ones in Slack's own translation files, read
/// 2026-12-25. The sidebar is no use for this: it draws only the rows on
/// screen, so a mention further down is not in the page.
@MainActor
final class SlackBadgeTests: XCTestCase {
    private func read(_ title: String) async throws -> Int? {
        let script = try XCTUnwrap(ServiceCatalog.shared.entry(for: "slack")?.badgeJS)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 700))
        webView.loadHTMLString("<title></title><body><i id='end'></i></body>", baseURL: URL(string: "https://app.slack.com/client"))
        let deadline = Date().addingTimeInterval(20)
        while (try? await webView.evaluateJavaScript("!!document.getElementById('end')")) as? Bool != true {
            guard Date() < deadline else { XCTFail("the page never loaded"); return nil }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await webView.callAsyncJavaScript("document.title = t", arguments: ["t": title], contentWorld: .page)
        return try await webView.evaluateJavaScript(script) as? Int
    }

    func testReadsTheTotalInEveryLanguageSlackHas() async throws {
        for title in [
            "general (Channel) - Acme - 3 new items - Slack",
            "general (Channel) - Acme - 3 neue Elemente - Slack",
            "general (Channel) - Acme - 3 nuevos elementos - Slack",
            "general (Channel) - Acme - 3 elementos nuevos - Slack",
            "general (Channel) - Acme - 3 nouveaux éléments - Slack",
            "general (Channel) - Acme - 3 nuovi elementi - Slack",
            "general (Channel) - Acme - 3 個の新しいアイテム - Slack",
            "general (Channel) - Acme - 3개의 새 항목 - Slack",
            "general (Channel) - Acme - 3 novos itens - Slack",
            "general (Channel) - Acme - 3 个新项目 - Slack",
            "general (Channel) - Acme - 3 個新項目 - Slack",
        ] {
            let count = try await read(title)
            XCTAssertEqual(count, 3, title)
        }
    }

    func testReadsOneItem() async throws {
        for title in [
            "! Ana (DM) - Acme - 1 new item - Slack",
            "Acme - 1 neues Element - Slack",
            "Acme - 1 nuevo elemento - Slack",
            "Acme - 1 elemento nuevo - Slack",
            "Acme - 1 nouvel élément - Slack",
            "Acme - 1 nuovo elemento - Slack",
            "Acme - 1 novo item - Slack",
        ] {
            let count = try await read(title)
            XCTAssertEqual(count, 1, title)
        }
    }

    func testReadsAThousandHoweverItIsWritten() async throws {
        for number in ["1,234", "1.234", "1\u{202F}234", "1\u{A0}234"] {
            let count = try await read("general (Channel) - Acme - \(number) new items - Slack")
            XCTAssertEqual(count, 1234, number)
        }
    }

    /// Slack adds to the end of the title during a call.
    func testReadsTheTotalDuringACall() async throws {
        for tail in [" (Voice mode)", " [Main] 🏠 🎤", " 🔊"] {
            let count = try await read("general (Channel) - Acme - 2 new items - Slack\(tail)")
            XCTAssertEqual(count, 2, tail)
        }
    }

    /// The names of channels and workspaces are not counts.
    func testATitleWithNoTotalIsZero() async throws {
        for title in [
            "general (Channel) - Acme - Slack",
            "* general (Channel) - Acme - Slack",
            "general (Channel) - 42 Labs - Slack",
            "2027 plan (Channel) - Studio 54 - Slack",
            "3 new items (Channel) - Acme - Slack",
            "Activity - 5 unreads - Acme - Slack",
        ] {
            let count = try await read(title)
            XCTAssertEqual(count, 0, title)
        }
    }

    /// While Slack loads and on its sign-in page the title is just "Slack".
    /// The answer is "don't know", which leaves the badge as it was.
    func testATitleWithNoWorkspaceIsNoReading() async throws {
        for title in ["", "Slack", "Sign in | Slack"] {
            let count = try await read(title)
            XCTAssertNil(count, title)
        }
    }

    /// Slack keeps its title right in the background, so reading a message on
    /// a phone clears the badge. Gmail's script reads rows on screen, which may
    /// not be there in the background, so its zero still waits for the user.
    func testSlackMayClearItsBadgeInTheBackground() throws {
        let slack = try XCTUnwrap(ServiceCatalog.shared.entry(for: "slack"))
        let gmail = try XCTUnwrap(ServiceCatalog.shared.entry(for: "gmail"))
        let discord = try XCTUnwrap(ServiceCatalog.shared.entry(for: "discord"))
        XCTAssertTrue(NotificationManager.backgroundReadMayClear(slack))
        XCTAssertFalse(NotificationManager.backgroundReadMayClear(gmail))
        XCTAssertTrue(NotificationManager.backgroundReadMayClear(discord))
        XCTAssertTrue(NotificationManager.backgroundReadMayClear(nil))
    }
}
