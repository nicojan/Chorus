import Network
import WebKit
import XCTest
@testable import ChorusEngine

/// Signing in to an extension on its own site. Raindrop.io's welcome page
/// links straight to its sign-in, and its popup opens one in a new tab; both
/// then ask the site who is signed in, with cookies. On 2026-12-26 the first
/// did nothing and the second signed in to the browser, where the extension
/// could not see it.
@MainActor
final class WebExtensionSignInTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ext-sign-in-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testSameWindowLinkSignsTheExtensionIn() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        try await assertSignsIn(clicking: "same")
    }

    func testNewWindowLinkSignsTheExtensionIn() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        try await assertSignsIn(clicking: "blank")
    }

    func testOnlySitesNamedInTheManifestAreItsOwn() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let named = try await WKWebExtension(resourceBaseURL: folder(hosts: ["*://api.raindrop.io/*"], port: 1))
        XCTAssertTrue(WebExtensionHost.isOwnSite(URL(string: "https://app.raindrop.io/account/extension")!, of: named))
        XCTAssertFalse(WebExtensionHost.isOwnSite(URL(string: "https://github.com/raindropio")!, of: named))
        XCTAssertFalse(WebExtensionHost.isOwnSite(URL(string: "mailto:a@raindrop.io")!, of: named))
        let all = try await WKWebExtension(resourceBaseURL: folder(hosts: ["<all_urls>", "https://*/*"], port: 1))
        XCTAssertFalse(WebExtensionHost.isOwnSite(URL(string: "https://example.com/")!, of: all))
    }

    func testSiteDomains() throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        for (host, domain) in [("app.raindrop.io", "raindrop.io"), ("a.example.com.tw", "example.com.tw"), ("a.b.co.uk", "b.co.uk"),
                               ("192.168.0.1", "192.168.0.1"), ("localhost", "localhost"), ("[::1]", "[::1]")] {
            XCTAssertEqual(WebExtensionHost.siteDomain(of: host), domain)
        }
    }

    /// Removing an extension signs out of its site, and of no other.
    func testRemovalSignsOutOfTheSiteNoOtherExtensionNames() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let library = WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory))
        func record(_ hosts: [String]) throws -> WebExtensionRecord {
            WebExtensionRecord(source: .package(folder: try library.importPackage(from: folder(hosts: hosts, port: 1))), name: "Sign In",
                               grantedPermissions: ["storage"], grantedMatchPatterns: hosts)
        }
        func gone(_ hosts: [String]) -> WebExtensionRecord {
            WebExtensionRecord(source: .package(folder: UUID().uuidString), name: "Gone", grantedPermissions: [], grantedMatchPatterns: hosts)
        }
        let removed = try record(["https://api.example.com/*"])
        let cases: [(String, WebExtensionRecord, [WebExtensionRecord]?, [String])] = [
            ("another site's extension stays", removed, [try record(["https://example.org/*"])], ["example.org"]),
            ("one that names the site stays, turned off", removed, [try record(["https://*.example.com/*"])], ["example.com", "example.org"]),
            ("one that cannot be read stays", removed, [gone([])], ["example.com", "example.org"]),
            ("the removed one's files are gone", gone(["https://api.example.com/*"]), [try record(["https://example.org/*"])], ["example.org"]),
            ("the others are unknown", removed, nil, ["example.com", "example.org"]),
        ]
        for (name, record, others, left) in cases {
            let storeID = UUID()
            addTeardownBlock { @MainActor in await Self.removeStore(storeID) }
            let store = WKWebsiteDataStore(forIdentifier: storeID)
            for domain in ["example.com", "example.org"] {
                let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "sid", .value: "1", .domain: domain, .path: "/",
                                                                   .expires: Date(timeIntervalSinceNow: 3600)]))
                await store.httpCookieStore.setCookie(cookie)
            }
            let host = WebExtensionHost(storageIdentifier: nil, websiteDataStore: store)
            _ = await host.removeStoredData(for: record, library: library, others: others.map { list in { list } })
            let cookies = await store.httpCookieStore.allCookies()
            XCTAssertEqual(cookies.map(\.domain).sorted(), left, name)
        }
    }

    func testNoWindowOpensWhileTheAppSaysNo() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let library = WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory))
        let source = try folder(hosts: ["http://localhost/*"], port: 1)
        let record = WebExtensionRecord(source: .package(folder: try library.importPackage(from: source)), name: "Sign In",
                                        grantedPermissions: ["storage"], grantedMatchPatterns: ["http://localhost/*"])
        let host = WebExtensionHost(storageIdentifier: nil)
        try await host.load(record, library: library)
        defer { host.unload(record.id) }
        host.canOpenWindows = { false }
        host.openRequestedPage(URL(string: "http://localhost:1/login"), context: try XCTUnwrap(host.contexts[record.id]))
        XCTAssertTrue(host.orderedTabs.isEmpty)
    }

    /// Clicks a link on the extension's own page, waits for the site to sign
    /// in, and checks that the extension's background is signed in too, then
    /// that removing the extension signs it out.
    @available(macOS 15.4, *)
    private func assertSignsIn(clicking link: String) async throws {
        let server = try SignInServer()
        let port = try await server.start()
        defer { server.stop() }
        let storeID = UUID()
        addTeardownBlock { @MainActor in await Self.removeStore(storeID) }
        let host = WebExtensionHost(storageIdentifier: nil, websiteDataStore: WKWebsiteDataStore(forIdentifier: storeID))
        host.isActive = true
        var openedOutside: [URL] = []
        host.onOpenURL = { openedOutside.append($0) }
        let library = WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory))
        let source = try folder(hosts: ["http://localhost/*"], port: port)
        let record = WebExtensionRecord(source: .package(folder: try library.importPackage(from: source)), name: "Sign In",
                                        grantedPermissions: ["storage"], grantedMatchPatterns: ["http://localhost/*"])
        try await host.load(record, library: library)
        let context = try XCTUnwrap(host.contexts[record.id])

        _ = NSApplication.shared
        host.openRequestedPage(context.baseURL.appending(path: "page.html"), context: context)
        let window = try XCTUnwrap(NSApp.windows.compactMap { $0.contentView as? WKWebView }
            .first { $0.configuration.webExtensionController === host.controller })
        defer { window.window?.close() }
        let clicked = try await poll { try await window.evaluateJavaScript("window.ready ? (document.getElementById('\(link)').click(), 'yes') : null") as? String }
        XCTAssertEqual(clicked, "yes")

        let site = try await poll { host.orderedTabs.first { $0.webView?.title == "Signed in" }?.webView }
        let siteView = try XCTUnwrap(site, "the sign-in opened in a window the extension shares")
        XCTAssertTrue(openedOutside.isEmpty, "\(openedOutside)")
        let script = try await poll { try await siteView.evaluateJavaScript("document.documentElement.dataset.script ?? null") as? String }
        XCTAssertEqual(script, "ran", "the extension's content script runs in it")
        let who = try await window.callAsyncJavaScript("return await chrome.runtime.sendMessage('who')", contentWorld: .page) as? String
        // Before 27.3 WebKit sends an extension's own requests without the
        // site's cookies, whatever the store allows (CI on 15 and 26,
        // 2026-12-26; 27.0 to 27.2 not tried).
        if #available(macOS 27.3, *) {
            XCTAssertEqual(who, "sid=abc", "the background is signed in")
        }

        // A pop-up is a window of its own and can reach the page that opened it.
        let popupSeen = try await siteView.callAsyncJavaScript(
            "const popup = window.open('/who'); return popup !== null", contentWorld: .page) as? Bool
        XCTAssertEqual(popupSeen, true)
        XCTAssertEqual(host.orderedTabs.count, 2)
        host.unload(record.id)
        _ = await host.removeStoredData(for: record, library: library, others: { [] })
        XCTAssertTrue(host.orderedTabs.isEmpty, "the removal closed its windows")
        let cookies = await WKWebsiteDataStore(forIdentifier: storeID).httpCookieStore.allCookies()
        XCTAssertTrue(cookies.isEmpty, "\(cookies)")
    }

    private func folder(hosts: [String], port: UInt16) throws -> URL {
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let list = hosts.map { "\"\($0)\"" }.joined(separator: ", ")
        let files = [
            "manifest.json": """
            { "manifest_version": 3, "name": "Sign In", "version": "1.0", "permissions": ["storage"],
              "host_permissions": [\(list)], "background": { "service_worker": "service.js" },
              "content_scripts": [{ "matches": [\(list)], "js": ["content.js"] }] }
            """,
            "service.js": """
            chrome.runtime.onMessage.addListener((message, sender, respond) => {
              fetch("http://localhost:\(port)/who", { credentials: "include" })
                .then((answer) => answer.text()).then(respond, (error) => respond(String(error)));
              return true;
            });
            """,
            "content.js": "document.documentElement.dataset.script = 'ran';",
            "page.html": """
            <title>Welcome</title><a id="same" href="http://localhost:\(port)/login">a</a>
            <a id="blank" target="_blank" href="http://localhost:\(port)/login">b</a><script src="page.js"></script>
            """,
            "page.js": "window.ready = true;",
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        return folder
    }

    private func poll<Value>(timeout: TimeInterval = 15, _ read: () async throws -> Value?) async throws -> Value? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = try? await read() { return value }
            try await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }

    /// WebKit refuses while a page still holds the store, so it retries.
    private static func removeStore(_ id: UUID) async {
        for _ in 0..<20 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
        print("Test store \(id) not removed")
    }
}

/// Signs in at /login and tells at /who which cookie came with the request.
private final class SignInServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "sign-in-server")

    init() throws { listener = try NWListener(using: .tcp, on: .any) }

    func stop() { listener.cancel() }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                func header(_ name: String) -> String? {
                    lines.first { $0.lowercased().hasPrefix(name + ": ") }.map { String($0.dropFirst(name.count + 2)) }
                }
                let isLogin = lines[0].contains(" /login ")
                let body = isLogin ? "<title>Signed in</title>" : header("cookie") ?? "signed out"
                let head = [
                    "HTTP/1.1 200 OK", "Content-Type: text/html", "Content-Length: \(body.utf8.count)", "Connection: close",
                    "Access-Control-Allow-Origin: \(header("origin") ?? "*")", "Access-Control-Allow-Credentials: true",
                ] + (isLogin ? ["Set-Cookie: sid=abc; Path=/; Max-Age=3600"] : [])
                let answer = head.joined(separator: "\r\n") + "\r\n\r\n" + body
                connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
}
