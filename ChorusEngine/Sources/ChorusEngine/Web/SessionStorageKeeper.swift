import WebKit

/// Holds a hibernated page's session storage in memory and gives it back when
/// the page is built again. Hibernation ends the page, and WebKit drops its
/// session storage with it, which is where some sites keep a half-written form
/// or the place in a list.
///
/// WebKit has a call for each half from macOS 26. The data covers every site
/// the page visited, goes to memory only, and is lost at quit. It is not the
/// page itself: scroll, text in a field and script state still go.
@MainActor
final class SessionStorageKeeper {
    private struct Kept {
        let store: WebSurface.DataStore
        let data: Data
    }

    private var kept: [UUID: Kept] = [:]
    /// The ids in `kept`, oldest first.
    private var order: [UUID] = []
    /// Which fetch may still store its answer. A wake, a removal or a cleared
    /// session takes the entry out, and a late answer is then dropped.
    private var fetches: [UUID: UUID] = [:]

    /// A page may hold more than this, but it would undo what hibernating it
    /// freed. WebKit's own limit is about 5 million characters per site.
    nonisolated static let maxBytes = 5_000_000

    /// The most held for all pages together. Past it the oldest goes first.
    var maxTotalBytes = 20_000_000

    /// Asks WebKit for the page's session storage. Call it right before the
    /// page is torn down; the answer arrives after, within milliseconds.
    func keep(_ webView: WKWebView, for id: UUID, store: WebSurface.DataStore) {
        guard #available(macOS 26, *) else { return }
        let fetch = UUID()
        forget(id)
        fetches[id] = fetch
        webView.fetchData(of: .sessionStorage) { [weak self] data, error in
            guard let self, self.fetches[id] == fetch else { return }
            self.fetches.removeValue(forKey: id)
            guard let data else {
                AppLogger.webView.warning("Session storage of \(id) not kept: \(error?.localizedDescription ?? "no data")")
                return
            }
            guard data.count <= Self.maxBytes else {
                AppLogger.webView.info("Session storage of \(id) not kept: \(data.count) bytes")
                return
            }
            self.kept[id] = Kept(store: store, data: data)
            self.order.append(id)
            while let oldest = self.order.first, self.kept.values.reduce(0, { $0 + $1.data.count }) > self.maxTotalBytes {
                self.forget(oldest)
            }
            AppLogger.webView.info("Kept \(data.count) bytes of session storage for \(id)")
        }
    }

    /// Puts the data into a new page. Call it before the page's first load, so
    /// the site's first script finds it (measured on 27.3). Data from another
    /// sign-in is dropped.
    func restore(into webView: WKWebView, for id: UUID, store: WebSurface.DataStore) {
        let saved = kept[id]
        forget(id)
        guard #available(macOS 26, *), let kept = saved, kept.store == store else { return }
        webView.restoreData(kept.data) { error in
            if let error {
                AppLogger.webView.warning("Session storage of \(id) not restored: \(error.localizedDescription)")
            }
        }
    }

    func forget(_ id: UUID) {
        fetches.removeValue(forKey: id)
        kept.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    func keptBytes(for id: UUID) -> Int? { kept[id]?.data.count }
}
