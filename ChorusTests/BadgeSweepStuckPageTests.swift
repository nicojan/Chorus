import ChorusEngine
import Network
import WebKit
import XCTest
@testable import Chorus

/// The badge sweep loading a page whose process stops answering. Signed-out
/// Gmail did this on workspace.google.com: each sweep left one more process at
/// 100% of a core, until the Mac was unusable (issue #56).
@MainActor
final class BadgeSweepStuckPageTests: XCTestCase {
    /// Every process the sweep's views ran in, in order.
    private var pids: [Int32] = []
    private var views: [() -> WKWebView?] = []
    private var stores: [UUID] = []
    private var servers: [LocalPageServer] = []

    override func tearDown() async throws {
        servers.forEach { $0.stop() }
        // A red run must not leave a spinning process behind.
        for pid in pids where isAlive(pid) { kill(pid, SIGKILL) }
        // Removing a store under a live view traps in WebKit.
        let freed = try await waitUntil(20) { views.allSatisfy { $0() == nil } }
        guard freed else { return XCTFail("a sweep's view was never let go") }
        for store in stores { try? await WKWebsiteDataStore.remove(forIdentifier: store) }
    }

    private static let stuckPage = "<title>x</title><script>fetch('/hanging').finally(() => { while (true) {} })</script>"
    private static let workingPage = "<title>x</title><p>fine</p>"

    /// Served over HTTP, not from a `data:` address: WebKit keeps the process
    /// of a page from a real site around after its view goes, and that is the
    /// process that was left spinning.
    private func target(_ html: String) async throws -> TransientBadgeFetcher.Target {
        let (server, port) = try await startServer(html)
        servers.append(server)
        let store = UUID()
        stores.append(store)
        return TransientBadgeFetcher.Target(
            id: UUID(),
            url: "http://127.0.0.1:\(port.rawValue)/",
            dataStoreIdentifier: store, userAgent: nil, badgeJS: nil
        )
    }

    /// Another process can take the free port before the server binds it.
    private func startServer(_ html: String) async throws -> (LocalPageServer, NWEndpoint.Port) {
        for _ in 0..<4 {
            let port = try await LocalPageServer.freePort()
            let server = LocalPageServer(port: port, body: html)
            if (try? await server.start()) != nil { return (server, port) }
        }
        throw URLError(.cannotConnectToHost)
    }

    /// Waits for the page's `count`th load to be about to hang. A process id
    /// alone comes long before that on a slow CI runner.
    private func waitForHang(_ count: Int) async throws {
        let hung = try await waitUntil(30) { servers[0].paths.filter { $0 == "/hanging" }.count >= count }
        XCTAssertTrue(hung, "the page never got as far as hanging")
        try await Task.sleep(for: .milliseconds(300))
    }

    private func makeFetcher(_ target: TransientBadgeFetcher.Target, settle: TimeInterval = 6, badges: BadgeManager = BadgeManager()) -> TransientBadgeFetcher {
        let fetcher = TransientBadgeFetcher(
            badgeManager: badges, dataStoreManager: DataStoreManager(), settleTimeout: settle)
        fetcher.targetsProvider = { [target] }
        fetcher.onViewMade = { [weak self] view in
            self?.views.append { [weak view] in view }
        }
        return fetcher
    }

    private func pid(of view: WKWebView) -> Int32 {
        (view.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    }

    private func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    /// Notes the process of the sweep's `count`th view once it has one.
    private func waitForProcess(ofView count: Int, within seconds: Double = 20) async throws -> Int32 {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if views.count >= count, let view = views[count - 1](), pid(of: view) > 0 {
                let pid = pid(of: view)
                pids.append(pid)
                return pid
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("the sweep never loaded view \(count)")
        return 0
    }

    private func waitUntil(_ seconds: Double, _ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    func testAStuckPageDoesNotOutliveItsBadgeRead() async throws {
        let target = try await target(Self.stuckPage)
        let fetcher = makeFetcher(target)
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }
        let pid = try await waitForProcess(ofView: 1)

        let ended = try await waitUntil(30) { !isAlive(pid) }
        XCTAssertTrue(ended, "the stuck page's process is ended")
        let freed = try await waitUntil(5) { fetcher.storesInUse.isEmpty && views[0]() == nil }
        XCTAssertTrue(freed, "the view and its store are let go")
    }

    /// The sweep holds the store until the process is gone, so the removal
    /// pass cannot take a store from under it.
    func testTheStoreStaysInUseUntilTheStuckProcessIsGone() async throws {
        let target = try await target(Self.stuckPage)
        let fetcher = makeFetcher(target)
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }
        let pid = try await waitForProcess(ofView: 1)

        try await waitForHang(1)
        let released = try await waitUntil(30) { fetcher.storesInUse.isEmpty }
        XCTAssertTrue(released)
        let gone = try await waitUntil(1) { !isAlive(pid) }
        XCTAssertTrue(gone, "the store was let go while the stuck process still had it")
    }

    func testAPageThatKeepsGettingStuckIsLeftAloneUntilOpened() async throws {
        let target = try await target(Self.stuckPage)
        let fetcher = makeFetcher(target)
        fetcher.start(initialDelay: .zero, interval: .milliseconds(200))
        defer { fetcher.pause() }
        _ = try await waitForProcess(ofView: 1)
        _ = try await waitForProcess(ofView: 2)
        let settled = try await waitUntil(20) { fetcher.storesInUse.isEmpty }
        XCTAssertTrue(settled)

        let third = try await waitUntil(5) { views.count > 2 }
        XCTAssertFalse(third, "two stuck loads in a row park the service")

        fetcher.serviceOpened(target.id)
        _ = try await waitForProcess(ofView: 3)
    }

    /// Pausing in the middle of a stuck read must still end the process.
    func testPausingStillEndsAStuckPage() async throws {
        let target = try await target(Self.stuckPage)
        let fetcher = makeFetcher(target, settle: 60)
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        let pid = try await waitForProcess(ofView: 1)
        try await waitForHang(1)
        fetcher.pause()

        let ended = try await waitUntil(10) { !isAlive(pid) }
        XCTAssertTrue(ended)
    }

    /// A sleep or a network drop cuts a read short. That says nothing about
    /// the page, so it never leads to parking.
    func testReadsCutShortByAPauseDoNotPark() async throws {
        let target = try await target(Self.stuckPage)
        let fetcher = makeFetcher(target, settle: 60)
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        for round in 1...3 {
            _ = try await waitForProcess(ofView: round)
            try await waitForHang(round)
            fetcher.pause()
            let done = try await waitUntil(10) { fetcher.storesInUse.isEmpty }
            XCTAssertTrue(done)
            if round < 3 { fetcher.resume() }
        }
    }

    /// A count read before the page hung still reaches the badge, and the
    /// service stays in the sweep.
    func testACountReadBeforeTheHangIsKept() async throws {
        let badges = BadgeManager()
        let target = try await target("<title>(3) Inbox</title><script>setTimeout(() => { while (true) {} }, 3500)</script>")
        let fetcher = makeFetcher(target, badges: badges)
        fetcher.currentBadgeParams = { _ in (isMuted: false, showBadge: true) }
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }
        let counted = try await waitUntil(30) { badges.badgeCount(for: target.id) == 3 }
        XCTAssertTrue(counted)
    }

    /// The service moved to another sign-in while its page hung: the count is
    /// from the account it left.
    func testACountFromASignInTheServiceLeftIsDropped() async throws {
        let badges = BadgeManager()
        let target = try await target("<title>(3) Inbox</title><script>setTimeout(() => { while (true) {} }, 3500)</script>")
        let fetcher = makeFetcher(target, badges: badges)
        var store = target.dataStoreIdentifier
        fetcher.currentDataStoreIdentifier = { _ in store }
        fetcher.currentBadgeParams = { _ in (isMuted: false, showBadge: true) }
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }
        _ = try await waitForProcess(ofView: 1)
        try await Task.sleep(for: .seconds(5))
        store = UUID()
        let done = try await waitUntil(30) { fetcher.storesInUse.isEmpty }
        XCTAssertTrue(done)
        XCTAssertEqual(badges.badgeCount(for: target.id), 0)
    }

    /// A page that answers and has no count is an empty inbox, so it stays in
    /// the sweep.
    func testAWorkingPageWithNoCountStaysInTheSweep() async throws {
        let target = try await target(Self.workingPage)
        let fetcher = makeFetcher(target)
        fetcher.start(initialDelay: .zero, interval: .milliseconds(200))
        defer { fetcher.pause() }
        let fourth = try await waitUntil(60) { views.count > 3 }
        XCTAssertTrue(fourth)
    }

    /// Deleting a service ends the read in progress instead of leaving its
    /// page running for the rest of the time allowed.
    func testDeletingTheServiceEndsItsRead() async throws {
        let target = try await target(Self.workingPage)
        let fetcher = makeFetcher(target, settle: 60)
        var deleted = false
        fetcher.currentDataStoreIdentifier = { _ in deleted ? nil : target.dataStoreIdentifier }
        fetcher.start(initialDelay: .zero, interval: .seconds(600))
        defer { fetcher.pause() }
        _ = try await waitForProcess(ofView: 1)
        deleted = true
        let freed = try await waitUntil(6) { fetcher.storesInUse.isEmpty }
        XCTAssertTrue(freed)
    }

    func testSignedOutGoogleLandingPageCountsAsASignInWall() {
        XCTAssertTrue(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "mail.google.com",
            landedURL: URL(string: "https://workspace.google.com/gmail/"), badge: 0))
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "workspace.google.com",
            landedURL: URL(string: "https://workspace.google.com/dashboard"), badge: 0),
            "a service that lives there is where it should be")
    }
}
