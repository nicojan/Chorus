import AppKit
import ChorusEngine
import SwiftData
import WebKit
import XCTest
@testable import Chorus

/// Some sites refuse Chorus's own request for their icon. Uber answers it with
/// 403, 404 or 406, so an Uber service kept its letter tile although its page,
/// loaded in the service's web view, names an icon anyone can fetch.
@MainActor
final class PageIconTests: XCTestCase {
    private typealias Link = FaviconFetcher.IconLink

    /// Uber's ride page as it was on 2026-12-24: the icons have no sizes.
    private let uberHead = """
        <link rel="shortcut icon" href="https://cdn.example.net/uber.ico">
        <link rel="icon" href="https://cdn.example.net/uber.ico">
        <link rel="apple-touch-icon" href="https://cdn.example.net/uber.png">
        """

    func testAServiceWithNoIconTakesTheOneItsPageNames() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let icon = try png(180)
        var asked: [[Link]] = []
        let finder = PageIconFetcher(context: setup.context) { asked.append($0); return icon }

        await finder.pageFinished(for: setup.id, in: try await page(uberHead, at: "https://m.uber.com/go/home"))

        XCTAssertEqual(try setup.service().fetchedIconData, icon)
        XCTAssertNotNil(try setup.service().faviconFetchedAt)
        XCTAssertEqual(asked.first?.map(\.url), ["https://cdn.example.net/uber.png", "https://cdn.example.net/uber.ico"],
                       "the touch icon first: it is large even when no size is given, and each file once")
    }

    func testASignInPageOnAnotherSiteDoesNotGiveItsIcon() async throws {
        let setup = try Setup(url: "https://intranet.example.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context) { _ in asks += 1; return Data([1]) }

        await finder.pageFinished(for: setup.id, in: try await page(uberHead, at: "https://login.microsoftonline.com/common"))

        XCTAssertEqual(asks, 0)
        XCTAssertNil(try setup.service().fetchedIconData)
    }

    func testAServiceWithAnIconKeepsIt() async throws {
        let chosen = try Setup(url: "https://m.uber.com")
        try chosen.service().customIconData = try png(64)
        let fetched = try Setup(url: "https://m.uber.com")
        let icon = try png(64)
        try fetched.service().fetchedIconData = icon
        let web = try await page(uberHead, at: "https://m.uber.com/go/home")
        var asks = 0

        for setup in [chosen, fetched] {
            let finder = PageIconFetcher(context: setup.context) { _ in asks += 1; return Data([1]) }
            await finder.pageFinished(for: setup.id, in: web)
        }

        XCTAssertEqual(asks, 0)
        XCTAssertNil(try chosen.service().fetchedIconData)
        XCTAssertEqual(try fetched.service().fetchedIconData, icon)
    }

    /// A sign-in page often has only a 16-pixel icon, and the page behind it a
    /// good one. The small one must not stay for good.
    func testATinyIconGivesWayToALargerOneOnly() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let tiny = try png(16), smaller = try png(8), large = try png(180)
        try setup.service().fetchedIconData = tiny
        var next = smaller
        let finder = PageIconFetcher(context: setup.context) { _ in next }

        await finder.pageFinished(for: setup.id, in: try await page(#"<link rel="icon" href="/a.png">"#, at: "https://m.uber.com/1"))
        XCTAssertEqual(try setup.service().fetchedIconData, tiny)

        next = large
        await finder.pageFinished(for: setup.id, in: try await page(#"<link rel="icon" href="/b.png">"#, at: "https://m.uber.com/2"))
        XCTAssertEqual(try setup.service().fetchedIconData, large)
    }

    func testTheSameIconsAreAskedForOnce() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .zero) { _ in asks += 1; return nil }
        let web = try await page(uberHead, at: "https://m.uber.com/go/home")

        await finder.pageFinished(for: setup.id, in: web)
        await finder.pageFinished(for: setup.id, in: web)

        XCTAssertEqual(asks, 1)
    }

    /// The page's HTML is not to be trusted with where Chorus sends a request.
    func testPrivateAndNonWebAddressesAreLeftOut() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .zero) { _ in asks += 1; return nil }
        let head = """
            <link rel="icon" href="http://127.0.0.1/i.png">
            <link rel="icon" href="file:///etc/passwd">
            <link rel="icon" href="data:image/png;base64,AAAA">
            <link rel="mask-icon" href="/mask.svg">
            """

        await finder.pageFinished(for: setup.id, in: try await page(head, at: "https://m.uber.com/go/home"))

        XCTAssertEqual(asks, 0)
    }

    func testAnIconThePageAddsAMomentLaterIsFound() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let icon = try png(180)
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .seconds(1)) { _ in icon }
        let web = try await page("", at: "https://m.uber.com/go/home")

        async let done: Void = finder.pageFinished(for: setup.id, in: web)
        try await Task.sleep(for: .milliseconds(200))
        _ = try await web.evaluateJavaScript("document.head.innerHTML = '<link rel=icon href=/late.png>'; 1")
        await done

        XCTAssertEqual(try setup.service().fetchedIconData, icon)
    }

    // MARK: - Helpers

    private struct Setup {
        let container: ModelContainer
        let id: UUID
        @MainActor var context: ModelContext { container.mainContext }

        @MainActor init(url: String) throws {
            container = try ModelContainer(
                for: Space.self, ServiceInstance.self, SpaceServiceLink.self, RailDivider.self, ServiceGroup.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            let service = ServiceInstance(label: "Uber", url: url)
            id = service.id
            container.mainContext.insert(service)
            try container.mainContext.save()
        }

        @MainActor func service() throws -> ServiceInstance {
            try XCTUnwrap(context.fetch(FetchDescriptor<ServiceInstance>()).first)
        }
    }

    /// A page with `head`, as if it had come from `address`. Nothing is fetched.
    private func page(_ head: String, at address: String) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        web.loadHTMLString("<html><head>\(head)</head><body>x</body></html>", baseURL: try XCTUnwrap(URL(string: address)))
        for _ in 0..<200 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(web.isLoading)
        return web
    }

    private func png(_ side: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
