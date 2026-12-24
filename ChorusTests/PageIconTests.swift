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

        await finder.pageFinished(for: setup.id, page: try await opened(uberHead, at: "https://m.uber.com/go/home"))

        XCTAssertEqual(try setup.service().fetchedIconData, icon)
        XCTAssertNotNil(try setup.service().faviconFetchedAt)
        XCTAssertEqual(asked.first?.map(\.url), ["https://cdn.example.net/uber.png", "https://cdn.example.net/uber.ico"],
                       "the touch icon first: it is large even when no size is given, and each file once")
    }

    func testASignInPageOnAnotherSiteDoesNotGiveItsIcon() async throws {
        let setup = try Setup(url: "https://intranet.example.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context) { _ in asks += 1; return Data([1]) }

        await finder.pageFinished(for: setup.id, page: try await opened(uberHead, at: "https://login.microsoftonline.com/common"))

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
            await finder.pageFinished(for: setup.id) { web }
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

        await finder.pageFinished(for: setup.id, page: try await opened(#"<link rel="icon" href="/a.png">"#, at: "https://m.uber.com/1"))
        XCTAssertEqual(try setup.service().fetchedIconData, tiny)

        next = large
        await finder.pageFinished(for: setup.id, page: try await opened(#"<link rel="icon" href="/b.png">"#, at: "https://m.uber.com/2"))
        XCTAssertEqual(try setup.service().fetchedIconData, large)
    }

    func testTheSameIconsAreAskedForOnce() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .zero) { _ in asks += 1; return nil }
        let web = try await page(uberHead, at: "https://m.uber.com/go/home")

        await finder.pageFinished(for: setup.id) { web }
        await finder.pageFinished(for: setup.id) { web }

        XCTAssertEqual(asks, 1)
    }

    /// The page's HTML is not to be trusted with where Chorus sends a request.
    func testPrivateAndNonWebAddressesAreLeftOut() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var asked: [String] = []
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .zero) { asked += $0.map(\.url); return nil }
        let head = """
            <link rel="icon" href="http://127.0.0.1/i.png">
            <link rel="icon" href="file:///etc/passwd">
            <link rel="icon" href="data:image/png;base64,AAAA">
            <link rel="mask-icon" href="/mask.svg">
            <link rel="icon" href="/good.png">
            """

        await finder.pageFinished(for: setup.id, page: try await opened(head, at: "https://m.uber.com/go/home"))

        XCTAssertEqual(asked, ["https://m.uber.com/good.png"])
    }

    func testAnIconThePageAddsAMomentLaterIsFound() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let icon = try png(180)
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .seconds(1)) { _ in icon }
        let web = try await page("", at: "https://m.uber.com/go/home")

        async let done: Void = finder.pageFinished(for: setup.id) { web }
        try await Task.sleep(for: .milliseconds(200))
        _ = try await web.evaluateJavaScript("document.head.innerHTML = '<link rel=icon href=/late.png>'; 1")
        await done

        XCTAssertEqual(try setup.service().fetchedIconData, icon)
    }

    /// The company's sign-in page, on the same domain as the service. Its icon
    /// must not take the place of the service's own.
    func testASignInPageBesideTheServiceDoesNotGiveItsIcon() async throws {
        let setup = try Setup(url: "https://intranet.example.com")
        let icon = try png(180)
        var asks = 0
        let finder = PageIconFetcher(context: setup.context, lateLinkDelay: .zero) { _ in asks += 1; return icon }

        for address in ["https://sso.example.com/", "https://portal.example.com/oauth2/start", "https://fs.example.com/adfs/ls/?SAMLRequest=abc"] {
            await finder.pageFinished(for: setup.id, page: try await opened(uberHead, at: address))
        }
        XCTAssertEqual(asks, 0)

        await finder.pageFinished(for: setup.id, page: try await opened(uberHead, at: "https://intranet.example.com/login"))
        XCTAssertEqual(try setup.service().fetchedIconData, icon, "a page on the service's own host counts")
    }

    /// A held view keeps a deleted service's sign-in store in use.
    func testThePageIsNotHeldWhileTheIconLoads() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var web: WKWebView? = try await page(uberHead, at: "https://m.uber.com/go/home")
        weak var held = web
        var heldDuringFetch = true
        let finder = PageIconFetcher(context: setup.context) { _ in
            web = nil
            for _ in 0..<40 where held != nil { try? await Task.sleep(for: .milliseconds(50)) }
            heldDuringFetch = held != nil
            return nil
        }

        await finder.pageFinished(for: setup.id) { web }

        XCTAssertFalse(heldDuringFetch)
    }

    func testWWWIsTheServicesOwnHost() async throws {
        let setup = try Setup(url: "https://example.com")
        let icon = try png(64)
        let finder = PageIconFetcher(context: setup.context) { _ in icon }
        await finder.pageFinished(for: setup.id, page: try await opened(uberHead, at: "https://www.example.com/login"))
        XCTAssertEqual(try setup.service().fetchedIconData, icon)
    }

    func testAServiceDeletedOrMovedMeanwhileIsLeftAlone() async throws {
        let icon = try png(180)
        let moved = try Setup(url: "https://m.uber.com")
        let finder = PageIconFetcher(context: moved.context) { _ in
            try? moved.service().url = "https://example.org"
            return icon
        }
        await finder.pageFinished(for: moved.id, page: try await opened(uberHead, at: "https://m.uber.com/go/home"))
        XCTAssertNil(try moved.service().fetchedIconData)

        let deleted = try Setup(url: "https://m.uber.com")
        let other = PageIconFetcher(context: deleted.context) { _ in
            if let service = try? deleted.service() { deleted.context.delete(service); try? deleted.context.save() }
            return icon
        }
        await other.pageFinished(for: deleted.id, page: try await opened(uberHead, at: "https://m.uber.com/go/home"))
        XCTAssertEqual(try deleted.context.fetchCount(FetchDescriptor<ServiceInstance>()), 0)
    }

    /// A page can name a new address on every load.
    func testAPageThatKeepsNamingNewIconsIsNotAskedForever() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        var asks = 0
        let finder = PageIconFetcher(context: setup.context) { _ in asks += 1; return nil }
        for n in 0..<6 {
            await finder.pageFinished(for: setup.id, page: try await opened("<link rel=icon href='/i.png?\(n)'>", at: "https://m.uber.com/"))
        }
        XCTAssertEqual(asks, 3)
    }

    /// The plain request can end after the page gave its icon, with a 16-pixel
    /// favicon.ico.
    func testATinyFetchedIconDoesNotReplaceALargerOne() throws {
        let service = ServiceInstance(label: "Uber", url: "https://m.uber.com")
        let tiny = try png(16), good = try png(64), larger = try png(180)
        service.storeFetchedIcon(tiny)
        XCTAssertEqual(service.fetchedIconData, tiny)
        service.storeFetchedIcon(larger)
        service.storeFetchedIcon(tiny)
        XCTAssertEqual(service.fetchedIconData, larger)
        service.storeFetchedIcon(good)
        XCTAssertEqual(service.fetchedIconData, good, "a site's new icon still replaces the old one")
    }

    /// A site that refuses the plain request refuses the weekly refresh too, so
    /// its page has to be able to bring a new icon.
    func testAnOldIconIsReplacedFromThePageWhenTheRefreshIsRefused() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let old = try png(180), new = try png(64)
        try setup.service().fetchedIconData = old
        let finder = PageIconFetcher(context: setup.context) { _ in new }
        let web = try await page(uberHead, at: "https://m.uber.com/go/home")

        await finder.pageFinished(for: setup.id) { web }
        XCTAssertEqual(try setup.service().fetchedIconData, old, "a good icon stays until its refresh is due")

        finder.siteRefused(setup.id)
        let sister = try await page(uberHead, at: "https://eats.uber.com/")
        await finder.pageFinished(for: setup.id) { sister }
        XCTAssertEqual(try setup.service().fetchedIconData, old, "a sister site must not replace a good icon")
        await finder.pageFinished(for: setup.id) { web }
        XCTAssertEqual(try setup.service().fetchedIconData, new)

        try setup.service().fetchedIconData = old
        await finder.pageFinished(for: setup.id) { web }
        XCTAssertEqual(try setup.service().fetchedIconData, old, "once is enough")
    }

    func testAnIconYouChoseIsNeverReplaced() async throws {
        let setup = try Setup(url: "https://m.uber.com")
        let chosen = try png(64)
        try setup.service().customIconData = chosen
        var asks = 0
        let finder = PageIconFetcher(context: setup.context) { _ in asks += 1; return chosen }
        let web = try await page(uberHead, at: "https://m.uber.com/go/home")
        finder.siteRefused(setup.id)
        await finder.pageFinished(for: setup.id) { web }
        XCTAssertEqual(asks, 0)
        XCTAssertEqual(try setup.service().customIconData, chosen)
    }

    func testTheBestIconIsKeptNotTheFirst() async throws {
        let icons = ["a": try png(16), "b": try png(24), "c": try png(64), "d": try png(180)]
        let links = ["missing", "a", "b", "c", "d"].map { Link(url: $0, size: 0) }
        let best = await FaviconFetcher.bestIcon(of: links) { icons[$0.url] }
        XCTAssertEqual(best, icons["c"], "the first that is large enough")
        let small = await FaviconFetcher.bestIcon(of: Array(links.prefix(3))) { icons[$0.url] }
        XCTAssertEqual(small, icons["b"], "or the largest there is")
    }

    func testIconSizesRankSVGFirstAndTouchIconsBeforeUnsizedOnes() throws {
        let png = try XCTUnwrap(URL(string: "https://a.example/i.png")), svg = try XCTUnwrap(URL(string: "https://a.example/i.svg"))
        XCTAssertEqual(FaviconFetcher.iconSize(rel: "icon", sizes: "", url: svg), .max)
        XCTAssertEqual(FaviconFetcher.iconSize(rel: "icon", sizes: "any", url: png), .max)
        XCTAssertEqual(FaviconFetcher.iconSize(rel: "apple-touch-icon", sizes: "", url: png), 180)
        XCTAssertEqual(FaviconFetcher.iconSize(rel: "Shortcut Icon", sizes: "16x16 48x48", url: png), 48)
        XCTAssertNil(FaviconFetcher.iconSize(rel: "mask-icon", sizes: "", url: svg))
    }

    // MARK: - Helpers

    /// The same page, handed over the way the pool does.
    private func opened(_ head: String, at address: String) async throws -> @MainActor () -> WKWebView? {
        let web = try await page(head, at: address)
        return { web }
    }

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
