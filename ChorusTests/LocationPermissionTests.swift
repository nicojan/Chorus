import SwiftData
import WebKit
import XCTest
@testable import Chorus
@testable import ChorusEngine

/// A service asking for the user's location. No test allows one: that would
/// have macOS ask about the Mac's real location.
@MainActor
final class LocationPermissionTests: XCTestCase {
    private var stores: [UUID] = []

    private func newStore() -> UUID {
        let id = UUID()
        stores = stores + [id]
        return id
    }

    override func tearDown() async throws {
        // WebKit refuses while a page still holds the store, so it retries.
        for id in stores {
            for _ in 0..<20 {
                if (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: - The question

    func testTheQuestionNamesWhoAsks() {
        let own = AppState.MediaPermissionRequest(
            id: UUID(), serviceLabel: "Maps", originHost: nil, camAsked: false, micAsked: false, locationAsked: true)
        XCTAssertEqual(own.title, "Allow Maps to use your location?")
        let foreign = AppState.MediaPermissionRequest(
            id: UUID(), serviceLabel: "Maps", originHost: "other.example", camAsked: false, micAsked: false, locationAsked: true)
        XCTAssertEqual(foreign.title, "Allow other.example to use your location?")
        XCTAssertTrue(foreign.message.hasPrefix("other.example, opened by Maps"))
    }

    func testAServiceAsksUntilToldOtherwise() {
        let service = ServiceInstance(label: "S", url: "https://s.example")
        XCTAssertEqual(service.locationPolicy, .ask)
        service.locationPolicy = .deny
        XCTAssertEqual(service.locationPolicyRaw, "deny")
    }

    // MARK: - Waiting for the service to be on screen

    func testARequestWaitsForItsServiceAndTheLock() async throws {
        let state = AppState()
        state.isLocked = true
        let surface = makeSurface()
        var isDone = false
        let waiting = Task { let isUp = await state.waitUntilOnScreen(serviceID: surface.id); isDone = true; return isUp }

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(isDone, "another service is on screen, and Chorus is locked")
        _ = state.webViewPool.webView(for: surface)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(isDone, "still locked")
        state.isLocked = false
        let isUp = await waiting.value
        XCTAssertTrue(isUp)

        // A page that goes away ends its wait at the next switch.
        var isNeeded = true
        let abandoned = Task { await state.waitUntilOnScreen(serviceID: UUID(), while: { isNeeded }) }
        try await Task.sleep(for: .milliseconds(100))
        isNeeded = false
        state.webViewPool.removeWebView(for: surface.id)
        let isStillUp = await abandoned.value
        XCTAssertFalse(isStillUp)
    }

    /// WebKit finds the method by this name. CI has no macOS 27 to call it on,
    /// so this is what catches a misspelling there.
    func testWebKitCanFindTheMethod() {
        XCTAssertTrue(WebViewCoordinator().responds(
            to: Selector(("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:"))))
    }

    // MARK: - From the page to the answer

    func testDontAllowIsRememberedAndNotAskedAgain() async throws {
        guard #available(macOS 27, *) else { throw XCTSkip("Needs macOS 27") }
        let state = AppState()
        var isSheetOpen = true
        state.isSheetOpen = { isSheetOpen }
        let context = state.modelContainer.mainContext
        let service = ServiceInstance(label: "Map test", url: "https://map.invalid/", dataStoreIdentifier: newStore())
        context.insert(service)
        let id = service.id
        var windows: [NSWindow] = []
        defer {
            windows.forEach { $0.close() }
            state.webViewPool.removeWebView(for: id)
            context.delete(service)
            try? context.save()
        }

        // Loads in the background first, as a service opened at launch does.
        let webView = state.webViewPool.webView(for: service.webSurface)
        state.webViewPool.deactivateActiveService()
        // WebKit holds a request from a page that is not visible.
        windows = [showBarelyVisible(webView)]
        webView.loadHTMLString("<title>map</title>", baseURL: URL(string: "https://map.invalid/"))
        try await waitUntil { webView.title == "map" }

        // Two requests, as a page and a frame in it would make.
        webView.evaluateJavaScript("document.body.appendChild(document.createElement('iframe')).id = 'f'", completionHandler: nil)
        let answer = Task { try await self.askForLocation(in: webView) }
        let frameAnswer = Task { try await self.askForLocation(in: webView, from: "document.getElementById('f').contentWindow.navigator") }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(state.pendingMediaRequest, "no question while the service is in the background")
        _ = state.webViewPool.webView(for: service.webSurface)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(state.pendingMediaRequest, "no question under a sheet")
        isSheetOpen = false
        try await waitUntil { state.pendingMediaRequest != nil }
        // The lock takes the question down and it comes back after.
        state.appLockEnabled = true
        state.lock()
        XCTAssertNil(state.pendingMediaRequest)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(state.pendingMediaRequest, "no question behind the lock")
        state.isLocked = false
        try await waitUntil { state.pendingMediaRequest != nil }
        // Let the frame's request join the queue.
        try await Task.sleep(for: .milliseconds(200))
        let request = try XCTUnwrap(state.pendingMediaRequest)
        XCTAssertEqual(request.title, "Allow Map test to use your location?")
        state.answerMediaRequest(request.id, allow: false)
        let first = try await answer.value
        XCTAssertEqual(first, 1, "the page is told the user refused")
        let fromFrame = try await frameAnswer.value
        XCTAssertEqual(fromFrame, 1)
        XCTAssertNil(state.pendingMediaRequest, "one question for both")
        XCTAssertEqual(service.locationPolicy, .deny)
        XCTAssertEqual(service.cameraPolicy, .ask, "only the location was asked about")

        webView.loadHTMLString("<title>again</title>", baseURL: URL(string: "https://map.invalid/"))
        try await waitUntil { webView.title == "again" }
        let second = try await askForLocation(in: webView)
        XCTAssertEqual(second, 1)
        XCTAssertNil(state.pendingMediaRequest)
    }

    // MARK: - Migration from 1.5.38

    func testMigratesFrom1_5_38KeepingEverything() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "chorus-migr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "default.store")
        let serviceID = UUID(), spaceID = UUID(), linkID = UUID(), groupID = UUID()

        try autoreleasepool {
            let schema = Schema(versionedSchema: ChorusSchemaV1_5_38.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let ctx = container.mainContext
            let space = ChorusSchemaV1_5_38.Space(id: spaceID, name: "Work", emoji: "W", sortOrder: 2)
            let service = ChorusSchemaV1_5_38.ServiceInstance(id: serviceID, label: "Slack", url: "https://slack.com")
            service.customJS = "1+1"
            service.cameraPolicyRaw = "deny"
            let prefs = ChorusSchemaV1_5_38.AppPreferences()
            prefs.lockAfterIdleMinutes = 5
            prefs.hideNotificationText = true
            ctx.insert(space)
            ctx.insert(service)
            ctx.insert(prefs)
            ctx.insert(ChorusSchemaV1_5_38.ServiceGroup(id: groupID, spaceID: spaceID, name: "Chat"))
            try ctx.save()
            let link = ChorusSchemaV1_5_38.SpaceServiceLink(id: linkID, sortOrder: 3, space: space, service: service)
            link.groupID = groupID
            if link.modelContext == nil { ctx.insert(link) }
            try ctx.save()
        }

        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let container = try ModelContainer(
            for: schema, migrationPlan: ChorusMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url)]
        )
        let ctx = container.mainContext
        let service = try XCTUnwrap(try ctx.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertEqual(service.id, serviceID)
        XCTAssertEqual(service.customJS, "1+1")
        XCTAssertEqual(service.cameraPolicyRaw, "deny")
        XCTAssertNil(service.locationPolicyRaw)
        let prefs = try XCTUnwrap(try ctx.fetch(FetchDescriptor<AppPreferences>()).first)
        XCTAssertEqual(prefs.lockAfterIdleMinutes, 5)
        XCTAssertEqual(prefs.hideNotificationText, true)
        let link = try XCTUnwrap(try ctx.fetch(FetchDescriptor<SpaceServiceLink>()).first)
        XCTAssertEqual(link.id, linkID)
        XCTAssertEqual(link.groupID, groupID)
        XCTAssertEqual(link.liveEnds?.space.id, spaceID)
        XCTAssertEqual(link.liveEnds?.service.id, serviceID)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ServiceGroup>()).map(\.id), [groupID])
    }

    // MARK: - Helpers

    private func makeSurface() -> WebSurface {
        WebSurface(id: UUID(), url: "about:blank", dataStore: .persistent(newStore()), userAgent: nil, css: nil, darkThemed: false,
                   keepsLoaded: false, staysActiveInBackground: false, label: "Test")
    }

    private func showBarelyVisible(_ webView: WKWebView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.contentView = webView
        window.orderFrontRegardless()
        return window
    }

    /// The page's `GeolocationPositionError` code, or 0 for a position.
    private func askForLocation(in webView: WKWebView, from navigator: String = "navigator") async throws -> Int? {
        try await webView.callAsyncJavaScript(
            "return await new Promise(r => \(navigator).geolocation.getCurrentPosition(() => r(0), e => r(e.code)))",
            contentWorld: .page
        ) as? Int
    }

    private func waitUntil(line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("timed out", line: line)
        throw CancellationError()
    }
}
