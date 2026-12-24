import ChorusEngine
import Foundation
import SwiftData
import WebKit

/// Gives a service the icon its own loaded page names, when Chorus could not
/// fetch one itself.
///
/// `FaviconFetcher` asks the service's address with a plain request. Some sites
/// refuse that: Uber answers 403, 404 or 406, so its services kept their letter
/// tiles. The same page loads in the service's web view, and the icons it names
/// sit where anyone can fetch them.
@MainActor
final class PageIconFetcher {
    typealias Fetch = @MainActor ([FaviconFetcher.IconLink]) async -> Data?

    /// A page can name any number of icons; its best few are enough.
    private static let maxLinks = 6
    /// Tries for one service while Chorus runs, so a page that names a new
    /// address on every load cannot keep Chorus asking.
    private static let maxTries = 3

    private let context: ModelContext
    private let lateLinkDelay: Duration
    private let fetch: Fetch
    /// What was already asked for, so a site whose icons fail is not asked
    /// again on every page.
    private var asked: [UUID: Set<String>] = [:]
    private var tries: [UUID: Int] = [:]
    private var running: Set<UUID> = []
    /// Services whose icon is old and whose site refused the plain request, so
    /// the page may replace even a good one.
    private var due: Set<UUID> = []

    init(
        context: ModelContext,
        lateLinkDelay: Duration = .seconds(3),
        fetch: @escaping Fetch = { await FaviconFetcher.shared.fetchIcon(from: $0) }
    ) {
        self.context = context
        self.lateLinkDelay = lateLinkDelay
        self.fetch = fetch
    }

    /// Call when a plain request for a service's icon brought nothing. Its page
    /// is asked now if it is open, and otherwise when it next loads.
    func plainRequestFailed(for serviceID: UUID, page: @MainActor () -> WKWebView?) async {
        due.insert(serviceID)
        asked[serviceID] = nil
        tries[serviceID] = nil
        guard page() != nil else { return }
        await pageFinished(for: serviceID, page: page)
    }

    /// Call when a service's own page has finished loading. `page` gives the
    /// service's web view as it is now, or nil when it is gone. It is asked
    /// again after each wait and never held through one: a view held here would
    /// keep a deleted service's sign-in store in use.
    func pageFinished(for serviceID: UUID, page: @MainActor () -> WKWebView?) async {
        guard tries[serviceID, default: 0] < Self.maxTries,
              let service = service(serviceID), wantsIcon(service)
        else { return }
        let address = service.url
        guard let serviceHost = URL(string: address)?.host, running.insert(serviceID).inserted else { return }
        defer { running.remove(serviceID) }

        var links = await iconLinks(in: page, serviceHost: serviceHost)
        if links.isEmpty {
            // Some pages add their icon from a script after they load.
            try? await Task.sleep(for: lateLinkDelay)
            links = await iconLinks(in: page, serviceHost: serviceHost)
        }
        let new = links.filter { !asked[serviceID, default: []].contains($0.url) }
        guard !new.isEmpty else { return }
        asked[serviceID, default: []].formUnion(new.map(\.url))
        tries[serviceID, default: 0] += 1

        guard let icon = await fetch(new) else { return }
        // The service may be gone, or point elsewhere by now: look it up again.
        guard let current = self.service(serviceID), current.url == address, wantsIcon(current) else { return }
        due.remove(serviceID)
        current.storeFetchedIcon(icon)
        context.saveOrRollBack("save the icon a page names")
    }

    private func wantsIcon(_ service: ServiceInstance) -> Bool {
        service.showsFetchedIcon
            && (due.contains(service.id) || IconThumbnail.width(of: service.fetchedIconData) < ServiceInstance.smallestGoodIcon)
    }

    private func service(_ id: UUID) -> ServiceInstance? {
        try? context.fetch(FetchDescriptor<ServiceInstance>(predicate: #Predicate { $0.id == id })).first
    }

    /// The icons the page names, best first. None when the page is another
    /// site's or a sign-in page, whose icon is not the service's.
    private func iconLinks(in page: @MainActor () -> WKWebView?, serviceHost: String) async -> [FaviconFetcher.IconLink] {
        guard let answer = await read(page()), let data = answer.data(using: .utf8),
              let found = try? JSONDecoder().decode(Found.self, from: data),
              // The address comes from the same reading as the links, since the
              // page may have moved on since it finished.
              let url = URL(string: found.page), let host = url.host,
              WebViewCoordinator.belongsToService(host, serviceHost: serviceHost),
              !Self.isSignIn(url, serviceHost: serviceHost)
        else { return [] }

        var seen: Set<String> = []
        return found.links.compactMap { link -> FaviconFetcher.IconLink? in
            guard let url = URL(string: link.href), FaviconFetcher.isFetchableIconURL(url),
                  let size = FaviconFetcher.iconSize(rel: link.rel, sizes: link.sizes, url: url),
                  seen.insert(link.href).inserted
            else { return nil }
            return .init(url: link.href, size: size)
        }
        .sorted { $0.size > $1.size }
        .prefix(Self.maxLinks)
        .map { $0 }
    }

    private func read(_ webView: WKWebView?) async -> String? {
        guard let webView else { return nil }
        return try? await PageScript.evaluate(Self.linksJS, in: webView) as? String
    }

    private static let signInLabels: Set<String> = [
        "sso", "auth", "login", "signin", "id", "idp", "accounts", "account", "okta", "adfs", "identity",
    ]

    /// A company's sign-in page often sits beside the service
    /// (sso.example.com for intranet.example.com). On the service's own host
    /// any page will do.
    private static func isSignIn(_ url: URL, serviceHost: String) -> Bool {
        guard let host = url.host?.lowercased(), host != serviceHost.lowercased() else { return false }
        return WebViewCoordinator.isAuthHost(host)
            || WebViewCoordinator.looksLikeSignIn(url)
            || signInLabels.contains(String(host.prefix { $0 != "." }))
    }

    private struct Found: Decodable {
        struct Link: Decodable { let rel, href, sizes: String }
        let page: String
        let links: [Link]
    }

    /// Reads at most 50 web links of a sane length, however much a page holds.
    private static let linksJS = """
        JSON.stringify({
            page: location.origin + location.pathname,
            links: [...document.querySelectorAll('link[rel*="icon" i][href]')]
                .filter(link => /^https?:/.test(link.href) && link.href.length < 2000).slice(0, 50)
                .map(link => ({
                    rel: String(link.rel).slice(0, 100),
                    href: link.href,
                    sizes: (link.getAttribute('sizes') || '').slice(0, 200)
                }))
        })
        """
}

extension ServiceInstance {
    /// An icon narrower than this looks blurred in the rail.
    static let smallestGoodIcon = 32

    /// Whether the rail shows this service's fetched icon, or a letter for want
    /// of one: not a Mac app, no icon you chose, and no logo that ships with Chorus.
    @MainActor var showsFetchedIcon: Bool {
        nativeAppBundleID == nil
            && customIconData == nil
            && ServiceIconSquare.brandAssetName(for: self) == nil
    }

    /// Stores an icon fetched for the service. A tiny one does not
    /// replace a larger one: the page may have given that while the request was
    /// under way, and the page is not asked for it twice.
    func storeFetchedIcon(_ data: Data) {
        faviconFetchedAt = Date()
        let width = IconThumbnail.width(of: data)
        guard width >= Self.smallestGoodIcon || width >= IconThumbnail.width(of: fetchedIconData) else { return }
        fetchedIconData = data
    }
}
