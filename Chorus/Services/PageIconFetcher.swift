import AppKit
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

    /// An icon narrower than this looks blurred in the rail. A sign-in page
    /// often has only a 16-pixel one, so a larger one may take its place.
    private static let smallestGoodIcon = 32

    /// A page can name any number of icons; its largest few are enough.
    private static let maxLinks = 6

    private let context: ModelContext
    private let lateLinkDelay: Duration
    private let fetch: Fetch
    /// What was already asked for this session, so a site whose icons fail is
    /// not asked again on every page.
    private var asked: [UUID: Set<String>] = [:]

    init(
        context: ModelContext,
        lateLinkDelay: Duration = .seconds(3),
        fetch: @escaping Fetch = { await FaviconFetcher.shared.fetchIcon(from: $0) }
    ) {
        self.context = context
        self.lateLinkDelay = lateLinkDelay
        self.fetch = fetch
    }

    /// Call when a service's own page has finished loading.
    func pageFinished(for serviceID: UUID, in webView: WKWebView) async {
        guard let service = service(serviceID), Self.wantsIcon(service),
              let serviceHost = URL(string: service.url)?.host
        else { return }

        var links = await iconLinks(in: webView, serviceHost: serviceHost)
        if links.isEmpty {
            // Some pages add their icon from a script after they load.
            try? await Task.sleep(for: lateLinkDelay)
            links = await iconLinks(in: webView, serviceHost: serviceHost)
        }
        let new = links.filter { !asked[serviceID, default: []].contains($0.url) }
        guard !new.isEmpty else { return }
        asked[serviceID, default: []].formUnion(new.map(\.url))

        guard let icon = await fetch(new) else { return }
        // The service may be gone, or have an icon by now: look it up again.
        guard let current = self.service(serviceID), Self.wantsIcon(current),
              Self.width(of: icon) > Self.width(of: current.fetchedIconData)
        else { return }
        current.fetchedIconData = icon
        current.faviconFetchedAt = Date()
        context.saveOrRollBack("save the icon a page names")
    }

    private func service(_ id: UUID) -> ServiceInstance? {
        try? context.fetch(FetchDescriptor<ServiceInstance>(predicate: #Predicate { $0.id == id })).first
    }

    private static func wantsIcon(_ service: ServiceInstance) -> Bool {
        service.nativeAppBundleID == nil
            && service.customIconData == nil
            && ServiceIconSquare.brandAssetName(for: service) == nil
            && width(of: service.fetchedIconData) < smallestGoodIcon
    }

    /// 0 with no icon. An SVG has no pixels of its own and is sharp at any size.
    private static func width(of icon: Data?) -> Int {
        guard let icon else { return 0 }
        guard let source = CGImageSourceCreateWithData(icon as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int
        else { return .max }
        return width
    }

    /// The icons the page names, largest first. None when the page is on
    /// another site, such as a company sign-in, whose icon is not the service's.
    private func iconLinks(in webView: WKWebView, serviceHost: String) async -> [FaviconFetcher.IconLink] {
        let found = try? await webView.callAsyncJavaScript(Self.linksJS, contentWorld: .defaultClient) as? [String: Any]
        // The host comes from the same reading as the links, since the page may
        // have moved on since it finished.
        guard let found, let host = found["host"] as? String,
              WebViewCoordinator.belongsToService(host, serviceHost: serviceHost),
              let rows = found["links"] as? [[String: String]]
        else { return [] }

        var seen: Set<String> = []
        return rows.compactMap { row -> FaviconFetcher.IconLink? in
            guard let href = row["href"], let url = URL(string: href), FaviconFetcher.isFetchableIconURL(url),
                  let size = FaviconFetcher.iconSize(rel: row["rel"] ?? "", sizes: row["sizes"]),
                  seen.insert(href).inserted
            else { return nil }
            return .init(url: href, size: size)
        }
        .sorted { $0.size > $1.size }
        .prefix(Self.maxLinks)
        .map { $0 }
    }

    /// At most 50 links are read, however many a page holds.
    private static let linksJS = """
        const links = [...document.querySelectorAll('link[rel][href]')]
            .filter(link => /icon/i.test(link.rel)).slice(0, 50)
            .map(link => ({ rel: link.rel, href: link.href, sizes: link.getAttribute('sizes') || '' }));
        return { host: location.hostname, links };
        """
}
