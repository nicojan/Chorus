import XCTest
import WebKit
import Network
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

    /// Only a failure to reach the server is worth trying again. A cancel is
    /// someone's Stop, and a bad certificate will be just as bad next time.
    func testOnlyConnectionFailuresAreRetried() {
        let retried = [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
            NSURLErrorTimedOut, NSURLErrorDNSLookupFailed,
            NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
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
    /// then once every 30 seconds: one request each time, so a Mac left offline
    /// pays almost nothing.
    func testRetriesBackOffToEveryThirtySeconds() {
        let delays = (1...8).map { WebViewCoordinator.connectionRetryDelay(afterFailures: $0) }
        XCTAssertEqual(delays, [2, 4, 8, 16, 30, 30, 30, 30].map { Duration.seconds($0) })
    }
}

/// A one-page HTTP server on the loopback address, started when the test wants
/// the "network" up.
final class LocalPageServer: @unchecked Sendable {
    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "LocalPageServer")

    init(port: NWEndpoint.Port) { self.port = port }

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
        probe.cancel()
        return port
    }

    func start() async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                let body = "<html><body>up</body></html>"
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
