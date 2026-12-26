import AppKit
import WebKit

/// What an extension is, read before the user agrees to add it.
public struct WebExtensionSummary {
    public let name: String
    public let version: String?
    public let summary: String?
    public let icon: NSImage?
    /// Raw `WKWebExtension.Permission` values it asks for up front.
    public let permissions: [String]
    /// Match patterns it asks for up front, as strings.
    public let matchPatterns: [String]
    /// It asks to talk to its Mac app, which Chorus cannot allow.
    public let needsNativeApp: Bool
    /// What WebKit found wrong with the manifest. An extension can load with
    /// some of these.
    public let problems: [String]
}

/// One extension's button for the toolbar.
public struct WebExtensionToolbarItem: Identifiable {
    public let id: UUID
    public let label: String
    public let icon: NSImage?
    public let badgeText: String
    public let isEnabled: Bool
}

/// Runs web extensions in Chorus's service pages through WebKit's
/// `WKWebExtensionController`: one controller for the app, one context per
/// extension, every service page a tab of one window.
///
/// What it cannot do: let an extension talk to its own Mac app. macOS hands
/// that only to Safari (the system refuses to look the app's handler up for
/// any other host), so an extension that needs it loads, and the parts that
/// call its app fail with a message saying why.
@available(macOS 15.4, *)
@MainActor
@Observable
public final class WebExtensionHost: NSObject, WebExtensionHosting {
    @ObservationIgnored let controller: WKWebExtensionController
    @ObservationIgnored private(set) var contexts: [UUID: WKWebExtensionContext] = [:]
    @ObservationIgnored private var tabsByView: [ObjectIdentifier: WebExtensionTab] = [:]
    @ObservationIgnored private(set) var orderedTabs: [WebExtensionTab] = []
    /// The tab last reported to WebKit as active, to fire `tabs.onActivated`
    /// once per change.
    @ObservationIgnored private weak var reportedActiveTab: WebExtensionTab?
    /// Loads waiting on WebKit, and the ones the user cancelled meanwhile by
    /// turning the extension off or removing it.
    @ObservationIgnored private var loading: Set<UUID> = []
    @ObservationIgnored private var cancelledLoads: Set<UUID> = []
    /// How many times an id was turned off or removed. A load that waits
    /// before it starts gives up if this changed meanwhile.
    @ObservationIgnored private var callOffs: [UUID: Int] = [:]
    /// Calls waiting for a load of an id to end; see `waitForLoadToEnd`.
    @ObservationIgnored private var loadEndWaits: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    /// Loads waiting for an extension's background to start.
    /// Each resumes with the background's failure text, or nil when it
    /// started, timed out or was unloaded.
    @ObservationIgnored private var backgroundWaits: [UUID: (token: UUID, continuation: CheckedContinuation<String?, Never>)] = [:]
    /// How long a load waits for a background before going on without it.
    static let backgroundStartLimit: Duration = .seconds(10)
    /// When an extension whose background failed to start was unloaded,
    /// WebKit keeps that origin's service worker process for 10 s more
    /// (`SWServer::defaultTerminationDelay`), and a worker started on the
    /// origin meanwhile fails in it, then holds it another 10 s. So a load of
    /// that id waits until this long after the unload. Measured 2026-11-14:
    /// 9.5 s after the unload the old version's worker never answered, from
    /// 10.5 s it did. Two seconds spare, for a slow machine.
    static let failedWorkerReleaseDelay: Duration = .seconds(12)
    /// Loads later than this after the controller log no timing.
    private static let loadTimingLimit: Duration = .seconds(60)
    /// Ids unloaded with a failed background, and when their origin is free.
    @ObservationIgnored private var failedWorkerReleases: [UUID: ContinuousClock.Instant] = [:]
    /// Starts a context's background. A seam for tests of a start that fails
    /// outright. A worker that throws needs no seam: WebKit records
    /// backgroundContentFailedToLoad for it on macOS 15, 26 and 27.2.
    @ObservationIgnored var startBackgroundContent: @MainActor (WKWebExtensionContext) async throws -> Void = {
        try await $0.loadBackgroundContent()
    }
    /// Whether the first start of an extension just added, with pages open,
    /// grants its sites only once its background has started, failed or timed
    /// out. Before macOS 27, WebKit sends a content script's message at once
    /// when it has seen the background register no listener, as with an
    /// extension just added, so the scripts it injected into open pages at the
    /// load lost their first message (CI, 2026-11-16 and 2026-11-25). WebKit
    /// injects into open pages when a site is granted later (CI probe,
    /// 2026-11-25), by then into a background that listens. macOS 27.2 holds
    /// such a message until the background is up.
    ///
    /// Only for an add: a background that starts without its sites acts on
    /// that. uBlock Origin Lite lowers its filtering mode and drops its
    /// per-site choices, and saves both, so deferring at launch, a turn-on or
    /// an update would undo a person's settings. A new extension has no
    /// per-site choices yet, and it hears `permissions.onAdded` when the sites
    /// arrive (tested), which uBOL answers by raising its default mode again.
    /// That uBOL ends up in its usual mode after an add on macOS 15 or 26 has
    /// not been checked. Tests set this to run the path on any macOS.
    @ObservationIgnored var defersSitesUntilBackgroundStarts: Bool = {
        if #available(macOS 27, *) { return false }
        return true
    }()
    /// Extensions whose sites wait for their background; see `load`.
    @ObservationIgnored private var sitesDeferred: Set<UUID> = []
    @ObservationIgnored private(set) lazy var window = WebExtensionWindow(host: self)
    @ObservationIgnored private var anchors: [UUID: WeakView] = [:]
    @ObservationIgnored private var notificationTokens: [NSObjectProtocol] = []
    /// Each extension's stand-in for Chrome's offscreen document, kept until
    /// the extension stops. See `ExtensionCompatibility`.
    @ObservationIgnored private(set) var offscreenPages: [UUID: WKWebView] = [:]
    /// When the controller was made. WebKit treats a load in its first 5 s as
    /// the browser starting; the load log says how far past that each came.
    @ObservationIgnored private let controllerCreatedAt: ContinuousClock.Instant

    /// Bumped when an extension changes its button (icon, badge, title), so
    /// SwiftUI views that read `toolbarItems` draw again.
    public private(set) var actionRevision = 0
    /// Which extensions are running. Observable, for the toolbar and settings.
    public private(set) var loadedIDs: Set<UUID> = []

    /// When false, new pages get no controller: with no extension on, Chorus's
    /// pages are exactly what they were before extensions existed.
    @ObservationIgnored public var isActive = false

    /// The page on screen; see `WebExtensionHosting`.
    @ObservationIgnored public var displayedPage: (() -> WKWebView?)?

    /// The tab on screen, worked out when asked, so a switch between a
    /// service's tabs or to a Mac app is never missed.
    var activeTab: WebExtensionTab? {
        displayedPage?().flatMap { tabsByView[ObjectIdentifier($0)] }
    }

    /// Opens a URL an extension asked to open in a new tab or window. Chorus
    /// has no free-standing tabs, so it routes it like a link leaving a service.
    @ObservationIgnored public var onOpenURL: ((URL) -> Void)?
    /// Whether an extension may open a window now; unset means yes. The app
    /// says no while it is locked, since the window would show over the lock.
    @ObservationIgnored public var canOpenWindows: (() -> Bool)?
    /// Brings a service to the front, for `tabs.update({active: true})`.
    @ObservationIgnored public var onActivateService: ((UUID) -> Void)?
    /// Asks the user about permissions an extension requests while running.
    /// Gets the extension's name and plain-word lines; true allows them all.
    /// Unset means deny.
    @ObservationIgnored public var onPermissionPrompt: ((String, [String]) async -> Bool)?
    /// The grants changed while running; the app saves them to the record.
    @ObservationIgnored public var onGrantsChanged: ((UUID, [String], [String]) -> Void)?

    /// `storageIdentifier` names where extensions keep their settings and
    /// data; nil keeps nothing on disk, for tests.
    public convenience init(storageIdentifier: UUID?) {
        self.init(storageIdentifier: storageIdentifier, websiteDataStore: nil)
    }

    /// `websiteDataStore`, when given, holds the site data of extension
    /// pages, such as their IndexedDB and local storage. Tests pass a store of
    /// their own; nil leaves WebKit's choice.
    init(storageIdentifier: UUID?, websiteDataStore: WKWebsiteDataStore?) {
        let configuration = storageIdentifier.map { WKWebExtensionController.Configuration(identifier: $0) }
            ?? .nonPersistent()
        if let websiteDataStore {
            configuration.defaultWebsiteDataStore = websiteDataStore
        }
        // Extensions pick a code path from the user agent of their own pages.
        // A Safari path talks to the vendor's Mac app, which only Safari can
        // reach, so extension pages claim Chrome and take the path that works
        // alone. Bitwarden's Chrome build, told it was in Safari, spun waiting
        // for its app and its popup never opened; with no browser named it
        // could not start at all. Service pages still claim Safari.
        let pageConfiguration = configuration.webViewConfiguration ?? WKWebViewConfiguration()
        pageConfiguration.applicationNameForUserAgent = Self.extensionApplicationName
        configuration.webViewConfiguration = pageConfiguration
        // An extension's requests to its own service come from another origin,
        // so tracking prevention kept that service's cookie from its
        // background: signed in, yet every request said signed out (measured
        // on macOS 27.3, 2026-12-26).
        if let store = configuration.defaultWebsiteDataStore {
            DataStoreManager.disableTrackingPrevention(on: store)
        }
        controller = WKWebExtensionController(configuration: configuration)
        controllerCreatedAt = .now
        super.init()
        controller.delegate = self
        controller.didOpenWindow(window)
        controller.didFocusWindow(window)
        observeGrantChanges()
    }

    /// The tail of an extension page's user agent.
    static let extensionApplicationName = ExtensionCompatibility.chromeApplicationName

    // MARK: - Loading

    /// Reads an extension without running it, for the confirmation screen.
    public func inspect(_ source: WebExtensionRecord.Source, library: WebExtensionLibrary) async throws -> WebExtensionSummary {
        let webExtension = try await Self.makeExtension(source, library: library)
        let permissions = webExtension.requestedPermissions.map(\.rawValue).sorted()
        return WebExtensionSummary(
            name: webExtension.displayName ?? String(localized: "Extension", bundle: .module),
            version: webExtension.displayVersion ?? webExtension.version,
            summary: webExtension.displayDescription,
            icon: webExtension.icon(for: CGSize(width: 64, height: 64)),
            permissions: permissions,
            matchPatterns: webExtension.allRequestedMatchPatterns.map(\.string).sorted(),
            needsNativeApp: permissions.contains(WebExtensionPermissionText.nativeMessaging)
                || webExtension.optionalPermissions.map(\.rawValue).contains(WebExtensionPermissionText.nativeMessaging),
            problems: webExtension.errors.map(\.localizedDescription)
        )
    }

    /// Starts an extension with the grants in its record. Returns true when
    /// this call left it running, and false when it was already running or
    /// starting, or was unloaded meanwhile. A background that fails to start is
    /// only logged: the extension still runs. `isNewlyAdded` marks the first
    /// start of an extension just added; see `defersSitesUntilBackgroundStarts`.
    @discardableResult
    public func load(_ record: WebExtensionRecord, library: WebExtensionLibrary, isNewlyAdded: Bool = false) async throws -> Bool {
        try await load(record, library: library, grantingAccess: true, isNewlyAdded: isNewlyAdded)
    }

    /// Reads a downloaded version in `folder` and works out what it asks for
    /// beyond the record's grants and what the installed version asks for. The
    /// user agreed to the latter when it went on, so what the extension has
    /// given up since is no new ask. One exception: a permission WebKit did
    /// not know then, and reads from the installed copy after a macOS update,
    /// was never shown. The update grants neither kind; the extension has to
    /// ask while it runs. When the installed copy cannot be read, only the
    /// grants count.
    /// `version` is the release's, since the
    /// manifest's display version can be a name such as "1.2 beta". Throws
    /// when WebKit cannot read the package; the caller then deletes it.
    public func reviewUpdate(
        folder: String,
        version: String,
        for record: WebExtensionRecord,
        library: WebExtensionLibrary
    ) async throws -> WebExtensionRecord.StagedUpdate {
        let summary = try await inspect(.package(folder: folder), library: library)
        let installed = try? await inspect(record.source, library: library)
        let asks = WebExtensionUpdateReview.newRequests(
            permissions: summary.permissions,
            matchPatterns: summary.matchPatterns,
            grantedPermissions: record.grantedPermissions + (installed?.permissions ?? []),
            grantedMatchPatterns: record.grantedMatchPatterns + (installed?.matchPatterns ?? [])
        )
        return WebExtensionRecord.StagedUpdate(
            folder: folder, version: version,
            newPermissions: asks.permissions, newMatchPatterns: asks.matchPatterns
        )
    }

    /// Tries the record's staged update: loads the new version under the
    /// record's id, so it keeps the old version's data. The caller saves
    /// `record.startingUpdateAttempt()` before calling, and applies the result
    /// with `settling(_:)` on its current record. A version whose manifest,
    /// load or background fails is not left running, and the caller then
    /// loads the old one. A timed-out background and the errors WebKit lists
    /// for a running extension do not count as failures: extensions such as
    /// Raindrop and DeArrow run fine with some.
    public func loadStagedUpdate(of record: WebExtensionRecord, library: WebExtensionLibrary) async -> WebExtensionUpdateTrial {
        guard let staged = record.stagedUpdate, let candidate = record.applyingStagedUpdate(),
              contexts[record.id] == nil, !loading.contains(record.id),
              staged.attempts >= 1 else { return .notAttempted }
        guard staged.attempts <= WebExtensionRecord.StagedUpdate.maxAttempts else {
            let reason = "interrupted \(staged.attempts - 1) times"
            logRollback(of: record, to: staged.version, reason: reason)
            return .rolledBack(folder: staged.folder, version: staged.version, reason: reason)
        }
        do {
            let started = try await load(candidate, library: library, grantingAccess: true, requireBackground: true)
            guard started else { return .cancelled(folder: staged.folder) }
            AppLogger.extensions.info("Updated \(record.name, privacy: .public) to \(staged.version, privacy: .public)")
            return .updated(folder: staged.folder, version: staged.version)
        } catch {
            let reason = (error as? BackgroundFailure)?.reason ?? error.localizedDescription
            logRollback(of: record, to: staged.version, reason: reason)
            return .rolledBack(folder: staged.folder, version: staged.version, reason: reason)
        }
    }

    private func logRollback(of record: WebExtensionRecord, to version: String, reason: String) {
        let kept = record.installedVersion ?? "?"
        AppLogger.extensions.error("Update of \(record.name, privacy: .public) to \(version, privacy: .public) would not start, kept \(kept, privacy: .public): \(reason, privacy: .public)")
    }

    /// A background that failed to start, for a load that requires it.
    struct BackgroundFailure: Error {
        let reason: String
    }

    /// Starts a background and waits until it is up, fails, the extension is
    /// unloaded, or the time limit passes. WebKit never answers a start whose
    /// context was unloaded meanwhile, so waiting on it alone hung forever
    /// and left the extension marked as loading for good. Nor does it answer
    /// a worker that throws, but it records backgroundContentFailedToLoad
    /// within half a second, so the wait ends there. Returns WebKit's failure
    /// text when the start failed, and nil otherwise, a timeout and an unload
    /// included.
    private func startBackground(of context: WKWebExtensionContext, id: UUID, name: String) async -> String? {
        let token = UUID()
        let start = startBackgroundContent
        let observer = NotificationCenter.default.addObserver(
            forName: WKWebExtensionContext.errorsDidUpdateNotification, object: context, queue: .main
        ) { [weak self] note in
            let context = note.object as? WKWebExtensionContext
            MainActor.assumeIsolated {
                guard let context, let failure = Self.backgroundLoadFailure(in: context) else { return }
                self?.endBackgroundWait(id, token: token, failure: failure)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            backgroundWaits[id] = (token, continuation)
            // WebKit starts the background as the context loads, so it may
            // have failed already.
            if let failure = Self.backgroundLoadFailure(in: context) {
                endBackgroundWait(id, token: token, failure: failure)
            }
            Task { @MainActor [weak self] in
                var failure: String?
                do {
                    try await start(context)
                } catch {
                    failure = error.localizedDescription
                    AppLogger.extensions.error("Background of \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
                self?.endBackgroundWait(id, token: token, failure: failure)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.backgroundStartLimit)
                self?.endBackgroundWait(id, token: token)
            }
        }
    }

    /// Ends the wait for `id`; with a token, only that wait, so a late answer
    /// from an earlier load cannot cut a newer one short.
    private func endBackgroundWait(_ id: UUID, token: UUID? = nil, failure: String? = nil) {
        guard let wait = backgroundWaits[id], token == nil || wait.token == token else { return }
        backgroundWaits.removeValue(forKey: id)
        wait.continuation.resume(returning: failure)
    }

    /// `grantingAccess` false loads the extension with no permissions or
    /// sites, so it can reach no page: for finding its stored data to delete.
    /// With `requireBackground`, a background that fails to start unloads the
    /// extension and throws `BackgroundFailure`. Returns true when this call
    /// left the extension running, and false when it was already running or
    /// loading, or was turned off meanwhile.
    @discardableResult
    private func load(
        _ record: WebExtensionRecord,
        library: WebExtensionLibrary,
        grantingAccess: Bool,
        requireBackground: Bool = false,
        isNewlyAdded: Bool = false
    ) async throws -> Bool {
        let callOff = callOffs[record.id]
        // Before anything else, so the wait holds nothing: a second load or a
        // removal during it acts as if no load were running. Only a load that
        // starts the background waits.
        if grantingAccess { await waitForFailedWorkerRelease(record.id) }
        // A load called off by a turn-off still counts as loading until it
        // returns. Turned down for that, an extension switched off and on
        // again stayed on in the list with nothing running.
        while cancelledLoads.contains(record.id), loading.contains(record.id) {
            await waitForLoadToEnd(record.id)
        }
        // Turned off or removed during a wait. An app's own extension keeps
        // its files, so it would run again with all its access. A turn-on
        // after that brings a load of its own.
        guard callOffs[record.id] == callOff else { return false }
        guard contexts[record.id] == nil, !loading.contains(record.id) else { return false }
        loading.insert(record.id)
        cancelledLoads.remove(record.id)
        defer { endLoad(record.id) }
        let webExtension = try await Self.makeExtension(record.source, library: library)
        // Turned off or removed while WebKit read it, or loaded by another
        // call in the meantime.
        guard !cancelledLoads.contains(record.id), contexts[record.id] == nil else {
            cancelledLoads.remove(record.id)
            return false
        }
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = record.id.uuidString
        context.baseURL = record.baseURL
        // Every service store is persistent, so this only keeps extensions out
        // of anything private that might be added later.
        context.hasAccessToPrivateData = false
        #if DEBUG
        context.isInspectable = true
        #endif
        // So no closed page is announced below, nor counted as open here.
        dropTabsWithoutPages()
        // WebKit injects the content scripts into open pages as their sites
        // are granted; see `defersSitesUntilBackgroundStarts`.
        let defersSites = grantingAccess && isNewlyAdded && defersSitesUntilBackgroundStarts
            && webExtension.hasBackgroundContent && !orderedTabs.isEmpty
        // Until then the context's grants lack the sites; saving them would
        // drop the sites from the record.
        if defersSites { sitesDeferred.insert(record.id) }
        defer { sitesDeferred.remove(record.id) }
        if grantingAccess {
            for permission in record.grantedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: permission))
            }
            if !defersSites { Self.grantSites(of: record, to: context) }
        }
        try controller.load(context)
        contexts[record.id] = context
        // No await between the load and this, or a page opened in between is
        // announced twice or never.
        if grantingAccess { announceOpenTabs(to: context) }
        let sinceController = ContinuousClock.now - controllerCreatedAt
        loadedIDs = loadedIDs.union([record.id])
        actionRevision += 1
        // Wait for the background to start before returning. On macOS 15 and
        // 26, WebKit sends a content script's message that arrives while the
        // background is still starting at once, to no listener (macOS 27.2
        // holds it); CI caught this.
        // Callers that build pages after `load` returns are then safe. With
        // `defersSites`, pages already open get the scripts only after it.
        if grantingAccess, webExtension.hasBackgroundContent {
            let answered = await startBackground(of: context, id: record.id, name: record.name)
            // On macOS 15 and 26 WebKit does not answer the start of a worker
            // that throws, but it records backgroundContentFailedToLoad in the
            // context's errors (CI, 2026-11-14). That one code is a failure;
            // other errors are not, since extensions run fine with some listed.
            if requireBackground, contexts[record.id] === context,
               let failure = answered ?? Self.backgroundLoadFailure(in: context) {
                // Unloading inside a load is safe: it marks the id cancelled,
                // but every later load clears that mark first, and the defer
                // above clears `loading`.
                unload(record.id)
                throw BackgroundFailure(reason: failure)
            }
            // Started, timed out, or failed where that is allowed. Not to a
            // context unloaded or replaced meanwhile.
            if defersSites, contexts[record.id] === context {
                sitesDeferred.remove(record.id)
                Self.grantSites(of: record, to: context)
            }
        }
        guard contexts[record.id] === context else { return false }
        // How far into WebKit's 5 s startup window it reached WebKit; left
        // out for a load long after launch.
        let timing = sinceController < Self.loadTimingLimit ? ", \(sinceController) after the controller" : ""
        AppLogger.extensions.info("Loaded extension \(record.name, privacy: .public)\(timing, privacy: .public)")
        return true
    }

    /// Grants the record's sites to `context`.
    private static func grantSites(of record: WebExtensionRecord, to context: WKWebExtensionContext) {
        for pattern in record.grantedMatchPatterns {
            guard let matchPattern = try? WKWebExtension.MatchPattern(string: pattern) else { continue }
            context.setPermissionStatus(.grantedExplicitly, for: matchPattern)
        }
    }

    /// Tells a new context about the pages already open. WebKit 27.2 gives a
    /// context loaded later every tab of the window only when the window
    /// names an active tab; with none on screen (a Mac app in front) the
    /// context knows no tab, and its content scripts, which WebKit still
    /// injects, fail every message with "Tab not found" until a relaunch
    /// (probe 2026-11-16). Tabs it already knows are skipped, so none is
    /// announced twice, and the active tab is reported only when it was
    /// announced here: the one the other contexts were last told about.
    private func announceOpenTabs(to context: WKWebExtensionContext) {
        let known = context.openTabs
        // Defensive: WebKit 27.2 ignores a repeat didOpenTab, but 15 and 26 are untested.
        let unknown = orderedTabs.filter { tab in !known.contains { ($0 as AnyObject) === tab } }
        unknown.forEach { context.didOpenTab($0) }
        if let active = reportedActiveTab, unknown.contains(where: { $0 === active }) {
            context.didActivateTab(active, previousActiveTab: nil)
        }
    }

    /// The text of WebKit's "background content failed to load" error in the
    /// context, if it recorded one.
    static func backgroundLoadFailure(in context: WKWebExtensionContext) -> String? {
        context.errors.first { error in
            let error = error as NSError
            return error.domain == WKWebExtensionContext.errorDomain
                && error.code == WKWebExtensionContext.Error.Code.backgroundContentFailedToLoad.rawValue
        }?.localizedDescription
    }

    /// Whether a load of `id` now would first wait for WebKit to let go of a
    /// failed background, for up to 12 s.
    public func isWaitingForWorkerRelease(_ id: UUID) -> Bool {
        failedWorkerReleases[id].map { $0 > .now } ?? false
    }

    /// Waits until WebKit has let go of the worker of an earlier context of
    /// `id` whose background failed; see `failedWorkerReleaseDelay`. Without
    /// this, the old version loaded right after a rollback ran with no
    /// background for the rest of the session.
    private func waitForFailedWorkerRelease(_ id: UUID) async {
        guard let releasedAt = failedWorkerReleases[id] else { return }
        if releasedAt > .now {
            AppLogger.extensions.info("Waiting for WebKit to release the failed background of \(id.uuidString, privacy: .public)")
            // In a task of its own, so a cancelled caller still waits: a
            // cancelled sleep returns at once.
            await Task { try? await Task.sleep(until: releasedAt, clock: .continuous) }.value
        }
        if failedWorkerReleases[id] == releasedAt {
            failedWorkerReleases = failedWorkerReleases.filter { $0.key != id }
        }
    }

    /// Returns once the load of `id` under way now has returned.
    private func waitForLoadToEnd(_ id: UUID) async {
        guard loading.contains(id) else { return }
        await withCheckedContinuation { continuation in
            loadEndWaits = loadEndWaits.merging([id: [continuation]], uniquingKeysWith: +)
        }
    }

    private func endLoad(_ id: UUID) {
        loading.remove(id)
        let waits = loadEndWaits[id] ?? []
        loadEndWaits = loadEndWaits.filter { $0.key != id }
        waits.forEach { $0.resume() }
    }

    public func unload(_ id: UUID) {
        callOff(id)
        if loading.contains(id) { cancelledLoads.insert(id) }
        endBackgroundWait(id)
        guard let context = contexts.removeValue(forKey: id) else { return }
        let backgroundFailed = Self.backgroundLoadFailure(in: context) != nil
        do {
            try controller.unload(context)
        } catch {
            AppLogger.extensions.error("Unloading an extension failed: \(error.localizedDescription, privacy: .public)")
        }
        if backgroundFailed {
            failedWorkerReleases = failedWorkerReleases.merging([id: .now + Self.failedWorkerReleaseDelay]) { $1 }
        }
        loadedIDs = loadedIDs.subtracting([id])
        anchors.removeValue(forKey: id)
        offscreenPages.removeValue(forKey: id)
        actionRevision += 1
    }

    /// Makes every load of `id` that still waits to start give up.
    private func callOff(_ id: UUID) {
        callOffs = callOffs.merging([id: 1], uniquingKeysWith: +)
    }

    /// Deletes what an extension stored, for a removal: what it kept through
    /// the storage APIs (settings, a cached vault), and its pages' own site
    /// data (IndexedDB, local storage) under its fixed origin. An extension
    /// that is not running is loaded for this with no access to any page.
    /// A start still under way is called off first. Returns false when the
    /// storage-API data could not be reached, because the extension's files
    /// are gone or damaged.
    ///
    /// Also signs out of the extension's own sites, unless one of `others`,
    /// the extensions that stay, names the same site. `others` is read last,
    /// so one added meanwhile counts. When it is empty, nothing uses the shared
    /// store any more and all of it goes, a Google sign-in made on the way
    /// included. Nil leaves the sites alone.
    public func removeStoredData(
        for record: WebExtensionRecord,
        library: WebExtensionLibrary,
        others: (() -> [WebExtensionRecord])? = nil
    ) async -> Bool {
        // An open page could sign in again after the clearing.
        orderedTabs.filter { $0.openerID == record.id }.forEach { $0.webView?.window?.close() }
        if let host = record.baseURL.host { ExtensionPageWindow.closeAll(on: host) }
        callOff(record.id)
        while loading.contains(record.id) {
            unload(record.id)
            await waitForLoadToEnd(record.id)
        }
        let wasRunning = contexts[record.id] != nil
        if !wasRunning {
            _ = try? await load(record, library: library, grantingAccess: false)
        }
        var reached = false
        // Of an extension whose files are gone, only the grants are left.
        var domains = Self.ownDomains(of: record.grantedMatchPatterns.compactMap { try? WKWebExtension.MatchPattern(string: $0) })
        if let context = contexts[record.id] {
            reached = true
            domains = Self.ownDomains(of: context.webExtension.allRequestedMatchPatterns)
            let types = WKWebExtensionController.allExtensionDataTypes
            let dataRecord: WKWebExtension.DataRecord? = await withCheckedContinuation { continuation in
                controller.fetchDataRecord(ofTypes: types, for: context) { continuation.resume(returning: $0) }
            }
            if let dataRecord {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    controller.removeData(ofTypes: types, from: [dataRecord]) { continuation.resume() }
                }
            }
        }
        if !wasRunning { unload(record.id) }
        // The extension is going, and its id with it.
        failedWorkerReleases = failedWorkerReleases.filter { $0.key != record.id }
        if let others {
            domains = await domainsOnlyUsed(domains, others: others(), library: library)
        } else {
            domains = []
        }
        await removeSiteData(for: record, domains: domains, everything: others?().isEmpty == true)
        return reached
    }

    /// `domains` without the ones an extension in `others` names. An extension
    /// that cannot be read keeps every sign-in, since it may use any of them.
    private func domainsOnlyUsed(_ domains: Set<String>, others: [WebExtensionRecord], library: WebExtensionLibrary) async -> Set<String> {
        var left = domains
        for other in others where !left.isEmpty {
            if let running = contexts[other.id]?.webExtension {
                left = left.subtracting(Self.ownDomains(of: running.allRequestedMatchPatterns))
            } else if let read = try? await Self.makeExtension(other.source, library: library) {
                left = left.subtracting(Self.ownDomains(of: read.allRequestedMatchPatterns))
            } else {
                return []
            }
        }
        return left
    }

    /// The website data WebKit keeps for the extension's origin and for
    /// `domains`, or everything in the store. Main actor on purpose:
    /// `WKWebsiteDataStore` removal off the main thread crashes.
    private func removeSiteData(for record: WebExtensionRecord, domains: Set<String>, everything: Bool) async {
        guard let store = controller.configuration.defaultWebsiteDataStore else { return }
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let host = record.baseURL.host ?? record.id.uuidString.lowercased()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter {
            let name = $0.displayName.lowercased()
            return everything || name.contains(host) || domains.contains(name)
        }
        guard !matching.isEmpty else { return }
        await store.removeData(ofTypes: types, for: matching)
    }

    /// The name, version and icon of a running extension, for Settings.
    public func details(for id: UUID) -> (name: String?, version: String?, icon: NSImage?)? {
        guard let webExtension = contexts[id]?.webExtension else { return nil }
        return (
            webExtension.displayName,
            webExtension.displayVersion ?? webExtension.version,
            webExtension.icon(for: CGSize(width: 32, height: 32))
        )
    }

    /// Problems WebKit reported for a running extension.
    public func problems(for id: UUID) -> [String] {
        contexts[id]?.errors.map(\.localizedDescription) ?? []
    }

    public func hasOptionsPage(_ id: UUID) -> Bool {
        contexts[id]?.optionsPageURL != nil
    }

    public func openOptionsPage(_ id: UUID) {
        guard let context = contexts[id] else { return }
        presentOptionsPage(for: context)
    }

    private static func makeExtension(_ source: WebExtensionRecord.Source, library: WebExtensionLibrary) async throws -> WKWebExtension {
        switch source {
        case .appExtension(let path):
            guard let bundle = Bundle(url: URL(fileURLWithPath: path, isDirectory: true)) else {
                throw WebExtensionLibrary.ImportError.notFound
            }
            return try await WKWebExtension(appExtensionBundle: bundle)
        case .package(let folder):
            // Must be an absolute directory URL: a relative one kills the
            // process outright (found in the 2026-11-09 probe).
            let root = library.packageURL(folder: folder).absoluteURL
            do {
                try ExtensionCompatibility.apply(to: root)
            } catch {
                AppLogger.extensions.error("Compatibility script not added to \(folder, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return try await WKWebExtension(resourceBaseURL: root)
        }
    }

    // MARK: - WebExtensionHosting

    public func attach(to configuration: WKWebViewConfiguration) {
        guard isActive else { return }
        configuration.webExtensionController = controller
    }

    public func pageOpened(_ webView: WKWebView, service: UUID) {
        openTab(webView, service: service)
    }

    /// `service` is nil for a page in a window the extension `opener` opened.
    private func openTab(_ webView: WKWebView, service: UUID?, opener: UUID? = nil) {
        guard webView.configuration.webExtensionController === controller,
              tabsByView[ObjectIdentifier(webView)] == nil else { return }
        dropTabsWithoutPages()
        let tab = WebExtensionTab(webView: webView, serviceID: service, openerID: opener, host: self)
        tabsByView[ObjectIdentifier(webView)] = tab
        orderedTabs = orderedTabs + [tab]
        tab.startObserving { [weak self] tab, property in
            self?.controller.didChangeTabProperties(property, for: tab)
        }
        controller.didOpenTab(tab)
    }

    public func pageActivated(_ webView: WKWebView) {
        syncActiveTab()
    }

    /// Tells WebKit when the tab on screen differs from the one it last heard
    /// about. Runs on every activation hint and before every button click.
    func syncActiveTab() {
        let current = activeTab
        guard current !== reportedActiveTab else { return }
        let previous = reportedActiveTab
        reportedActiveTab = current
        if let current {
            controller.didActivateTab(current, previousActiveTab: previous)
        }
        actionRevision += 1
    }

    public func pageClosed(_ webView: WKWebView) {
        guard let tab = tabsByView.removeValue(forKey: ObjectIdentifier(webView)) else { return }
        tab.stopObserving()
        orderedTabs = orderedTabs.filter { $0 !== tab }
        if reportedActiveTab === tab { reportedActiveTab = nil }
        controller.didCloseTab(tab, windowIsClosing: false)
    }

    /// A page freed without a close (a coordinator deinit) leaves a tab with
    /// no web view; close those out so extensions stop seeing them.
    private func dropTabsWithoutPages() {
        let orphans = tabsByView.filter { $0.value.webView == nil }
        guard !orphans.isEmpty else { return }
        for (key, tab) in orphans {
            tabsByView.removeValue(forKey: key)
            tab.stopObserving()
            controller.didCloseTab(tab, windowIsClosing: false)
        }
        orderedTabs = orderedTabs.filter { $0.webView != nil }
    }

    func index(of tab: WebExtensionTab) -> Int {
        orderedTabs.firstIndex { $0 === tab } ?? 0
    }

    // MARK: - Toolbar

    /// The button of each running extension that has one, for the page on
    /// screen. Reads `actionRevision`, so a view showing these redraws when an
    /// extension changes its button.
    public func toolbarItems(for webView: WKWebView?, order: [UUID]) -> [WebExtensionToolbarItem] {
        _ = actionRevision
        let running = loadedIDs
        let tab = webView.flatMap { tabsByView[ObjectIdentifier($0)] }
        return order.compactMap { id in
            guard running.contains(id), let context = contexts[id], let action = context.action(for: tab) else { return nil }
            let label = action.label.isEmpty ? (context.webExtension.displayName ?? String(localized: "Extension", bundle: .module)) : action.label
            return WebExtensionToolbarItem(
                id: id,
                label: label,
                icon: action.icon(for: CGSize(width: 16, height: 16)),
                badgeText: action.badgeText,
                isEnabled: action.isEnabled
            )
        }
    }

    /// The user clicked an extension's button while `webView` was on screen.
    public func performAction(_ id: UUID, on webView: WKWebView?) {
        guard let context = contexts[id] else { return }
        syncActiveTab()
        let tab = webView.flatMap { tabsByView[ObjectIdentifier($0)] }
        if let tab { context.userGesturePerformed(in: tab) }
        context.performAction(for: tab)
    }

    /// Runs the first extension in `order` that has the event's keyboard
    /// shortcut. Returns false when none does. The app calls this for a key
    /// press none of its own shortcuts use.
    public func performCommand(for event: NSEvent, order: [UUID]) -> Bool {
        // WebKit's own `command(for:)` also takes a press with extra modifiers:
        // Control-X would run for Control-Shift-X.
        let shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        let modifiers = event.modifierFlags.intersection(shortcutModifiers)
        guard let key = event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty else { return false }
        for context in order.compactMap({ contexts[$0] }) {
            guard let command = context.commands.first(where: {
                $0.activationKey?.lowercased() == key && $0.modifierFlags.intersection(shortcutModifiers) == modifiers
            }) else { continue }
            syncActiveTab()
            context.performCommand(command)
            return true
        }
        return false
    }

    /// The view an extension's popup points at: its toolbar button.
    public func setAnchor(_ view: NSView?, for id: UUID) {
        anchors[id] = view.map(WeakView.init)
    }

    private func recordID(of context: WKWebExtensionContext) -> UUID? {
        contexts.first { $0.value === context }?.key
    }

    // MARK: - Grants

    private func observeGrantChanges() {
        let names: [Notification.Name] = [
            WKWebExtensionContext.permissionsWereGrantedNotification,
            WKWebExtensionContext.grantedPermissionsWereRemovedNotification,
            WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification,
            WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification,
        ]
        notificationTokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let context = note.object as? WKWebExtensionContext
                MainActor.assumeIsolated {
                    guard let self, let context else { return }
                    self.reportGrants(of: context)
                }
            }
        }
    }

    private func reportGrants(of context: WKWebExtensionContext) {
        guard let id = recordID(of: context), !sitesDeferred.contains(id) else { return }
        let permissions = context.grantedPermissions.keys.map(\.rawValue)
        let patterns = context.grantedPermissionMatchPatterns.keys.map(\.string)
        onGrantsChanged?(id, permissions, patterns)
    }

    // MARK: - Pages the extension opens

    private func presentOptionsPage(for context: WKWebExtensionContext) {
        guard let url = context.optionsPageURL, let configuration = context.webViewConfiguration else { return }
        ExtensionPageWindow.open(
            url: url,
            configuration: configuration,
            title: context.webExtension.displayName ?? String(localized: "Extension Settings", bundle: .module),
            onLeave: { [weak self, weak context] url in
                guard let context else { return }
                self?.openRequestedPage(url, context: context)
            }
        )
    }
}

// MARK: - WKWebExtensionControllerDelegate

@available(macOS 15.4, *)
extension WebExtensionHost: WKWebExtensionControllerDelegate {
    public func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    public func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    public func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        openRequestedPage(configuration.url, context: extensionContext)
        completionHandler(nil, nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        configuration.tabURLs.forEach { openRequestedPage($0, context: extensionContext) }
        completionHandler(nil, nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        presentOptionsPage(for: extensionContext)
        completionHandler(nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        let lines = WebExtensionPermissionText.lines(forPermissions: permissions.map(\.rawValue))
        ask(extensionContext, lines: lines.isEmpty ? [String(localized: "Use more of Chorus's features", bundle: .module)] : lines) { allowed in
            completionHandler(allowed ? permissions : [], nil)
        }
    }

    public func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let hosts = urls.compactMap(\.host).sortedUnique()
        let line = hosts.isEmpty
            ? String(localized: "Read and change more sites", bundle: .module)
            : String(localized: "Read and change pages on \(WebExtensionPermissionText.listed(hosts))", bundle: .module)
        ask(extensionContext, lines: [line]) { allowed in
            completionHandler(allowed ? urls : [], nil)
        }
    }

    public func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        let line = WebExtensionPermissionText.siteLine(forMatchPatterns: matchPatterns.map(\.string)) ?? String(localized: "Read and change more sites", bundle: .module)
        ask(extensionContext, lines: [line]) { allowed in
            completionHandler(allowed ? matchPatterns : [], nil)
        }
    }

    public func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        actionRevision += 1
    }

    public func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popover = action.popupPopover else {
            return completionHandler(WebExtensionAdapterError.popupUnavailable)
        }
        let anchor = recordID(of: context).flatMap { anchors[$0]?.view }
            ?? activeTab?.webView
            ?? NSApp.keyWindow?.contentView
        guard let anchor, anchor.window != nil else {
            return completionHandler(WebExtensionAdapterError.pageGone)
        }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        completionHandler(nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier applicationIdentifier: String?, for extensionContext: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        replyHandler(nil, Self.nativeAppError(extensionContext))
    }

    public func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(Self.nativeAppError(extensionContext))
    }

    private static func nativeAppError(_ context: WKWebExtensionContext) -> NSError {
        let name = context.webExtension.displayName ?? String(localized: "This extension", bundle: .module)
        return NSError(domain: "Chorus.WebExtension", code: 1, userInfo: [
            NSLocalizedDescriptionKey: String(localized: "\(name) needs its Mac app for this, and macOS lets only Safari reach it.", bundle: .module),
        ])
    }

    func openRequestedPage(_ url: URL?, context: WKWebExtensionContext) {
        guard let url else { return }
        if url.fragment == Self.offscreenMarker, url.scheme == context.baseURL.scheme, url.host == context.baseURL.host {
            openOffscreenPage(url, context: context)
            return
        }
        guard canOpenWindows?() ?? true else {
            AppLogger.extensions.info("An extension asked for a window while none may open")
            return
        }
        // An extension's own page (a welcome or settings page) can only load
        // with the extension's configuration, so it gets a window of its own.
        if url.scheme == context.baseURL.scheme, let configuration = context.webViewConfiguration {
            ExtensionPageWindow.open(
                url: url,
                configuration: configuration,
                title: context.webExtension.displayName ?? String(localized: "Extension", bundle: .module),
                onLeave: { [weak self, weak context] url in
                    guard let context else { return }
                    self?.openRequestedPage(url, context: context)
                }
            )
            return
        }
        // Its own site, most often to sign in. In the browser, or in a
        // service's store, the extension would never see that sign-in.
        if Self.isOwnSite(url, of: context.webExtension), let store = controller.configuration.defaultWebsiteDataStore {
            InAppBrowserWindow.openForExtension(
                url,
                store: store,
                controller: controller,
                onOpen: { [weak self, opener = recordID(of: context)] in self?.openTab($0, service: nil, opener: opener) },
                onClose: { [weak self] in self?.pageClosed($0) }
            )
            return
        }
        onOpenURL?(url)
    }

    /// Whether `url` is on a site the extension's manifest asks for by name.
    /// Asking for every site names none.
    static func isOwnSite(_ url: URL, of webExtension: WKWebExtension) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host else { return false }
        return ownDomains(of: webExtension.allRequestedMatchPatterns).contains(siteDomain(of: host))
    }

    /// The registrable domains of the sites `patterns` name.
    private static func ownDomains(of patterns: some Sequence<WKWebExtension.MatchPattern>) -> Set<String> {
        let hosts = patterns.compactMap { pattern -> String? in
            guard !pattern.matchesAllHosts, let host = pattern.host else { return nil }
            let name = host.hasPrefix("*.") ? String(host.dropFirst(2)) : host
            return name.isEmpty || name.contains("*") ? nil : name
        }
        return Set(hosts.map(siteDomain))
    }

    /// `host`'s registrable domain. An address stays whole, and a country
    /// suffix the shared list lacks, such as `com.tw`, still counts as one:
    /// taken for a site, it would make every `.com.tw` page the extension's.
    static func siteDomain(of host: String) -> String {
        let host = host.lowercased()
        if host.contains(":") || host.allSatisfy({ $0.isNumber || $0 == "." }) { return host }
        let labels = host.split(separator: ".")
        let generic: Set<Substring> = ["com", "co", "net", "org", "edu", "gov", "ac", "or", "ne", "go", "gob", "idv"]
        if labels.count >= 3, labels[labels.count - 1].count == 2, generic.contains(labels[labels.count - 2]) {
            return labels.suffix(3).joined(separator: ".")
        }
        return WebViewCoordinator.captureRegistrableDomain(host)
    }

    /// The fragment `ExtensionCompatibility`'s `chrome.offscreen` puts on the
    /// page it asks for.
    static let offscreenMarker = "chorus-offscreen"

    /// Loads an extension's offscreen document in a view no window shows.
    /// Chrome lets that page write the clipboard without a click when the
    /// extension holds `clipboardWrite`; WebKit only through a preference,
    /// set here on this page alone. Reading stays off: WebKit drops Chrome's
    /// `clipboardRead`, so nobody agreed to it.
    private func openOffscreenPage(_ url: URL, context: WKWebExtensionContext) {
        guard let id = recordID(of: context), offscreenPages[id] == nil,
              let base = context.webViewConfiguration,
              let configuration = base.copy() as? WKWebViewConfiguration,
              let preferences = base.preferences.copy() as? WKPreferences else { return }
        if context.hasPermission(.clipboardWrite) {
            preferences.setValue(true, forKey: "javaScriptCanAccessClipboard")
        }
        configuration.preferences = preferences
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        #if DEBUG
        page.isInspectable = true
        #endif
        page.load(URLRequest(url: url))
        offscreenPages[id] = page
    }

    private func ask(_ context: WKWebExtensionContext, lines: [String], completion: @escaping (Bool) -> Void) {
        guard let prompt = onPermissionPrompt else { return completion(false) }
        let name = context.webExtension.displayName ?? String(localized: "An extension", bundle: .module)
        Task { @MainActor in
            completion(await prompt(name, lines))
        }
    }
}

/// Holds a view without keeping it alive.
private struct WeakView {
    weak var view: NSView?
}
