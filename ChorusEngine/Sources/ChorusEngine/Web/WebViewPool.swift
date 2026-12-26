import Foundation
import WebKit
import AppKit

@MainActor
@Observable
public final class WebViewPool {
    private var webViews: [UUID: WKWebView] = [:]
    private var lastAccessTimes: [UUID: Date] = [:]
    private var coordinators: [UUID: WebViewCoordinator] = [:]
    private var suspendedURLs: [UUID: String] = [:]

    /// Trial, off by default: hibernating a page keeps its session storage in
    /// memory, and waking it puts it back. Needs macOS 26.
    public var keepsSessionStorage = false
    let sessionStorage = SessionStorageKeeper()
    /// The store each live page was built on.
    private var pageStores: [UUID: WebSurface.DataStore] = [:]
    private var snapshots: [UUID: NSImage] = [:]
    /// Snapshot ids in the order they were stored, oldest first. Drives the cap
    /// below; `snapshots` alone has no order to evict by.
    private var snapshotOrder: [UUID] = []
    /// How many switch-away snapshots to keep. Each one is a full-window bitmap
    /// at backing scale — on a 1080 point window at 2x, about 13 MB — and before
    /// this cap every service you had ever switched away from held one for the
    /// life of the process. Three covers going back and forth between the
    /// services you are actually working in; a service older than that shows a
    /// plain load, which is what a fully hibernated one already does.
    private static let maxSnapshots: Int = 3
    private let maxLoaded: Int = 15

    /// Guard set: IDs currently being evaluated for eviction.
    private var evictionInFlight: Set<UUID> = []

    /// Services the user has marked as never-hibernate. Exempt from both
    /// soft hibernation (media pause) and full eviction.
    private var neverHibernateIDs: Set<UUID> = []

    /// Services that must stay live for real-time notifications (the Messaging
    /// catalog category). Exempt from FULL hibernation in both sweeps — the idle
    /// timer and the LRU cap sweep — so a chat app is never torn down and can
    /// keep firing instant alerts. The category lives in the catalog, which the
    /// pool doesn't own, so `AppState` classifies via the `isNotificationCritical`
    /// closure and the pool caches the result here at load time.
    private var notificationCriticalIDs: Set<UUID> = []

    /// Holds the chat and Keep Loaded pages in the window while they are off
    /// screen, so WebKit does not suspend them. See `WebViewParking`.
    public let parking = WebViewParking()

    /// Services pinned by external callers (e.g. the selected service
    /// during initial preload, before WebContentView attaches and sets
    /// `activeServiceID`). Exempt from eviction.
    private var pinnedIDs: Set<UUID> = []

    private let dataStoreManager: DataStoreManager
    private let userScriptManager: UserScriptManager
    private let contentBlocker: ContentBlockerManager

    /// The app's current effective Light/Dark appearance, pushed by AppState.
    /// Baked into each web view's Dark Reader scripts at build time so a service
    /// opted into dark theming starts in the right state.
    private(set) var effectiveAppearanceDark = false

    /// The currently active/displayed service
    public private(set) var activeServiceID: UUID?

    /// Set of service IDs currently fully hibernated (web view destroyed)
    private(set) var hibernatedServiceIDs: Set<UUID> = []

    /// Per-service camera/microphone capture state, driven by KVO on each web
    /// view. Populated for background services too (a call on a service you're
    /// not viewing), so the rail can show an in-use dot. Absent ⇒ nothing live.
    public struct MediaCaptureState: Equatable {
        public var cameraActive = false   // camera live (capturing, not paused); a
                                   // paused (.muted) camera shows no dot, matching
                                   // the mic's distinct muted state below
        public var micActive = false      // microphone live
        public var micMuted = false       // microphone engaged but muted
        var isCapturing: Bool { cameraActive || micActive || micMuted }

        /// One service's state from all its web views, the page and its tabs.
        /// Only .active counts as live, so a paused (.muted) camera shows no
        /// dot. The mic reads muted only when no view has it live.
        static func combined(camera: [WKMediaCaptureState], microphone: [WKMediaCaptureState]) -> MediaCaptureState {
            var state = MediaCaptureState()
            state.cameraActive = camera.contains(.active)
            state.micActive = microphone.contains(.active)
            state.micMuted = !state.micActive && microphone.contains(.muted)
            return state
        }
    }
    public private(set) var mediaCaptureStates: [UUID: MediaCaptureState] = [:]
    private var mediaObservations: [UUID: [NSKeyValueObservation]] = [:]

    /// Services whose page is making sound right now, from WebKit's own
    /// `_isPlayingAudio` — the flag Safari draws its tab speaker from. It is
    /// false for muted media (a looping sticker video), goes false on pause, and
    /// is pushed through KVO, so nothing has to poll the page. Drives the rail's
    /// speaker mark and keeps the service playing when you switch away.
    private(set) var audibleServiceIDs: Set<UUID> = []
    private var audioObservers: [UUID: PlayingAudioObserver] = [:]
    /// Which of a service's web views are making sound. The service counts as
    /// audible while any of them is.
    private var audibleViews: [UUID: Set<ObjectIdentifier>] = [:]

    /// The watchers on each open tab, so a call or music in a tab shows in the
    /// rail and answers Mute All. Keyed by the tab's web view.
    private struct TabWatch {
        let serviceID: UUID
        let observations: [NSKeyValueObservation]
        let audio: PlayingAudioObserver
    }
    private var tabWatches: [ObjectIdentifier: TabWatch] = [:]

    /// Per-service page health, so the rail can mark a service that is still
    /// coming up or that failed — including one you are not looking at, which is
    /// the whole point. Absent ⇒ `.live`, so a healthy service costs no entry.
    private(set) var serviceHealth: [UUID: ServiceHealth] = [:]

    public func health(for instanceID: UUID) -> ServiceHealth {
        serviceHealth[instanceID] ?? .live
    }

    /// Folds a navigation event into a service's health. Called by each
    /// coordinator; `.live` is stored as an absent entry.
    func applyHealthEvent(_ event: ServiceHealth.Event, to instanceID: UUID) {
        let next = health(for: instanceID).next(event)
        if next == .live {
            serviceHealth.removeValue(forKey: instanceID)
        } else {
            serviceHealth[instanceID] = next
        }
    }

    /// Called when a service is fully hibernated (for badge poller tracking)
    public var onServiceHibernated: ((UUID) -> Void)?

    /// Called when a service wakes from full hibernation (for badge poller untracking)
    var onServiceWoke: ((UUID) -> Void)?

    /// Called when a service is soft-hibernated (for pausing notification polling)
    public var onServiceSoftHibernated: ((UUID) -> Void)?

    /// Called when a service wakes from soft hibernation
    public var onServiceSoftWoke: ((UUID) -> Void)?

    /// Called when a service's web view is permanently removed (deletion, not hibernation)
    public var onServiceRemoved: ((UUID) -> Void)?

    /// Classifies whether a service must stay live for real-time notifications
    /// (Messaging category). Set by `AppState`, which owns the catalog. Read at
    /// load time to populate `notificationCriticalIDs`. Defaults to "not
    /// critical" when unset, so the pool never over-exempts.
    public var isNotificationCritical: ((UUID) -> Bool)?

    /// Called whenever a service's web view is torn down for ANY reason — full
    /// hibernation, rebuild (recreateWebView), LRU eviction, or removal — i.e. the
    /// single `teardownWebView` chokepoint. Distinct from `onServiceRemoved`
    /// (permanent deletion only); used to invalidate a pending media prompt whose
    /// web view is going away.
    public var onServiceTornDown: ((UUID) -> Void)?

    /// Wired up at AppState init and applied to every coordinator the pool
    /// creates. Routes cross-domain target=_blank links + Cmd-clicks through
    /// service-aware matching before falling back to the system browser. The
    /// second argument is the source service's id, so AppState can honour that
    /// service's "open links in Chorus" choice.
    public var externalLinkHandler: ((URL, UUID?) -> Void)?
    /// Whether some Chorus service owns a URL. Passed to each coordinator.
    public var serviceOwnsURL: ((URL, UUID?) -> Bool)?
    /// The app-wide download list. Passed to each coordinator.
    public var downloadCenter: DownloadCenter?
    /// Runs web extensions in service pages and their tabs. Nil before macOS
    /// 15.4, where WebKit has no extension support.
    public var extensionHost: (any WebExtensionHosting)? {
        didSet {
            extensionHost?.displayedPage = { [weak self] in
                guard let self, let id = self.activeServiceID else { return nil }
                return self.displayedWebView(for: id)
            }
        }
    }

    /// Wired up at AppState init and applied to every coordinator. Resolves a
    /// camera/microphone capture request to a WebKit decision from the persisted
    /// per-service policy. The pool is a pass-through — it owns neither the policy
    /// nor the prompt UI.
    public var mediaCapturePolicyProvider: ((UUID, WKMediaCaptureType, WKFrameInfo) async -> WKPermissionDecision)?

    /// Called after a service has been preloaded (web view created and load
    /// dispatched, but not yet displayed). Allows callers to start background
    /// polling so the service can collect badge counts before the user clicks it.
    public var onServicePreloaded: ((UUID, WKWebView) -> Void)?

    /// Called when a service's main web view finishes a top-level navigation
    /// (fresh load or login redirect), so callers can fire an immediate badge
    /// poll. Forwarded from each coordinator's `onNavigationFinished`.
    public var onNavigationFinished: ((UUID) -> Void)?

    /// Exposes the live `WKWebView` for a service, if one currently exists.
    /// Used by callers that need to attach background polling to a soft-
    /// hibernated or preloaded webview without going through `webView(for:)`,
    /// which has the side-effect of marking the service active.
    public func liveWebView(for instanceID: UUID) -> WKWebView? {
        webViews[instanceID]
    }

    /// The tabs a live service has open. Nil when the service has no web view.
    public func tabs(for instanceID: UUID) -> ServiceTabs? {
        coordinators[instanceID]?.tabs
    }

    /// The web view on screen for a service: the selected tab, or its own page.
    /// What ⌘R, zoom and Find act on.
    public func displayedWebView(for instanceID: UUID) -> WKWebView? {
        tabs(for: instanceID)?.selectedTab?.webView ?? webViews[instanceID]
    }

    /// Closes one of a service's tabs.
    public func closeTab(_ tabID: UUID, for instanceID: UUID) {
        coordinators[instanceID]?.closeTab(tabID)
    }

    /// The service's own page and every tab it has open, for settings that
    /// apply to the whole service, such as zoom.
    public func allWebViews(for instanceID: UUID) -> [WKWebView] {
        let page = webViews[instanceID].map { [$0] } ?? []
        return page + (tabs(for: instanceID)?.tabs.map(\.webView) ?? [])
    }

    /// Whether a service has tabs open. Such a service is never hibernated by
    /// the idle or memory sweeps, which would close a design the user left open.
    private func hasOpenTabs(_ instanceID: UUID) -> Bool {
        !(coordinators[instanceID]?.tabs.isEmpty ?? true)
    }

    /// Snapshot of all service IDs whose WKWebViews are currently alive.
    /// Used after system wake to restart polling for everything that survived
    /// the sleep cycle.
    public var liveServiceIDs: [UUID] {
        Array(webViews.keys)
    }

    /// Tries again, now, every page sitting on "Unable to connect". Call it
    /// when the network comes back or changes: each page that could not reach
    /// its server also retries on its own, but up to five minutes apart.
    public func retryFailedConnections() {
        for webView in webViews.values {
            WebViewCoordinator.retryFailedConnectionNow(webView)
        }
    }

    public init(
        dataStoreManager: DataStoreManager,
        userScriptManager: UserScriptManager,
        contentBlocker: ContentBlockerManager
    ) {
        self.dataStoreManager = dataStoreManager
        self.userScriptManager = userScriptManager
        self.contentBlocker = contentBlocker
    }

    public func webView(for surface: WebSurface) -> WKWebView {
        // Track the never-hibernate preference. Read the effective policy, not the
        // legacy `neverHibernate` flag, so the exemption can't diverge from what
        // the rest of the app treats as `.never`.
        if surface.keepsLoaded {
            neverHibernateIDs.insert(surface.id)
        } else {
            neverHibernateIDs.remove(surface.id)
        }

        // Cache whether this service is notification-critical (chat), so both
        // hibernation sweeps can exempt it without consulting the catalog.
        if isNotificationCritical?(surface.id) == true {
            notificationCriticalIDs.insert(surface.id)
        } else {
            notificationCriticalIDs.remove(surface.id)
        }

        // Soft-hibernate the previously active service (suspend media, take snapshot)
        if let previousID = activeServiceID, previousID != surface.id {
            softHibernateService(previousID)
        }
        activeServiceID = surface.id

        // Wake from full hibernation if needed
        if hibernatedServiceIDs.contains(surface.id) {
            hibernatedServiceIDs.remove(surface.id)
            onServiceWoke?(surface.id)
        }

        if let existing = webViews[surface.id] {
            lastAccessTimes[surface.id] = Date()
            wakeService(surface.id)
            syncParking()
            extensionHost?.pageActivated(displayedWebView(for: surface.id) ?? existing)
            return existing
        }

        let config = makeConfiguration(for: surface)
        let webView = WKWebView(frame: CGRect(origin: .zero, size: WebViewHostView.lastSize), configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = surface.userAgent ?? UserAgentProvider.safariDefault
        #if DEBUG
        // Lets Safari's Develop menu attach to the page, to watch a sign-in.
        webView.isInspectable = true
        #endif

        let coordinator = makeCoordinator(for: surface)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinators[surface.id] = coordinator

        webViews[surface.id] = webView
        pageStores[surface.id] = surface.dataStore
        sessionStorage.restore(into: webView, for: surface.id, store: surface.dataStore)
        lastAccessTimes[surface.id] = Date()
        observeCaptureState(webView, id: surface.id)
        extensionHost?.pageOpened(webView, service: surface.id)

        // Restore the last-visited URL when waking from full hibernation
        // so the user lands back where they left off, not at the home URL.
        // Falls back to the service home URL on first creation or when no
        // suspended URL is recorded.
        let resumeURLString = suspendedURLs.removeValue(forKey: surface.id) ?? surface.url
        if let url = URL(string: resumeURLString), !resumeURLString.isEmpty {
            webView.load(URLRequest(url: url))
        } else if let homeURL = URL(string: surface.url) {
            webView.load(URLRequest(url: homeURL))
        }

        syncParking()
        extensionHost?.pageActivated(webView)

        // Check eviction asynchronously (needs to query JS for active calls)
        Task {
            await self.evictIfNeeded()
        }

        return webView
    }

    /// Preloads a web view for a service in the background without making it active.
    /// The web view is created and starts loading, but no soft-hibernation of other
    /// services is triggered and no notification polling starts. This makes the service
    /// feel instant when the user eventually selects it.
    /// Skips a surface that already has a web view. The checks that need the
    /// app's model (a deleted service, a Mac app) run before this; see
    /// `WebViewPool+Services.swift`.
    public func preload(_ surface: WebSurface) {
        guard webViews[surface.id] == nil else { return }

        let config = makeConfiguration(for: surface)
        let webView = WKWebView(frame: CGRect(origin: .zero, size: WebViewHostView.lastSize), configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = surface.userAgent ?? UserAgentProvider.safariDefault
        #if DEBUG
        // Lets Safari's Develop menu attach to the page, to watch a sign-in.
        webView.isInspectable = true
        #endif

        let coordinator = makeCoordinator(for: surface)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinators[surface.id] = coordinator

        webViews[surface.id] = webView
        pageStores[surface.id] = surface.dataStore
        sessionStorage.restore(into: webView, for: surface.id, store: surface.dataStore)
        lastAccessTimes[surface.id] = Date()
        observeCaptureState(webView, id: surface.id)
        extensionHost?.pageOpened(webView, service: surface.id)

        // Register the hibernation-exemption flags now, not just on first
        // activation. A service preloaded but never clicked would otherwise be
        // missing from these sets, so the idle sweep and the LRU cap could
        // hibernate or evict a "Keep Loaded" or chat service the user was
        // promised would stay live. Mirrors the same block in `webView(for:)`.
        if surface.keepsLoaded {
            neverHibernateIDs.insert(surface.id)
        } else {
            neverHibernateIDs.remove(surface.id)
        }
        if isNotificationCritical?(surface.id) == true {
            notificationCriticalIDs.insert(surface.id)
        } else {
            notificationCriticalIDs.remove(surface.id)
        }

        if let url = URL(string: surface.url) {
            webView.load(URLRequest(url: url))
        }

        syncParking()
        AppLogger.webView.debug("Preloaded service \(surface.label)")
        onServicePreloaded?(surface.id, webView)

        Task {
            await evictIfNeeded()
        }
    }

    /// Returns a snapshot of the service's last visible state (captured on switch-away)
    public func snapshot(for id: UUID) -> NSImage? {
        snapshots[id]
    }

    public func removeWebView(for instanceID: UUID) {
        teardownWebView(instanceID)
        suspendedURLs.removeValue(forKey: instanceID)
        sessionStorage.forget(instanceID)
        hibernatedServiceIDs.remove(instanceID)
        // Permanent removal (deletion, not hibernation): drop every trace of
        // the service so stale IDs can't dangle. The active pointer must be
        // cleared or keyboard shortcuts / eviction would target a ghost; the
        // pin/never-hibernate/in-flight sets would otherwise grow unbounded
        // across create/delete cycles. The script message handler goes with
        // the web view's content controller in teardown.
        if activeServiceID == instanceID {
            activeServiceID = nil
        }
        pinnedIDs.remove(instanceID)
        neverHibernateIDs.remove(instanceID)
        notificationCriticalIDs.remove(instanceID)
        evictionInFlight.remove(instanceID)
        syncParking()
        onServiceRemoved?(instanceID)
        dropSnapshot(for: instanceID)
    }

    public func hasWebView(for instanceID: UUID) -> Bool {
        webViews[instanceID] != nil
    }

    public func isHibernated(_ instanceID: UUID) -> Bool {
        hibernatedServiceIDs.contains(instanceID)
    }

    /// Manually hibernate a service — fully destroys the web view to reclaim all memory.
    /// The service reloads its home URL when next accessed.
    public func hibernate(_ instanceID: UUID) {
        guard let webView = webViews[instanceID] else { return }
        suspendedURLs[instanceID] = WebViewCoordinator.pageURL(of: webView)?.absoluteString ?? ""
        if keepsSessionStorage, let store = pageStores[instanceID] {
            sessionStorage.keep(webView, for: instanceID, store: store)
        }
        teardownWebView(instanceID)
        hibernatedServiceIDs.insert(instanceID)
        onServiceHibernated?(instanceID)
        AppLogger.webView.info("Fully hibernated service \(instanceID)")
    }

    /// Check if a service currently has an active WebRTC call.
    ///
    /// Bounded at 2s: without a real timeout a wedged WebContent process would
    /// leave the id in `evictionInFlight` and out of every future eviction
    /// pass, so the pool would grow past maxLoaded. "No answer" reads as "no
    /// call", so eviction proceeds — a process that can't answer a one-property
    /// read in 2s is wedged and should be reclaimed anyway.
    func hasActiveCall(for instanceID: UUID) async -> Bool {
        guard webViews[instanceID] != nil else { return false }
        return await withDeadline(seconds: 2, fallback: false) {
            await self.probeCallDetection(instanceID)
        }
    }

    /// Every live service web view and open tab, for the quit handoff.
    public var liveWebViews: [WKWebView] {
        webViews.keys.flatMap { allWebViews(for: $0) }
    }

    /// Runs the call-detection JS for a service on the main actor, returning
    /// false if the service has no live web view or the query fails. Re-fetches
    /// the web view by id (rather than capturing it) so `hasActiveCall`'s race
    /// tasks carry only Sendable values.
    private func probeCallDetection(_ instanceID: UUID) async -> Bool {
        guard let webView = webViews[instanceID] else { return false }
        let result = try? await PageScript.evaluate(UserScriptManager.callDetectionQueryJS, in: webView)
        return (result as? Bool) == true
    }

    /// Memory usage estimate: count of loaded web views
    public var loadedCount: Int {
        webViews.count
    }

    /// Mark a service as un-evictable. Used by callers that know a service
    /// will become active soon (e.g. preload of the selected service) but
    /// can't set `activeServiceID` themselves.
    public func pin(_ id: UUID) {
        pinnedIDs.insert(id)
    }

    /// Remove the pin set by `pin(_:)`. Safe to call for an unpinned id.
    public func unpin(_ id: UUID) {
        pinnedIDs.remove(id)
    }

    /// Sync the never-hibernate flag for a service after the user toggles it
    /// in the editor. The flag is otherwise only read when a web view is
    /// created, so a live service wouldn't pick up the change until next load.
    public func setNeverHibernate(_ value: Bool, for id: UUID) {
        if value {
            neverHibernateIDs.insert(id)
        } else {
            neverHibernateIDs.remove(id)
        }
        syncParking()
    }

    /// Navigate a service's live web view to a URL. Used when the user edits a
    /// service's URL so the open page follows the change. No-op if the service
    /// has no live web view (it will load the new URL when next opened).
    public func navigate(_ id: UUID, to url: URL) {
        webViews[id]?.load(URLRequest(url: url))
    }

    /// Update a live web view's user agent (e.g. the Mobile view toggle) and
    /// reload so the site re-renders for the new agent. No-op without a live
    /// view — the new agent applies when the view is next created.
    public func setUserAgent(_ userAgent: String?, for id: UUID) {
        guard webViews[id] != nil else { return }
        for webView in allWebViews(for: id) {
            webView.customUserAgent = userAgent ?? UserAgentProvider.safariDefault
            webView.reload()
        }
    }

    /// Rebuilds a service's web view so configuration-time settings — the
    /// injected user scripts, including custom CSS — pick up an edit. The view
    /// is torn down here and recreated on next access; the active pointer and
    /// never-hibernate state are left intact (this is a refresh, not a removal).
    /// With `preserveURL` false the open URL is dropped so the rebuild loads the
    /// service's (possibly just-edited) home URL instead.
    /// Forgets the page a service was on, so its next web view opens its home
    /// page. For a change that makes the old page meaningless, such as a new
    /// sign-in, whether or not a view is up to tear down.
    public func forgetSuspendedURL(for instanceID: UUID) {
        suspendedURLs.removeValue(forKey: instanceID)
        sessionStorage.forget(instanceID)
    }

    /// Drops the session storage kept for a hibernated service. Call it when
    /// the user clears the service's data, or waking it would bring some back.
    public func forgetSessionStorage(for instanceID: UUID) {
        sessionStorage.forget(instanceID)
    }

    public func recreateWebView(for instanceID: UUID, preserveURL: Bool = true) {
        guard let webView = webViews[instanceID] else { return }
        if preserveURL {
            suspendedURLs[instanceID] = WebViewCoordinator.pageURL(of: webView)?.absoluteString ?? ""
        } else {
            suspendedURLs.removeValue(forKey: instanceID)
        }
        teardownWebView(instanceID)
    }

    /// Steps the visible service down when the selection moves to something
    /// with no web view (a Mac app), as `webView(for:)` does on a switch
    /// between pages. Without it the hidden page kept counting as the one on
    /// screen: its poll stopped, its media played on, and ⌘R and camera
    /// requests went to it.
    public func deactivateActiveService() {
        guard let id = activeServiceID else { return }
        activeServiceID = nil
        softHibernateService(id)
    }

    // MARK: - Soft Hibernate (resource offloading without destroying the web view)

    /// Suspends media playback and captures a snapshot.
    /// The WKWebView stays alive so JS continues running (notifications, WebRTC, etc.)
    /// but WebKit releases GPU textures and compositor resources when the view has no superview.
    private func softHibernateService(_ id: UUID) {
        guard let webView = webViews[id] else { return }
        guard !neverHibernateIDs.contains(id) else { return }
        if Self.suspendsMediaOnSwitchAway(
            isCapturing: mediaCaptureStates[id]?.isCapturing ?? false,
            isPlayingAudio: audibleServiceIDs.contains(id)
        ) {
            allWebViews(for: id).forEach { $0.setAllMediaPlaybackSuspended(true) }
        }
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let image else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // The snapshot completes asynchronously; if the service was
                // removed (deleted) meanwhile, don't re-insert a snapshot for a
                // dead id — that would be a small permanent leak.
                guard self.webViews[id] != nil else { return }
                self.storeSnapshot(image, for: id)
            }
        }
        AppLogger.webView.debug("Soft-hibernated service \(id)")
        onServiceSoftHibernated?(id)
    }

    /// Whether leaving a service suspends its media. A service in a call keeps
    /// it: suspending would silence the other person while the microphone kept
    /// sending. A service making sound keeps it too, so music and a voice
    /// message carry on while you read something else, as in a browser tab.
    /// Anything else is paused, which stops a background page from starting
    /// autoplay. A page that begins to play only after you left gains nothing,
    /// because the check runs once, at the switch.
    nonisolated static func suspendsMediaOnSwitchAway(isCapturing: Bool, isPlayingAudio: Bool) -> Bool {
        !isCapturing && !isPlayingAudio
    }

    /// Whether a service's page is making sound. See `audibleServiceIDs`.
    public func isPlayingAudio(_ id: UUID) -> Bool {
        audibleServiceIDs.contains(id)
    }

    /// Pauses every media element on a service's page, from the rail's context
    /// menu. On the service you are looking at it is only a pause, so the
    /// page's own controls and the media keys can start it again. On one in the
    /// background it also suspends playback until you come back, as leaving a
    /// quiet service does: a pause alone does not hold there, because a page
    /// can start playing again by itself, and YouTube does when an ad ends.
    public func pauseAudio(for id: UUID) {
        let suspends = Self.suspendsMediaOnPause(isActive: id == activeServiceID)
        for webView in allWebViews(for: id) {
            webView.pauseAllMediaPlayback(completionHandler: nil)
            if suspends { webView.setAllMediaPlaybackSuspended(true) }
        }
    }

    /// Whether Pause Audio also suspends the page's media. See `pauseAudio`.
    nonisolated static func suspendsMediaOnPause(isActive: Bool) -> Bool {
        !isActive
    }

    /// Resumes media playback when a service becomes active again.
    private func wakeService(_ id: UUID) {
        guard webViews[id] != nil else { return }
        allWebViews(for: id).forEach { $0.setAllMediaPlaybackSuspended(false) }
        // The snapshot exists to cover the wake, so it has done its job here.
        // WebContentView reads it before asking for the web view and holds its
        // own reference until the page finishes loading, so this cannot blank
        // the transition. Left in place it would keep one window-sized NSImage
        // per service resident until teardown.
        dropSnapshot(for: id)
        AppLogger.webView.debug("Woke service \(id)")
        onServiceSoftWoke?(id)
    }

    /// Stores a switch-away snapshot and trims the oldest past the cap.
    private func storeSnapshot(_ image: NSImage, for id: UUID) {
        snapshots[id] = image
        snapshotOrder.removeAll { $0 == id }
        snapshotOrder.append(id)
        for stale in Self.snapshotEvictions(order: snapshotOrder, cap: Self.maxSnapshots) {
            snapshots.removeValue(forKey: stale)
            snapshotOrder.removeAll { $0 == stale }
        }
        let megabytes = snapshots.values.reduce(0) { $0 + Self.approximateBytes($1) } / 1_048_576
        AppLogger.webView.debug("Snapshots: \(self.snapshots.count) holding about \(megabytes) MB")
    }

    /// Forgets a service's snapshot, keeping the order list in step.
    private func dropSnapshot(for id: UUID) {
        snapshots.removeValue(forKey: id)
        snapshotOrder.removeAll { $0 == id }
    }

    /// The ids to drop, oldest first, once `order` runs past `cap`. Pure so the
    /// cap can be tested without a web view to snapshot.
    static func snapshotEvictions(order: [UUID], cap: Int) -> [UUID] {
        guard cap >= 0, order.count > cap else { return [] }
        return Array(order.prefix(order.count - cap))
    }

    /// Roughly what a snapshot costs in memory: its representations at four
    /// bytes a pixel. `NSImage` reports no byte count of its own, so this is for
    /// the log line rather than for any decision the code makes.
    static func approximateBytes(_ image: NSImage) -> Int {
        image.representations.reduce(0) { $0 + $1.pixelsWide * $1.pixelsHigh * 4 }
    }

    // MARK: - Private

    /// Observes a web view's camera/mic capture state so the rail shows an in-use
    /// dot even for a background service. Mirrors WebViewState's KVO discipline:
    /// the callback captures only Sendable values (the id + an object-identity
    /// token), hops to main, and re-fetches the live view — re-checking identity
    /// so a torn-down view's late callback can't light a dot for a recycled id.
    private func observeCaptureState(_ webView: WKWebView, id: UUID) {
        let token = ObjectIdentifier(webView)
        // Inlined (not a shared local) so each closure literal is inferred
        // @Sendable — a stored non-Sendable function value trips Swift 6's
        // data-race check when handed to `observe`'s @Sendable changeHandler.
        mediaObservations[id] = [
            webView.observe(\.cameraCaptureState, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, let live = self.webViews[id],
                          ObjectIdentifier(live) == token else { return }
                    self.refreshMediaCaptureState(id: id)
                }
            },
            webView.observe(\.microphoneCaptureState, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, let live = self.webViews[id],
                          ObjectIdentifier(live) == token else { return }
                    self.refreshMediaCaptureState(id: id)
                }
            },
            // Only the rising edge is reported. A load ending is left to the
            // coordinator's didFinish/didFail, which are the two callbacks that
            // know whether it ended well — `isLoading` going false says only
            // that it stopped, and treating that as success would clear a
            // failure the instant it happened.
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                DispatchQueue.main.async {
                    guard let self, let live = self.webViews[id],
                          ObjectIdentifier(live) == token else { return }
                    self.applyHealthEvent(.startedLoading, to: id)
                }
            },
        ]
        audioObservers[id]?.invalidate()
        audioObservers[id] = PlayingAudioObserver(webView: webView) { [weak self] isPlaying in
            guard let self, let live = self.webViews[id],
                  ObjectIdentifier(live) == token else { return }
            self.setAudible(isPlaying, view: token, service: id)
        }
    }

    /// Records whether one of a service's web views is making sound, and keeps
    /// `audibleServiceIDs` true while any of them is.
    private func setAudible(_ isPlaying: Bool, view: ObjectIdentifier, service id: UUID) {
        let current = audibleViews[id] ?? []
        let updated = isPlaying ? current.union([view]) : current.subtracting([view])
        audibleViews[id] = updated.isEmpty ? nil : updated
        if updated.isEmpty {
            audibleServiceIDs.remove(id)
        } else {
            audibleServiceIDs.insert(id)
        }
    }

    /// Starts watching a tab's camera, microphone and sound. Same discipline as
    /// the page's watchers: the callbacks capture Sendable values only and
    /// check the tab is still open before touching state.
    private func watchTab(_ webView: WKWebView, service id: UUID) {
        let token = ObjectIdentifier(webView)
        extensionHost?.pageOpened(webView, service: id)
        // A new tab opens selected, so it is the page on screen.
        if activeServiceID == id { extensionHost?.pageActivated(webView) }
        tabWatches[token] = TabWatch(
            serviceID: id,
            observations: [
                webView.observe(\.cameraCaptureState, options: [.new]) { [weak self] _, _ in
                    DispatchQueue.main.async {
                        guard let self, self.tabWatches[token] != nil else { return }
                        self.refreshMediaCaptureState(id: id)
                    }
                },
                webView.observe(\.microphoneCaptureState, options: [.new]) { [weak self] _, _ in
                    DispatchQueue.main.async {
                        guard let self, self.tabWatches[token] != nil else { return }
                        self.refreshMediaCaptureState(id: id)
                    }
                },
            ],
            audio: PlayingAudioObserver(webView: webView) { [weak self] isPlaying in
                guard let self, self.tabWatches[token] != nil else { return }
                self.setAudible(isPlaying, view: token, service: id)
            }
        )
    }

    /// Stops watching a tab that closed, and drops whatever it was doing from
    /// the service's state.
    private func unwatchTab(_ webView: WKWebView, service id: UUID) {
        let token = ObjectIdentifier(webView)
        extensionHost?.pageClosed(webView)
        guard let watch = tabWatches.removeValue(forKey: token) else { return }
        watch.observations.forEach { $0.invalidate() }
        watch.audio.invalidate()
        setAudible(false, view: token, service: id)
        refreshMediaCaptureState(id: id)
    }

    /// Recomputes and stores a service's capture state from its page and tabs,
    /// dropping the entry entirely when nothing is live.
    private func refreshMediaCaptureState(id: UUID) {
        let views = allWebViews(for: id)
        let state = MediaCaptureState.combined(
            camera: views.map(\.cameraCaptureState),
            microphone: views.map(\.microphoneCaptureState)
        )
        if state.isCapturing {
            mediaCaptureStates[id] = state
        } else {
            mediaCaptureStates.removeValue(forKey: id)
        }
    }

    /// Mutes every service whose microphone is currently live. Returns how many
    /// were muted, so a caller can tell when nothing was live.
    @discardableResult
    public func muteAllMicrophones() -> Int {
        var count = 0
        let everyView = webViews.keys.flatMap { allWebViews(for: $0) }
        for webView in everyView where webView.microphoneCaptureState == .active {
            webView.setMicrophoneCaptureState(.muted, completionHandler: nil)
            count += 1
        }
        return count
    }

    /// The services whose pages stay running off screen: chat services, which
    /// must keep their storage and alerts live, and Keep Loaded ones.
    var keptAliveIDs: Set<UUID> {
        neverHibernateIDs.union(notificationCriticalIDs)
    }

    /// Tells the parking lot which pages to keep running. Called after every
    /// change to the loaded pages or to the two sets above.
    private func syncParking() {
        parking.keepAlive(keptAliveIDs.compactMap { webViews[$0] })
    }

    private func teardownWebView(_ instanceID: UUID) {
        coordinators[instanceID]?.closeAllTabs()
        if let webView = webViews[instanceID] {
            extensionHost?.pageClosed(webView)
            // A badge read or call check waiting on a stuck page would keep
            // the web view, and with it the store, alive for good.
            PageScript.abandonPending(for: webView)
            webView.configuration.userContentController.removeAllScriptMessageHandlers()
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            Self.endProcessIfStuck(webView)
        }
        mediaObservations[instanceID]?.forEach { $0.invalidate() }
        mediaObservations.removeValue(forKey: instanceID)
        mediaCaptureStates.removeValue(forKey: instanceID)
        audioObservers[instanceID]?.invalidate()
        audioObservers.removeValue(forKey: instanceID)
        audibleServiceIDs.remove(instanceID)
        audibleViews.removeValue(forKey: instanceID)
        // A hibernated service has no page, so it has no health to report; the
        // rail draws the moon for it instead. Leaving a stale failed dot on a
        // service that was torn down would outlive the failure.
        serviceHealth.removeValue(forKey: instanceID)
        webViews.removeValue(forKey: instanceID)
        pageStores.removeValue(forKey: instanceID)
        lastAccessTimes.removeValue(forKey: instanceID)
        coordinators.removeValue(forKey: instanceID)
        dropSnapshot(for: instanceID)
        syncParking()
        onServiceTornDown?(instanceID)
    }

    /// How long a page being torn down has to answer before its process is
    /// taken as stuck. A working page answers in milliseconds, and a page on
    /// its way out has nothing left to finish.
    static let stuckPageTimeout: Double = 2

    /// How a stuck-page check ended.
    enum StuckCheckOutcome: Equatable {
        /// The page ran the script, or reported an error, which is an answer too.
        case answered
        /// The wait was ended from outside: the page was torn down or another
        /// check ended its process. Not evidence that the page is stuck.
        case abandoned
        /// No answer within the time allowed.
        case timedOut
    }

    /// The web views with a Reload or Stop check running, so pressing Reload
    /// again and again runs one check, not one per press. Teardown never joins
    /// this set: its check must run even while a Reload check waits, or a
    /// stuck process would keep the store in use.
    private static var checksInFlight: Set<ObjectIdentifier> = []

    /// Whether the missing-SPI warning has been logged, so a WebKit without
    /// `_webProcessIdentifier` logs it once, not on every Reload.
    private static var warnedNoProcessID = false

    /// Ends a page's process if the page no longer answers within `timeout`.
    /// Called for a page being torn down, and on Reload and Stop (see
    /// `WebViewCoordinator.reload`).
    ///
    /// A process whose main thread is stuck never exits by itself, and WebKit's
    /// network process keeps that page's data store in use for as long as it
    /// lives: `WKWebsiteDataStore.remove(forIdentifier:)` fails with "Data store
    /// is in use (by network process)", and clearing the store waits on the
    /// process for good. Measured on 2026-11-10: still in use after 90 s. A
    /// stuck process can serve no page, so ending it costs nothing.
    ///
    /// A live page whose process is ended this way is not lost: WebKit reports
    /// the process gone, and the coordinator's crash recovery loads the page
    /// again in a new one. `willEnd` runs just before the kill.
    ///
    /// The pid is read now, before the caller navigates, and the process is
    /// ended only if the view still runs in it when the time runs out. A load
    /// started meanwhile could otherwise have moved the page to a new, healthy
    /// process, and the kill would land there.
    ///
    /// Holds the view for the check, at most `timeout`, then lets it go. The
    /// task returned ends with the check, true when it ended the process; nil
    /// when there was nothing to check.
    @discardableResult
    static func endProcessIfStuck(
        _ webView: WKWebView,
        timeout: Double = stuckPageTimeout,
        oncePerView: Bool = false,
        willEnd: (@MainActor () -> Void)? = nil
    ) -> Task<Bool, Never>? {
        let key = ObjectIdentifier(webView)
        if oncePerView, checksInFlight.contains(key) { return nil }
        guard let pid = contentProcessID(of: webView) else {
            if !warnedNoProcessID {
                warnedNoProcessID = true
                AppLogger.webView.warning("WebKit no longer offers _webProcessIdentifier; a stuck page's process stays until relaunch")
            }
            return nil
        }
        guard pid > 0, pid != getpid() else { return nil }
        if oncePerView { checksInFlight.insert(key) }
        return Task { @MainActor in
            let outcome = await withDeadline(seconds: timeout, fallback: StuckCheckOutcome.timedOut) {
                do { _ = try await PageScript.evaluate("0", in: webView) }
                catch is CancellationError { return .abandoned }
                catch { /* A script error is still an answer. */ }
                return .answered
            }
            if oncePerView { checksInFlight.remove(key) }
            guard outcome == .timedOut else { return false }
            guard contentProcessID(of: webView) == pid else {
                AppLogger.webView.info("A page that did not answer has moved to a new process; leaving it")
                // The check's own wait is still parked on the old process and
                // holds the view. End it; other reads on the page give up once
                // and try again on their next round.
                PageScript.abandonPending(for: webView)
                return false
            }
            AppLogger.webView.warning("A page stopped answering; ending its web content process")
            willEnd?()
            kill(pid, SIGKILL)
            // The check's own wait ends with the process; end the others here
            // too, in case WebKit never calls back.
            PageScript.abandonPending(for: webView)
            return true
        }
    }

    /// Finishes with a page the app loaded in a web view of its own, outside
    /// the pool: stops it, ends every read waiting on it, and ends its process
    /// if the page no longer answers. True when the process had to be ended.
    ///
    /// Such a process can spin at a full core after its view is gone. Hold
    /// anything that must outlast the page, such as a claim on its data store,
    /// until this returns: about two seconds for a stuck page, at once for a
    /// working one. Cancelling the caller does not cut the check short.
    @discardableResult
    public static func closeOwnPage(_ webView: WKWebView) async -> Bool {
        webView.stopLoading()
        // A delegate would take the ended process for a crash and load again.
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        PageScript.abandonPending(for: webView)
        return await endProcessIfStuck(webView)?.value ?? false
    }


    // MARK: - Pages that can no longer draw

    /// The background check for pages whose process can no longer draw. See
    /// `RenderStallMonitor`.
    private var renderStallTask: Task<Void, Never>?

    /// Starts the background check for pages that can no longer draw. A page
    /// can stall while off screen and stay blank for hours before anyone
    /// opens it, as four did on 2026-12-12, so waiting for a Reload is not
    /// enough. Calling it again restarts the loop.
    public func startRenderStallMonitor() {
        renderStallTask?.cancel()
        renderStallTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: RenderStallMonitor.interval)
                guard !Task.isCancelled else { return }
                let stalled = await RenderStallMonitor.currentlyStalledPIDs()
                self?.endProcesses(stalled)
            }
        }
    }

    /// Ends each of `pids` that one of the pool's pages runs in, and lets the
    /// crash recovery load those pages again in a new process without counting
    /// a crash. A pid no page runs in is left alone: it may be a sign-in popup
    /// or a badge read, or already gone. Returns the pids it ended.
    @discardableResult
    func endProcesses(_ pids: Set<Int32>) -> Set<Int32> {
        guard !pids.isEmpty else { return [] }
        var ended: Set<Int32> = []
        for (instanceID, coordinator) in coordinators {
            for webView in allWebViews(for: instanceID) {
                guard let pid = Self.contentProcessID(of: webView),
                      pid > 0, pid != getpid(), pids.contains(pid) else { continue }
                coordinator.markEndedOnPurpose(webView)
                ended.insert(pid)
            }
        }
        for pid in ended {
            AppLogger.webView.warning("A page's process can no longer draw; ending it so the page loads again")
            kill(pid, SIGKILL)
        }
        return ended
    }

    /// WebKit SPI with no public equivalent, so it is probed rather than
    /// called blind. Without it a stuck process lives on and its store stays
    /// in use until the next launch, as before.
    ///
    /// The pid, not `_killWebContentProcess`: that asks the process to quit,
    /// and a stuck process never does. Measured on 2026-11-10: alive and its
    /// store in use 8 s after `_killWebContentProcess`, gone and the store
    /// removable a second after SIGKILL.
    private static let webProcessIdentifierSelector = Selector(("_webProcessIdentifier"))

    /// The pid of the content process the view runs in, 0 when it has none,
    /// or nil when WebKit no longer offers the SPI.
    static func contentProcessID(of webView: WKWebView) -> Int32? {
        guard webView.responds(to: webProcessIdentifierSelector) else { return nil }
        return (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    }

    /// Builds a navigation/UI coordinator wired to this service. Shared by
    /// `webView(for:)` and `preload(_:)` so the instance id, fallback URL,
    /// external-link routing, and navigation-finished callback stay in sync.
    private func makeCoordinator(for surface: WebSurface) -> WebViewCoordinator {
        let coordinator = WebViewCoordinator()
        coordinator.instanceID = surface.id
        coordinator.fallbackURL = URL(string: surface.url)
        coordinator.externalLinkHandler = externalLinkHandler
        coordinator.serviceOwnsURL = serviceOwnsURL
        coordinator.downloadCenter = downloadCenter
        coordinator.mediaCapturePolicyProvider = mediaCapturePolicyProvider
        coordinator.onNavigationFinished = { [weak self] id in
            self?.onNavigationFinished?(id)
        }
        coordinator.onHealthEvent = { [weak self] id, event in
            self?.applyHealthEvent(event, to: id)
        }
        let id = surface.id
        coordinator.onTabOpened = { [weak self] webView in
            self?.watchTab(webView, service: id)
        }
        coordinator.onTabClosed = { [weak self] webView in
            self?.unwatchTab(webView, service: id)
        }
        coordinator.onPopupOpened = { [weak self] webView in
            self?.extensionHost?.pageOpened(webView, service: id)
        }
        coordinator.onPopupClosed = { [weak self] webView in
            self?.extensionHost?.pageClosed(webView)
        }
        coordinator.servicePage = { [weak self] in
            self?.webViews[id]
        }
        coordinator.isServiceOnScreen = { [weak self] in
            self?.activeServiceID == id
        }
        return coordinator
    }

    private func makeConfiguration(for surface: WebSurface) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStoreManager.dataStore(for: surface.dataStore)
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        // Let a video or a call go full screen.
        config.preferences.isElementFullscreenEnabled = true

        // NOTE: no picture-in-picture config flag here. That flag
        // (allowsPictureInPictureMediaPlayback) is iOS-only; on macOS WebKit
        // exposes video PiP through the native media controls automatically.

        let controller = WKUserContentController()
        let injection = DarkReaderSupport.injection(
            themed: surface.darkThemed,
            appDark: effectiveAppearanceDark
        )
        userScriptManager.configureScripts(
            for: surface.id,
            customCSS: effectiveCSS(for: surface),
            customJS: surface.customJS,
            darkInjection: injection,
            stayActiveInBackground: surface.staysActiveInBackground,
            on: controller
        )
        // Attach the compiled content-blocking rule lists (ad/tracker domains)
        // when blocking is enabled. Returns empty — a no-op — until the lists
        // finish compiling at launch; those web views pick the lists up via
        // reattachContentBlocker().
        for ruleList in contentBlocker.enabledLists() {
            controller.add(ruleList)
        }

        config.userContentController = controller
        extensionHost?.attach(to: config)

        return config
    }

    /// Updates the content-blocking rule lists on every live web view *in place*
    /// — no teardown — so it takes effect without reloading the page, dropping
    /// background badge polls, or discarding preloaded views. Called when the
    /// blocklist finishes compiling after launch and when the global toggle
    /// flips; views built afterward already carry the right lists via
    /// `makeConfiguration`.
    public func reattachContentBlocker() {
        let lists = contentBlocker.enabledLists()
        for webView in webViews.values {
            let controller = webView.configuration.userContentController
            controller.removeAllContentRuleLists()
            for ruleList in lists {
                controller.add(ruleList)
            }
        }
    }

    /// The surface's CSS, or nil when there's none. The app resolves the
    /// effective CSS; this only drops a blank one. Shared by `makeConfiguration`
    /// and the dark-mode reinstall paths so both bake the same scripts.
    private func effectiveCSS(for surface: WebSurface) -> String? {
        let css = surface.css
        guard let css, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return css
    }

    /// Applies a Light/Dark appearance change to every live web view: recomputes
    /// each service's dark injection and applies it on the current document at
    /// once, re-baking the view's user scripts so its next full navigation
    /// starts in the right state (and without a flash). Mirrors
    /// `reattachContentBlocker`: live views only, in place, no teardown. Views
    /// rebuilt later read the new state via `makeConfiguration`.
    /// `surface` is asked only for the ids that have a live view; a nil answer
    /// skips that view.
    public func applyDarkState(isDark: Bool, surface: (UUID) -> WebSurface?) {
        effectiveAppearanceDark = isDark
        for (id, webView) in webViews {
            guard let surface = surface(id) else { continue }
            let inj = DarkReaderSupport.injection(themed: surface.darkThemed, appDark: isDark)
            applyInjectionLive(inj, to: webView, surface: surface)
        }
    }

    /// Recomputes and applies a single live service's dark injection — used after
    /// a per-service On/Off edit. A no-op if the view isn't live (it rebuilds via
    /// `makeConfiguration`).
    public func refreshDarkMode(for surface: WebSurface) {
        guard let webView = webViews[surface.id] else { return }
        let inj = DarkReaderSupport.injection(themed: surface.darkThemed, appDark: effectiveAppearanceDark)
        applyInjectionLive(inj, to: webView, surface: surface)
    }

    /// Applies an injection to a live web view in place: enable/disable theming
    /// on the current document, then re-bake the view's user scripts so the next
    /// navigation matches. `.themed` injects the library before enabling because
    /// the current document's isolated world may not have it yet.
    private func applyInjectionLive(
        _ injection: DarkReaderSupport.DarkInjection,
        to webView: WKWebView,
        surface: WebSurface
    ) {
        let world = DarkReaderSupport.world
        switch injection {
        case .themed:
            webView.evaluateJavaScript(DarkReaderSupport.libraryJS, in: nil, in: world, completionHandler: nil)
            webView.evaluateJavaScript(DarkReaderSupport.enableJS, in: nil, in: world, completionHandler: nil)
        case .none:
            webView.evaluateJavaScript(DarkReaderSupport.disableJS, in: nil, in: world, completionHandler: nil)
        }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        userScriptManager.installUserScripts(
            for: surface.id,
            customCSS: effectiveCSS(for: surface),
            customJS: surface.customJS,
            darkInjection: injection,
            stayActiveInBackground: surface.staysActiveInBackground,
            on: controller
        )
    }

    /// Live services eligible for auto-hibernation, each paired with how long it
    /// has been idle: not the active service, not "Keep Loaded", not chat, not
    /// pinned, and actually loaded. The caller resolves each service's own idle
    /// threshold (its per-service policy, or the global one) and the active-call
    /// exemption — this only does the flag-and-liveness selection the pool can
    /// answer on its own.
    public func idleCandidates(now: Date) -> [(id: UUID, idle: TimeInterval)] {
        lastAccessTimes.compactMap { id, accessed in
            guard id != activeServiceID,
                  !neverHibernateIDs.contains(id),
                  !notificationCriticalIDs.contains(id),
                  !pinnedIDs.contains(id),
                  !hasOpenTabs(id),
                  webViews[id] != nil
            else { return nil }
            return (id, now.timeIntervalSince(accessed))
        }
    }

    /// Fully hibernates `id` iff it is still eligible after the async call check.
    ///
    /// `hasActiveCall` is a suspension point (up to its own 2s timeout), and the
    /// user can switch to this service — or pin it, mark it never-hibernate, or
    /// close it — while it's suspended. So the guards are re-checked AFTER the
    /// await, with no further suspension before `hibernate`, so a service the
    /// user is now viewing is never torn down under them. `evictionInFlight`
    /// keeps two passes (the cap sweep and the idle sweep) from racing the same
    /// id. Shared by both callers so the re-validation lives in one place.
    /// Returns true iff it hibernated.
    @discardableResult
    public func hibernateIfStillIdle(_ id: UUID) async -> Bool {
        guard webViews[id] != nil,
              id != activeServiceID,
              !pinnedIDs.contains(id),
              !neverHibernateIDs.contains(id),
              !notificationCriticalIDs.contains(id),
              !hasOpenTabs(id),
              !evictionInFlight.contains(id)
        else { return false }

        evictionInFlight.insert(id)
        let hasCall = await hasActiveCall(for: id)
        evictionInFlight.remove(id)

        // Re-validate every guard across the suspension.
        guard webViews[id] != nil,
              id != activeServiceID,
              !pinnedIDs.contains(id),
              !neverHibernateIDs.contains(id),
              !notificationCriticalIDs.contains(id),
              !hasOpenTabs(id)
        else { return false }

        // The JavaScript probe misses a call inside a cross-origin frame and any
        // capture that isn't WebRTC; WebKit's own capture state does not.
        if hasCall || mediaCaptureStates[id]?.isCapturing == true {
            AppLogger.webView.info("Skipping hibernation of \(id) — active call detected")
            return false
        }
        // Tearing the page down would stop the music the user left playing.
        if audibleServiceIDs.contains(id) {
            AppLogger.webView.info("Skipping hibernation of \(id) — playing audio")
            return false
        }

        hibernate(id)
        return true
    }

    /// When exceeding maxLoaded web views, fully hibernate the least recently used ones.
    /// Skips services that have an active WebRTC call, via `hibernateIfStillIdle`.
    private func evictIfNeeded() async {
        guard webViews.count > maxLoaded else { return }

        let sorted = lastAccessTimes
            .filter { $0.key != activeServiceID
                   && !evictionInFlight.contains($0.key)
                   && !neverHibernateIDs.contains($0.key)
                   && !notificationCriticalIDs.contains($0.key)
                   && !pinnedIDs.contains($0.key)
                   && !hasOpenTabs($0.key) }
            .sorted { $0.value < $1.value }

        for (id, _) in sorted {
            // Re-check the live count each pass, not a count captured up front:
            // a concurrent pass (they interleave at the await inside
            // hibernateIfStillIdle) may have already hibernated views, and a
            // stale target would evict past the cap, dropping below maxLoaded.
            guard webViews.count > maxLoaded else { break }
            await hibernateIfStillIdle(id)
        }
    }
}

/// Watches WebKit's private `_isPlayingAudio` on one web view. The property is
/// not in the public headers, so it can't go through a `KeyPath` observation;
/// this is the string-keyed form, behind a `responds(to:)` check so a WebKit
/// that drops it leaves the speaker mark off instead of crashing. Each change
/// hops to the main actor before `onChange` runs.
@MainActor
final class PlayingAudioObserver: NSObject {
    private static let key = "_isPlayingAudio"
    private weak var webView: WKWebView?
    private let onChange: @MainActor (Bool) -> Void

    init(webView: WKWebView, onChange: @escaping @MainActor (Bool) -> Void) {
        self.onChange = onChange
        super.init()
        guard webView.responds(to: NSSelectorFromString(Self.key)) else { return }
        self.webView = webView
        webView.addObserver(self, forKeyPath: Self.key, options: [.initial, .new], context: nil)
    }

    func invalidate() {
        webView?.removeObserver(self, forKeyPath: Self.key)
        webView = nil
    }

    nonisolated override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        let isPlaying = (change?[.newKey] as? NSNumber)?.boolValue ?? false
        Task { @MainActor [weak self] in
            self?.onChange(isPlaying)
        }
    }
}
