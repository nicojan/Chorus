import XCTest
import WebKit
import Network
import os
@testable import ChorusEngine

/// A Mac that has just woken or logged in often starts Chorus before its
/// network works. Every service then fails its first load and sat on "Unable
/// to connect" until someone pressed Reload on each one. A page that failed for
/// want of a connection has to try again by itself.
@MainActor
final class ConnectionRetryTests: XCTestCase {

    /// The whole bug: the server is down for the first load and comes up a
    /// moment later. The page must arrive without anyone touching it.
    func testAPageThatCouldNotConnectLoadsOnceTheServerIsUp() async throws {
        let port = try await LocalPageServer.freePort()
        let server = LocalPageServer(port: port)
        defer { server.stop() }

        let coordinator = WebViewCoordinator()
        coordinator.instanceID = UUID()
        let failed = expectation(description: "first load failed")
        failed.assertForOverFulfill = false
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .failed { failed.fulfill() }
            if event == .finishedLoading { finished.fulfill() }
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        webView.navigationDelegate = coordinator
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        webView.load(URLRequest(url: url))

        await fulfillment(of: [failed], timeout: 10)
        try await server.start()
        await fulfillment(of: [finished], timeout: 15)

        XCTAssertEqual(webView.url, url)
        XCTAssertNil(coordinator.errorPageRetryURL(for: webView))
    }

    /// When the network comes back the page goes at once, without waiting out
    /// its timer (2 seconds for the first try, so 1.5 proves it skipped it).
    func testANetworkThatComesBackRetriesAtOnce() async throws {
        let port = try await LocalPageServer.freePort()
        let server = LocalPageServer(port: port)
        defer { server.stop() }

        let coordinator = WebViewCoordinator()
        coordinator.instanceID = UUID()
        let errorPageUp = expectation(description: "error page up")
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        var failures = 0
        coordinator.onHealthEvent = { _, event in
            if event == .failed {
                failures += 1
                // The second failed event is the error page's own finish.
                if failures == 2 { errorPageUp.fulfill() }
            }
            if event == .finishedLoading { finished.fulfill() }
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        webView.navigationDelegate = coordinator
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        webView.load(URLRequest(url: url))

        await fulfillment(of: [errorPageUp], timeout: 10)
        try await server.start()
        WebViewCoordinator.retryFailedConnectionNow(webView)
        await fulfillment(of: [finished], timeout: 1.5)
        XCTAssertEqual(webView.url, url)
    }

    /// The network can come back before the error page has finished drawing. The
    /// page that then loads is healthy, and must not be taken for the error
    /// page: that left the red dot up on a service that had plainly loaded.
    func testAPageLoadedOverAnUnfinishedErrorPageIsHealthy() async throws {
        let (server, coordinator, webView, url) = try await makePage()
        defer { server.stop() }
        try await server.start()
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .finishedLoading { finished.fulfill() }
        }

        failFirstLoad(webView, coordinator, url: url, code: NSURLErrorNotConnectedToInternet)
        WebViewCoordinator.retryFailedConnectionNow(webView)

        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(coordinator.errorPageRetryURL(for: webView), "the error page is gone")
        XCTAssertEqual(webView.url, url)
    }

    /// A try already under way when the network comes back can sit on the dead
    /// connection for a minute, so it starts over.
    func testATryStuckOnADeadConnectionStartsOver() async throws {
        let (server, coordinator, webView, url) = try await makePage(silentConnections: 1)
        defer { server.stop() }
        try await server.start()
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .finishedLoading { finished.fulfill() }
        }

        failFirstLoad(webView, coordinator, url: url, code: NSURLErrorNotConnectedToInternet)
        let deadline = Date().addingTimeInterval(8)
        while server.connections == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(server.connections, 1, "precondition: the timed try reached the server and waits")

        WebViewCoordinator.retryFailedConnectionNow(webView)
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(webView.url, url)
    }

    /// Behind a Wi-Fi sign-in page a site can fail with a certificate error,
    /// which no timer retries. A new network is worth one more try.
    func testANewNetworkRetriesAPageThatFailedForAnotherReason() async throws {
        let (server, coordinator, webView, url) = try await makePage()
        defer { server.stop() }
        try await server.start()
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .finishedLoading { finished.fulfill() }
        }

        failFirstLoad(webView, coordinator, url: url, code: NSURLErrorServerCertificateUntrusted)
        WebViewCoordinator.retryFailedConnectionNow(webView)
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(webView.url, url)
    }

    /// A first load that turned into a download is not a page to try again: it
    /// would download the file a second time.
    func testANewNetworkLeavesADownloadAlone() async throws {
        let (server, coordinator, webView, url) = try await makePage()
        defer { server.stop() }
        try await server.start()

        coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: NSError(
            domain: "WebKitErrorDomain", code: 102, userInfo: [NSURLErrorFailingURLStringErrorKey: url.absoluteString]
        ))
        WebViewCoordinator.retryFailedConnectionNow(webView)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(server.connections, 0)
    }

    /// The same, when the download came of a try after a failed connection.
    /// The error page is then on screen, and stayed so: every later network
    /// change downloaded the file again.
    func testADownloadAfterAFailedConnectionEndsTheTries() async throws {
        let (server, coordinator, webView, url) = try await makePage()
        defer { server.stop() }
        try await server.start()
        let errorPageUp = expectation(description: "error page up")
        var failures = 0
        coordinator.onHealthEvent = { _, event in
            if event == .failed {
                failures += 1
                if failures == 2 { errorPageUp.fulfill() }
            }
        }
        failFirstLoad(webView, coordinator, url: url, code: NSURLErrorNotConnectedToInternet)
        await fulfillment(of: [errorPageUp], timeout: 5)

        coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: NSError(
            domain: "WebKitErrorDomain", code: 102, userInfo: [NSURLErrorFailingURLStringErrorKey: url.absoluteString]
        ))
        WebViewCoordinator.retryFailedConnectionNow(webView)
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertEqual(server.connections, 0, "neither the new network nor the timer asks again")
    }

    /// A try under way may have followed redirects as far as a sign-in's
    /// one-time address. Starting over means the address it set out for, since
    /// the one-time address works once.
    func testStartingOverGoesBackToBeforeTheRedirects() async throws {
        let (server, coordinator, webView, url) = try await makePage(silentConnections: 1, redirectsTo: "/callback")
        defer { server.stop() }
        try await server.start()
        let finished = expectation(description: "page loaded")
        finished.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .finishedLoading { finished.fulfill() }
        }

        failFirstLoad(webView, coordinator, url: url, code: NSURLErrorNotConnectedToInternet)
        let deadline = Date().addingTimeInterval(8)
        while server.connections == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.paths, ["/", "/callback"], "precondition: the try waits past the redirect")

        WebViewCoordinator.retryFailedConnectionNow(webView)
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(server.paths, ["/", "/callback", "/", "/callback"])
    }

    /// The same when the connection failed after the redirect: Try Again,
    /// Reload and the timer all go back to where the load set out for.
    func testAFailureAfterARedirectRemembersWhereTheLoadSetOutFor() async throws {
        let closed = try await LocalPageServer.freePort()
        let (server, coordinator, webView, url) = try await makePage(redirectsTo: "http://127.0.0.1:\(closed)/callback")
        defer { server.stop() }
        try await server.start()
        let failed = expectation(description: "load failed")
        failed.assertForOverFulfill = false
        coordinator.onHealthEvent = { _, event in
            if event == .failed { failed.fulfill() }
        }
        webView.load(URLRequest(url: url))
        await fulfillment(of: [failed], timeout: 10)
        // The health event comes just before the error page goes up.
        await Task.yield()
        XCTAssertEqual(coordinator.errorPageRetryURL(for: webView), url)
    }

    /// A page with a coordinator, and a server that is not up yet.
    private func makePage(silentConnections: Int = 0, redirectsTo path: String? = nil) async throws -> (LocalPageServer, WebViewCoordinator, WKWebView, URL) {
        let port = try await LocalPageServer.freePort()
        let server = LocalPageServer(port: port, silentConnections: silentConnections, redirectsTo: path)
        let coordinator = WebViewCoordinator()
        coordinator.instanceID = UUID()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        webView.navigationDelegate = coordinator
        return (server, coordinator, webView, try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/")))
    }

    /// Reports a failed first load as WebKit does, so the server can be up.
    private func failFirstLoad(_ webView: WKWebView, _ coordinator: WebViewCoordinator, url: URL, code: Int) {
        coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: NSError(
            domain: NSURLErrorDomain, code: code, userInfo: [NSURLErrorFailingURLStringErrorKey: url.absoluteString]
        ))
    }

    /// Only a failure to reach the server is worth trying again. A cancel is
    /// someone's Stop, and a bad certificate will be just as bad next time.
    func testOnlyConnectionFailuresAreRetried() {
        let retried = [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
            NSURLErrorTimedOut, NSURLErrorDNSLookupFailed,
            NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
            // What a Wi-Fi sign-in page usually makes of an HTTPS address.
            NSURLErrorSecureConnectionFailed,
        ]
        for code in retried {
            XCTAssertTrue(
                WebViewCoordinator.isConnectionFailure(NSError(domain: NSURLErrorDomain, code: code)),
                "code \(code) should be retried"
            )
        }
        let notRetried = [
            NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
            NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted),
            NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL),
            NSError(domain: "WebKitErrorDomain", code: 102),
        ]
        for error in notRetried {
            XCTAssertFalse(WebViewCoordinator.isConnectionFailure(error), "\(error) should not be retried")
        }
    }

    /// Quick at first, for the usual few seconds a network takes to come up,
    /// then once every 30 seconds, and after ten minutes every five: a host that
    /// is gone for good must not be asked twice a minute forever.
    func testRetriesBackOff() {
        let delays = (1...8).map { WebViewCoordinator.connectionRetryDelay(afterFailures: $0) }
        XCTAssertEqual(delays, [2, 4, 8, 16, 30, 30, 30, 30].map { Duration.seconds($0) })
        XCTAssertEqual(WebViewCoordinator.connectionRetryDelay(afterFailures: 24), .seconds(30))
        XCTAssertEqual(WebViewCoordinator.connectionRetryDelay(afterFailures: 25), .seconds(300))
        XCTAssertEqual(WebViewCoordinator.connectionRetryDelay(afterFailures: 5000), .seconds(300))
    }

    /// A VPN coming up, or Ethernet taking over from Wi-Fi, leaves the Mac
    /// online throughout, so the online switch says nothing about it.
    func testANewRouteIsReportedWhileOnline() async throws {
        let monitor = NetworkMonitor(routeSettleTime: .milliseconds(100), watchesMac: false)
        var switches: [Bool] = []
        var routeChanges = 0
        monitor.onChange = { switches.append($0) }
        monitor.onRouteChange = { routeChanges += 1 }
        let wifi = NetworkMonitor.Route(interfaces: ["en0"], gateways: ["192.168.1.1:0"])
        let vpn = NetworkMonitor.Route(interfaces: ["utun4", "en0"], gateways: ["192.168.1.1:0"])
        let none = NetworkMonitor.Route(interfaces: [], gateways: [])

        monitor.update(online: true, route: wifi)
        XCTAssertEqual(routeChanges, 0, "the first update is no change")
        monitor.update(online: true, route: wifi)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(routeChanges, 0)
        // A VPN on its way up changes the route several times.
        monitor.update(online: true, route: vpn)
        monitor.update(online: true, route: wifi)
        monitor.update(online: true, route: vpn)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(routeChanges, 1, "reported once it settles")
        monitor.update(online: true, route: wifi)
        monitor.update(online: false, route: none)
        monitor.update(online: false, route: wifi)
        monitor.update(online: true, route: wifi)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(switches, [false, true])
        XCTAssertEqual(routeChanges, 1, "going offline or online is reported once, as that")
    }
}

/// A one-page HTTP server on the loopback address, started when the test wants
/// the "network" up.
final class LocalPageServer: @unchecked Sendable {
    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "LocalPageServer")

    /// How many of the first requests for the page get no answer.
    private let silentConnections: Int
    /// Where "/" sends the browser, if anywhere.
    private let redirect: String?
    private let body: String
    private let requested = OSAllocatedUnfairLock(initialState: [String]())

    init(port: NWEndpoint.Port, silentConnections: Int = 0, redirectsTo redirect: String? = nil,
         body: String = "<html><body>up</body></html>") {
        self.port = port
        self.body = body
        self.silentConnections = silentConnections
        self.redirect = redirect
    }

    /// The paths asked for so far, in order.
    var paths: [String] { requested.withLock { $0 } }
    /// Requests for the page itself, redirects left out.
    var connections: Int { paths.filter { redirect == nil || $0 != "/" }.count }

    /// A port nothing listens on: bind to any, read the port, let it go.
    static func freePort() async throws -> NWEndpoint.Port {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let probe = try NWListener(using: params)
        probe.newConnectionHandler = { $0.cancel() }
        let queue = DispatchQueue(label: "LocalPageServer.probe")
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    probe.stateUpdateHandler = nil
                    continuation.resume(returning: probe.port ?? .any)
                case .failed(let error):
                    probe.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            probe.start(queue: queue)
        }
        // `cancel` returns before the port is free. Wait until it is, or the
        // server that takes the port next can fail with "address in use".
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            probe.stateUpdateHandler = { state in
                guard case .cancelled = state else { return }
                probe.stateUpdateHandler = nil
                continuation.resume()
            }
            probe.cancel()
        }
        return port
    }

    /// Another process may still hold the port for a moment, so an address in
    /// use is tried again for up to two seconds.
    func start() async throws {
        for _ in 0..<20 {
            do { return try await startOnce() } catch NWError.posix(.EADDRINUSE) {
                listener?.cancel()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await startOnce()
    }

    private func startOnce() async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [queue, requested, silentConnections, redirect, body] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                guard let data else { return connection.cancel() }
                let words = String(decoding: data, as: UTF8.self).split(separator: " ", maxSplits: 2)
                let path = words.count > 1 ? String(words[1]) : "/"
                let number = requested.withLock { paths in
                    paths.append(path)
                    return paths.filter { redirect == nil || $0 != "/" }.count
                }
                if let redirect, path == "/" {
                    let answer = "HTTP/1.1 302 Found\r\nLocation: \(redirect)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    return connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
                guard number > silentConnections else { return }
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener?.cancel() }
}
