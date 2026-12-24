import OSLog
import WebKit
import XCTest
@testable import ChorusEngine

/// Pages whose process can no longer draw, as four were on 2026-12-12 after
/// WebKit's GPU process stalled. See `RenderStallMonitor`.
final class RenderStallRuleTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func failure(_ secondsAgo: TimeInterval, pid: Int32 = 81030) -> RenderStallMonitor.Failure {
        .init(date: now.addingTimeInterval(-secondsAgo), pid: pid)
    }

    /// The line as WebKit wrote it on 2026-12-12.
    func testReadsThePIDFromWebKitsLine() {
        let line = "WebContent[81030] RemoteGraphicsContextProxy::send - failed, name:RemoteGraphicsContext_Clip, error:FailedToAcquireBufferSpan"
        XCTAssertEqual(RenderStallMonitor.pid(inMessage: line), 81030)
    }

    func testIgnoresALineWithNoProcess() {
        XCTAssertNil(RenderStallMonitor.pid(inMessage: "RemoteGraphicsContextProxy::send - failed"))
        XCTAssertNil(RenderStallMonitor.pid(inMessage: "WebContent[] failed"))
        XCTAssertNil(RenderStallMonitor.pid(inMessage: "WebContent[12x] failed"))
        XCTAssertNil(RenderStallMonitor.pid(inMessage: "WebContent[0] failed"))
    }

    /// The 2026-12-12 processes failed about every 10 s, for hours.
    func testAProcessThatKeepsFailingIsStalled() {
        let failures = stride(from: 0.0, through: 120, by: 10).map { failure($0) }
        XCTAssertEqual(RenderStallMonitor.stalledPIDs(failures, now: now), [81030])
    }

    /// A GPU process that is busy, or one WebKit is restarting, fails a few
    /// sends within seconds and recovers. That is no reason to end a page.
    func testABriefBurstIsNotAStall() {
        let failures = (0..<20).map { failure(Double($0) * 0.5) }
        XCTAssertTrue(RenderStallMonitor.stalledPIDs(failures, now: now).isEmpty)
    }

    func testTwoFailuresAreNotEnough() {
        XCTAssertTrue(RenderStallMonitor.stalledPIDs([failure(0), failure(60)], now: now).isEmpty)
    }

    /// A process that failed once long ago and has drawn since is fine now.
    func testOldFailuresDoNotCount() {
        let failures = [failure(1000), failure(900), failure(800)]
        XCTAssertTrue(RenderStallMonitor.stalledPIDs(failures, now: now).isEmpty)
    }

    func testOnlyTheStuckProcessesAreNamed() {
        let stuck = [0.0, 20, 40].map { failure($0, pid: 81036) }
        let brief = [0.0, 1, 2].map { failure($0, pid: 90000) }
        XCTAssertEqual(RenderStallMonitor.stalledPIDs(stuck + brief, now: now), [81036])
    }

    /// The monitor finds WebKit's lines in this process's own log. Writes one
    /// under WebKit's subsystem, as the forwarded WebContent line arrives, and
    /// reads it back the way the app does.
    func testReadsFailuresFromThisProcesssLog() async throws {
        let since = Date().addingTimeInterval(-1)
        let webKitLog = Logger(subsystem: "com.apple.WebKit", category: "RemoteLayerBuffers")
        webKitLog.log("WebContent[999991] RemoteGraphicsContextProxy::send - failed, name:RemoteGraphicsContext_Clip, error:FailedToAcquireBufferSpan")
        // A line that names a process but is not a drawing failure.
        webKitLog.log("WebContent[999992] GPUProcessConnection::create(12)")

        var pids: [Int32] = []
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            pids = await Task.detached { RenderStallMonitor.readFailures(since: since).map(\.pid) }.value
            if pids.contains(999991) { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(pids.contains(999991), "the drawing failure is read back")
        XCTAssertFalse(pids.contains(999992), "other WebKit lines are not failures")
    }
}

@MainActor
final class RenderStallPoolTests: XCTestCase {
    private func makePool() -> WebViewPool {
        WebViewPool(dataStoreManager: DataStoreManager(), userScriptManager: UserScriptManager(),
                    contentBlocker: ContentBlockerManager(isEnabled: false))
    }

    private func surface() -> WebSurface {
        WebSurface(
            id: UUID(), url: "", dataStore: .persistent(UUID()), userAgent: nil, css: nil,
            darkThemed: false, keepsLoaded: false, staysActiveInBackground: false, label: "Stalled"
        )
    }

    private func pid(of webView: WKWebView) -> Int32 {
        (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    }

    private func loadPage(_ webView: WKWebView) async throws {
        webView.loadHTMLString("<html><body>page</body></html>", baseURL: URL(string: "https://example.com/"))
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            let script = "document.readyState === 'complete' && location.href === 'https://example.com/'"
            if (try? await PageScript.evaluate(script, in: webView) as? Bool) == true { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the page never loaded")
    }

    /// Waits for the page to load again in a process other than `oldPID`.
    private func waitForNewProcess(_ webView: WKWebView, oldPID: Int32) async throws -> Bool {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            let current = pid(of: webView)
            if current > 0, current != oldPID {
                let loaded = await withDeadline(seconds: 1, fallback: false) {
                    (try? await PageScript.evaluate("document.readyState === 'complete'", in: webView) as? Bool) == true
                }
                if loaded { return true }
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Ending a stalled page's process brings the page back in a new one. A
    /// page that stalls again and again (the GPU process can stall several
    /// times in an hour) comes back every time, never at "This page keeps
    /// crashing".
    func testEndingAStalledProcessReloadsThePageWithoutCountingACrash() async throws {
        let pool = makePool()
        let s = surface()
        pool.preload(s)
        let webView = try XCTUnwrap(pool.liveWebView(for: s.id))

        // Four rounds inside the 30 s crash window: counted as crashes, the
        // third would land on the crash page.
        for round in 0..<4 {
            try await loadPage(webView)
            let stalledPID = pid(of: webView)
            XCTAssertGreaterThan(stalledPID, 0)
            XCTAssertEqual(pool.endProcesses([stalledPID]), [stalledPID], "round \(round)")
            let back = try await waitForNewProcess(webView, oldPID: stalledPID)
            XCTAssertTrue(back, "round \(round): the page loads again in a new process")
        }
        let text = try await PageScript.evaluate("document.body.innerText", in: webView) as? String
        XCTAssertFalse(text?.contains("keeps crashing") ?? true)
        pool.removeWebView(for: s.id)
    }

    /// A pid no page of the pool runs in is left alone.
    func testLeavesOtherProcessesAlone() async throws {
        let pool = makePool()
        let s = surface()
        pool.preload(s)
        let webView = try XCTUnwrap(pool.liveWebView(for: s.id))
        try await loadPage(webView)
        let before = pid(of: webView)
        XCTAssertTrue(pool.endProcesses([999993]).isEmpty)
        XCTAssertEqual(pid(of: webView), before)
        pool.removeWebView(for: s.id)
    }
}
