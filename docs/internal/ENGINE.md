# ChorusEngine

ChorusEngine is Chorus's WebKit layer, pulled out into a Swift package so a second app can build on it. It holds the web view pool, navigation and pop-ups, permissions, hibernation, sign-in stores, user scripts, content blocking, Dark Reader, downloads and the network monitor. Chorus's own UI and its data model stay in the app. They never reach the package.

## Where it lives

`Package.swift` sits at the repo root and declares one library, `ChorusEngine`. Its sources are in `ChorusEngine/Sources/ChorusEngine` and its tests in `ChorusEngine/Tests/ChorusEngineTests`.

SwiftPM reads a manifest only from the root of a git repo, so the root is the one place another app can depend on it by URL. A separate repo would turn each engine change into two changes in two repos.

Folders:

- `Web/`: the pool, the navigation and UI delegate, tabs, pop-ups, the in-app browser window, the SwiftUI host view, page state, service health and `WebSurface`.
- `Services/`: sign-in stores, user scripts and the notification bridge, cookie banners, Dark Reader, downloads, the network monitor, and the content blocker.
- `Utilities/`: the logger, the user agent, a deadline helper and the IndexedDB write tracker used at quit.
- `Resources/`: `hagezi-light.json`, `fanboy-annoyance.json`, `darkreader.js`, `THIRD_PARTY_NOTICES.md` and `licenses/` (GPL-3.0, CC BY 3.0, Dark Reader's MIT, and Chorus's own MIT, which covers the engine and the Paguro helpers in it).

## The boundary

Nothing in the package may import or name anything from Chorus's model layer: `ServiceInstance`, `Space`, `AppState`, `AppPreferences`, SwiftData, or the service catalog. The engine knows a page only as a `WebSurface`.

```swift
public struct WebSurface: Sendable, Equatable {
    public enum DataStore: Sendable, Hashable { case persistent(UUID) }
    public let id: UUID
    public let url: String
    public let dataStore: DataStore
    public let userAgent: String?
    public let css: String?
    public let darkThemed: Bool
    public let keepsLoaded: Bool
    public let staysActiveInBackground: Bool
    public let label: String
}
```

The app resolves every value before it hands a surface over. `css` is the effective CSS, and each Bool is the policy the app applies, after defaults and legacy flags. A surface is a snapshot built at the call: the engine never holds a model object and never reads one later.

## How Chorus wires it up

`project.yml` names the root as a local package (`ChorusEngine: path: .`) and the Chorus target depends on it. Run `xcodegen generate` after you change it. A second run must leave `project.pbxproj` unchanged.

`AppState.init` builds the engine objects (`DataStoreManager`, `UserScriptManager`, `ContentBlockerManager`, `WebViewPool`, `DownloadCenter`, `NetworkMonitor`) and wires their callbacks: link routing, notification checks, which services must stay live, hibernation events. That code did not change in the move.

The app side of the seam is `Chorus/Views/WebView/WebViewPool+Services.swift`:

- `ServiceInstance.webSurface` builds a surface. The store comes from `dataStoreIdentifier`, never the service's own id, because services share sign-in stores. `WebSurfaceTests` pins each mapping.
- `webView(for:)`, `preload(_:)`, `preloadAll(_:)`, `applyDarkState(isDark:services:)` and `refreshDarkMode(for:)` keep their service-shaped names, so `AppState` and the views call them as before.
- The checks that need the live model stay here: a deleted service, a Mac-app service, and the staggered `preloadAll` loop, which reads each service only when its turn comes.

`DarkReaderSupport.injection(mode:appDark:)` and the rail's health dot (`ServiceHealthDot.swift`) are Chorus extensions on engine types.

Notifications and badges (`NotificationManager`, `BadgeManager`, `HibernatedBadgePoller`) stay in Chorus. They carry app policy: the Dock badge, Do Not Disturb, mute, and the catalog's badge scripts. The engine's part is `NotificationMessageHandler`, which takes a web page's notification and posts it to macOS.

## Resources

Files in the package load through `Bundle.module`, which resolves to `ChorusEngine_ChorusEngine.bundle` inside the host app's `Contents/Resources`. A file missing from the bundle fails quietly: blocking turns off, or dark theming stops. A bundle missing from the app fails loudly, because the accessor Xcode generates for `Bundle.module` stops the app at launch. Tests and CI guard each case:

- `BundledResourceTests` (package) loads every bundled file from the module bundle.
- `testBundledListsLoadFromThePackageBundleInsideTheApp` and `testDarkReaderLibraryLoadsFromThePackageBundleInsideTheApp` (app-hosted) load them from inside `Chorus.app`.
- CI's "Release build carries the engine bundle" step builds Release with signing off and checks the bundle is in the app. Tests build Debug only, so nothing else covers Release.

`scripts/convert_blocklist.sh` and `scripts/fetch_darkreader.sh` write straight into `ChorusEngine/Sources/ChorusEngine/Resources/`.

Licenses: the notices and license texts for the lists and Dark Reader are package resources, so any app using the engine ships them. `Chorus.app` still ships its own `LICENSE`, `THIRD_PARTY_NOTICES.md` and `licenses/` at the top of `Contents/Resources`, which Settings opens.

## Tests and CI

- App-hosted tests that touch engine internals use `@testable import ChorusEngine` next to `@testable import Chorus`. Debug builds the package with testability.
- `swift test` at the root runs the package tests. CI runs it in the "Engine package tests" step on macOS 15 and 26. Locally, give SwiftPM a scratch folder outside the repo so `.build` stays out of it (it is ignored anyway).
- CI's "Every Swift file belongs to a target" step scans only `Chorus` and `ChorusTests`. The package needs no such check: SwiftPM compiles every Swift file under the target folder.
- `Package.swift` stays at tools version 6.0. Nothing needs newer, and an app that pins the engine reads the manifest with its own toolchain.

## Public API

Public means Chorus calls it, or a WebKit or AppKit protocol requires it. Nothing is public for an app that might exist later. Delegate methods that WebKit requires to be public are left out of this list.

- `WebSurface`: the struct above, its `DataStore`, and an explicit `init` with the fields in order.
- `WebViewPool`:
  - `init(dataStoreManager:userScriptManager:contentBlocker:)`.
  - Building pages: `webView(for:)`, `preload(_:)`, `hasWebView(for:)`, `liveWebView(for:)`, `displayedWebView(for:)`, `allWebViews(for:)`, `tabs(for:)`, `snapshot(for:)`, `liveServiceIDs`, `liveWebViews`, `loadedCount`, `activeServiceID`.
  - Lifecycle: `removeWebView`, `recreateWebView`, `deactivateActiveService`, `closeTab`, `navigate`, `setUserAgent`, `forgetSuspendedURL`.
  - Hibernation: `hibernate`, `hibernateIfStillIdle`, `isHibernated`, `idleCandidates(now:)`, `pin`, `unpin`, `setNeverHibernate`.
  - Media and memory: `isPlayingAudio`, `pauseAudio`, `muteAllMicrophones`, and `mediaCaptureStates` with `MediaCaptureState`.
  - Parking: `parking`, a `WebViewParking`. It has no public members; Chorus only passes it to `WebViewContainer`.
  - Appearance and blocking: `applyDarkState(isDark:surface:)`, `refreshDarkMode(for:)`, `reattachContentBlocker()`, `health(for:)`.
  - Callbacks the app sets: `onServiceHibernated`, `onServiceSoftHibernated`, `onServiceSoftWoke`, `onServiceRemoved`, `onServiceTornDown`, `onServicePreloaded`, `onNavigationFinished`, `isNotificationCritical`, `externalLinkHandler`, `serviceOwnsURL`, `mediaCapturePolicyProvider`, `downloadCenter`.
- `WebViewCoordinator` (statics only): `shouldOpenInAppBrowser`, `openExternally`, `reload(_:fallbackURL:)`, `stopLoading(_:)`, `looksLikeSignIn`, `belongsToService`, `isAuthHost`.
- `ServiceTabs` and `ServiceTab`: `tabs`, `selectedID`, `selectedTab`, `isEmpty`, `tab(for:)`, `add`, `select`, `selectOffset`, `remove`, `removeAll`; a tab's `id`, `webView`, `title`.
- `WebViewState`: `init()`, `attach(to:)`, `detach()`, `canGoBack`, `canGoForward`, `isLoading`, `currentURL`, `title`, `webView`.
- `WebViewContainer`: `init(webView:cornerRadius:parking:)`. `WebViewHostView` is public because `WebViewContainer` returns it.
- `InAppBrowserWindow`: `open(_:)`.
- `ServiceHealth`: `live`, `loading`, `failed`, `signedOut`, `Event`, `next(_:)`.
- `DataStoreManager`: `init()`, `dataStore(for:)`, `dataStore(forIdentifier:)`, `evict(identifier:)`.
- `UserScriptManager`: `init()`, `isServiceMuted`, `isServiceNotifyingOS`, `isDoNotDisturbActive`, `serviceLabel`, `autoDismissCookieBanners`, and the statics `makeVisibilityOverrideScript()`, `quitReleaseJS`, `pendingWritesJS`.
- `NotificationMessageHandler`: `shouldPostOSNotification(isMuted:notifyOS:doNotDisturb:)`.
- `DarkReaderSupport`: `world`, `DarkInjection`, `injection(themed:appDark:)`.
- `ContentBlockerManager`: `init(adResource:annoyanceResource:isEnabled:annoyanceEnabled:)`, `isEnabled`, `annoyanceEnabled`, `onReady`, `enabledLists()`, `start()`.
- `DownloadCenter`: `init()`, `items` with `Item` and `State`, `serviceName`, `hasRunning`, `overallFraction`, `finish`, `cancel`, `clearFinished`, `reveal`, `open`.
- `NetworkMonitor`: `init()`, `isOnline`, `onChange`, `onRouteChange`.
- `AppLogger`: `general`, `dataStore`, `webView`, `notifications`, `favicon`, `badges`, `ui`.
- `UserAgentProvider`: `safariDefault`, `mobileSafari`.
- `withDeadline(seconds:fallback:_:)`, `WriteSettle` (`init(quietWindow:)`, `observe(pending:stamp:at:)`), and `IndexedDBFiles` (`Stamp`, `storeDirectory(for:bundleID:)`, `stamp(under:)`).

## Using it from another app

Depend on this repo by URL and pin one release with `exact:`:

```swift
dependencies: [
    .package(url: "https://github.com/nicojan/Chorus.git", exact: "1.5.32"),
],
targets: [
    .target(name: "Browser", dependencies: [
        .product(name: "ChorusEngine", package: "Chorus"),
    ]),
]
```

The package is named after the repo, `Chorus`, so `.product` names `package: "Chorus"`. SwiftPM clones the whole repo, about 7 MB.

Pin `exact:`, not `upToNextMinor` or `from:`. Engine versions are Chorus's release tags, and a Chorus patch release can change the engine API. Read the list below before you move the pin.

A spike checked this end to end. A package outside the repo, depending on the engine by path and by `file://` URL, built a web view through `WebViewPool` on a persistent store and ran. It imported nothing but `ChorusEngine` and WebKit.

To make a page, build a `WebSurface` and ask the pool for it. The engine does not yet build a page on a throwaway store: `WebSurface.DataStore` has only `.persistent`. A browser's throwaway container tabs need a `.nonPersistent` case first.

## Tags and versions

Engine versions are Chorus's own release tags, `v1.5.32` and on. SwiftPM reads `v`-prefixed semver tags as versions, so the app tags serve the engine too. Tags such as `engine-1.0.0` do not work: SwiftPM rejects them as "Invalid semantic version string", which leaves pinning by commit as the only way to use them. An app-only release moves the engine's version without changing it, and that does no harm.

## Engine API changes by release

List every change to the public API here, under the release that ships it, including additions. Another app reads this before moving its pin.

- **Next release** (extension shortcuts): Adds `WebExtensionHost.performCommand(for:order:)`, which runs the first extension in `order` that has the key event's shortcut. Call it for a key press none of your own shortcuts use.
- **Next release** (extension sign-in): `WebExtensionHost` now opens a web page on a site the extension's manifest names in a window of its own, on the extensions' data store and with their controller, and no longer hands it to `onOpenURL`. Other addresses still go there, now also those an extension's own page links to. Tracking prevention is off on that store. On macOS 15 and 26 WebKit still keeps the cookies from the extension's own requests; seen working on 27.3. `removeStoredData(for:library:others:)` gains `others`, a closure giving the extensions that stay: it then also signs out of the removed extension's sites that none of them names, and clears the whole store when the list is empty. Nil, the default, leaves the sites alone. Adds `WebExtensionHost.canOpenWindows`, asked before an extension's window opens (say no while your app is locked), and `WebExtensionLibrary.hasListSetAside`.
- **Next release** (extension catalog): Adds `WebExtensionHost.isWaitingForWorkerRelease(_:)`, true while a load of that extension would first wait up to 12 s for WebKit to let go of a background that failed. A launch that holds its pages until extensions start can let them go then.
- **Next release**: Adds extension sources for the catalog: `WebExtensionSource` (`.github(owner:repo:assetPattern:tagPrefix:)` or `.amo(slug:)`), `WebExtensionRelease` (version, download URL, sha256, optional `byteCount`, and `isNewer(than:)`), `WebExtensionSourceError`, and `WebExtensionFetcher` with its `Network` (`.live`, or two closures for tests) and `maxDownloadBytes`. `latestRelease(of:)` asks the source for its highest stable release; `download(_:from:into:)` fetches it, refuses a URL off the source, an oversized file, a sha256 that does not match or a manifest version that differs from the release, and imports it through `WebExtensionLibrary.importPackage`. `WebExtensionLibrary` gains `maxUnpackedBytes` and `ImportError.tooLarge`: an archive whose contents list says it unpacks to more than 500 MB is refused, from a file as well. For catalog updates, `WebExtensionRecord` gains four optional fields: `catalogID`, `installedVersion`, `stagedUpdate` and `skippedVersion`. A list saved before them still loads, with each one nil. Its public init takes `catalogID` and `installedVersion`, both nil by default. `WebExtensionRecord.StagedUpdate` holds a downloaded version that waits for its next load: its folder, its version, the permissions and match patterns it asks for beyond the grants, whether the user approved them, and how many trial loads began and did not finish (`maxAttempts` is 2). `isReady` is true once it asks for nothing new or the user approved. The record gains `packageFolders`, `staging(_:)`, `approvingStagedUpdate()`, `droppingStagedUpdate(skipping:)`, `startingUpdateAttempt()`, `cancellingUpdateAttempt()`, `applyingStagedUpdate()`, `settling(_:)` and `wantsUpdate(to:)`. Each returns a new record. `WebExtensionUpdateTrial` reports a trial load as `notAttempted`, `updated`, `rolledBack` or `cancelled`. `WebExtensionLibrary.removePackages(releasedFrom:to:)` deletes the package folders the old list named and the new one does not. `WebExtensionHost.reviewUpdate(folder:version:for:library:)` reads a downloaded version and returns a `StagedUpdate` with what it asks for beyond the record's grants; it throws when WebKit cannot read the package. `WebExtensionHost.loadStagedUpdate(of:library:)` loads the staged version under the record's id, so it keeps the old version's data, and returns a `WebExtensionUpdateTrial`. It does nothing unless the update is ready and the caller saved `startingUpdateAttempt()` first, and it gives up without loading after `maxAttempts`. A manifest WebKit cannot read, a missing folder, a failed load or a background that fails to start rolls back; for the background, the host reads WebKit's `backgroundContentFailedToLoad` error from the context, since WebKit never answers the start (see `EXTENSION-CATALOG.md`). `load(_:library:)` is unchanged: it ignores a staged update. `WebExtensionLibrary.loadRecords()` now moves aside a list it cannot read, not only one it cannot decode; a missing file still means an empty list. `removeUnusedPackages(keeping:)` also does nothing while the list exists but cannot be read. `load(_:library:)` now tells a context loaded while pages are open about those pages when WebKit has not done so itself, which it skips when no tab is on screen: the extension gets `tabs.onCreated` for each page and `tabs.onActivated` for the one on screen, though macOS 15 and 26 drop them while its background is still starting. The compatibility script now keeps `browser` and `chrome` on WebKit's object in extension worlds and ignores writes to them, since WebKit finds a page to hand an event to through those globals. Neither changes the public API. Also adds an `isNewlyAdded` argument to `WebExtensionHost.load`, which defaults to false. Pass true for the first start of an extension the person just added. Before macOS 27, with pages open, the host then grants the extension's sites only after its background starts, fails or times out, so in the usual case the content scripts' first message reaches a background that listens. Leave it false at launch, a turn-on and an update: a background that starts without its sites can act on that and save it.
- **1.5.43**: Adds `WebViewPool.closeOwnPage(_:)`, for a page your app loads in a web view of its own, outside the pool. It stops the page, clears its delegates, ends the reads waiting on it, and ends its process if the page no longer answers; it returns true when it had to. A page that hangs can otherwise keep its process at a full core after the view is gone.
- **1.5.43**: Adds `NetworkMonitor.onRouteChange`, called when the Mac stays online but by another way (a VPN, Ethernet in place of Wi-Fi). Call `WebViewPool.retryFailedConnections()` from it, as from `onChange`. That method now retries every page on "Unable to connect", also one whose try is already under way or that failed for a reason no timer retries. A failed secure connection (-1200) now counts as a connection failure, and after about ten minutes a page tries every five minutes instead of every 30 seconds.
- **1.5.43**: `WebExtensionHost.load(_:library:)` now returns a discardable Bool: true when the call left the extension running, false when it already ran or was starting, or was unloaded meanwhile. `removeStoredData(for:library:)` first ends a start under way; before, it returned false and left the data.
- **1.5.42**: No change to the public API. The package now sets `defaultLocalization: "en"` and carries `en.lproj` and `zh-Hant.lproj`, so the engine's own text (the crash and connection pages, download errors, extension prompts) shows in Traditional Chinese in an app that supports it. An app with no `zh-Hant` localization of its own keeps English.
- **1.5.40**: Adds `WebViewPool.startRenderStallMonitor()`. Call it once at launch. Every two minutes it reads the app's own log for pages whose web content process can no longer draw, and ends each such process. The coordinator's crash recovery then loads the page in a new process and does not count it toward the crash page. WebKit logs this state as `FailedToAcquireBufferSpan`, after its GPU process stalls. A page in that state still runs scripts, so the check that Reload already ran passed it. `WebViewCoordinator.reload(_:fallbackURL:)` now also reads the log and ends the page's process when the log names it. Without the monitor, pages behave as before.
- **1.5.39**: Adds `WebViewPool.retryFailedConnections()`, which at once reloads every page that shows "Unable to connect" because it could not reach the server. Call it when the network comes back. Each such page also tries again by itself, after 2, 4, 8 and 16 seconds and then every 30, until it loads or someone goes elsewhere.
- **1.5.38**: Adds `UserScriptManager.hidesNotificationText`, a Bool that defaults to false. When true, each notification shows the service's name as its title and "New notification" as its body, with no subtitle, and none of the page's text. Also adds `WebSurface.customJS`, an optional string that defaults to nil. When it is not blank, the pool runs it in the page's own content world at document end, in the main frame only, inside a try/catch so an error in it stays in the page console. Pass nil and nothing changes. Adds web extensions, on macOS 15.4 and later: `WebExtensionHost` runs them through WebKit's `WKWebExtensionController`; `WebExtensionHosting` is the protocol the pool calls, and the pool's new `extensionHost` property takes one (nil, the default, changes nothing). `WebExtensionLibrary` keeps the list of records (`WebExtensionRecord`) as JSON and copies packages in from a folder, .zip, .crx or .xpi. `SafariExtensionScanner` finds Safari extensions installed with Mac apps, and `WebExtensionPermissionText` puts permissions into plain words. Adds the `Extensions` logger category. With `isActive` false, pages get no controller and behave as before. Adds `PageScript.evaluate(_:in:)`, which runs a script in a page as `evaluateJavaScript` does but does not hold the web view while it waits, and `PageScript.abandonPending(for:)`, which ends those waits. The pool calls it when it tears a page down. Adds `DataStoreManager.clearAllData(identifier:within:)`, which clears a store and returns false if WebKit has not finished after the given seconds. When the pool tears a page down, it now checks that the page still answers. If the page does not answer within 2 s, the pool kills its web content process, since a stuck process keeps the page's data store in use until it exits. `WebViewCoordinator.reload(_:fallbackURL:)` runs the same check, with 5 s to answer, and so can now end a page's content process; the coordinator's crash recovery then loads the page in a new one and does not count it toward the crash page. Adds `WebViewCoordinator.stopLoading(_:)`, which stops a load and runs the same check: call it for a Stop button in place of `WKWebView.stopLoading()`.
- **1.5.36**: The package needs macOS 15 (`platforms: [.macOS(.v15)]`). SwiftPM refuses it in a package that declares macOS 14, so raise your own platform to `.v15` before moving the pin past 1.5.35. The public API is unchanged.
- **1.5.35**: Adds `WebViewParking`, a type with no public members, the pool's `parking` property, and a `parking` argument on `WebViewContainer` that defaults to nil. WebKit suspends a page within seconds when it is out of a window or hidden, about five minutes after other windows cover its window, and about four minutes after its window is minimized. A page suspended in the middle of a write can lose its IndexedDB data. The pool keeps chat and Keep Loaded pages running: they ignore window occlusion, and while no host shows them they sit in a window of their own, off screen and invisible. Pass the pool's `parking` to the container so it can hand those pages over. Without it, pages leave the window as before. Removes `memoryReadings(now:)`, `MemoryReading` and `wouldRebuild`, the log-only memory watch. Its log lines aged out within hours, so it could not show a page climbing over days.
- **1.5.33**: Adds `PageStorageEvent` and `UserScriptManager.onStorageEvent`. Every page now gets a script that watches IndexedDB and a message handler, `chorusStorageEvent`, that reports to `onStorageEvent`. Leave it nil and the events go nowhere.
- **1.5.32**: First release as a package. The API above is the starting point. Before it, the same code lived in the app target and took `ServiceInstance` where it now takes `WebSurface`.

## Names to parameterize for other apps

These still say Chorus. They were left as they are so Chorus does not change in the move. Another app sees them until each becomes a parameter.

- **User-facing text.**
  - `WebViewCoordinator.swift`: the failed-reload message ("Chorus stopped reloading it automatically to avoid a loop…") and the pop-up window title fallback (`"Chorus"`).
  - `InAppBrowserWindow.swift`: the window title fallback (`"Chorus"`).
  - The `Extensions/` files: the error an extension gets when it tries to reach its Mac app, the import errors, and the permission lines, which name Chorus.
- **The logger.** Subsystem `com.nicojan.Chorus`, categories General, DataStore, WebView, Notifications, Favicon, Badges, UI and Extensions. Another app's log lines would land under Chorus's subsystem. The log recipes in these docs filter on it.
- **JavaScript globals.** `__chorusActiveCall`, `__chorusCallFrames`, `__chorusPendingWrites`, `__chorusReleaseForQuit` and `__chorusStorageWatch` sit in the page's own content world, so every page can see them. `__chorusCoverDismiss` sits in Dark Reader's isolated world, and pages cannot see it.
- **The message handlers.** `chorusNotification` and `chorusStorageEvent` are visible to pages under `window.webkit.messageHandlers`.
- **Element ids** the engine puts in pages: `chorus-custom-css`, `chorus-dr-antiflash` and `chorus-retry`.
- **The content world** `ChorusDarkReader`.
- **The rule-list ids.** They are named after the list files: `hagezi-light-<n>-<hash>` and `fanboy-annoyance-<n>-<hash>`. `ContentBlockerManager` removes stale lists by those prefixes from WebKit's default rule-list store. That store is per app, so two apps do not touch each other's lists. Changing a prefix strands the old compiled lists on disk.

Changing any of these in Chorus itself also changes Chorus's behavior. The quit path calls `__chorusPendingWrites` and `__chorusReleaseForQuit`, and the docs filter on the logger subsystem. Treat each change as a feature and test it.
