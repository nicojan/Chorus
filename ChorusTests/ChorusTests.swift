import XCTest
import SwiftData
import SQLite3
import JavaScriptCore
import WebKit
import CryptoKit
@testable import Chorus
@testable import ChorusEngine

@MainActor
final class ChorusTests: XCTestCase {
    /// The switcher's field stays put: only the list's height follows the
    /// results, one row for "no matches", capped to what the window has room for.
    func testQuickSwitcherListFollowsItsResults() {
        let row = QuickSwitcherView.rowHeight
        XCTAssertEqual(QuickSwitcherView.listHeight(forResultCount: 0), QuickSwitcherView.listHeight(forResultCount: 1))
        XCTAssertEqual(QuickSwitcherView.listHeight(forResultCount: 3) - QuickSwitcherView.listHeight(forResultCount: 1), 2 * row)
        XCTAssertEqual(QuickSwitcherView.listHeight(forResultCount: 50), QuickSwitcherView.listHeight(forResultCount: QuickSwitcherView.maxVisibleRows))
        XCTAssertEqual(QuickSwitcherView.maxRows(windowHeight: 2000), QuickSwitcherView.maxVisibleRows)
        // The shortest window Chorus allows still fits the panel it draws.
        let height: CGFloat = 500
        let rows = QuickSwitcherView.maxRows(windowHeight: height)
        XCTAssertLessThanOrEqual(QuickSwitcherView.topInset(windowHeight: height) + 60 + QuickSwitcherView.listHeight(forResultCount: 99, maxRows: rows), height)
    }

    func testWhatsNewShowsOnceAfterAnUpdateWithEntries() {
        let version = "1.5.26"
        XCTAssertFalse(WhatsNew.items(for: version).isEmpty)
        XCTAssertTrue(WhatsNew.shouldShow(previousVersion: "1.5.25", currentVersion: version, shownVersion: nil))
        XCTAssertFalse(WhatsNew.shouldShow(previousVersion: nil, currentVersion: version, shownVersion: nil), "a fresh install")
        XCTAssertFalse(WhatsNew.shouldShow(previousVersion: version, currentVersion: version, shownVersion: nil), "no update")
        XCTAssertFalse(WhatsNew.shouldShow(previousVersion: "1.5.25", currentVersion: version, shownVersion: version), "already seen")
        XCTAssertFalse(WhatsNew.shouldShow(previousVersion: "1.5.24", currentVersion: "1.5.25", shownVersion: nil), "nothing listed")
    }

    func testNativeAppServiceURLRoundTrips() {
        let url = NativeApp.serviceURL(forBundleID: "jp.naver.line.mac")
        XCTAssertEqual(NativeApp.bundleID(fromServiceURL: url), "jp.naver.line.mac")
        XCTAssertEqual(ServiceInstance(label: "LINE", url: url).nativeAppBundleID, "jp.naver.line.mac")
        XCTAssertNil(ServiceInstance(label: "Gmail", url: "https://mail.google.com").nativeAppBundleID)
        XCTAssertNil(NativeApp.bundleID(fromServiceURL: "chorus-app://"))
    }

    func testNativeAppBadgeCountFromDockLabel() {
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: nil), 0)
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: ""), 0)
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: "12"), 12)
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: "•"), 1)
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: "1.2K"), 1)
        XCTAssertEqual(NativeApp.badgeCount(fromDockLabel: "٣"), 1)
    }

    /// A macOS icon's clear margin is trimmed, so its shape fills the square
    /// the rail draws it in, as a favicon does.
    func testNativeAppIconIsTrimmedToItsShape() throws {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: calculator.path))
        let data = try XCTUnwrap(NativeApp.iconPNG(of: calculator))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let bounds = try XCTUnwrap(NativeApp.solidBounds(of: rep))
        XCTAssertGreaterThan(bounds.width / CGFloat(rep.pixelsWide), 0.95, "the shape fills the icon")
    }

    func testNativeAppRefusesChorusItself() {
        XCTAssertTrue(NativeApp.isChorus(bundleID: "com.nicojan.Chorus"))
        XCTAssertTrue(NativeApp.isChorus(bundleID: "com.nicojan.Chorus.debug"))
        XCTAssertFalse(NativeApp.isChorus(bundleID: "jp.naver.line.mac"))
    }

    func testBadgeSweepSkipsNativeApps() {
        let line = ServiceInstance(label: "LINE", url: NativeApp.serviceURL(forBundleID: "jp.naver.line.mac"))
        XCTAssertFalse(AppState.badgeSweepIncludes(line, hasLiveWebView: false))
    }

    func testServiceInstanceCreation() {
        let service = ServiceInstance(
            label: "Test Gmail",
            url: "https://mail.google.com",
            catalogEntryID: "gmail"
        )
        XCTAssertEqual(service.label, "Test Gmail")
        XCTAssertEqual(service.url, "https://mail.google.com")
        XCTAssertFalse(service.isMuted)
        XCTAssertNotNil(service.dataStoreIdentifier)
    }

    func testSpaceCreation() {
        let space = Space(name: "Work", emoji: "🏢", sortOrder: 0)
        XCTAssertEqual(space.name, "Work")
        XCTAssertEqual(space.emoji, "🏢")
        XCTAssertEqual(space.sortOrder, 0)
        XCTAssertTrue(space.serviceLinks.isEmpty)
    }

    func testServiceCatalogParsing() {
        let json = """
        [{"id":"gmail","name":"Gmail","url":"https://mail.google.com","icon":"gmail-icon","category":"Email","badgeJS":null,"userAgent":null,"description":"Google email"}]
        """.data(using: .utf8)!

        let entries = try! JSONDecoder().decode([ServiceCatalogEntry].self, from: json)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].id, "gmail")
        XCTAssertEqual(entries[0].category, "Email")
    }

    @MainActor
    func testBadgeCountExtraction() {
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "Inbox (5) - Gmail"), 5)
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "(12) Slack"), 12)
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "No badges here"), 0)
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "(99+) Discord"), 99, "a capped count still counts")
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "(1,234) Inbox - Gmail"), 999)
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "(9999+) Inbox"), 999)
        XCTAssertEqual(NotificationManager.extractBadgeCount(from: "Annual Report (2024) - Drive"), 0, "a year is not a count")
    }

    func testCustomServiceInputValidation() {
        XCTAssertEqual(
            AddServiceSheet.validatedCustomServiceInput(label: "  Docs  ", url: " HTTPS://example.com/app "),
            .valid(label: "Docs", url: "https://example.com/app")
        )
        XCTAssertEqual(
            AddServiceSheet.validatedCustomServiceInput(label: "   ", url: "https://example.com"),
            .invalid("Label can't be empty")
        )
        XCTAssertEqual(
            AddServiceSheet.validatedCustomServiceInput(label: "Broken", url: "https://"),
            .invalid("URL must include a host")
        )
        XCTAssertEqual(
            AddServiceSheet.validatedCustomServiceInput(label: "FTP", url: "ftp://example.com"),
            .invalid("URL must start with https:// or http://")
        )
    }

    /// A snapshot only earns its place while a load is in flight. Holding one
    /// past that leaves a stale image of the old page that the *next* navigation
    /// paints over a live one — the TD EasyWeb report: switch to an
    /// already-loaded service, click Login, and a picture of the login screen
    /// covers the page and eats every click.
    func testSnapshotIsDroppedWhenNothingIsLoading() {
        let image = NSImage(size: NSSize(width: 2, height: 2))

        XCTAssertNil(
            WebContentView.retainedSnapshot(image, isLoading: false),
            "A snapshot with no load behind it must be dropped, not held for the next navigation"
        )
        XCTAssertTrue(
            WebContentView.retainedSnapshot(image, isLoading: true) === image,
            "A snapshot must survive while the load it covers is still running"
        )
        XCTAssertNil(WebContentView.retainedSnapshot(nil, isLoading: true))
    }

    /// Resolve a page's relative icon href against the URL the response actually
    /// came from, not the one that was requested. easyweb.td.com 302s to
    /// authentication.td.com and its `<link rel=icon href="favicon.ico">` only
    /// resolves on the second host; against the requested one it points at a
    /// path TD answers with a redirect to a 404 page, so Chorus found no icon
    /// and fell back to a letter tile.
    func testFaviconLinksResolveAgainstTheFinalURLAfterARedirect() {
        let html = #"<html><head><link rel="icon" href="favicon.ico"></head></html>"#
        let requested = URL(string: "https://easyweb.td.com/")!
        let final = URL(string: "https://authentication.td.com/uap-ui/?consumer=easyweb&locale=en_CA")!

        XCTAssertEqual(
            FaviconFetcher.resolvedIconLinks(from: html, requestedURL: requested, finalURL: final),
            [FaviconFetcher.IconLink(url: "https://authentication.td.com/uap-ui/favicon.ico", size: 0)]
        )

        // No redirect: the requested URL is still the base.
        XCTAssertEqual(
            FaviconFetcher.resolvedIconLinks(from: html, requestedURL: requested, finalURL: nil),
            [FaviconFetcher.IconLink(url: "https://easyweb.td.com/favicon.ico", size: 0)]
        )
    }

    func testFaviconParserHandlesAttributeOrderAndRelativeURLs() {
        let html = """
        <html><head>
            <link href="icons/favicon-32.png" rel="icon" sizes="16x16 32x32">
            <link sizes="180x180" rel="apple-touch-icon" href="/apple-touch-icon.png">
            <link rel="stylesheet" href="/site.css">
        </head></html>
        """
        let links = FaviconFetcher.parseIconLinks(
            from: html,
            baseURL: URL(string: "https://example.com/app/page")!
        )

        XCTAssertEqual(
            links,
            [
                .init(url: "https://example.com/app/icons/favicon-32.png", size: 32),
                .init(url: "https://example.com/apple-touch-icon.png", size: 180),
            ]
        )
    }

    func testIsFetchableIconURLRejectsPrivateAndNonWebTargets() {
        // Public https host is fetchable.
        XCTAssertTrue(FaviconFetcher.isFetchableIconURL(URL(string: "https://example.com/i.png")!))
        // Non-web schemes never fetch.
        XCTAssertFalse(FaviconFetcher.isFetchableIconURL(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(FaviconFetcher.isFetchableIconURL(URL(string: "data:image/png;base64,AAAA")!))
        // Literal private / loopback / link-local IPs are blocked (SSRF).
        XCTAssertFalse(FaviconFetcher.isFetchableIconURL(URL(string: "http://127.0.0.1/i.png")!))
        XCTAssertFalse(FaviconFetcher.isFetchableIconURL(URL(string: "http://10.0.0.5/i.png")!))
        XCTAssertFalse(FaviconFetcher.isFetchableIconURL(URL(string: "http://169.254.169.254/latest")!))
        // Every other way of writing a private IPv4 address.
        for host in ["127.1", "0x7f.0.0.1", "2130706433", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", "100.100.100.100"] {
            XCTAssertTrue(FaviconFetcher.isPrivateOrReservedHost(host), host)
        }
        XCTAssertFalse(FaviconFetcher.isPrivateOrReservedHost("8.8.8.8"))
        XCTAssertFalse(FaviconFetcher.isPrivateOrReservedHost("example.com"))
    }

    func testIsLikelyPrivateHostHeuristic() {
        // Public FQDNs pass through (may go to Google, may be fetched).
        XCTAssertFalse(FaviconFetcher.isLikelyPrivateHost("example.com"))
        XCTAssertFalse(FaviconFetcher.isLikelyPrivateHost("mail.google.com"))
        // Intranet shapes are treated as private without a DNS lookup.
        XCTAssertTrue(FaviconFetcher.isLikelyPrivateHost("localhost"))
        XCTAssertTrue(FaviconFetcher.isLikelyPrivateHost("intranet"))          // single label
        XCTAssertTrue(FaviconFetcher.isLikelyPrivateHost("mail.corp"))         // private TLD
        XCTAssertTrue(FaviconFetcher.isLikelyPrivateHost("nas.local"))
        XCTAssertTrue(FaviconFetcher.isLikelyPrivateHost("192.168.1.10"))      // literal private IP
    }

    func testServiceReorderPlacement() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let fourth = UUID()
        let ids = [first, second, third, fourth]

        XCTAssertEqual(
            ServiceReorder.reorderedIDs(ids, moving: first, relativeTo: second, placement: .after),
            [second, first, third, fourth]
        )
        XCTAssertEqual(
            ServiceReorder.reorderedIDs(ids, moving: fourth, relativeTo: first, placement: .before),
            [fourth, first, second, third]
        )
        XCTAssertEqual(
            ServiceReorder.reorderedIDs(ids, moving: second, relativeTo: fourth, placement: .after),
            [first, third, fourth, second]
        )
    }

    func testServiceReorderNoOpsAndInvalidDrops() {
        let first = UUID()
        let second = UUID()
        let missing = UUID()
        let ids = [first, second]

        XCTAssertNil(ServiceReorder.reorderedIDs(ids, moving: first, relativeTo: first, placement: .after))
        XCTAssertNil(ServiceReorder.reorderedIDs(ids, moving: first, relativeTo: second, placement: .before))
        XCTAssertNil(ServiceReorder.reorderedIDs(ids, moving: second, relativeTo: first, placement: .after))
        XCTAssertNil(ServiceReorder.reorderedIDs(ids, moving: missing, relativeTo: first, placement: .before))
        XCTAssertNil(ServiceReorder.reorderedIDs(ids, moving: first, relativeTo: missing, placement: .before))
    }

    func testServicePlacementInsertsCrossSpaceDropAtExactPosition() {
        let first = UUID(), second = UUID(), moving = UUID()

        XCTAssertEqual(
            ServicePlacement.orderedIDs(
                [first, second],
                moving: moving,
                relativeTo: second,
                placement: .before
            ),
            [first, moving, second]
        )
        XCTAssertEqual(
            ServicePlacement.orderedIDs(
                [first, second],
                moving: moving,
                relativeTo: second,
                placement: .after
            ),
            [first, second, moving]
        )
    }

    func testServicePlacementUsesFirstSlotForSeparatorAndEmptySpaceDrops() {
        let first = UUID(), moving = UUID()

        XCTAssertEqual(
            ServicePlacement.orderedIDs(
                [first],
                moving: moving,
                relativeTo: nil,
                placement: .before
            ),
            [moving, first]
        )
        XCTAssertEqual(
            ServicePlacement.orderedIDs(
                [],
                moving: moving,
                relativeTo: nil,
                placement: .before
            ),
            [moving]
        )
    }

    func testServicePlacementAlsoReordersWithinOneSpace() {
        let first = UUID(), second = UUID(), third = UUID()

        XCTAssertEqual(
            ServicePlacement.orderedIDs(
                [first, second, third],
                moving: first,
                relativeTo: second,
                placement: .after
            ),
            [second, first, third]
        )
        XCTAssertNil(
            ServicePlacement.orderedIDs(
                [first, second, third],
                moving: first,
                relativeTo: second,
                placement: .before
            )
        )
    }

    func testAllServicesShortcutNavigationFollowsFlattenedMembershipOrder() {
        let work = UUID(), personal = UUID()
        let slack = UUID(), gmail = UUID(), sharedCalendar = UUID()
        let destinations = [
            ServiceShortcutDestination(spaceID: work, serviceID: slack),
            ServiceShortcutDestination(spaceID: work, serviceID: sharedCalendar),
            ServiceShortcutDestination(spaceID: personal, serviceID: gmail),
            ServiceShortcutDestination(spaceID: personal, serviceID: sharedCalendar),
        ]

        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: 1,
                fromSpaceID: work,
                serviceID: sharedCalendar,
                in: destinations
            ),
            destinations[2]
        )
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: 1,
                fromSpaceID: personal,
                serviceID: sharedCalendar,
                in: destinations
            ),
            destinations[0]
        )
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(at: 2, in: destinations),
            destinations[2]
        )
    }

    func testAllServicesShortcutNavigationStepsFromAGlobalService() {
        let work = UUID(), personal = UUID()
        let calendar = UUID(), vault = UUID(), slack = UUID(), gmail = UUID()
        let destinations = [
            ServiceShortcutDestination(spaceID: nil, serviceID: calendar),
            ServiceShortcutDestination(spaceID: nil, serviceID: vault),
            ServiceShortcutDestination(spaceID: work, serviceID: slack),
            ServiceShortcutDestination(spaceID: personal, serviceID: gmail),
        ]

        // From the first global, in whichever space is showing, next is the
        // second global, not the first service of a space.
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: 1, fromSpaceID: personal, serviceID: calendar, in: destinations),
            destinations[1]
        )
        // From the last global, next is the first service of the first space.
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: 1, fromSpaceID: personal, serviceID: vault, in: destinations),
            destinations[2]
        )
        // Back from the first space's first service lands on the last global.
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: -1, fromSpaceID: work, serviceID: slack, in: destinations),
            destinations[1]
        )
        // A global destination carries no space to switch to.
        XCTAssertNil(destinations[0].spaceID)
    }

    func testAllServicesShortcutNavigationStartsAtNearestEndWithoutSelection() {
        let destinations = [
            ServiceShortcutDestination(spaceID: UUID(), serviceID: UUID()),
            ServiceShortcutDestination(spaceID: UUID(), serviceID: UUID()),
        ]

        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: 1,
                fromSpaceID: nil,
                serviceID: nil,
                in: destinations
            ),
            destinations.first
        )
        XCTAssertEqual(
            ServiceShortcutNavigation.destination(
                movingBy: -1,
                fromSpaceID: nil,
                serviceID: nil,
                in: destinations
            ),
            destinations.last
        )
    }

    // MARK: - BadgeManager

    @MainActor
    func testMutingPreservesRawCountAndRestoresOnUnmute() {
        let manager = BadgeManager()
        let id = UUID()

        // A live poll reports 5 unread.
        manager.updateBadge(for: id, count: 5, isMuted: false, showBadge: true)
        XCTAssertEqual(manager.badgeCount(for: id), 5)
        XCTAssertEqual(manager.rawCount(for: id), 5)

        // Muting hides the badge but must NOT destroy the real count — the
        // adaptive poller relies on rawCount to detect deltas, and un-muting
        // must restore the badge instantly without waiting for a poll tick.
        manager.updateBadge(for: id, count: 5, isMuted: true, showBadge: true)
        XCTAssertEqual(manager.badgeCount(for: id), 0, "muted badge is hidden")
        XCTAssertEqual(manager.rawCount(for: id), 5, "real count survives muting")

        // Un-mute by re-applying with the preserved rawCount (mirrors
        // AppState.refreshBadgeState reading rawCount).
        manager.updateBadge(for: id, count: manager.rawCount(for: id), isMuted: false, showBadge: true)
        XCTAssertEqual(manager.badgeCount(for: id), 5, "un-mute restores the badge immediately")
    }

    @MainActor
    func testAggregateAndTotalExcludeMaskedServices() {
        let manager = BadgeManager()
        let visible = UUID()
        let muted = UUID()
        let hidden = UUID()

        manager.updateBadge(for: visible, count: 3, isMuted: false, showBadge: true)
        manager.updateBadge(for: muted, count: 7, isMuted: true, showBadge: true)
        manager.updateBadge(for: hidden, count: 4, isMuted: false, showBadge: false)

        XCTAssertEqual(manager.aggregateCount(for: [visible, muted, hidden]), 3)
        XCTAssertEqual(manager.totalCount, 3)
        // Raw counts are all preserved regardless of masking.
        XCTAssertEqual(manager.rawCount(for: muted), 7)
        XCTAssertEqual(manager.rawCount(for: hidden), 4)
    }

    @MainActor
    func testDoNotDisturbZerosVisibleCountsButKeepsRaw() {
        let manager = BadgeManager()
        let id = UUID()
        manager.updateBadge(for: id, count: 9, isMuted: false, showBadge: true)

        manager.doNotDisturb = true
        XCTAssertEqual(manager.badgeCount(for: id), 0)
        XCTAssertEqual(manager.aggregateCount(for: [id]), 0)
        XCTAssertEqual(manager.totalCount, 0)
        XCTAssertEqual(manager.rawCount(for: id), 9, "DND does not destroy the real count")

        manager.doNotDisturb = false
        XCTAssertEqual(manager.badgeCount(for: id), 9)
    }

    @MainActor
    func testSnapshotCapDropsTheOldestAndKeepsTheRecent() {
        let ids = (0..<5).map { _ in UUID() }

        // Under the cap nothing goes.
        XCTAssertEqual(WebViewPool.snapshotEvictions(order: Array(ids.prefix(3)), cap: 3), [])

        // Past it, the oldest go first — the services you have not been near.
        let dropped = WebViewPool.snapshotEvictions(order: ids, cap: 3)
        XCTAssertEqual(dropped, [ids[0], ids[1]], "the two oldest go, in order")
        XCTAssertFalse(dropped.contains(ids[4]), "the one just stored is never dropped")
    }

    @MainActor
    func testSnapshotCapHandlesDegenerateCaps() {
        let ids = (0..<2).map { _ in UUID() }
        XCTAssertEqual(WebViewPool.snapshotEvictions(order: [], cap: 3), [])
        XCTAssertEqual(WebViewPool.snapshotEvictions(order: ids, cap: 0), ids, "a zero cap keeps none")
        XCTAssertEqual(WebViewPool.snapshotEvictions(order: ids, cap: -1), [], "a negative cap is not a licence to drop")
    }

    @MainActor
    func testUpdateBadgeClampsOutOfRangeCounts() {
        let manager = BadgeManager()
        let negative = UUID()
        let huge = UUID()
        let ok = UUID()

        // A misbehaving DOM badge (catalog badgeJS) could yield a negative or a
        // garbage-large value; a stored negative would subtract from the sum and
        // hide the dock badge for every other service.
        manager.updateBadge(for: negative, count: -5, isMuted: false, showBadge: true)
        manager.updateBadge(for: huge, count: 100_000, isMuted: false, showBadge: true)
        manager.updateBadge(for: ok, count: 3, isMuted: false, showBadge: true)

        XCTAssertEqual(manager.rawCount(for: negative), 0, "negative clamps to 0")
        XCTAssertEqual(manager.rawCount(for: huge), 999, "huge clamps to 999")
        // The total is the clamped sum, never dragged below the other services.
        XCTAssertEqual(manager.totalCount, 0 + 999 + 3)
    }

    @MainActor
    func testDoNotDisturbSnapshotMirrorsValue() {
        let manager = BadgeManager()
        XCTAssertFalse(manager.doNotDisturbSnapshot.value)
        manager.doNotDisturb = true
        XCTAssertTrue(manager.doNotDisturbSnapshot.value, "snapshot follows the property for off-main reads")
        manager.doNotDisturb = false
        XCTAssertFalse(manager.doNotDisturbSnapshot.value)
    }

    @MainActor
    func testRemoveBadgeClearsMaskState() {
        let manager = BadgeManager()
        let id = UUID()
        manager.updateBadge(for: id, count: 2, isMuted: true, showBadge: true)
        manager.removeBadge(for: id)
        // Re-adding an un-muted badge after removal must not stay masked.
        manager.updateBadge(for: id, count: 6, isMuted: false, showBadge: true)
        XCTAssertEqual(manager.badgeCount(for: id), 6)
    }

    // MARK: - Orphaned-service detection (space deletion)

    func testServicesOrphanedByDeletingSpace() {
        let space = UUID()
        let otherSpace = UUID()
        let onlyHere = UUID()      // belongs only to `space` → orphaned
        let alsoElsewhere = UUID() // belongs to `space` and `otherSpace` → kept
        let elsewhere = UUID()     // not in `space` at all → untouched

        let memberships: [UUID: Set<UUID>] = [
            onlyHere: [space],
            alsoElsewhere: [space, otherSpace],
            elsewhere: [otherSpace],
        ]

        XCTAssertEqual(
            AppState.servicesOrphaned(byDeletingSpace: space, memberships: memberships),
            [onlyHere]
        )
    }

    func testServicesOrphanedHandlesEmptyAndAbsentSpace() {
        let space = UUID()
        let svc = UUID()
        // Deleting a space no service belongs to orphans nothing.
        XCTAssertEqual(
            AppState.servicesOrphaned(byDeletingSpace: space, memberships: [svc: [UUID()]]),
            []
        )
        XCTAssertEqual(
            AppState.servicesOrphaned(byDeletingSpace: space, memberships: [:]),
            []
        )
    }

    // MARK: - Store integrity after deleting a space (repro: "delete second workspace and quit, won't start")

    /// Reproduces the reported sequence against a real on-disk store: seed two
    /// spaces with linked services, delete the second (reclaiming its orphaned
    /// services exactly as `AppState.deleteSpace` does at the SwiftData layer),
    /// close the container, then reopen it and run the launch-time queries.
    /// A dangling `SpaceServiceLink` or corrupt store would trap here.
    func testDeleteSecondSpaceThenReopenStoreIsClean() throws {
        let schema = Schema([
            ServiceInstance.self,
            Space.self,
            SpaceServiceLink.self,
            AppPreferences.self,
        ])
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-repro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // --- Session 1: seed two spaces, then delete the second ---
        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = container.mainContext

            let personal = Space(name: "Personal", emoji: "🏠", sortOrder: 0)
            let work = Space(name: "Work", emoji: "💼", sortOrder: 1)
            context.insert(personal)
            context.insert(work)

            func link(_ label: String, to space: Space, order: Int) {
                let svc = ServiceInstance(label: label, url: "https://\(label).example", catalogEntryID: label)
                context.insert(svc)
                context.insert(SpaceServiceLink(sortOrder: order, space: space, service: svc))
            }
            link("gmail-personal", to: personal, order: 0)
            link("claude", to: personal, order: 1)
            link("gmail-work", to: work, order: 0)
            link("slack", to: work, order: 1)
            try context.save()

            // Replicate AppState.deleteSpace's SwiftData operations for `work`.
            let workID = work.id
            let doomed = try context.fetch(
                FetchDescriptor<Space>(predicate: #Predicate { $0.id == workID })
            ).first!
            let linkedServices = doomed.serviceLinks.compactMap(\.service)
            var memberships: [UUID: Set<UUID>] = [:]
            for service in linkedServices {
                memberships[service.id] = Set(service.spaceLinks.compactMap { $0.space?.id })
            }
            // The inverse must be wired for this to be non-empty — the bug was
            // that it read 0, so nothing was reclaimed and the space's links
            // were left dangling after the space was deleted.
            XCTAssertEqual(doomed.serviceLinks.count, 2, "Space.serviceLinks inverse must be populated")
            let orphaned = AppState.servicesOrphaned(byDeletingSpace: workID, memberships: memberships)
            XCTAssertEqual(orphaned.count, 2, "Both of Work's services should be reclaimed")
            // Mirrors AppState.deleteSpace: the links go explicitly, because
            // the .cascade rule does not take them on macOS 14.
            for link in doomed.serviceLinks where link.modelContext != nil {
                context.delete(link)
            }
            for service in linkedServices where orphaned.contains(service.id) {
                context.delete(service)
            }
            context.delete(doomed)
            try context.save()
        }

        // --- Session 2: reopen the SAME store and run launch-time queries ---
        let config = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        // reapOrphanedServices(): fetch all services, find any with no spaceLinks.
        let services = try context.fetch(FetchDescriptor<ServiceInstance>())
        XCTAssertEqual(services.count, 2, "Only Personal's two services should remain")
        let orphans = services.filter { $0.spaceLinks.isEmpty }
        XCTAssertTrue(orphans.isEmpty, "No orphaned services should survive the delete")

        // servicesForSpace guard path: materialize each link's relationships.
        let links = try context.fetch(FetchDescriptor<SpaceServiceLink>())
        XCTAssertEqual(links.count, 2, "Only Personal's two links should remain")
        for l in links {
            XCTAssertNotNil(l.modelContext)
            XCTAssertNotNil(l.space?.modelContext, "Link's space must not dangle")
            XCTAssertNotNil(l.service?.modelContext, "Link's service must not dangle")
        }

        let spaces = try context.fetch(FetchDescriptor<Space>())
        XCTAssertEqual(spaces.count, 1)
        XCTAssertEqual(spaces.first?.name, "Personal")
    }

    // MARK: - Repair of a store ALREADY corrupted by a pre-1.5.1 build

    /// The 1.5.1 fix has two halves: the inverse declaration (prevents NEW
    /// corruption — covered by the test above) and `StoreRepair.repairDanglingLinks` (repairs
    /// a store a pre-fix build already corrupted). The reporter is in the second
    /// case: they deleted a space on 1.4.0/1.5.0, so their store holds a
    /// `SpaceServiceLink` whose `space` points at a deleted row. This test
    /// reproduces exactly that on-disk state — by deleting the space's row
    /// directly, the way the pre-fix build effectively did when its cascade
    /// never fired — then runs the shipped repair sequence and the launch badge
    /// read that used to trap. If deleting a dangling link faults its dead space,
    /// or the read still traps, this test crashes (SIGTRAP), matching the report.
    func testReapRepairsPreFixDanglingLinkWithoutCrashing() throws {
        let schema = Schema([
            ServiceInstance.self,
            Space.self,
            SpaceServiceLink.self,
            AppPreferences.self,
        ])
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-danglerepair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // --- Session 1: seed two spaces with linked services, clean ---
        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = container.mainContext
            let personal = Space(name: "Personal", emoji: "🏠", sortOrder: 0)
            let work = Space(name: "Work", emoji: "💼", sortOrder: 1)
            context.insert(personal)
            context.insert(work)
            func link(_ label: String, to space: Space, order: Int) {
                let svc = ServiceInstance(label: label, url: "https://\(label).example", catalogEntryID: label)
                context.insert(svc)
                context.insert(SpaceServiceLink(sortOrder: order, space: space, service: svc))
            }
            link("gmail-personal", to: personal, order: 0)
            link("claude", to: personal, order: 1)
            link("gmail-work", to: work, order: 0)
            link("slack", to: work, order: 1)
            try context.save()
        }

        // --- Corrupt like a pre-fix build: delete the Work space ROW,
        //     leaving its two links with a dangling ZSPACE foreign key. ---
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE WHERE ZNAME='Work';")
        func danglingRows() throws -> Int {
            Int(try Self.runSQLite(
                storeURL,
                "SELECT count(*) FROM ZSPACESERVICELINK WHERE ZSPACE NOT IN (SELECT Z_PK FROM ZSPACE);"
            ).trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        }
        XCTAssertEqual(try danglingRows(), 2, "repro must leave two dangling links")

        // --- Run the SHIPPED pre-open repair against the raw file. ---
        StoreRepair.repairDanglingLinks(at: storeURL)
        XCTAssertEqual(try danglingRows(), 0, "repair must remove the dangling links")

        // Idempotency: a second pass is a no-op.
        StoreRepair.repairDanglingLinks(at: storeURL)
        XCTAssertEqual(try danglingRows(), 0, "second repair pass must stay clean")

        // A backup of the corrupted store must have been written.
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".corrupt-") }
        XCTAssertFalse(backups.isEmpty, "repair must back up the store before mutating")

        // --- Session 2: open the repaired store and run the launch queries
        //     that used to trap, then confirm good data survived. ---
        let config = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let links = try context.fetch(FetchDescriptor<SpaceServiceLink>())
        XCTAssertEqual(links.count, 2, "only Personal's two links should survive")
        for l in links {
            _ = l.space?.id    // the badge-sweep read that crashed pre-fix
            _ = l.service?.id
        }
        let spaces = try context.fetch(FetchDescriptor<Space>())
        XCTAssertEqual(spaces.map(\.name), ["Personal"], "the live space must be intact")
        let services = try context.fetch(FetchDescriptor<ServiceInstance>())
        XCTAssertEqual(services.count, 4, "no service rows should be lost by the repair")

        // The store must remain writable (bookkeeping/history survived): create
        // and remove a link, then save with no error.
        //
        // Delete the service alone and let the cascade take the link with it.
        // Deleting both by hand is what the app never does and what SwiftData
        // will not always survive: on the Xcode 26.3 SDK, removing the link
        // first and then its service traps with "Cannot remove
        // Chorus.ServiceInstance from relationship service on
        // Chorus.SpaceServiceLink because an appropriate default value is not
        // configured", because `service` is non-optional and there is nothing
        // to put in its place. Newer SDKs let it pass, which is why this stood
        // until CI ran it.
        let probeSpace = spaces[0]
        let probeSvc = ServiceInstance(label: "probe", url: "https://probe.example", catalogEntryID: "probe")
        context.insert(probeSvc)
        let probeLink = SpaceServiceLink(sortOrder: 9, space: probeSpace, service: probeSvc)
        context.insert(probeLink)
        try context.save()
        // Delete the link explicitly, the way the app does. The .cascade rule
        // would take it on macOS 15 and 26 and leave it behind on macOS 14, so
        // relying on it here would make this a reading of the OS rather than a
        // check that the store stayed writable.
        context.delete(probeLink)
        context.delete(probeSvc)
        try context.save()

        let remaining = try context.fetch(FetchDescriptor<SpaceServiceLink>())
        XCTAssertEqual(remaining.count, 2, "only Personal's two links should be left")
    }

    /// The launch gate's detector must flag a store that still holds a dangling
    /// link (true) and clear a repaired one (false). This is what makes `init`
    /// fall back to in-memory instead of running on a store that would trap on a
    /// later `.space`/`.service` read.
    func testStoreHasDanglingLinksDetectsAndClears() throws {
        let schema = Schema([
            ServiceInstance.self,
            Space.self,
            SpaceServiceLink.self,
            AppPreferences.self,
        ])
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-gate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = container.mainContext
            let work = Space(name: "Work", emoji: "💼", sortOrder: 0)
            let personal = Space(name: "Personal", emoji: "🏠", sortOrder: 1)
            context.insert(work)
            context.insert(personal)
            let svc = ServiceInstance(label: "slack", url: "https://slack.example", catalogEntryID: "slack")
            context.insert(svc)
            context.insert(SpaceServiceLink(sortOrder: 0, space: work, service: svc))
            let keep = ServiceInstance(label: "gmail", url: "https://gmail.example", catalogEntryID: "gmail")
            context.insert(keep)
            context.insert(SpaceServiceLink(sortOrder: 0, space: personal, service: keep))
            try context.save()
        }

        // Corrupt: delete Work's row, leaving its link dangling.
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE WHERE ZNAME='Work';")

        // Detector must flag the corrupted store.
        let corruptConfig = ModelConfiguration(schema: schema, url: storeURL)
        let corrupt = try ModelContainer(for: schema, configurations: [corruptConfig])
        XCTAssertTrue(AppState.storeHasDanglingLinks(corrupt), "must detect the dangling link")

        // After repair, the same detector must pass the store.
        StoreRepair.repairDanglingLinks(at: storeURL)
        let repairedConfig = ModelConfiguration(schema: schema, url: storeURL)
        let repaired = try ModelContainer(for: schema, configurations: [repairedConfig])
        XCTAssertFalse(AppState.storeHasDanglingLinks(repaired), "repaired store must be clean")
    }

    /// `StoreRepair.spaceCount` is what lets `init` tell a fresh install from a
    /// store that had spaces but came up empty (a silent migration failure).
    /// It must return nil when there's no file, nil when the schema has no
    /// ZSPACE table, and the exact row count otherwise — so a genuine empty
    /// store reads as 0, never nil, and a populated one reads as its count.
    func testSpaceCountDistinguishesMissingUnknownAndPopulated() throws {
        let schema = Schema([
            ServiceInstance.self,
            Space.self,
            SpaceServiceLink.self,
            AppPreferences.self,
        ])
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-spacecount-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // No file yet → unknown, not zero.
        XCTAssertNil(StoreRepair.spaceCount(at: storeURL), "missing store must read as nil (unknown)")

        // A store with two spaces → exact count.
        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = container.mainContext
            context.insert(Space(name: "Personal", emoji: "🏠", sortOrder: 0))
            context.insert(Space(name: "Work", emoji: "💼", sortOrder: 1))
            try context.save()
        }
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 2, "populated store must read its space count")

        // Emptied on disk → 0, NOT nil: the table still exists, so the count is
        // known to be zero. This is the case that must NOT look like a fresh
        // install to init (nil), or the seed would overwrite the store.
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 0, "emptied store must read as 0, not nil")

        // A file with no ZSPACE table → unknown (nil), never guessed as zero.
        let alienURL = dir.appendingPathComponent("alien.sqlite")
        try Self.runSQLite(alienURL, "CREATE TABLE ZOTHER (x INTEGER);")
        XCTAssertNil(StoreRepair.spaceCount(at: alienURL), "unrecognized schema must read as nil")
    }

    // MARK: - Auto-restore of an emptied store

    /// The store schema, shared by the restore tests. Uses the versioned current
    /// schema so it matches `ChorusMigrationPlan`'s latest, the same shape
    /// `loadContainer` opens in production.
    private static var storeSchema: Schema {
        Schema(versionedSchema: ChorusSchemaVCurrent.self)
    }

    /// Creates a store at `url` with `spaces` populated spaces and returns only
    /// once the file is genuinely free for raw ops. Spaces-only keeps the store
    /// free of links, so no dangling-link machinery is involved.
    ///
    /// The write and the wait are separate calls on purpose: `container` has to
    /// go out of scope before anything can wait on its connection closing, and
    /// it only does that when `writeFixture` returns.
    private func makePopulatedStore(at url: URL, spaces: Int) throws {
        try Self.writeFixture(at: url, spaces: spaces)
        try Self.settleStore(at: url)
    }

    /// Writes the fixture rows and lets its container go out of scope.
    private static func writeFixture(at url: URL, spaces: Int) throws {
        let config = ModelConfiguration(schema: storeSchema, url: url)
        let container = try ModelContainer(for: storeSchema, configurations: [config])
        let ctx = container.mainContext
        for i in 0..<spaces {
            ctx.insert(Space(name: "S\(i)", emoji: "🏠", sortOrder: i))
        }
        try ctx.save()
    }

    enum FixtureError: Error, CustomStringConvertible {
        case storeNeverSettled(String, String)

        var description: String {
            switch self {
            case let .storeNeverSettled(name, detail):
                return "fixture store \(name) never came free: \(detail)"
            }
        }
    }

    /// Blocks until nothing else holds the store at `url`, then folds its WAL
    /// into the main database file.
    ///
    /// SwiftData exposes no way to close a `ModelContainer`. Its SQLite
    /// connection goes away when the container deallocates, and ARC promises
    /// nothing about when that happens — so a fixture helper that just returns
    /// leaves every caller racing that close. Two tests here lost that race:
    /// one saw `PRAGMA journal_mode=WAL` come back `SQLITE_BUSY` because the
    /// container still held a transaction, and one copied the store while rows
    /// were still only in the `-wal`, producing a main file that read as empty
    /// and was judged an unusable snapshot.
    ///
    /// `BEGIN EXCLUSIVE` is the check because it is the one statement that can
    /// only succeed when this process holds the file alone. The checkpoint that
    /// follows is what makes a copy of the main file *alone* carry every
    /// committed row, which is the shape `StoreRepair.snapshot` produces and
    /// several tests then read back.
    ///
    /// The wait turns the run loop rather than sleeping: the container is torn
    /// down by work scheduled on this very thread, so a bare `usleep` would
    /// starve exactly what it is waiting for.
    private static func settleStore(at url: URL, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        var lastDetail = "not attempted"

        repeat {
            var db: OpaquePointer?
            if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db {
                sqlite3_busy_timeout(db, 250)
                let locked = sqlite3_exec(db, "BEGIN EXCLUSIVE; COMMIT;", nil, nil, nil)
                if locked == SQLITE_OK {
                    sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
                    sqlite3_close(db)
                    return
                }
                lastDetail = "BEGIN EXCLUSIVE returned \(locked)"
                sqlite3_close(db)
            } else {
                lastDetail = "could not open read-write"
                if let db { sqlite3_close(db) }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        } while Date() < deadline

        throw FixtureError.storeNeverSettled(url.lastPathComponent, lastDetail)
    }

    /// Inserts `count` spaces into an existing store by raw SQL, so a fixture can
    /// be reshaped without reopening a container. `Z_PK` is assigned explicitly
    /// because Core Data's `Z_PRIMARYKEY` bookkeeping is not maintained here;
    /// these fixtures are only ever read back by raw SQLite.
    private static func insertSpaces(_ url: URL, count: Int) throws {
        let entity = try runSQLite(url, "SELECT Z_ENT FROM ZSPACE LIMIT 1;")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ent = entity.isEmpty ? "1" : entity
        for i in 0..<count {
            _ = try runSQLite(url, """
                INSERT INTO ZSPACE (Z_PK, Z_ENT, Z_OPT, ZNAME, ZEMOJI, ZSORTORDER)
                VALUES (\(1000 + i), \(ent), 1, 'S\(i)', '🏠', \(i));
                """)
        }
    }

    /// Writes the untouched default seed shape into an existing store by raw SQL:
    /// the two seeded space names and the seven seeded service labels.
    private static func insertSeedShape(_ url: URL) throws {
        let spaceEnt = try runSQLite(url, "SELECT Z_ENT FROM Z_PRIMARYKEY WHERE Z_NAME = 'Space';")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let serviceEnt = try runSQLite(url, "SELECT Z_ENT FROM Z_PRIMARYKEY WHERE Z_NAME = 'ServiceInstance';")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for (i, entry) in DefaultSeed.spaces.enumerated() {
            _ = try runSQLite(url, """
                INSERT INTO ZSPACE (Z_PK, Z_ENT, Z_OPT, ZNAME, ZEMOJI, ZSORTORDER)
                VALUES (\(2000 + i), \(spaceEnt.isEmpty ? "1" : spaceEnt), 1, '\(entry.name)', '\(entry.emoji)', \(i));
                """)
        }
        for (i, label) in DefaultSeed.allServiceLabels.enumerated() {
            _ = try runSQLite(url, """
                INSERT INTO ZSERVICEINSTANCE (Z_PK, Z_ENT, Z_OPT, ZLABEL, ZURL)
                VALUES (\(3000 + i), \(serviceEnt.isEmpty ? "2" : serviceEnt), 1, '\(label)', 'https://example.com');
                """)
        }
    }

    /// Copies the store triple — main file plus `-wal`/`-shm` when present —
    /// from `source` to `destination`, mirroring what `StoreRepair.snapshot`
    /// does in production. A prerestore/corrupt fixture built from a bare
    /// single-file copy would miss a live store's `-wal` sibling and so
    /// misrepresent what a real backup looks like.
    private static func copyStoreTriple(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: source.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            try fm.copyItem(at: src, to: URL(fileURLWithPath: destination.path + suffix))
        }
    }

    /// `newestRestorableSnapshot` must skip empty and corrupt snapshots and
    /// return the newest one that actually holds data.
    func testNewestRestorableSnapshotSkipsEmptyAndCorruptPicksNewestGood() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-newest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Good store → snapshot it as the OLDEST.
        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")

        // Empty the store → snapshot it as a NEWER but empty snapshot.
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        StoreRepair.snapshot(at: storeURL, stamp: "1700000500-1.1.0")

        // A NEWEST but corrupt snapshot file (not a database).
        let corrupt = dir.appendingPathComponent("store.sqlite.snapshot-1700000999-1.2.0.bak")
        try "not a database".write(to: corrupt, atomically: true, encoding: .utf8)

        let candidate = StoreRepair.newestRestorableSnapshot(for: storeURL)
        XCTAssertEqual(candidate?.version, "1.0.0", "must skip the newer empty and corrupt snapshots for the good one")
        XCTAssertEqual(candidate?.takenAt, Date(timeIntervalSince1970: 1_700_000_000))
    }

    /// End-to-end proof that the shipped recovery path sees a snapshot whose
    /// `-wal` sibling is gone — exactly what `StoreRepair.snapshot` produces
    /// after a clean checkpoint, since it only copies the suffixes that exist
    /// at backup time. Before the WAL-header/no-`-wal` fallback in
    /// `StoreInventory.openReadOnly`, this snapshot would have been
    /// misjudged unusable (via either `spaceCount`'s gate or
    /// `snapshotHasUsableData`'s own integrity-check open) and skipped.
    /// Regression guard for the production bug behind this task: it fails if
    /// any of the three readers that share the opener loses the fallback.
    func testNewestRestorableSnapshotFindsAMainFileOnlySnapshot() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-newest-walonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")

        // Strip the snapshot's own `-wal`/`-shm` siblings, regardless of
        // whether `StoreRepair.snapshot` copied them, so the fixture is
        // exactly the main-file-only WAL-mode shape this bug needs.
        let snapshotURL = dir.appendingPathComponent("store.sqlite.snapshot-1700000000-1.0.0.bak")
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: snapshotURL.path + suffix))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: snapshotURL.path + "-wal"),
            "precondition: the snapshot has no -wal sibling"
        )

        let candidate = StoreRepair.newestRestorableSnapshot(for: storeURL)
        XCTAssertEqual(
            candidate?.version, "1.0.0",
            "a main-file-only WAL-mode snapshot must be found, not skipped as unusable"
        )
    }

    /// `restoreFromSnapshot` must copy the snapshot's data back and set the
    /// replaced store aside every time, in a bounded family.
    func testRestoreFromSnapshotSetsTheStoreAsideEveryTimeAndCopiesData() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 3)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 0, "precondition: store emptied")

        let candidate = try XCTUnwrap(StoreRepair.newestRestorableSnapshot(for: storeURL))
        XCTAssertTrue(StoreRepair.restoreFromSnapshot(candidate, to: storeURL, stamp: "1700000100"))
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 3, "restore must bring the data back")

        func prerestoreStamps() throws -> Set<String> {
            let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.contains(".prerestore-") }
            // Collapse the triple (…, -wal, -shm) to distinct stamps.
            return Set(names.map { $0.replacingOccurrences(of: "-wal", with: "").replacingOccurrences(of: "-shm", with: "") })
        }
        XCTAssertEqual(try prerestoreStamps().count, 1, "the replaced store is set aside")
        let aside = storeURL.path + ".prerestore-1700000100.bak"
        XCTAssertEqual(StoreRepair.spaceCount(at: URL(fileURLWithPath: aside)), 0, "the aside holds the store as it was")

        // A later, unrelated restore still sets aside what it replaces. Before,
        // any existing copy made every later restore skip its own.
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE WHERE Z_PK = (SELECT MIN(Z_PK) FROM ZSPACE);")
        XCTAssertTrue(StoreRepair.restoreFromSnapshot(candidate, to: storeURL, stamp: "1700000200"))
        XCTAssertEqual(StoreRepair.spaceCount(at: URL(fileURLWithPath: storeURL.path + ".prerestore-1700000200.bak")), 2,
                       "the second restore kept its own copy of the two-space store")

        // A loop of restores stays bounded: the newest three plus the oldest.
        for stamp in 1700000300...1700000306 {
            _ = StoreRepair.restoreFromSnapshot(candidate, to: storeURL, stamp: String(stamp))
        }
        let kept = try prerestoreStamps()
        XCTAssertEqual(kept.count, 4)
        XCTAssertTrue(kept.contains("store.sqlite.prerestore-1700000100.bak"), "the oldest copy survives")
    }

    /// If the replaced store can't be set aside, it must not be deleted.
    func testRestoreFromSnapshotLeavesTheStoreAloneWhenTheAsideFails() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        try makePopulatedStore(at: storeURL, spaces: 3)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE WHERE Z_PK = (SELECT MIN(Z_PK) FROM ZSPACE);")
        let candidate = try XCTUnwrap(StoreRepair.newestRestorableSnapshot(for: storeURL))

        // A read-only directory: no aside can be written there.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        XCTAssertFalse(StoreRepair.restoreFromSnapshot(candidate, to: storeURL, stamp: "1700000100"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 2, "the live store is untouched")
    }

    /// Writes a store with no spaces: `globals` global services and `orphans`
    /// services in no space and not global, then waits for it to come free.
    private func makeSpacelessStore(at url: URL, globals: Int, orphans: Int) throws {
        do {
            let config = ModelConfiguration(schema: Self.storeSchema, url: url)
            let container = try ModelContainer(for: Self.storeSchema, configurations: [config])
            let ctx = container.mainContext
            for i in 0..<globals {
                let service = ServiceInstance(label: "G\(i)", url: "https://g\(i).example")
                service.isGlobal = true
                service.globalSortOrder = i
                ctx.insert(service)
            }
            for i in 0..<orphans {
                ctx.insert(ServiceInstance(label: "O\(i)", url: "https://o\(i).example"))
            }
            try ctx.save()
        }
        try Self.settleStore(at: url)
    }

    /// The user may delete every space. A store left with global services is
    /// their setup; one left with only orphans is what a lost store looks like.
    func testContentCountCountsSpacesAndGlobalsButNotOrphans() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertNil(StoreRepair.contentCount(at: dir.appendingPathComponent("missing.sqlite")))

        let globalsOnly = dir.appendingPathComponent("globals.sqlite")
        try makeSpacelessStore(at: globalsOnly, globals: 2, orphans: 1)
        XCTAssertEqual(StoreRepair.contentCount(at: globalsOnly), 2, "global services count, orphans do not")
        XCTAssertTrue(StoreRepair.snapshotHasUsableData(at: globalsOnly), "a store of global services is worth restoring")

        let orphansOnly = dir.appendingPathComponent("orphans.sqlite")
        try makeSpacelessStore(at: orphansOnly, globals: 0, orphans: 2)
        XCTAssertEqual(StoreRepair.contentCount(at: orphansOnly), 0)
        XCTAssertFalse(StoreRepair.snapshotHasUsableData(at: orphansOnly))

        let spaces = dir.appendingPathComponent("spaces.sqlite")
        try makePopulatedStore(at: spaces, spaces: 3)
        XCTAssertEqual(StoreRepair.contentCount(at: spaces), 3)
    }

    /// No spaces but global services is a setup the user chose, so it opens as
    /// it is: no restore over it, even with an older snapshot on disk.
    func testLoadContainerOpensAStoreOfGlobalServicesWithoutRestoring() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-globals-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // An older snapshot with spaces, then the store as the user left it.
        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        try makeSpacelessStore(at: storeURL, globals: 1, orphans: 0)
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<ServiceInstance>()), 1)
    }

    /// A store the user emptied by deleting everything opens empty. Without
    /// the mark, the same empty store with a snapshot beside it is restored.
    func testLoadContainerLeavesAStoreTheUserEmptiedAlone() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-emptied-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        defaults.set(true, forKey: AppState.hasEverHadDataKey)
        defaults.set(true, forKey: AppState.emptiedOnPurposeKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean, "the user's own emptying is not a loss to restore over")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 0)
    }

    /// The on-purpose mark is dropped as soon as the store holds data again,
    /// so a later migration that empties it is still caught.
    func testLoadContainerDropsTheEmptiedMarkOnceDataIsBack() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-mark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 1)
        defaults.set(true, forKey: AppState.emptiedOnPurposeKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        _ = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertFalse(defaults.bool(forKey: AppState.emptiedOnPurposeKey))
        XCTAssertTrue(defaults.bool(forKey: AppState.hasEverHadDataKey))
    }

    /// The mark is trusted only when the store read as empty before the open.
    /// A file the probe cannot read proves nothing, so the open is treated as
    /// a possible loss, as it would be without the mark.
    func testLoadContainerIgnoresTheEmptiedMarkWhenTheStoreCannotBeRead() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-unreadable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Zero bytes: the probe finds no space table (nil), yet SwiftData opens
        // it as an empty store, the shape a migration that emptied it leaves.
        try Data().write(to: storeURL)
        XCTAssertNil(StoreRepair.contentCount(at: storeURL), "precondition: the probe cannot read it")
        defaults.set(true, forKey: AppState.hasEverHadDataKey)
        defaults.set(true, forKey: AppState.emptiedOnPurposeKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        _ = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        // Treated as a possible loss, the file is set aside before anything
        // opens in its place. Honoring the mark would have opened it as is.
        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite" + StoreRepair.resetAsideInfix) && $0.hasSuffix(".bak") }
        XCTAssertEqual(asides.count, 1, "an unreadable store must go through recovery, not open by the mark")
    }

    /// End-to-end: a store that had data but comes up empty, with a good snapshot
    /// present, must auto-restore — the exact recovery the field bug needed.
    func testLoadContainerRestoresEmptiedStoreWithHistory() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 4)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        defaults.set(true, forKey: AppState.hasEverHadDataKey)   // user has had data

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .restoredFromSnapshot = outcome else {
            return XCTFail("expected .restoredFromSnapshot, got \(outcome)")
        }
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 4, "restored store must hold the snapshot's spaces")
    }

    /// A genuine fresh install (no file, no history) opens clean and does NOT
    /// restore or record data yet.
    func testLoadContainerFreshInstallOpensCleanWithoutRestore() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-fresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 0)
        XCTAssertFalse(defaults.bool(forKey: AppState.hasEverHadDataKey), "an empty fresh install hasn't recorded data yet")
    }

    /// Emptied store + history, no snapshot, and nothing readable left in the
    /// file → start fresh, with the old file kept as a `.reset-` backup.
    ///
    /// This case used to return `.inMemoryFallback` and leave the file in place,
    /// which was the trap in issue #20: an install updated before it was ever
    /// configured comes up on temporary storage at every launch, with no backup
    /// to offer and no way out — reinstalling does not clear it, because both
    /// the durable flag and the store file outlive the app bundle.
    ///
    /// Starting fresh here is safe *because* the old file is copied aside first,
    /// so the guarantee the old assertion was protecting — the user's bytes are
    /// never destroyed — still holds. It is checked explicitly below.
    func testLoadContainerStartsFreshWhenTheEmptiedStoreHoldsNothing() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-fallback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")   // emptied, but no snapshot taken
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (_, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean, "nothing was left to protect, so the user gets a working store")

        // The point of the change: nothing was destroyed to get there.
        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite" + StoreRepair.resetAsideInfix) && $0.hasSuffix(".bak") }
        XCTAssertEqual(asides.count, 1, "the old store must be kept as a .reset- backup, not deleted")
    }

    /// The same shape, but the store still holds services → preserve it. Only a
    /// store proved empty across all three tables licenses a fresh start; rows in
    /// any of them are the user's.
    func testLoadContainerPreservesAnEmptiedStoreThatStillHoldsServices() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-keepsvc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        // A service with no space is exactly the shape a half-lost store takes.
        try Self.runSQLite(storeURL, "INSERT INTO ZSERVICEINSTANCE (Z_PK, Z_ENT, Z_OPT) VALUES (99, 1, 1);")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (_, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .inMemoryFallback = outcome else {
            return XCTFail("a store still holding services must never be started over; got \(outcome)")
        }
    }

    /// A snapshot on disk, even one too damaged to restore from, stops the
    /// fresh start. `hasAnyPreservedCopy` is deliberately weaker than
    /// `newestRestorableSnapshot`: a file the user might salvage by hand still
    /// counts as something to protect.
    func testLoadContainerPreservesWhenAnUnusableSnapshotExists() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-keepsnap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        // Not a readable store, so newestRestorableSnapshot skips it — but it is
        // still a file bearing the user's data's name.
        try Data("not a database".utf8).write(
            to: dir.appendingPathComponent("store.sqlite\(StoreRepair.snapshotInfix)1700000000_1.0.0.bak")
        )
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (_, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .inMemoryFallback = outcome else {
            return XCTFail("a snapshot on disk must stop a fresh start; got \(outcome)")
        }
    }

    /// A `.prepick-` aside is the user's own data, set aside when they restored
    /// a backup, and it must stop the fresh start exactly as a `.snapshot-` does.
    /// The check reads every backup family but one, so pick a family that is
    /// neither the snapshot it started life matching nor the `.reset-` exception.
    func testLoadContainerPreservesWhenAnyOtherBackupFamilyExists() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-keepfam-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Data("not a database".utf8).write(
            to: dir.appendingPathComponent("store.sqlite\(StoreRepair.pickAsideInfix)1700000000_1.0.0.bak")
        )
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (_, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .inMemoryFallback = outcome else {
            return XCTFail("a .prepick- aside must stop a fresh start; got \(outcome)")
        }
    }

    /// A `.reset-` aside is the one family that must NOT stop a fresh start.
    /// It is the copy an earlier fresh start already made, so counting it would
    /// let the user's own first fresh start veto the automatic fix and push
    /// every repeat of issue #20 back to the button. Nothing is lost by going
    /// again: the second fresh start sets its own copy aside beside the first,
    /// and the picker lists both.
    func testLoadContainerStartsFreshDespiteAnEarlierResetAside() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-load-resetaside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        // What an earlier fresh start left behind.
        try Data("not a database".utf8).write(
            to: dir.appendingPathComponent("store.sqlite\(StoreRepair.resetAsideInfix)1700000000.bak")
        )
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (_, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean, "an earlier fresh start must not veto this one")

        // And this fresh start kept its own copy, beside the older one.
        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite" + StoreRepair.resetAsideInfix) && $0.hasSuffix(".bak") }
        XCTAssertEqual(asides.count, 2, "the earlier aside must survive and the new one must join it")
    }

    /// `storeIsProvablyEmpty` must answer no for a file it cannot read. Unknown
    /// is not empty, and this is the direction that matters: an unreadable store
    /// is the one that might still hold everything.
    func testStoreIsProvablyEmptyRefusesToGuessAboutAnUnreadableFile() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-provably-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let garbage = dir.appendingPathComponent("garbage.sqlite")
        try Data("not a database".utf8).write(to: garbage)
        XCTAssertFalse(StoreRepair.storeIsProvablyEmpty(at: garbage))

        // A file that isn't there at all is likewise not proof of emptiness.
        XCTAssertFalse(StoreRepair.storeIsProvablyEmpty(at: dir.appendingPathComponent("absent.sqlite")))

        let empty = dir.appendingPathComponent("empty.sqlite")
        try makePopulatedStore(at: empty, spaces: 1)
        try Self.runSQLite(empty, "DELETE FROM ZSPACE;")
        XCTAssertTrue(StoreRepair.storeIsProvablyEmpty(at: empty))
    }

    /// Setting the store aside copies it before removing it, and a caller that
    /// then opens a fresh store finds the old one still on disk under its own
    /// backup family.
    func testMoveStoreAsideKeepsTheOldBytes() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-aside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        try makePopulatedStore(at: storeURL, spaces: 3)

        XCTAssertTrue(StoreRepair.moveStoreAside(at: storeURL, stamp: "1700000000"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path), "the live store must be gone")

        let aside = dir.appendingPathComponent("store.sqlite\(StoreRepair.resetAsideInfix)1700000000.bak")
        XCTAssertEqual(StoreRepair.spaceCount(at: aside), 3, "the aside copy must still hold the data")

        // A missing store is success: the postcondition already holds.
        XCTAssertTrue(StoreRepair.moveStoreAside(at: storeURL, stamp: "1700000001"))
    }

    /// The aside a fresh start leaves must be listed in the picker — that is the
    /// promise the confirmation dialog makes, and the reason starting fresh is
    /// safe to offer at all — while never being what Chorus proposes by itself.
    ///
    /// Both halves matter. Drop it from the picker and the user cannot undo a
    /// fresh start. Let it reach `best` and the launch right after one greets
    /// them with an offer to restore the store they just chose to leave, since
    /// that launch is precisely when the live store is the untouched seed and
    /// preselection is licensed.
    func testResetAsideIsListedInThePickerButNeverProposed() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-reset-listed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Four spaces set aside by a fresh start, and a live store holding
        // nothing — the shape of the launch straight after the button is used.
        try makePopulatedStore(at: storeURL, spaces: 4)
        try Self.copyStoreTriple(
            from: storeURL,
            to: dir.appendingPathComponent("store.sqlite\(StoreRepair.resetAsideInfix)1700000000.bak")
        )
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")

        let live = try XCTUnwrap(StoreInventory.readContent(at: storeURL))
        let found = StoreInventory.candidates(for: storeURL, liveContent: live)

        let aside = try XCTUnwrap(
            found.first { $0.kind == .reset },
            "the .reset- family must be recognized as its own kind and listed in the picker"
        )
        XCTAssertEqual(aside.content?.spaces, 4, "and it must read back the data it holds")
        XCTAssertTrue(aside.isRestorable, "the user must be able to choose it")

        // But Chorus must not choose it for them.
        XCTAssertNil(StoreInventory.best(among: found), "a .reset- aside must never be proposed")
        XCTAssertNil(
            StoreInventory.preselection(among: found, liveContent: live),
            "and never preselected, least of all on the launch right after a fresh start"
        )
        XCTAssertNil(
            StoreInventory.offer(
                liveContent: live,
                best: StoreInventory.best(among: found),
                record: StoreContent(spaces: 4, services: 0, links: 0, spaceNames: [], serviceLabels: []),
                declinedKeys: []
            ),
            "so no banner offers to undo what the user just asked for"
        )
    }

    /// The pending-reset key is consumed exactly once, so a crash mid-move can't
    /// make every later launch repeat it.
    func testApplyPendingResetRunsOnceAndOnlyWhenAsked() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-pendingreset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        try makePopulatedStore(at: storeURL, spaces: 1)
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(StoreRepair.applyPendingReset(at: storeURL, defaults: defaults), "no request, no move")
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))

        defaults.set(true, forKey: StoreRepair.pendingResetKey)
        XCTAssertTrue(StoreRepair.applyPendingReset(at: storeURL, defaults: defaults))
        XCTAssertFalse(defaults.bool(forKey: StoreRepair.pendingResetKey), "the key must be cleared")
        XCTAssertFalse(StoreRepair.applyPendingReset(at: storeURL, defaults: defaults), "and not run again")
    }

    /// Opening a store that already holds data must record `hasEverHadData`, so
    /// an existing user is protected from a future empty-store reseed.
    func testLoadContainerWithExistingDataRecordsHasEverHadData() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-existing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        XCTAssertFalse(defaults.bool(forKey: AppState.hasEverHadDataKey), "precondition: flag not yet set")

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 2)
        XCTAssertTrue(defaults.bool(forKey: AppState.hasEverHadDataKey), "opening a populated store must record that data exists")
    }

    /// When no store file exists but a usable backup does, Chorus must RESTORE
    /// the backup — never clear the durable flag and reseed over it. Guards the
    /// regression where `freshStart` could abandon a recoverable snapshot.
    func testLoadContainerNoFileButUsableSnapshotRestoresNotReseeds() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-nofile-snap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Build a usable snapshot, then remove the store file entirely so only the
        // backup remains (a store-deleted-but-snapshots-kept situation).
        try makePopulatedStore(at: storeURL, spaces: 3)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        defaults.set(true, forKey: AppState.hasEverHadDataKey)   // stale flag, no file

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .restoredFromSnapshot = outcome else {
            return XCTFail("a usable backup must be restored, not reseeded; got \(outcome)")
        }
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 3)
        XCTAssertTrue(defaults.bool(forKey: AppState.hasEverHadDataKey), "the flag must NOT be cleared when a backup was restored")
    }

    /// The pure recovery-decision truth table — the heart of the data-safety
    /// guarantees, testable without provoking a real SwiftData failure.
    func testRecoveryPlanNeverOverwritesLiveDataAndFreshStartsOnlyWhenNoFile() {
        // Emptied-with-history: the on-disk file was rewritten empty, so restore.
        let emptiedWithFile = AppState.recoveryPlan(kind: .emptiedWithHistory, before: 4, fileExisted: true)
        XCTAssertTrue(emptiedWithFile.attemptRestore)
        XCTAssertEqual(emptiedWithFile.ifNoRestore, .preserveInMemory, "a file that existed must be preserved, never reseeded")

        // Stale flag but no file at all → a fresh start is correct, not a brick.
        XCTAssertEqual(
            AppState.recoveryPlan(kind: .emptiedWithHistory, before: nil, fileExisted: false).ifNoRestore,
            .freshStart
        )

        // Open FAILED while data is on disk → never touch it (the HIGH-severity
        // regression: a transient open failure must not roll back to an older
        // snapshot and lose the newest data).
        let failedWithData = AppState.recoveryPlan(kind: .openFailed, before: 5, fileExisted: true)
        XCTAssertFalse(failedWithData.attemptRestore, "must not overwrite a store that still has rows on disk")
        XCTAssertEqual(failedWithData.ifNoRestore, .preserveInMemory)

        // Open failed on an empty file → safe to restore, preserve if it existed.
        let failedEmpty = AppState.recoveryPlan(kind: .openFailed, before: 0, fileExisted: true)
        XCTAssertTrue(failedEmpty.attemptRestore)
        XCTAssertEqual(failedEmpty.ifNoRestore, .preserveInMemory)

        // Open failed with no file → fresh start allowed.
        XCTAssertEqual(
            AppState.recoveryPlan(kind: .openFailed, before: nil, fileExisted: false).ifNoRestore,
            .freshStart
        )
    }

    /// Prune must never delete the newest USABLE snapshot, even when a run of
    /// newer empty snapshots pushes it past the keep window — otherwise the only
    /// copy of real data is destroyed after a few post-loss version bumps.
    func testPruneRetainsNewestUsableSnapshotBeyondKeepWindow() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // One good snapshot (oldest), then several newer EMPTY snapshots.
        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        for stamp in ["1700000100-1.1.0", "1700000200-1.2.0", "1700000300-1.3.0", "1700000400-1.4.0"] {
            StoreRepair.snapshot(at: storeURL, stamp: stamp)
        }

        StoreRepair.pruneSnapshots(at: storeURL, keeping: 3)

        let good = dir.appendingPathComponent("store.sqlite.snapshot-1700000000-1.0.0.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: good.path), "the newest usable snapshot must survive prune")
        XCTAssertEqual(StoreRepair.newestRestorableSnapshot(for: storeURL)?.version, "1.0.0")
    }

    /// Unreadable content must not be treated as evidence of a seed. A snapshot
    /// that opens, holds real `ZSPACE` rows, and passes an integrity check —
    /// exactly what `snapshotHasUsableData` (the automatic-restore rule) already
    /// protects — must still be protected by pruning even when `readContent`
    /// itself fails, because its schema is missing a table `readContent`
    /// requires but `snapshotHasUsableData` does not. Without a fallback to the
    /// shipped rule, pruning would delete the very file the automatic-restore
    /// path would otherwise pick.
    func testPruneFallsBackToShippedRuleWhenContentIsUnreadable() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-unknown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Oldest snapshot: genuine data. Its own ZSPACESERVICELINK table is then
        // dropped, so `readContent` (which requires all three tables) reads it
        // as UNKNOWN — not empty, not seed-shaped, just unreadable — while
        // `snapshotHasUsableData` (ZSPACE + integrity check only) still passes it.
        try makePopulatedStore(at: storeURL, spaces: 3)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        let genuineSnapshot = dir.appendingPathComponent("store.sqlite.snapshot-1700000000-1.0.0.bak")
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: genuineSnapshot.path + suffix))
        }
        _ = try Self.runSQLite(genuineSnapshot, "DROP TABLE ZSPACESERVICELINK;")

        // Then several newer, genuinely EMPTY snapshots — no data at all, so
        // they must never be mistaken for something worth protecting.
        try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        for stamp in ["1700000100-1.1.0", "1700000200-1.2.0", "1700000300-1.3.0", "1700000400-1.4.0"] {
            StoreRepair.snapshot(at: storeURL, stamp: stamp)
        }

        StoreRepair.pruneSnapshots(at: storeURL, keeping: 3)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: genuineSnapshot.path),
            "a snapshot whose content merely failed to read must not be pruned as if it were a seed"
        )
    }

    /// Pruning must protect the newest snapshot holding the user's own data, not
    /// the newest one that merely has rows. A snapshot taken after the loss holds
    /// the default seed, and treating that as worth keeping let the real backup
    /// age out of the keep-3 window and be deleted.
    func testPruneProtectsTheUsersDataNotASeededSnapshot() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-seed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Oldest snapshot: the user's own 5 spaces.
        try makePopulatedStore(at: storeURL, spaces: 5)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.5.11+20")

        // Then four newer snapshots of a seed-shaped store, as four updates
        // after the loss would produce.
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSeedShape(storeURL)
        for (i, version) in ["1.5.12+21", "1.5.13+22", "1.5.14+23", "1.5.15+24"].enumerated() {
            StoreRepair.snapshot(at: storeURL, stamp: "17000005\(i)0-\(version)")
        }

        StoreRepair.pruneSnapshots(at: storeURL, keeping: 3)

        let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite.snapshot-") && $0.hasSuffix(".bak") }
        XCTAssertTrue(
            remaining.contains { $0.contains("1.5.11+20") },
            "the only snapshot holding the user's data must survive pruning, got \(remaining)"
        )
    }

    /// Each user-chosen restore writes a full store triple aside under
    /// `.prepick-`, and no existing reaper matches that family, so without this
    /// the directory grows by one copy of the whole store per restore, forever.
    /// Recency alone is not enough here, unlike `pruneSnapshots`: the OLDEST
    /// aside is the store as it stood before the user began trying candidates at
    /// all, so it must survive alongside the newest few, not be pruned away by
    /// a purely newest-first rule the way a run of several restores would.
    /// The fresh-start family had no reaper at all: every fresh start left a
    /// full triple on disk for good. It is bounded the way `.prepick-` is, and
    /// for the same reason — `StoreInventory` lists these as candidates, so
    /// undoing a fresh start is a click, and the OLDEST one is the store as it
    /// stood before the user ever started over.
    func testPruneResetAsidesKeepsNewestPlusOldest() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-reset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        let stamps = ["1700000010", "1700000020", "1700000030", "1700000040", "1700000050"]
        for stamp in stamps {
            for suffix in ["", "-wal", "-shm"] {
                let path = storeURL.path + ".reset-\(stamp).bak" + suffix
                try Data("aside \(stamp)\(suffix)".utf8).write(to: URL(fileURLWithPath: path))
            }
        }

        StoreRepair.pruneResetAsides(at: storeURL, keeping: 3)

        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let primaries = left.filter { $0.hasPrefix("store.sqlite.reset-") && $0.hasSuffix(".bak") }.sorted()
        XCTAssertEqual(
            primaries,
            ["store.sqlite.reset-1700000010.bak",
             "store.sqlite.reset-1700000030.bak",
             "store.sqlite.reset-1700000040.bak",
             "store.sqlite.reset-1700000050.bak"],
            "the newest three plus the oldest must survive, got \(primaries)"
        )
        for suffix in ["", "-wal", "-shm"] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: storeURL.path + ".reset-1700000020.bak" + suffix),
                "the pruned aside must take its whole triple with it"
            )
        }
    }

    /// A family at or under the bound is left entirely alone. The reaper runs on
    /// every fresh start, and the first one must not delete the only copy of what
    /// the user just started over from.
    func testPruneResetAsidesSparesASmallFamilyEntirely() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-reset-small-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        for stamp in ["1700000010", "1700000020"] {
            for suffix in ["", "-wal", "-shm"] {
                let path = storeURL.path + ".reset-\(stamp).bak" + suffix
                try Data("aside".utf8).write(to: URL(fileURLWithPath: path))
            }
        }

        StoreRepair.pruneResetAsides(at: storeURL, keeping: 3)

        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let primaries = left.filter { $0.hasPrefix("store.sqlite.reset-") && $0.hasSuffix(".bak") }.sorted()
        XCTAssertEqual(primaries, ["store.sqlite.reset-1700000010.bak", "store.sqlite.reset-1700000020.bak"])
    }

    func testPrunePickAsidesKeepsNewestPlusOldest() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-prune-pick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        try makePopulatedStore(at: storeURL, spaces: 2)

        // Five asides, oldest first. Pruning is filename bookkeeping — it never
        // reads a candidate's contents — so stand-in bytes are the honest
        // fixture here, and they keep the test fast.
        let stamps = ["1700000010", "1700000020", "1700000030", "1700000040", "1700000050"]
        for stamp in stamps {
            for suffix in ["", "-wal", "-shm"] {
                let path = storeURL.path + ".prepick-\(stamp).bak" + suffix
                try Data("aside \(stamp)\(suffix)".utf8).write(to: URL(fileURLWithPath: path))
            }
        }

        StoreRepair.prunePickAsides(at: storeURL, keeping: 3)

        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let primaries = left.filter { $0.hasPrefix("store.sqlite.prepick-") && $0.hasSuffix(".bak") }.sorted()
        XCTAssertEqual(
            primaries,
            ["store.sqlite.prepick-1700000010.bak",
             "store.sqlite.prepick-1700000030.bak",
             "store.sqlite.prepick-1700000040.bak",
             "store.sqlite.prepick-1700000050.bak"],
            "the newest three plus the oldest must survive, got \(primaries)"
        )
        for suffix in ["", "-wal", "-shm"] {
            XCTAssertFalse(
                left.contains("store.sqlite.prepick-1700000020.bak" + suffix),
                "the second-oldest aside must be pruned along with its whole triple, \(suffix) survived"
            )
        }
        XCTAssertTrue(left.contains("store.sqlite"), "pruning must never touch the live store")
    }

    /// A stale `hasEverHadData` flag with NO store file and no snapshot (e.g. a
    /// support step deleted the store but not the preferences) must start fresh
    /// and clear the flag — not brick the app into a permanent empty state.
    func testLoadContainerStaleFlagWithNoFileStartsFresh() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-stale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")   // deliberately not created
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: AppState.hasEverHadDataKey)   // stale

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        XCTAssertEqual(outcome, .openedClean, "no file + nothing to restore must start fresh, not fall to a permanent empty state")
        XCTAssertFalse(defaults.bool(forKey: AppState.hasEverHadDataKey), "the stale flag must be cleared so the seed can run")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Space>()), 0)
    }

    /// Runs one SQL statement against a SwiftData store via the sqlite3 CLI and
    /// returns stdout. Used to manufacture on-disk corruption a fixed schema
    /// can't produce through the normal delete path.
    /// Runs `sql` against the store with the sqlite3 CLI, then checkpoints.
    ///
    /// The checkpoint is not decoration. These stores are in WAL mode, and
    /// whether the CLI leaves a write sitting in the -wal or folds it into the
    /// main file before exiting differs by OS: macOS 26 lands it, macOS 14 does
    /// not. Tests that then delete the -wal sibling — several here do, to make
    /// the store readable through a read-only directory — silently lost the
    /// write on macOS 14 and read the ORIGINAL row count back. TRUNCATE forces
    /// the write into the main file first, so the sibling is safe to remove and
    /// the test measures the same thing everywhere.
    @discardableResult
    private static func runSQLite(_ url: URL, _ sql: String) throws -> String {
        let output = try sqlite3(url, sql)
        // Checkpoint separately so its own output ("0|2|2") cannot land in the
        // string callers parse.
        _ = try? sqlite3(url, "PRAGMA wal_checkpoint(TRUNCATE);")
        return output
    }

    private static func sqlite3(_ url: URL, _ sql: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [url.path, sql]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - WebContent crash backoff

    func testCrashBackoffStopsAfterRepeatedCrashes() {
        let now = Date()
        // First two crashes within the window still auto-reload.
        XCTAssertTrue(WebViewCoordinator.shouldAutoReload(
            crashTimestamps: [now], now: now, maxCrashes: 3, window: 30))
        XCTAssertTrue(WebViewCoordinator.shouldAutoReload(
            crashTimestamps: [now.addingTimeInterval(-5), now], now: now, maxCrashes: 3, window: 30))
        // Third crash in the window stops the loop (show error page instead).
        XCTAssertFalse(WebViewCoordinator.shouldAutoReload(
            crashTimestamps: [now.addingTimeInterval(-10), now.addingTimeInterval(-5), now],
            now: now, maxCrashes: 3, window: 30))
    }

    func testCrashBackoffIgnoresStaleCrashesOutsideWindow() {
        let now = Date()
        // Two crashes long ago + one now: the old ones fall outside the window,
        // so we still auto-reload.
        XCTAssertTrue(WebViewCoordinator.shouldAutoReload(
            crashTimestamps: [now.addingTimeInterval(-300), now.addingTimeInterval(-120), now],
            now: now, maxCrashes: 3, window: 30))
    }

    func testErrorPageEmbedsEscapedRetryURL() {
        let html = WebViewCoordinator.errorPageHTML(
            title: "Unable to connect",
            message: "The network connection was lost.",
            retryURLString: "https://example.com/a'b\"c"
        )
        XCTAssertTrue(html.contains("The network connection was lost."))
        // Retry target is JSON-encoded so quotes can't break out of the JS string.
        XCTAssertTrue(html.contains(#"https://example.com/a'b\"c"#),
                      "retry URL should be JSON-escaped into the script")
        XCTAssertFalse(html.contains("location.reload()"),
                       "retry must navigate to the real URL, not reload about:blank")
    }

    // MARK: - External-open scheme policy

    func testExternalOpenAllowsWebAndCuratedSchemes() {
        for allowed in [
            "https://example.com/a",
            "http://example.com",
            "HTTPS://example.com",  // scheme comparison is case-insensitive
            "mailto:someone@example.com",
            "tel:+15551234",
            "maps://?q=test",
        ] {
            let url = URL(string: allowed)!
            XCTAssertTrue(WebViewCoordinator.isSafeForExternalOpen(url),
                          "\(allowed) should be handed to the system handler")
        }
    }

    func testExternalOpenBlocksCredentialAndFileSchemes() {
        // smb/afp reach a remote share and leak NTLM credentials on click; file
        // and custom schemes hand a page control over local content and other
        // apps. A page can offer any of these as a plain link.
        for blocked in [
            "smb://attacker.example/share",
            "afp://attacker.example/vol",
            "ftp://attacker.example/f",
            "vnc://attacker.example",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "someapp://do-something",
        ] {
            let url = URL(string: blocked)!
            XCTAssertFalse(WebViewCoordinator.isSafeForExternalOpen(url),
                           "\(blocked) must not reach NSWorkspace.open")
        }
    }

    func testErrorPageWithoutRetryURLHasNoButton() {
        let html = WebViewCoordinator.errorPageHTML(
            title: "Page unavailable", message: "Keeps crashing.", retryURLString: nil)
        XCTAssertFalse(html.contains("<button"))
    }

    // MARK: - Open-external-links-in-app routing

    func testInAppBrowserNeedsOptInAndWebScheme() {
        let web = URL(string: "https://news.example/article")!
        // Opted in, web scheme → in-app window.
        XCTAssertTrue(WebViewCoordinator.shouldOpenInAppBrowser(sourceOptedIn: true, url: web))
        XCTAssertTrue(WebViewCoordinator.shouldOpenInAppBrowser(
            sourceOptedIn: true, url: URL(string: "http://news.example")!))
        XCTAssertTrue(WebViewCoordinator.shouldOpenInAppBrowser(
            sourceOptedIn: true, url: URL(string: "HTTPS://news.example")!))
        // Not opted in → browser, even for a web link.
        XCTAssertFalse(WebViewCoordinator.shouldOpenInAppBrowser(sourceOptedIn: false, url: web))
    }

    func testInAppBrowserNeverTakesNonWebSchemes() {
        // Even opted in, a non-web scheme must not load in an in-app web view: it
        // stays on the openExternally path (mailto reaches Mail, smb/file are
        // dropped by the vetted-scheme gate).
        for other in [
            "mailto:a@example.com",
            "tel:+15551234",
            "smb://attacker.example/share",
            "file:///etc/passwd",
            "someapp://do-something",
        ] {
            XCTAssertFalse(
                WebViewCoordinator.shouldOpenInAppBrowser(sourceOptedIn: true, url: URL(string: other)!),
                "\(other) must not open in an in-app web view")
        }
    }

    /// A service with no choice of its own follows the global setting; its own
    /// choice beats the global either way.
    func testOutsideLinksFollowTheGlobalDefaultUnlessTheServiceChose() {
        let unset = ServiceInstance(label: "S", url: "https://s.example")
        XCTAssertFalse(unset.opensExternalLinksInApp(globalDefault: false))
        XCTAssertTrue(unset.opensExternalLinksInApp(globalDefault: true))
        let chorus = ServiceInstance(label: "S", url: "https://s.example", openExternalLinksInApp: true)
        XCTAssertTrue(chorus.opensExternalLinksInApp(globalDefault: false))
        let browser = ServiceInstance(label: "S", url: "https://s.example", openExternalLinksInApp: false)
        XCTAssertFalse(browser.opensExternalLinksInApp(globalDefault: true))
    }

    /// The old editor wrote `false` on every save. Those are cleared once so the
    /// services follow the global setting; a `true` was a choice and stays. The
    /// cleanup runs once only, so a `false` chosen afterwards survives.
    @MainActor
    func testUnchosenOutsideLinkPinsAreClearedOnce() throws {
        let container = try ModelContainer(for: ServiceInstance.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let pinnedOff = ServiceInstance(label: "A", url: "https://a.example", openExternalLinksInApp: false)
        let chosenOn = ServiceInstance(label: "B", url: "https://b.example", openExternalLinksInApp: true)
        context.insert(pinnedOff)
        context.insert(chosenOn)
        try context.save()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "outside-link-test-\(UUID().uuidString)"))

        OutsideLinkDefault.clearUnchosenPins(in: context, defaults: defaults)
        XCTAssertNil(pinnedOff.openExternalLinksInApp)
        XCTAssertEqual(chosenOn.openExternalLinksInApp, true)

        pinnedOff.openExternalLinksInApp = false
        OutsideLinkDefault.clearUnchosenPins(in: context, defaults: defaults)
        XCTAssertEqual(pinnedOff.openExternalLinksInApp, false, "a later, real choice must not be cleared")
    }

    // MARK: - OS-notification gate + per-service notify flag

    func testOSNotificationGateFiresOnlyWhenEnabledUnmutedAndNotDND() {
        // Fires only when not muted, notifyOS on, and DND off.
        XCTAssertTrue(NotificationManager.shouldPostOSNotification(
            isMuted: false, notifyOS: true, doNotDisturb: false))
        // Each condition independently vetoes.
        XCTAssertFalse(NotificationManager.shouldPostOSNotification(
            isMuted: true, notifyOS: true, doNotDisturb: false), "mute vetoes")
        XCTAssertFalse(NotificationManager.shouldPostOSNotification(
            isMuted: false, notifyOS: false, doNotDisturb: false), "notifyOS off vetoes")
        XCTAssertFalse(NotificationManager.shouldPostOSNotification(
            isMuted: false, notifyOS: true, doNotDisturb: true), "DND vetoes")
    }

    func testShouldStopOutgoingPollReconcilesAgainstPoolActiveID() {
        let outgoing = UUID()
        let incoming = UUID()
        // Normal sidebar switch: the pool still regards the outgoing service as
        // active, so the view layer stops its active poll before the pool
        // downgrades it to background.
        XCTAssertTrue(NotificationManager.shouldStopOutgoingPoll(
            previousID: outgoing, poolActiveID: outgoing))
        // Deep-link switch: AppState already made the incoming service active
        // and moved the outgoing one onto a background poll, so the view layer
        // must NOT stop it (that was the OPEN-ITEMS item 1 race).
        XCTAssertFalse(NotificationManager.shouldStopOutgoingPoll(
            previousID: outgoing, poolActiveID: incoming))
        // No previously displayed service: nothing to stop.
        XCTAssertFalse(NotificationManager.shouldStopOutgoingPoll(
            previousID: nil, poolActiveID: incoming))
    }

    func testNotifiesOSEffectiveDefaultsToEnabledForLegacyRows() {
        let service = ServiceInstance(label: "X", url: "https://x.test")
        // nil (new row, or a row created before the flag existed) → enabled,
        // preserving the prior always-notify behavior.
        XCTAssertNil(service.osNotificationsEnabled)
        XCTAssertTrue(service.notifiesOSEffective)
        // Explicit values are honored.
        service.osNotificationsEnabled = false
        XCTAssertFalse(service.notifiesOSEffective)
        service.osNotificationsEnabled = true
        XCTAssertTrue(service.notifiesOSEffective)
    }

    // MARK: - EmojiPickerView.emojiToPromote

    func testEmojiToPromotePromotesEmojiFromSearchField() {
        // A single emoji picked from the system Character Viewer lands as the
        // selection rather than a search query.
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "🎉"), "🎉")
        // Skin-tone modifiers, ZWJ sequences, VS16, and flags stay intact.
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "👍🏽"), "👍🏽")
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "👩‍💻"), "👩‍💻")
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "❤️"), "❤️")
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "🇺🇸"), "🇺🇸")
        // Surrounding whitespace is ignored.
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "  🚀 "), "🚀")
        // When several emoji are present, the most recent pick wins.
        XCTAssertEqual(EmojiPickerView.emojiToPromote(from: "😀😃"), "😃")
    }

    func testEmojiToPromoteLeavesKeywordSearchesAlone() {
        // Ordinary text must keep filtering the grid, not get promoted.
        XCTAssertNil(EmojiPickerView.emojiToPromote(from: "smile"))
        XCTAssertNil(EmojiPickerView.emojiToPromote(from: ""))
        XCTAssertNil(EmojiPickerView.emojiToPromote(from: "   "))
        // Bare digits report isEmoji == true but aren't real emoji.
        XCTAssertNil(EmojiPickerView.emojiToPromote(from: "123"))
        // Mixed text + emoji is treated as a search.
        XCTAssertNil(EmojiPickerView.emojiToPromote(from: "cat 🐱"))
    }

    // MARK: - About: version string

    func testAppVersionStringFormatsShortAndBuild() {
        XCTAssertEqual(
            AppVersion.string(from: ["CFBundleShortVersionString": "1.0.2", "CFBundleVersion": "3"]),
            "Version 1.0.2 (3)"
        )
    }

    func testAppVersionStringFallsBackWhenKeysMissing() {
        XCTAssertEqual(AppVersion.string(from: nil), "Version — (—)")
        XCTAssertEqual(
            AppVersion.string(from: ["CFBundleShortVersionString": "2.0"]),
            "Version 2.0 (—)"
        )
    }

    // MARK: - Custom CSS injection + resolution

    func testCSSInjectionScriptEscapesCSSAndTagsStyle() {
        let css = ".x { content: \"a\"; }\n.y { color: red; }"
        let script = UserScriptManager.makeCSSInjectionScript(css: css)
        // The <style> gets a stable id so re-injection is idempotent.
        XCTAssertTrue(script.contains("chorus-custom-css"))
        // CSS is embedded as a JSON string literal, so the inner quotes are
        // escaped rather than able to break out of the script.
        XCTAssertTrue(script.contains("\\\"a\\\""), "quotes should be JSON-escaped")
        // The raw newline is encoded, so the second rule can't sit on its own
        // line inside the JS source.
        XCTAssertFalse(script.contains("\n.y { color: red; }"), "raw newline must be encoded")
    }

    func testEffectiveCSSPrefersInstanceThenDefaultThenNothing() {
        // No instance CSS → the baked-in default for a known service.
        XCTAssertEqual(
            ServiceCSSDefaults.effectiveCSS(instanceCSS: nil, catalogID: "linkedin"),
            ServiceCSSDefaults.linkedInMessaging
        )
        // An instance override wins over the default.
        XCTAssertEqual(
            ServiceCSSDefaults.effectiveCSS(instanceCSS: "body{}", catalogID: "linkedin"),
            "body{}"
        )
        // A blank override injects nothing — an explicit "no CSS".
        XCTAssertNil(ServiceCSSDefaults.effectiveCSS(instanceCSS: "   ", catalogID: "linkedin"))
        // A service with neither an override nor a default gets nothing.
        XCTAssertNil(ServiceCSSDefaults.effectiveCSS(instanceCSS: nil, catalogID: "slack"))
        XCTAssertNil(ServiceCSSDefaults.effectiveCSS(instanceCSS: nil, catalogID: nil))
    }

    func testLinkedInShipsBakedInMessagingCSS() {
        let css = ServiceCSSDefaults.css(forCatalogID: "linkedin")
        XCTAssertNotNil(css)
        XCTAssertTrue(css?.contains("#global-nav") == true)
        XCTAssertTrue(css?.contains(".scaffold-layout__aside") == true)
    }

    /// The whole of LinkedIn is its own entry beside the messaging-only one,
    /// and it must not get the CSS that hides LinkedIn's navigation.
    func testGeneralLinkedInIsItsOwnEntryWithoutTheMessagingCSS() throws {
        let entries = ServiceCatalog.shared.entries
        let general = try XCTUnwrap(entries.first { $0.id == "linkedin-feed" })
        XCTAssertEqual(general.name, "LinkedIn")
        XCTAssertEqual(URL(string: general.url)?.host, "www.linkedin.com")
        XCTAssertEqual(URL(string: general.url)?.path, "/feed")
        XCTAssertNil(ServiceCSSDefaults.css(forCatalogID: "linkedin-feed"))
        XCTAssertEqual(entries.first { $0.id == "linkedin" }?.name, "LinkedIn Messaging")
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count, "catalog ids must be unique")
        XCTAssertNotNil(NSImage(named: "brand-linkedin-feed"))
    }

    func testServiceInstanceCustomCSSDefaultsNil() {
        let service = ServiceInstance(label: "X", url: "https://x.test", catalogEntryID: "linkedin")
        // A fresh instance carries no override, so it tracks the baked-in default.
        XCTAssertNil(service.customCSS)
    }

    // MARK: - Stay-active / presence

    func testStayActiveDefaultsOff() {
        let service = ServiceInstance(label: "X", url: "https://x.test")
        // Opt-in only: a fresh service never fakes focus.
        XCTAssertFalse(service.staysActiveInBackgroundEffective)
        XCTAssertNil(service.stayActiveInBackground)
    }

    func testStayActiveEffectiveMaterialisesStoredValue() {
        let on = ServiceInstance(label: "X", url: "https://x.test", stayActiveInBackground: true)
        XCTAssertTrue(on.staysActiveInBackgroundEffective)
        let off = ServiceInstance(label: "Y", url: "https://y.test", stayActiveInBackground: false)
        XCTAssertFalse(off.staysActiveInBackgroundEffective)
    }

    func testFocusOverrideScriptFakesFocusAndSwallowsBlur() {
        let script = UserScriptManager.makeFocusOverrideScript()
        // hasFocus() must report true so a presence check reads active. It's
        // installed by redefining the property, so the name is a quoted literal.
        XCTAssertTrue(script.contains("'hasFocus'"))
        XCTAssertTrue(script.contains("return true"))
        // Blur is swallowed on both window and document, capture phase, so the
        // page's own idle timer never starts.
        XCTAssertTrue(script.contains("stopImmediatePropagation"))
        XCTAssertTrue(script.contains("window.addEventListener('blur'"))
        XCTAssertTrue(script.contains("document.addEventListener('blur'"))
        // Only the top-level window/document blur is swallowed — a form field's
        // own blur (which captures through the same listener) must still reach
        // the page, or dropdowns and draft-saving break.
        XCTAssertTrue(script.contains("e.target === window"))
        XCTAssertTrue(script.contains("e.target === document"))
    }

    func testTeamsIsPresenceSensitiveInCatalog() {
        let catalog = ServiceCatalog.shared
        // Teams broadcasts a status that goes away on blur, so it carries the flag
        // that drives the add-time "always appear active" offer.
        XCTAssertEqual(catalog.entry(for: "teams")?.presenceSensitive, true)
        // A service with no presence status must not carry it (nil, not false).
        XCTAssertNil(catalog.entry(for: "gmail")?.presenceSensitive)
    }

    func testCatalogEntryDecodesWithoutPresenceKey() {
        // Entries predating the key must still decode, with presenceSensitive nil.
        let json = """
        [{"id":"x","name":"X","url":"https://x.test","icon":"x","category":"Other","badgeJS":null,"userAgent":null,"description":"d"}]
        """.data(using: .utf8)!
        let entries = try! JSONDecoder().decode([ServiceCatalogEntry].self, from: json)
        XCTAssertNil(entries[0].presenceSensitive)
    }

    // MARK: - Zoom resolution

    @MainActor
    func testEffectiveZoomPrefersPerServiceThenGlobalDefault() {
        // An explicit per-service zoom wins over the global default.
        XCTAssertEqual(AppState.effectiveZoom(pageZoom: 1.25, defaultZoom: 0.9), 1.25)
        // With no per-service zoom, the global default applies.
        XCTAssertEqual(AppState.effectiveZoom(pageZoom: nil, defaultZoom: 0.9), 0.9)
        XCTAssertEqual(AppState.effectiveZoom(pageZoom: nil, defaultZoom: 1.0), 1.0)
    }

    func testAppPreferencesDefaultZoomEffectiveFallsBackToOne() {
        XCTAssertEqual(AppPreferences().defaultZoomEffective, 1.0)
        XCTAssertEqual(AppPreferences(defaultZoom: 0.8).defaultZoomEffective, 0.8)
    }

    func testGoogleFaviconFallbackIsOffUnlessOptedIn() {
        // A legacy row (nil) must resolve to off: the fallback discloses the
        // service hostname to a third party, so an upgrade shouldn't start
        // doing that without the user asking.
        XCTAssertFalse(AppPreferences().googleFaviconFallbackEnabledEffective)
        XCTAssertTrue(AppPreferences(googleFaviconFallbackEnabled: true)
            .googleFaviconFallbackEnabledEffective)
        XCTAssertFalse(AppPreferences(googleFaviconFallbackEnabled: false)
            .googleFaviconFallbackEnabledEffective)
    }

    func testAutoHibernateDefaultsToOffAndTenMinutes() {
        // Off on a legacy row — an upgrade must not start hibernating services
        // without the user opting in.
        XCTAssertFalse(AppPreferences().autoHibernateIdleEnabledEffective)
        XCTAssertTrue(AppPreferences(autoHibernateIdleEnabled: true)
            .autoHibernateIdleEnabledEffective)
        XCTAssertEqual(AppPreferences().autoHibernateIdleMinutesEffective, 10)
    }

    func testAutoHibernateMinutesClampToSaneRange() {
        // A stored value outside 1...120 is clamped rather than trusted, so a
        // corrupt or hostile row can't set a zero/negative sweep interval.
        XCTAssertEqual(AppPreferences(autoHibernateIdleMinutes: 0).autoHibernateIdleMinutesEffective, 1)
        XCTAssertEqual(AppPreferences(autoHibernateIdleMinutes: -5).autoHibernateIdleMinutesEffective, 1)
        XCTAssertEqual(AppPreferences(autoHibernateIdleMinutes: 5).autoHibernateIdleMinutesEffective, 5)
        XCTAssertEqual(AppPreferences(autoHibernateIdleMinutes: 9999).autoHibernateIdleMinutesEffective, 120)
    }

    func testMessagingServicesAreNotificationCriticalInCatalog() {
        // The auto-hibernation exemption keys off the catalog category, so guard
        // that the messaging apps the user relies on carry it and a heavy
        // non-chat service does not.
        let catalog = ServiceCatalog.shared
        for id in ["slack", "teams", "whatsapp", "discord"] {
            XCTAssertEqual(catalog.entry(for: id)?.category, "Messaging",
                           "\(id) must stay in the Messaging category")
        }
        XCTAssertNotEqual(catalog.entry(for: "spotify")?.category, "Messaging")
    }

    // MARK: - Per-service hibernation policy

    func testHibernationPolicyMigratesLegacyKeepLoaded() {
        // A pre-existing row has no raw policy, only the legacy neverHibernate
        // flag — it must keep behaving as "Keep Loaded" (.never), and an ordinary
        // legacy row must default to following the global setting.
        let kept = ServiceInstance(label: "K", url: "https://k.example", neverHibernate: true)
        XCTAssertEqual(kept.hibernationPolicyEffective, .never)

        let ordinary = ServiceInstance(label: "O", url: "https://o.example", neverHibernate: false)
        XCTAssertEqual(ordinary.hibernationPolicyEffective, .followGlobal)
    }

    func testHibernationPolicyRawWinsOverLegacyFlag() {
        // Once a raw policy is stored it is authoritative, even if the legacy flag
        // disagrees (as it does for .never, which we keep synced to true).
        let immediate = ServiceInstance(
            label: "I", url: "https://i.example",
            neverHibernate: true, hibernationPolicyRaw: HibernationPolicy.immediate.rawValue)
        XCTAssertEqual(immediate.hibernationPolicyEffective, .immediate)

        let after = ServiceInstance(
            label: "A", url: "https://a.example",
            hibernationPolicyRaw: HibernationPolicy.after.rawValue)
        XCTAssertEqual(after.hibernationPolicyEffective, .after)
    }

    func testHibernationPolicyUnknownRawFallsBackToFollowGlobal() {
        // A corrupt or future-written raw value must not crash or silently pin an
        // unexpected behavior — it falls back to following the global setting.
        let svc = ServiceInstance(
            label: "X", url: "https://x.example",
            hibernationPolicyRaw: "nonsense")
        XCTAssertEqual(svc.hibernationPolicyEffective, .followGlobal)
    }

    func testHibernateAfterMinutesClampToSaneRange() {
        // Same guard as the global interval: an out-of-range stored value is
        // clamped, and an unset one defaults to ten minutes.
        XCTAssertEqual(ServiceInstance(label: "S", url: "https://s.example").hibernateAfterMinutesEffective, 10)
        XCTAssertEqual(ServiceInstance(label: "S", url: "https://s.example", hibernateAfterMinutes: 0).hibernateAfterMinutesEffective, 1)
        XCTAssertEqual(ServiceInstance(label: "S", url: "https://s.example", hibernateAfterMinutes: -5).hibernateAfterMinutesEffective, 1)
        XCTAssertEqual(ServiceInstance(label: "S", url: "https://s.example", hibernateAfterMinutes: 45).hibernateAfterMinutesEffective, 45)
        XCTAssertEqual(ServiceInstance(label: "S", url: "https://s.example", hibernateAfterMinutes: 9999).hibernateAfterMinutesEffective, 120)
    }

    func testIsNotificationCriticalByCatalogCategory() {
        // The edit sheet caption and the sweep exemption both read this, so a chat
        // app must report true, a heavy non-chat catalog app false, and a custom
        // (non-catalog) service false — those must use .never instead.
        XCTAssertTrue(ServiceInstance(label: "Slack", url: "https://slack.example", catalogEntryID: "slack").isNotificationCritical)
        XCTAssertFalse(ServiceInstance(label: "Gmail", url: "https://gmail.example", catalogEntryID: "gmail").isNotificationCritical)
        XCTAssertFalse(ServiceInstance(label: "Custom", url: "https://custom.example").isNotificationCritical)
    }

    func testHibernationResolverThresholdPerPolicy() {
        // .never never fires, regardless of the global toggle.
        XCTAssertNil(HibernationResolver.idleThreshold(
            policy: .never, globalEnabled: true, globalIdleMinutes: 30, afterMinutes: 10))
        XCTAssertNil(HibernationResolver.idleThreshold(
            policy: .never, globalEnabled: false, globalIdleMinutes: 30, afterMinutes: 10))

        // .followGlobal uses the global interval only while the global toggle is
        // on; with it off the service must not hibernate on the sweep at all.
        XCTAssertEqual(HibernationResolver.idleThreshold(
            policy: .followGlobal, globalEnabled: true, globalIdleMinutes: 30, afterMinutes: 10), 1800)
        XCTAssertNil(HibernationResolver.idleThreshold(
            policy: .followGlobal, globalEnabled: false, globalIdleMinutes: 30, afterMinutes: 10))

        // .after uses the service's own minutes, independent of the global toggle.
        XCTAssertEqual(HibernationResolver.idleThreshold(
            policy: .after, globalEnabled: false, globalIdleMinutes: 30, afterMinutes: 5), 300)
        XCTAssertEqual(HibernationResolver.idleThreshold(
            policy: .after, globalEnabled: true, globalIdleMinutes: 30, afterMinutes: 45), 2700)

        // .immediate uses the short backstop, whether or not the global toggle is on.
        XCTAssertEqual(HibernationResolver.idleThreshold(
            policy: .immediate, globalEnabled: false, globalIdleMinutes: 30, afterMinutes: 10),
            HibernationResolver.immediateBackstopSeconds)
        XCTAssertEqual(HibernationResolver.idleThreshold(
            policy: .immediate, globalEnabled: true, globalIdleMinutes: 30, afterMinutes: 10),
            HibernationResolver.immediateBackstopSeconds)
    }

    // MARK: - Scheduled DND (quiet hours)

    @MainActor
    func testQuietHoursSameDayWindow() {
        // 09:00–17:00.
        let start = 9 * 60, end = 17 * 60
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: 10 * 60, start: start, end: end))
        XCTAssertFalse(AppState.isWithinQuietHours(nowMinutes: 8 * 60, start: start, end: end))
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: end - 1, start: start, end: end))
        XCTAssertFalse(AppState.isWithinQuietHours(nowMinutes: end, start: start, end: end), "end is exclusive")
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: start, start: start, end: end), "start is inclusive")
    }

    @MainActor
    func testQuietHoursWrapsMidnight() {
        // 22:00–07:00.
        let start = 22 * 60, end = 7 * 60
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: 23 * 60, start: start, end: end))
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: 5 * 60, start: start, end: end))
        XCTAssertFalse(AppState.isWithinQuietHours(nowMinutes: end, start: start, end: end), "end is exclusive")
        XCTAssertTrue(AppState.isWithinQuietHours(nowMinutes: end - 1, start: start, end: end))
        XCTAssertFalse(AppState.isWithinQuietHours(nowMinutes: 20 * 60, start: start, end: end))
    }

    @MainActor
    func testQuietHoursZeroLengthWindowIsNeverActive() {
        XCTAssertFalse(AppState.isWithinQuietHours(nowMinutes: 12 * 60, start: 9 * 60, end: 9 * 60))
    }

    // MARK: - Dark mode

    func testForceDarkModeDefaultsOff() {
        XCTAssertFalse(ServiceInstance(label: "X", url: "https://x.test").isForceDarkModeEnabled)
        XCTAssertTrue(ServiceInstance(label: "X", url: "https://x.test", forceDarkMode: true).isForceDarkModeEnabled)
        XCTAssertFalse(ServiceInstance(label: "X", url: "https://x.test", forceDarkMode: false).isForceDarkModeEnabled)
    }

    // MARK: - Badge sweep sign-in walls (AuthWallResolver)

    func testAuthWallResolverFlagsOffHostFetchWithNoCount() {
        // A session needing interactive sign-in gets redirected to the identity
        // provider and comes back empty. Retrying can't fix it — a transient web
        // view can't sign anyone in — but it does make the provider push another
        // approval request at the user, every sweep.
        XCTAssertTrue(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "outlook.cloud.microsoft",
            landedURL: URL(string: "https://login.microsoftonline.com/common/oauth2/authorize"),
            badge: 0))
        // A company's own sign-in page, known by its address alone.
        XCTAssertTrue(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "mail.example.com",
            landedURL: URL(string: "https://sso.example.org/login?next=/"),
            badge: 0))
    }

    func testAuthWallResolverLeavesHealthyFetchesAlone() {
        // Same host, no count: an authenticated inbox that is simply empty.
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "outlook.cloud.microsoft",
            landedURL: URL(string: "https://outlook.cloud.microsoft/mail/"),
            badge: 0))
        // Redirected but still produced a count, so the session is fine.
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "outlook.cloud.microsoft",
            landedURL: URL(string: "https://login.microsoftonline.com/common/oauth2/authorize"),
            badge: 3))
        // A site that moved, at inbox zero, is not a sign-in wall.
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "www.threads.net",
            landedURL: URL(string: "https://www.threads.com/"),
            badge: 0))
    }

    func testAuthWallResolverTreatsMissingHostAsUnknown() {
        // A load that never resolved a host tells us nothing, and parking on a
        // guess would stop that badge updating until the user opens the service.
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: "outlook.cloud.microsoft", landedURL: nil, badge: 0))
        XCTAssertFalse(AuthWallResolver.looksLikeSignInWall(
            requestedHost: nil, landedURL: URL(string: "https://login.microsoftonline.com/"), badge: 0))
    }

    // MARK: - Reloading the opener after a popup closes

    func testUserClosingALinkPopupLeavesTheServiceAlone() {
        // The regression this guards: glance at a link opened from a chat
        // service, close the window, and the service used to reload underneath
        // you — losing scroll position and anything typed but not sent.
        XCTAssertFalse(WebViewCoordinator.shouldReloadOpener(
            selfClosed: false, openedAtAuthHost: false))
    }

    func testSelfClosingPopupReloadsTheService() {
        // An OAuth popup finishes by calling window.close(). This is what
        // carries sign-in through providers we don't list by name — a company's
        // own Okta or Keycloak.
        XCTAssertTrue(WebViewCoordinator.shouldReloadOpener(
            selfClosed: true, openedAtAuthHost: false))
    }

    func testHandClosedSignInStillReloadsTheService() {
        // A service asking the user to sign in again opens straight at its
        // provider, so the opening URL is the gateway. Some providers leave the
        // last click to the user, and that flow must still reload.
        XCTAssertTrue(WebViewCoordinator.shouldReloadOpener(
            selfClosed: false, openedAtAuthHost: true))
    }

    func testLinkThatMerelyRedirectsThroughSSOLeavesTheServiceAlone() {
        // Measured on a real machine: opening an Azure portal link from Teams
        // starts at portal.azure.com and redirects through
        // login.microsoftonline.com for SSO. Judging by the navigation chain
        // counted that as a sign-in and reloaded Teams on close. Only the
        // opening URL is consulted, so a link like this stays a link.
        XCTAssertFalse(WebViewCoordinator.isAuthHost("portal.azure.com"))
        XCTAssertFalse(WebViewCoordinator.shouldReloadOpener(
            selfClosed: false, openedAtAuthHost: false))
    }

    func testDeferredReloadIsDroppedWhenTheServiceMovedOnItsOwn() {
        // Figma's sign-in page finishes Google sign-in itself after the popup
        // closes: it reads a cookie the popup wrote, posts the token, and goes
        // to the files page. A reload in the middle of that left it on the
        // sign-in form, so a page that has moved is left alone.
        let login = URL(string: "https://www.figma.com/login")!
        let files = URL(string: "https://www.figma.com/files/recents-and-sharing")!
        XCTAssertFalse(WebViewCoordinator.shouldRunDeferredOpenerReload(
            urlAtClose: login, urlNow: files, isLoading: false))
        // Still on its way somewhere: not ours to interrupt either.
        XCTAssertFalse(WebViewCoordinator.shouldRunDeferredOpenerReload(
            urlAtClose: login, urlNow: login, isLoading: true))
    }

    func testDeferredReloadRunsWhenTheServiceStayedPut() {
        // A service that only notices the new session on a fresh load still
        // gets its reload, a few seconds later.
        let login = URL(string: "https://www.figma.com/login")!
        XCTAssertTrue(WebViewCoordinator.shouldRunDeferredOpenerReload(
            urlAtClose: login, urlNow: login, isLoading: false))
        // An opener that never committed a page falls back to the service URL.
        XCTAssertTrue(WebViewCoordinator.shouldRunDeferredOpenerReload(
            urlAtClose: nil, urlNow: nil, isLoading: false))
    }

    /// Signed-out Trello's "Log in" is a plain link to id.atlassian.com with a
    /// `continue` back to trello.com. Routed out as a link that leaves the
    /// service, the sign-in went to the browser and Trello could never sign in.
    func testTrelloLogInStaysInTheService() throws {
        let login = try XCTUnwrap(URL(string: "https://id.atlassian.com/login?application=trello--direct-signup&continue=https%3A%2F%2Ftrello.com%2Fauth%2Fatlassian%2Fcallback"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(login, currentHost: "trello.com"))
        XCTAssertTrue(WebViewCoordinator.isAuthHost("id.atlassian.com"))
        // Jira and Confluence sign in through the same page.
        let jira = try XCTUnwrap(URL(string: "https://id.atlassian.com/login?continue=https%3A%2F%2Facme.atlassian.net%2Fjira"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(jira, currentHost: "acme.atlassian.net"))
        // Atlassian's marketing site is not a gateway.
        XCTAssertFalse(WebViewCoordinator.isAuthHost("www.atlassian.com"))
    }

    /// A dragged space takes the slot of the one under the pointer, in either
    /// direction. The old drop-to-place version never ran on a drag downward.
    func testLiveReorderMovesTheDraggedSpaceIntoTheSlotUnderThePointer() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(LiveReorder.moving(a, over: c, in: [a, b, c]), [b, c, a], "down past two")
        XCTAssertEqual(LiveReorder.moving(a, over: b, in: [a, b, c]), [b, a, c], "down one")
        XCTAssertEqual(LiveReorder.moving(c, over: a, in: [a, b, c]), [c, a, b], "up past two")
        XCTAssertEqual(LiveReorder.moving(b, over: a, in: [a, b, c]), [b, a, c], "up one")
        XCTAssertNil(LiveReorder.moving(a, over: a, in: [a, b, c]), "over itself")
        XCTAssertNil(LiveReorder.moving(UUID(), over: a, in: [a, b, c]), "not in the list")
        // Crossing back undoes the move, so the order follows the pointer.
        let there = LiveReorder.moving(a, over: b, in: [a, b, c])!
        XCTAssertEqual(LiveReorder.moving(a, over: b, in: there), [a, b, c])
    }

    /// The focus ring shows once the keyboard is used and goes on a click, so
    /// the ring SwiftUI puts on the first rail row at launch stays hidden.
    func testFocusMarksFollowTheLastInput() {
        XCTAssertEqual(FocusVisibility.visibility(after: .keyDown), true)
        XCTAssertEqual(FocusVisibility.visibility(after: .keyDown, modifiers: .option), true, "Option-arrow reorders")
        XCTAssertNil(FocusVisibility.visibility(after: .keyDown, modifiers: .command), "a shortcut is not moving around")
        XCTAssertNil(FocusVisibility.visibility(after: .keyDown, modifiers: [.control, .shift]))
        XCTAssertEqual(FocusVisibility.visibility(after: .leftMouseDown), false)
        XCTAssertEqual(FocusVisibility.visibility(after: .rightMouseDown), false)
        XCTAssertNil(FocusVisibility.visibility(after: .mouseMoved))
    }

    /// Nested corners follow each other: a rail row's radius is the card's
    /// less the padding between them.
    func testRailRowCornersNestInsideTheCard() {
        XCTAssertEqual(ChorusCard.cornerRadius - ChorusCard.railPadding, ChorusRadius.control)
        XCTAssertEqual(ServiceRowView.compactRailCellWidth, ServiceRowView.railCardWidth(showsName: false) - 2 * ChorusCard.railPadding)
        // At every width the rail can be dragged to, a row fills the column
        // less the padding each side, and never gets too narrow for an icon,
        // a name and a count.
        for rail in stride(from: RailWidth.minNamed, through: RailWidth.maxNamed, by: 10) {
            let row = ServiceRowView.rowWidth(forRail: rail)
            XCTAssertEqual(row, rail - ChorusCard.gutter - 2 * ChorusCard.railPadding)
            XCTAssertGreaterThanOrEqual(row, 130)
        }
    }

    /// VoiceOver hears what the pulse shows.
    func testSpokenLabelSaysACountIsNew() {
        let plain = ServiceAccessibility.label(name: "Slack", badgeCount: 3, isHibernated: false, isMuted: false)
        let fresh = ServiceAccessibility.label(name: "Slack", badgeCount: 3, isHibernated: false, isMuted: false, needsAttention: true)
        XCTAssertEqual(plain, "Slack, 3 unread")
        XCTAssertEqual(fresh, "Slack, 3 unread, new since you last looked")
        XCTAssertEqual(ServiceAccessibility.label(name: "Slack", badgeCount: 0, isHibernated: false, isMuted: false, needsAttention: true), "Slack")
    }

    /// A member of a named group says the group's name last.
    func testSpokenLabelEndsWithANamedGroup() {
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Gmail", badgeCount: 0, isHibernated: false, isMuted: false, group: .named("Google")),
            "Gmail, in Google"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Gmail", badgeCount: 3, isHibernated: false, isMuted: true, group: .named("Google")),
            "Gmail, 3 unread, muted, in Google"
        )
    }

    /// A member of a group with no name says which services share its box.
    func testSpokenLabelEndsWithTheOtherMembersOfAnUnnamedGroup() {
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Gmail", badgeCount: 0, isHibernated: false, isMuted: false, group: .unnamed(others: ["Calendar", "Drive"])),
            "Gmail, in a group with Calendar and Drive"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Gmail", badgeCount: 0, isHibernated: false, isMuted: false, group: .unnamed(others: ["Calendar"])),
            "Gmail, in a group with Calendar"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Gmail", badgeCount: 0, isHibernated: false, isMuted: false, group: .unnamed(others: ["Calendar", "Drive", "Docs"])),
            "Gmail, in a group with Calendar, Drive and Docs"
        )
        XCTAssertEqual(ServiceAccessibility.label(name: "Gmail", badgeCount: 0, isHibernated: false, isMuted: false, group: nil), "Gmail")
    }

    /// A group's box is one container to VoiceOver: named by the group's name,
    /// or by its services when it has none.
    func testGroupBoxSpokenName() {
        XCTAssertEqual(ServiceAccessibility.groupLabel(name: "Google", members: ["Gmail", "Drive"]), "Google")
        XCTAssertEqual(ServiceAccessibility.groupLabel(name: nil, members: ["Gmail", "Drive"]), "Group: Gmail and Drive")
        XCTAssertEqual(ServiceAccessibility.groupLabel(name: nil, members: ["Gmail", "Drive", "Docs"]), "Group: Gmail, Drive and Docs")
    }

    /// The rail draws a link in a group only while that group exists in the
    /// link's own space, and a blank name is no name.
    func testRailGroupLookupIgnoresMissingAndForeignGroups() {
        let space = UUID(), other = UUID()
        let named = UUID(), blank = UUID(), foreign = UUID(), missing = UUID()
        let lookup = RailGroupLookup(
            entries: [
                (id: named, spaceID: space, name: " Google "),
                (id: blank, spaceID: space, name: "  "),
                (id: foreign, spaceID: other, name: "Elsewhere"),
            ],
            spaceID: space
        )
        XCTAssertEqual(lookup.group(of: named), named)
        XCTAssertEqual(lookup.group(of: blank), blank)
        XCTAssertNil(lookup.group(of: foreign))
        XCTAssertNil(lookup.group(of: missing))
        XCTAssertNil(lookup.group(of: nil))
        XCTAssertEqual(lookup.name(of: named), "Google")
        XCTAssertNil(lookup.name(of: blank))
        XCTAssertNil(lookup.name(of: foreign))
    }

    /// Dragging the rail's edge switches names once the drag has gone far
    /// enough, either way, and back again if it returns within the drag.
    func testRailEdgeDragSwitchesNamesPastTheThreshold() {
        let t = RailWidthHandle.threshold
        XCTAssertFalse(RailWidthHandle.showsNames(startingFrom: false, dragged: t - 1))
        XCTAssertTrue(RailWidthHandle.showsNames(startingFrom: false, dragged: t + 1))
        XCTAssertTrue(RailWidthHandle.showsNames(startingFrom: true, dragged: -(t - 1)))
        XCTAssertFalse(RailWidthHandle.showsNames(startingFrom: true, dragged: -(t + 1)))
        // Dragging the wrong way does nothing.
        XCTAssertFalse(RailWidthHandle.showsNames(startingFrom: false, dragged: -200))
        XCTAssertTrue(RailWidthHandle.showsNames(startingFrom: true, dragged: 200))
    }

    /// The rail's width follows a drag between its narrowest and widest named
    /// widths, shrinks to its icons past the collapse point, and comes back
    /// out past the expand point.
    func testRailWidthFollowsTheDragAndCollapsesToIcons() {
        XCTAssertEqual(RailWidth.defaultNamed, ServiceRowView.railWidth)
        // A dead zone between the two thresholds, so the rail cannot flip
        // back and forth as the pointer wavers.
        XCTAssertLessThan(RailWidth.collapseBelow, RailWidth.expandAbove)
        XCTAssertLessThan(RailWidth.expandAbove, RailWidth.minNamed)
        XCTAssertGreaterThan(RailWidth.collapseBelow, ServiceRowView.compactRailWidth)

        let within = RailWidth.resolve(proposed: 190, namesOn: true)
        XCTAssertTrue(within.namesOn); XCTAssertEqual(within.namedWidth, 190)
        let pinnedLow = RailWidth.resolve(proposed: 130, namesOn: true)
        XCTAssertTrue(pinnedLow.namesOn); XCTAssertEqual(pinnedLow.namedWidth, RailWidth.minNamed)
        XCTAssertEqual(RailWidth.resolve(proposed: 500, namesOn: true).namedWidth, RailWidth.maxNamed)

        // Inside the dead zone nothing changes, whichever state it is in.
        let middle = (RailWidth.collapseBelow + RailWidth.expandAbove) / 2
        XCTAssertTrue(RailWidth.resolve(proposed: middle, namesOn: true).namesOn)
        XCTAssertFalse(RailWidth.resolve(proposed: middle, namesOn: false).namesOn)
        // Past either threshold, it changes.
        XCTAssertFalse(RailWidth.resolve(proposed: RailWidth.collapseBelow - 1, namesOn: true).namesOn)
        let out = RailWidth.resolve(proposed: RailWidth.expandAbove + 1, namesOn: false)
        XCTAssertTrue(out.namesOn); XCTAssertEqual(out.namedWidth, RailWidth.minNamed)
    }

    /// A count that goes up while you are elsewhere waits to be seen; opening
    /// the service, or the count reaching zero, lets it go. For the first
    /// minute every count is taken as it stands, so nothing pulses at launch;
    /// after that a first message on a service that had reported nothing
    /// pulses too.
    @MainActor
    func testACountThatGoesUpElsewhereWaitsUntilTheServiceIsOpened() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let badges = BadgeManager(now: { clock })
        let away = UUID(), here = UUID(), quiet = UUID()
        badges.activeServiceID = here

        // Launch: reports, a slow page's 0 then its real count, all settle.
        badges.updateBadge(for: away, count: 2, isMuted: false)
        badges.updateBadge(for: here, count: 1, isMuted: false)
        badges.updateBadge(for: quiet, count: 0, isMuted: false)
        badges.updateBadge(for: quiet, count: 3, isMuted: false)
        XCTAssertFalse(badges.needsAttention(anyOf: [away, here, quiet]), "nothing pulses while the counts settle")

        clock += BadgeManager.settlingTime + 1
        badges.updateBadge(for: away, count: 3, isMuted: false)
        XCTAssertTrue(badges.needsAttention(away))
        badges.updateBadge(for: here, count: 3, isMuted: false)
        XCTAssertFalse(badges.needsAttention(here), "on screen, it only flashes")
        XCTAssertTrue(badges.needsAttention(anyOf: [here, away]))

        // A service that had reported nothing (hibernated at inbox zero) gets
        // its first message: that is new mail.
        let fresh = UUID()
        badges.updateBadge(for: fresh, count: 1, isMuted: false)
        XCTAssertTrue(badges.needsAttention(fresh))

        // Going down does not ask for attention; zero lets it go.
        badges.updateBadge(for: away, count: 1, isMuted: false)
        XCTAssertTrue(badges.needsAttention(away))
        badges.updateBadge(for: away, count: 0, isMuted: false)
        XCTAssertFalse(badges.needsAttention(away))

        // Opening it lets it go.
        badges.updateBadge(for: away, count: 4, isMuted: false)
        XCTAssertTrue(badges.needsAttention(away))
        badges.activeServiceID = away
        XCTAssertFalse(badges.needsAttention(away))

        // A rise while muted does not pulse, and unmuting does not start one.
        let muted = UUID()
        badges.updateBadge(for: muted, count: 5, isMuted: true)
        badges.updateBadge(for: muted, count: 6, isMuted: true)
        badges.updateMask(for: muted, isMuted: false, showBadge: true)
        XCTAssertFalse(badges.needsAttention(muted))
        XCTAssertEqual(badges.badgeCount(for: muted), 6, "unmuting shows the count it kept")

        // A mask change never writes a count, so one that arrives later is
        // still read against nothing, not against a made-up 0.
        let unseen = UUID()
        badges.updateMask(for: unseen, isMuted: false, showBadge: true)
        XCTAssertEqual(badges.rawCount(for: unseen), 0)
        XCTAssertFalse(badges.needsAttention(unseen))

        // And a deleted one forgets it.
        badges.activeServiceID = here
        badges.updateBadge(for: away, count: 5, isMuted: false)
        XCTAssertTrue(badges.needsAttention(away))
        badges.removeBadge(for: away)
        XCTAssertFalse(badges.needsAttention(away))
    }

    /// The web card's corner follows a page's scroll bar: an 11 point thumb
    /// (a 5.5 point round end) 3 points in from the edge.
    func testWebCardCornerFollowsTheScrollBar() {
        // Measured: an 11 point thumb, so a 5.5 point round end, 3 points in.
        let thumbWidth: CGFloat = 11, inset: CGFloat = 3
        XCTAssertEqual(ChorusCard.webCornerRadius, (thumbWidth / 2 + inset).rounded(.down))
        // The rail cards keep their larger corner so their rows still nest.
        XCTAssertNotEqual(ChorusCard.cornerRadius, ChorusCard.webCornerRadius)
    }

    /// Pause Audio has to hold on a service in the background. Measured on
    /// YouTube: a plain pause lasted until the ad ended, then the video played
    /// again with nobody looking. The service on screen keeps a plain pause so
    /// its own play button still works.
    func testPauseAudioSuspendsOnlyInTheBackground() {
        XCTAssertTrue(WebViewPool.suspendsMediaOnPause(isActive: false))
        XCTAssertFalse(WebViewPool.suspendsMediaOnPause(isActive: true))
    }

    /// Sign-in pages found by loading every catalog service signed out, and the
    /// company sign-in providers whose tenants each get a subdomain. A
    /// provider's own site (marketing, docs) is not a sign-in page.
    func testMoreSignInPagesAreRecognised() {
        for host in [
            "accounts.zohocloud.ca", "accounts.zoho.eu", "accounts.zoho.com.au", "accounts.zoho.in",
            "id.superhuman.com", "auth.openai.com", "login.microsoftonline.us",
            "acme.okta.com", "acme.okta-emea.com", "acme.oktapreview.com",
            "acme.us.auth0.com", "acme.onelogin.com", "api-1a2b3c.duosecurity.com",
            "contoso.b2clogin.com", "contoso.ciamlogin.com", "team.cloudflareaccess.com",
            "d-1234567890.awsapps.com", "sso.jumpcloud.com", "auth.pingone.eu",
        ] {
            XCTAssertTrue(WebViewCoordinator.isAuthHost(host), host)
        }
        for host in ["www.okta.com", "okta.com", "developer.okta.com", "www.onelogin.com", "auth0.com", "www.zoho.com", "openai.com"] {
            XCTAssertFalse(WebViewCoordinator.isAuthHost(host), host)
        }
    }

    /// A sign-in page on a host Chorus doesn't list still stays when it says it
    /// will come back to this service, which is what a sign-in round trip is.
    func testSignInThatReturnsToTheServiceStays() throws {
        let sso = try XCTUnwrap(URL(string: "https://idp.example.org/sso/start?return_to=https%3A%2F%2Fwww.notion.so%2Flogin%2Fcallback"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(sso, currentHost: "www.notion.so"))
        let redirect = try XCTUnwrap(URL(string: "https://auth.example.org/oauth/authorize?client_id=x&redirect_uri=https%3A%2F%2Fapp.linear.app%2Fauth"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(redirect, currentHost: "linear.app"))
    }

    /// Ordinary links still leave, and so does a sign-in page for somewhere
    /// else: a GitHub login link in a Slack message is not Slack's sign-in.
    func testOtherLinksStillLeaveTheService() throws {
        let article = try XCTUnwrap(URL(string: "https://github.com/nicojan/Chorus"))
        XCTAssertTrue(WebViewCoordinator.routesClickedLinkOut(article, currentHost: "trello.com"))
        let otherLogin = try XCTUnwrap(URL(string: "https://github.com/login?return_to=%2Fsettings"))
        XCTAssertTrue(WebViewCoordinator.routesClickedLinkOut(otherLogin, currentHost: "app.slack.com"))
        let elsewhere = try XCTUnwrap(URL(string: "https://idp.example.org/login?continue=https%3A%2F%2Fevil.example.net%2F"))
        XCTAssertTrue(WebViewCoordinator.routesClickedLinkOut(elsewhere, currentHost: "trello.com"))
        // Same service, and gateways, stay as before.
        let board = try XCTUnwrap(URL(string: "https://trello.com/b/abc/board"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(board, currentHost: "trello.com"))
        let google = try XCTUnwrap(URL(string: "https://accounts.google.com/ServiceLogin"))
        XCTAssertFalse(WebViewCoordinator.routesClickedLinkOut(google, currentHost: "mail.google.com"))
    }

    // MARK: - Setup export and import

    /// Every stored service field is either carried by the setup file or left
    /// out on purpose. A field added later that is neither fails here, which is
    /// the reminder to decide.
    func testSetupArchiveAccountsForEveryStoredServiceField() throws {
        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let entity = try XCTUnwrap(schema.entities.first { $0.name == "ServiceInstance" })
        let stored = Set(entity.attributes.map(\.name))
        let exported = Set(SetupArchive.ServiceRecord.CodingKeys.allCases.map(\.rawValue))
        XCTAssertTrue(exported.isDisjoint(with: SetupArchive.excludedServiceFields))
        XCTAssertEqual(exported.union(SetupArchive.excludedServiceFields), stored)
    }

    /// Export from one store, import into another that already has a "Work"
    /// space: Work merges, Personal is new, every service is new with its own
    /// data store, settings survive, and merged services go after what was there.
    @MainActor
    func testSetupRoundTripsIntoAStoreThatAlreadyHasASpace() throws {
        let source = try makeGroupingContainer()
        let src = source.mainContext
        let personal = Space(name: "Personal", emoji: "🏠", sortOrder: 0)
        let work = Space(name: "Work", emoji: "💼", sortOrder: 1, isMuted: true)
        let slack = ServiceInstance(label: "Slack", url: "https://app.slack.com", catalogEntryID: "slack", isMuted: true, customCSS: "body{}", hibernationPolicyRaw: "never")
        let gmail = ServiceInstance(label: "Gmail", url: "https://mail.google.com", catalogEntryID: "gmail")
        [personal, work].forEach(src.insert)
        [slack, gmail].forEach(src.insert)
        try src.save()
        link(gmail, to: personal, sortOrder: 0, in: src)
        link(slack, to: personal, sortOrder: 1, in: src)
        link(slack, to: work, sortOrder: 0, in: src)
        try src.save()

        let data = try SetupArchive.capture(from: src, appVersion: "1.5.22").encoded()
        let archive = try SetupArchive.decode(data)
        XCTAssertEqual(archive.services.count, 2, "a service in two spaces is carried once")

        let target = try makeGroupingContainer()
        let dst = target.mainContext
        let existingWork = Space(name: "Work", emoji: "🧰", sortOrder: 0)
        let jira = ServiceInstance(label: "Jira", url: "https://example.atlassian.net")
        dst.insert(existingWork)
        dst.insert(jira)
        try dst.save()
        link(jira, to: existingWork, sortOrder: 0, in: dst)
        try dst.save()

        let summary = try archive.apply(to: dst)
        XCTAssertEqual(summary, .init(spacesAdded: 1, spacesMerged: 1, servicesAdded: 2))

        let spaces = try dst.fetch(FetchDescriptor<Space>())
        XCTAssertEqual(Set(spaces.map(\.name)), ["Work", "Personal"])
        XCTAssertEqual(spaces.first { $0.name == "Work" }?.emoji, "🧰", "a merged space keeps its own look")

        let links = try dst.fetch(FetchDescriptor<SpaceServiceLink>()).compactMap(\.liveEnds)
        let workMembers = links.filter { $0.space.name == "Work" }.map(\.service.label)
        XCTAssertEqual(Set(workMembers), ["Jira", "Slack"])
        let importedSlackLink = try dst.fetch(FetchDescriptor<SpaceServiceLink>())
            .first { $0.liveEnds?.space.name == "Work" && $0.liveEnds?.service.label == "Slack" }
        XCTAssertEqual(importedSlackLink?.sortOrder, 1, "merged services go after the ones already there")

        let importedSlack = try XCTUnwrap(try dst.fetch(FetchDescriptor<ServiceInstance>()).first { $0.label == "Slack" })
        XCTAssertNotEqual(importedSlack.id, slack.id)
        XCTAssertNotEqual(importedSlack.dataStoreIdentifier, slack.dataStoreIdentifier, "an import never shares a data store")
        XCTAssertEqual(importedSlack.isMuted, true)
        XCTAssertEqual(importedSlack.customCSS, "body{}")
        XCTAssertEqual(importedSlack.hibernationPolicyRaw, "never")
        XCTAssertEqual(links.filter { $0.service.label == "Slack" }.count, 2, "Slack sits in both spaces again")
    }

    /// A setup file is something people send each other, so nothing in it is
    /// trusted: an address that isn't a web page, a login in the address, a
    /// dangling index, a newer format, or a file that isn't a setup at all.
    func testSetupFileIsCheckedBeforeAnythingIsImported() throws {
        func archive(url: String = "https://example.com", member: Int = 0, version: Int = 1, format: String = SetupArchive.format) throws -> Data {
            let service = SetupArchive.ServiceRecord(
                label: "X", url: url, catalogEntryID: nil, customIconData: nil, isMuted: false, showBadge: true,
                neverHibernate: false, userAgent: nil, pageZoom: nil, osNotificationsEnabled: nil, customCSS: nil,
                darkModeRaw: nil, openExternalLinksInApp: nil,
                stayActiveInBackground: nil, hibernationPolicyRaw: nil, hibernateAfterMinutes: nil
            )
            return try SetupArchive(
                format: format, version: version, exportedAt: Date(), appVersion: nil,
                spaces: [.init(name: "S", emoji: "S", sortOrder: 0, isMuted: nil, members: [.init(service: member, sortOrder: 0)])],
                services: [service]
            ).encoded()
        }
        XCTAssertNoThrow(try SetupArchive.decode(archive()))
        for bad in ["javascript:alert(1)", "file:///etc/passwd", "https://user:pass@example.com", "https://"] {
            XCTAssertThrowsError(try SetupArchive.decode(archive(url: bad)), bad)
        }
        XCTAssertThrowsError(try SetupArchive.decode(archive(member: 5)))
        XCTAssertThrowsError(try SetupArchive.decode(archive(version: 99))) { error in
            XCTAssertEqual(error as? SetupArchive.ReadError, .newerVersion(99))
        }
        XCTAssertThrowsError(try SetupArchive.decode(archive(format: "something-else"))) { error in
            XCTAssertEqual(error as? SetupArchive.ReadError, .notASetupFile)
        }
        XCTAssertThrowsError(try SetupArchive.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try SetupArchive.decode(Data(count: SetupArchive.Limit.fileBytes + 1))) { error in
            XCTAssertEqual(error as? SetupArchive.ReadError, .tooLarge)
        }
    }

    /// What a shared file could otherwise smuggle in or leak: a camera grant
    /// for an address of its choosing, a password written into an address, an
    /// absurd zoom, one service listed twice, a service no space shows.
    @MainActor
    func testSetupImportAndExportCloseTheGapsAFileCouldUse() throws {
        let source = try makeGroupingContainer()
        let src = source.mainContext
        let space = Space(name: "Home", emoji: "🏠", sortOrder: 0)
        let nas = ServiceInstance(label: "NAS", url: "https://me:secret@nas.local/ui", pageZoom: 40, cameraPolicyRaw: "allow")
        src.insert(space)
        src.insert(nas)
        try src.save()
        link(nas, to: space, sortOrder: 0, in: src)
        try src.save()

        var archive = try SetupArchive.decode(SetupArchive.capture(from: src, appVersion: nil).encoded())
        XCTAssertEqual(archive.services.first?.url, "https://nas.local/ui", "the login in the address stays behind")

        // A second, unlisted service, and the first one listed twice.
        archive.services.append(archive.services[0])
        archive.spaces[0].members.append(.init(service: 0, sortOrder: 5))
        XCTAssertEqual(archive.listedServiceIndices, [0])
        XCTAssertEqual(archive.hosts, ["nas.local"])

        let target = try makeGroupingContainer()
        let summary = try archive.apply(to: target.mainContext)
        XCTAssertEqual(summary.servicesAdded, 1, "a service no space lists is not created")
        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertNil(imported.cameraPolicyRaw, "an imported service asks for the camera again")
        XCTAssertEqual(imported.pageZoom, 3.0, "zoom is held to what Chorus offers")
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<SpaceServiceLink>()).count, 1, "one link, not two")
    }

    /// A global service has no links, so it must be carried by the file's own
    /// list and come back global, after the globals already here. A service
    /// that is neither listed nor global is still left out.
    @MainActor
    func testSetupRoundTripsGlobalServices() throws {
        let source = try makeGroupingContainer()
        let src = source.mainContext
        let home = Space(name: "Home", emoji: "🏠", sortOrder: 0)
        let gmail = ServiceInstance(label: "Gmail", url: "https://mail.google.com")
        let calendar = ServiceInstance(label: "Calendar", url: "https://calendar.example", isMuted: true)
        let vault = ServiceInstance(label: "Vault", url: "https://vault.example")
        let stray = ServiceInstance(label: "Stray", url: "https://stray.example")
        src.insert(home)
        [gmail, calendar, vault, stray].forEach(src.insert)
        vault.isGlobal = true
        vault.globalSortOrder = 0
        calendar.isGlobal = true
        calendar.globalSortOrder = 1
        try src.save()
        link(gmail, to: home, sortOrder: 0, in: src)
        try src.save()

        let data = try SetupArchive.capture(from: src, appVersion: nil).encoded()
        let archive = try SetupArchive.decode(data)
        XCTAssertEqual(archive.services.count, 3, "the stray service is left out")
        XCTAssertEqual(archive.globalServices?.map { archive.services[$0].label }, ["Vault", "Calendar"])
        XCTAssertEqual(archive.listedServiceIndices.count, 3)

        // A file written before globals existed has no such key and reads fine.
        let oldJSON = try XCTUnwrap(String(data: data, encoding: .utf8))
            .replacingOccurrences(of: "\"globalServices\"", with: "\"someFutureKey\"")
        XCTAssertNil(try SetupArchive.decode(Data(oldJSON.utf8)).globalServices)

        let target = try makeGroupingContainer()
        let dst = target.mainContext
        let existing = ServiceInstance(label: "Existing", url: "https://existing.example")
        dst.insert(existing)
        existing.isGlobal = true
        existing.globalSortOrder = 4
        try dst.save()

        let summary = try archive.apply(to: dst)
        XCTAssertEqual(summary.servicesAdded, 3)

        let globals = RailEdits.globalServices(in: dst)
        XCTAssertEqual(globals.map(\.label), ["Existing", "Vault", "Calendar"])
        XCTAssertEqual(globals.map { $0.globalSortOrder ?? -1 }, [4, 5, 6])
        XCTAssertEqual(globals.last?.isMuted, true, "a global's settings travel")
        let links = try dst.fetch(FetchDescriptor<SpaceServiceLink>()).compactMap(\.liveEnds)
        XCTAssertEqual(links.map(\.service.label), ["Gmail"], "globals get no links")
    }

    /// A file that docks Chorus inside itself is refused, as adding it by hand is.
    @MainActor
    func testSetupArchiveRefusesChorusAsAMacApp() throws {
        let source = try makeGroupingContainer()
        let src = source.mainContext
        let space = Space(name: "Chat", emoji: "💬", sortOrder: 0)
        let chorus = ServiceInstance(label: "Slack", url: NativeApp.serviceURL(forBundleID: "com.nicojan.Chorus"))
        src.insert(space)
        src.insert(chorus)
        try src.save()
        link(chorus, to: space, sortOrder: 0, in: src)
        try src.save()

        let data = try SetupArchive.capture(from: src, appVersion: nil).encoded()
        XCTAssertThrowsError(try SetupArchive.decode(data))
    }

    /// Imported CSS that could load something, and so send page content away,
    /// is dropped; CSS that only restyles the page is kept.
    func testImportedCSSThatCouldReachOutsideThePageIsDropped() {
        XCTAssertEqual(SetupArchive.importableCSS("body { color: red; }"), "body { color: red; }")
        XCTAssertNil(SetupArchive.importableCSS(nil))
        XCTAssertNil(SetupArchive.importableCSS("  \n"))
        for css in [
            #"input[value^="a"] { background: url(https://evil.example/a) }"#,
            #"div { background: URL("https://evil.example") }"#,
            #"@import "https://evil.example/x.css";"#,
            #"div { background: -webkit-image-set("https://evil.example/a.png" 1x) }"#,
            #"div { background: image("https://evil.example/a.png") }"#,
            #"div { background: cross-fade(50% "a.png", "b.png") }"#,
            #"div { background: src("https://evil.example") }"#,
            #"div { background: \75 rl(https://evil.example) }"#,
        ] {
            XCTAssertNil(SetupArchive.importableCSS(css), css)
        }
    }

    /// Icon data from outside is shrunk to a small PNG, and an image too large
    /// to decode safely, or data that isn't an image, is refused.
    func testIconThumbnailShrinksAndRefusesOversizedImages() throws {
        func png(width: Int, height: Int) throws -> Data {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let image = try XCTUnwrap(context.makeImage())
            let rep = NSBitmapImageRep(cgImage: image)
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }

        let shrunk = try XCTUnwrap(IconThumbnail.png(from: png(width: 1024, height: 512)))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: shrunk))
        XCTAssertEqual(rep.pixelsWide, 128)
        XCTAssertEqual(rep.pixelsHigh, 64)

        XCTAssertNil(IconThumbnail.png(from: try png(width: 300, height: 300), maxSourcePixels: 200 * 200),
                     "past the pixel limit, read from the header without decoding")
        XCTAssertNil(IconThumbnail.png(from: Data([1, 2, 3])), "not an image")

        // A favicon.ico holds several sizes, often the smallest first; the
        // largest one is the one to keep.
        let ico = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(ico, "com.microsoft.ico" as CFString, 2, nil))
        for side in [16, 64] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(try png(width: side, height: side) as CFData, nil))
            CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let fromIco = try XCTUnwrap(IconThumbnail.png(from: ico as Data))
        XCTAssertEqual(try XCTUnwrap(NSBitmapImageRep(data: fromIco)).pixelsWide, 64)
    }

    /// A Mac app in a space survives export and import, and is not listed as
    /// a site in the import confirmation.
    @MainActor
    func testSetupArchiveCarriesMacApps() throws {
        let source = try makeGroupingContainer()
        let src = source.mainContext
        let space = Space(name: "Chat", emoji: "💬", sortOrder: 0)
        let line = ServiceInstance(label: "LINE", url: NativeApp.serviceURL(forBundleID: "jp.naver.line.mac"))
        src.insert(space)
        src.insert(line)
        try src.save()
        link(line, to: space, sortOrder: 0, in: src)
        try src.save()

        let archive = try SetupArchive.decode(SetupArchive.capture(from: src, appVersion: nil).encoded())
        XCTAssertEqual(archive.services.map(\.url), ["chorus-app://jp.naver.line.mac"])
        XCTAssertEqual(archive.hosts, [])
        XCTAssertEqual(archive.macApps, ["jp.naver.line.mac"], "the confirmation names Mac apps on their own line")

        let target = try makeGroupingContainer()
        let summary = try archive.apply(to: target.mainContext)
        XCTAssertEqual(summary.servicesAdded, 1)
        let imported = try XCTUnwrap(try target.mainContext.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertEqual(imported.nativeAppBundleID, "jp.naver.line.mac")
    }

    // MARK: - Download list

    @MainActor
    func testDownloadRowFollowsItsDownloadToTheEnd() async throws {
        let center = DownloadCenter()
        let service = UUID()
        center.serviceName = { $0 == service ? "Slack" : nil }
        let progress = Progress(totalUnitCount: 100)
        let id = center.begin(serviceID: service, filename: "report", progress: progress, cancel: {})

        XCTAssertEqual(center.items.first?.serviceName, "Slack")
        XCTAssertTrue(center.hasRunning)

        progress.completedUnitCount = 40
        for _ in 0..<50 where center.items.first?.fraction != 0.4 { await Task.yield() }
        XCTAssertEqual(center.items.first?.fraction, 0.4)

        center.setDestination(URL(fileURLWithPath: "/tmp/report 2.pdf"), for: id)
        XCTAssertEqual(center.items.first?.filename, "report 2.pdf", "the row shows the name the file was saved under")

        center.finish(id)
        XCTAssertEqual(center.items.first?.state, .finished)
        XCTAssertEqual(center.items.first?.fraction, 1)
        XCTAssertFalse(center.hasRunning)
    }

    /// Cancel runs the coordinator's cancel (which does its own cleanup, since
    /// WebKit sends no callback for a cancelled download) and marks the row. A
    /// finish that crosses the Cancel must not flip the row back.
    @MainActor
    func testCancelledDownloadStaysCancelled() {
        let center = DownloadCenter()
        var cancelled = false
        let id = center.begin(serviceID: nil, filename: "big.zip", progress: nil, cancel: { cancelled = true })
        center.cancel(id)
        center.finish(id)
        XCTAssertTrue(cancelled)
        XCTAssertEqual(center.items.first?.state, .cancelled)
    }

    /// Clear takes the ended rows and leaves the running ones. The cap drops
    /// the oldest ended rows and never a running one.
    @MainActor
    func testClearAndTheCapNeverDropARunningDownload() {
        let center = DownloadCenter()
        let running = center.begin(serviceID: nil, filename: "still going", progress: nil, cancel: {})
        for n in 0..<DownloadCenter.maxItems {
            let id = center.begin(serviceID: nil, filename: "file \(n)", progress: nil, cancel: {})
            center.finish(id)
        }
        XCTAssertEqual(center.items.count, DownloadCenter.maxItems)
        XCTAssertTrue(center.items.contains { $0.id == running }, "the running download must survive the cap")

        center.clearFinished()
        XCTAssertEqual(center.items.map(\.id), [running])
    }

    /// A download of unknown size reads 0 in `fractionCompleted`; that must
    /// show as "unknown", not a ring stuck at empty.
    func testUnknownSizeIsNotZeroProgress() {
        XCTAssertNil(DownloadCenter.knownFraction(of: Progress(totalUnitCount: -1)))
        let half = Progress(totalUnitCount: 10)
        half.completedUnitCount = 5
        XCTAssertEqual(DownloadCenter.knownFraction(of: half), 0.5)
    }

    // MARK: - Third-party notices

    /// The GPL list and the libraries ask for their notices to travel with the
    /// app, not only to sit in the repository.
    func testLicenseNoticesShipInTheApp() {
        XCTAssertNotNil(Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"))
        XCTAssertNotNil(Bundle.main.url(forResource: "LICENSE", withExtension: nil))
        for name in ["GPL-3.0", "CC-BY-3.0", "DarkReader-MIT", "Sparkle"] {
            XCTAssertNotNil(
                Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "licenses"),
                "licenses/\(name).txt is missing from the app"
            )
        }
    }

    /// The lists moved into the ChorusEngine package, so they load from its
    /// resource bundle inside the app, not from `Bundle.main`.
    func testBundledListsLoadFromThePackageBundleInsideTheApp() {
        XCTAssertNotNil(ContentBlockerManager.bundledListURL("hagezi-light"))
        XCTAssertNotNil(ContentBlockerManager.bundledListURL("fanboy-annoyance"))
    }

    /// Dark Reader moved into the package too. A missing file here is silent in
    /// the app: `libraryJS` falls back to an empty string and dark theming stops
    /// working. A missing resource bundle is not silent: `Bundle.module` stops
    /// the app, which is why CI also checks a Release build for the bundle.
    func testDarkReaderLibraryLoadsFromThePackageBundleInsideTheApp() {
        XCTAssertFalse(DarkReaderSupport.libraryJS.isEmpty)
    }

    /// `vendor/blocklists` is the source of the GPL list the app ships, so it has
    /// to describe the JSON actually bundled. Regenerating a list by any route
    /// other than `convert_blocklist.sh` would leave the two apart.
    func testBlocklistManifestMatchesTheBundledLists() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let manifestURL = root.appendingPathComponent("vendor/blocklists/manifest.json")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        let lists = try XCTUnwrap(manifest?["lists"] as? [[String: Any]])
        XCTAssertEqual(lists.count, 2)
        for list in lists {
            let name = try XCTUnwrap(list["name"] as? String)
            for (fileKey, hashKey) in [("source_file", "source_sha256"), ("output_file", "output_sha256")] {
                let path = try XCTUnwrap(list[fileKey] as? String)
                let data = try Data(contentsOf: root.appendingPathComponent(path))
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                XCTAssertEqual(digest, list[hashKey] as? String, "\(name): \(path) no longer matches the manifest")
            }
            let bundled = try XCTUnwrap(ContentBlockerManager.bundledListURL(name))
            let bundledDigest = SHA256.hash(data: try Data(contentsOf: bundled)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(bundledDigest, list["output_sha256"] as? String, "\(name): the app ships a different list")
        }
    }

    // MARK: - Service tabs

    private func opensTab(
        _ url: String,
        type: WKNavigationType = .other,
        fromPopup: Bool = false,
        sized: Bool = false,
        opener: String? = "www.canva.com"
    ) -> Bool {
        WebViewCoordinator.opensAsTab(
            navigationType: type,
            openerIsPopup: fromPopup,
            requestedSize: sized,
            targetURL: URL(string: url)!,
            openerHost: opener
        )
    }

    /// The two `window.open` calls Canva made in a live trace on 2026-10-04:
    /// opening a design (unsized) and signing in with Google (580 by 700).
    /// Both start on canva.com; only the design becomes a tab.
    func testCanvaDesignOpensAsTabAndItsSignInKeepsAWindow() {
        XCTAssertTrue(opensTab(
            "https://www.canva.com/design/editor/shell?designId=DAHHbLpPRGI&extension=0buBFQHrn4p3rWlly9FEpQ&mode=edit&ui=eyJEIjp7IlAiOnsiQiI6ZmFsc2V9fX0"
        ))
        let signIn = "https://www.canva.com/oauth/authorize/GOOGLE?origin=CFE&permissions=GET_BASIC_PROFILE&flowMode=WINDOWED"
        XCTAssertFalse(opensTab(signIn, sized: true))
        XCTAssertFalse(opensTab(signIn), "the URL alone marks it a sign-in, size or not")
    }

    func testWindowsThatDoNotBecomeTabs() {
        XCTAssertFalse(opensTab("https://www.canva.com/design/x", sized: true), "a sized window is how sign-in popups ask")
        XCTAssertFalse(opensTab("https://www.canva.com/design/x", fromPopup: true), "a popup's child is a sign-in step")
        XCTAssertFalse(opensTab("https://www.canva.com/design/x", type: .linkActivated), "clicks load in place")
        XCTAssertFalse(opensTab("https://linear.app/x"), "another site")
        XCTAssertFalse(opensTab("https://docs.google.com/d/1", opener: "drive.google.com"), "an umbrella domain matches on the exact host")
        XCTAssertFalse(opensTab("https://accounts.google.com/x", opener: "accounts.google.com"), "a sign-in gateway")
        XCTAssertFalse(opensTab("about:blank"), "nothing to judge yet")
        XCTAssertFalse(opensTab("https://www.canva.com/design/x", opener: nil), "no opener page")
    }

    func testSameSiteSubdomainOpensAsTab() {
        XCTAssertTrue(opensTab("https://www.figma.com/design/abc/File", opener: "www.figma.com"))
        XCTAssertTrue(opensTab("https://canva.com/design/x", opener: "www.canva.com"))
    }

    /// Figma's own-host sign-in, which the segment test in `looksLikeSignIn`
    /// misses, still keeps a window.
    func testOwnHostSignInPathsKeepAWindow() {
        XCTAssertFalse(opensTab("https://www.figma.com/start_google_sso?fuid=1", opener: "www.figma.com"))
        XCTAssertFalse(opensTab("https://www.canva.com/integrations/oauth_callback"))
        XCTAssertFalse(opensTab("https://www.canva.com/connect/google_login"))
    }

    /// A call in a tab counts for the whole service: the rail's mic dot reads
    /// live while any view has it live, and muted only when none does.
    func testMediaCaptureStateCombinesPageAndTabs() {
        let none = WebViewPool.MediaCaptureState.combined(camera: [.none, .none], microphone: [.none, .none])
        XCTAssertFalse(none.isCapturing)

        let tabCall = WebViewPool.MediaCaptureState.combined(camera: [.none, .active], microphone: [.none, .active])
        XCTAssertTrue(tabCall.cameraActive)
        XCTAssertTrue(tabCall.micActive)
        XCTAssertFalse(tabCall.micMuted)

        let mixed = WebViewPool.MediaCaptureState.combined(camera: [.muted], microphone: [.muted, .active])
        XCTAssertFalse(mixed.cameraActive, "a paused camera shows no dot")
        XCTAssertTrue(mixed.micActive)
        XCTAssertFalse(mixed.micMuted, "one live mic outranks a muted one")

        let muted = WebViewPool.MediaCaptureState.combined(camera: [], microphone: [.none, .muted])
        XCTAssertTrue(muted.micMuted)
    }

    /// A chat app added by its address is still a chat app: it stays loaded and
    /// the badge sweep leaves it alone.
    func testCustomChatServiceIsNotificationCriticalByHost() {
        XCTAssertTrue(ServiceInstance(label: "WA", url: "https://web.whatsapp.com/").isNotificationCritical)
        XCTAssertTrue(ServiceInstance(label: "WA", url: "https://WEB.whatsapp.com").isNotificationCritical, "host case is ignored")
        XCTAssertFalse(ServiceInstance(label: "Notes", url: "https://notes.example.com").isNotificationCritical)
        XCTAssertFalse(ServiceInstance(label: "Drive", url: "https://drive.google.com").isNotificationCritical,
                       "a catalog service outside Messaging is not")
    }

    /// A bundled brand icon is found by `brand-<catalog id>`; these three
    /// once carried short names (`brand-gchat`) and were never shown.
    func testGoogleBrandIconsMatchTheirCatalogIDs() {
        for id in ["google-chat", "google-calendar", "google-drive"] {
            XCTAssertNotNil(ServiceCatalog.shared.entry(for: id), id)
            XCTAssertNotNil(NSImage(named: "brand-\(id)"), "brand-\(id) is bundled")
        }
    }

    func testNotificationRateLimitStopsALoopButNotABurst() {
        let now = Date()
        let burst = (1...4).map { now.addingTimeInterval(TimeInterval(-$0)) }
        XCTAssertFalse(NotificationMessageHandler.isRateLimited(recent: burst, now: now), "four in ten seconds is a busy chat")
        let loop = burst + [now.addingTimeInterval(-0.5)]
        XCTAssertTrue(NotificationMessageHandler.isRateLimited(recent: loop, now: now), "the sixth in ten seconds is dropped")
        let old = (1...5).map { now.addingTimeInterval(TimeInterval(-10 - $0)) }
        XCTAssertFalse(NotificationMessageHandler.isRateLimited(recent: old, now: now), "posts older than the window don't count")
    }

    /// A chat open in both its page and a tab fires each notification twice.
    func testDuplicateNotificationIsDroppedWithinTheWindow() {
        let now = Date()
        let window = NotificationMessageHandler.duplicateWindow
        XCTAssertFalse(NotificationMessageHandler.isDuplicate(key: "a", last: nil, now: now))
        XCTAssertTrue(NotificationMessageHandler.isDuplicate(key: "a", last: ("a", now.addingTimeInterval(-1)), now: now))
        XCTAssertFalse(NotificationMessageHandler.isDuplicate(key: "b", last: ("a", now), now: now))
        XCTAssertFalse(NotificationMessageHandler.isDuplicate(key: "a", last: ("a", now.addingTimeInterval(-window)), now: now))
    }

    func testTabSelectionAfterClosing() {
        // Closing the tab on screen shows its left neighbour, or the page.
        XCTAssertEqual(TabSelection.afterClosing(index: 2, selectedIndex: 2, tabCount: 3), 1)
        XCTAssertNil(TabSelection.afterClosing(index: 0, selectedIndex: 0, tabCount: 3))
        // Closing another tab keeps the one on screen.
        XCTAssertEqual(TabSelection.afterClosing(index: 0, selectedIndex: 2, tabCount: 3), 1)
        XCTAssertEqual(TabSelection.afterClosing(index: 2, selectedIndex: 0, tabCount: 3), 0)
        XCTAssertNil(TabSelection.afterClosing(index: 1, selectedIndex: nil, tabCount: 3), "the page stays on screen")
    }

    func testTabSelectionCyclesThroughPageAndTabs() {
        XCTAssertEqual(TabSelection.moving(from: nil, by: 1, tabCount: 2), 0)
        XCTAssertEqual(TabSelection.moving(from: 1, by: 1, tabCount: 2), nil, "wraps back to the page")
        XCTAssertEqual(TabSelection.moving(from: nil, by: -1, tabCount: 2), 1, "wraps to the last tab")
        XCTAssertNil(TabSelection.moving(from: nil, by: 1, tabCount: 0))
    }

    func testServiceTabsAddSelectAndRemove() {
        let tabs = ServiceTabs()
        let first = ServiceTab(webView: WKWebView())
        let second = ServiceTab(webView: WKWebView())
        tabs.add(first)
        tabs.add(second)
        XCTAssertEqual(tabs.selectedID, second.id, "a new tab comes to the front")
        XCTAssertTrue(tabs.tab(for: first.webView) === first)

        tabs.select(UUID())
        XCTAssertEqual(tabs.selectedID, second.id, "an id that is not open is ignored")

        tabs.remove(second.id)
        XCTAssertEqual(tabs.selectedID, first.id)
        tabs.remove(first.id)
        XCTAssertNil(tabs.selectedID)
        XCTAssertTrue(tabs.isEmpty)
    }

    // MARK: - Scripted new windows and the popup chain

    private func handOff(
        _ url: String,
        type: WKNavigationType = .other,
        fromPopup: Bool = false,
        sized: Bool = false,
        opener: String? = "app.slack.com",
        owned: Bool = true
    ) -> Bool {
        WebViewCoordinator.shouldHandOffScriptedWindow(
            navigationType: type,
            openerIsPopup: fromPopup,
            requestedSize: sized,
            targetURL: URL(string: url)!,
            openerHost: opener,
            ownedByAnotherService: owned
        )
    }

    /// Slack opens a Linear link with `window.open`. When Linear is a Chorus
    /// service, that is a switch to it, the same as a clicked link.
    func testScriptedWindowToAnotherServiceIsHandedOff() {
        XCTAssertTrue(handOff("https://linear.app/team/issue/ABC-1"))
    }

    /// Everything that could be a sign-in keeps its window, and so does a host
    /// no Chorus service owns: it might be a company's own identity provider.
    func testScriptedWindowsThatKeepTheirWindow() {
        XCTAssertFalse(handOff("https://linear.app/x", owned: false), "no service owns it")
        XCTAssertFalse(handOff("https://linear.app/x", sized: true), "a sized window is how sign-in popups ask")
        XCTAssertFalse(handOff("https://linear.app/x", fromPopup: true), "a popup's child is a sign-in step")
        XCTAssertFalse(handOff("https://accounts.google.com/o/oauth2", owned: true), "a sign-in gateway")
        XCTAssertFalse(handOff("https://files.slack.com/x"), "the service's own host")
        XCTAssertFalse(handOff("https://linear.app/x", type: .linkActivated), "clicks were routed in decidePolicyFor")
        XCTAssertFalse(handOff("about:blank"), "not a web URL")
    }

    /// A sign-in on a host another service owns stays in its window: Linear's
    /// "Connect Slack" opening Slack's consent page must not land in the Slack
    /// service, where the callback would go to the wrong data store.
    func testScriptedSignInToAnOwnedHostKeepsItsWindow() {
        XCTAssertFalse(handOff("https://slack.com/oauth/v2/authorize?client_id=1&redirect_uri=https%3A%2F%2Flinear.app"))
        XCTAssertFalse(handOff("https://github.com/login/oauth/authorize?client_id=1"))
        XCTAssertFalse(handOff("https://notion.so/install-integration?response_type=code&client_id=1"))
        XCTAssertFalse(handOff("https://discord.com/login"))
        XCTAssertFalse(handOff("https://idp.example.com/saml/sso?SAMLRequest=abc"))
        XCTAssertTrue(handOff("https://github.com/nicojan/Chorus/pull/34"), "an ordinary link still switches")
    }

    /// The service opening a popup replaces the chain; a popup opening one
    /// replaces only its own children. Closing a popup closes what it opened.
    func testPopupChainRanges() {
        XCTAssertEqual(PopupChain.closedWhenOpening(fromPopupAt: nil, count: 2), 0..<2)
        XCTAssertEqual(PopupChain.closedWhenOpening(fromPopupAt: 0, count: 1), 1..<1, "the parent stays open")
        XCTAssertEqual(PopupChain.closedWhenOpening(fromPopupAt: 0, count: 3), 1..<3)
        XCTAssertEqual(PopupChain.closedWhenClosing(at: 1, count: 3), 1..<3)
        XCTAssertEqual(PopupChain.closedWhenClosing(at: 0, count: 1), 0..<1)
    }

    // MARK: - New-window requests (shouldLoadNewWindowInPlace)

    func testClickedSameServiceLinkLoadsInPlace() {
        // A target=_blank click inside Slack should reuse the service's own web
        // view rather than spawning a window.
        XCTAssertTrue(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: "myteam.slack.com",
            openerHost: "app.slack.com"
        ))
    }

    func testProgrammaticSameServicePopupGetsItsOwnWindow() {
        // A page calling window.open() against its own host must still get a
        // handle back. Collapsing it in place returned nil, which a caller that
        // null-checks the handle reads as a blocked popup — so it gives up
        // silently, with no window and no error to show for it.
        XCTAssertFalse(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .other,
            targetHost: "teams.cloud.microsoft",
            openerHost: "teams.cloud.microsoft"
        ))
    }

    func testCrossServicePopupGetsItsOwnWindow() {
        XCTAssertFalse(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: "portal.azure.com",
            openerHost: "teams.cloud.microsoft"
        ))
    }

    func testClickedSignInLinkLoadsInPlace() {
        // Signed-out Gmail's "Sign in" is a target=_blank link from the
        // marketing page to accounts.google.com. In its own window, Gmail
        // loaded there and the service stayed on the marketing page.
        XCTAssertTrue(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: "accounts.google.com",
            openerHost: "workspace.google.com"
        ))
        XCTAssertTrue(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: "login.microsoftonline.com",
            openerHost: "teams.cloud.microsoft"
        ))
    }

    func testProgrammaticSignInPopupGetsItsOwnWindow() {
        // "Sign in with Google" popups come from window.open and report back
        // to the opener, so they must keep a real window.
        XCTAssertFalse(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .other,
            targetHost: "accounts.google.com",
            openerHost: "app.slack.com"
        ))
    }

    func testNewWindowWithUnknownHostIsNotCollapsed() {
        XCTAssertFalse(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: nil,
            openerHost: "app.slack.com"
        ))
        XCTAssertFalse(WebViewCoordinator.shouldLoadNewWindowInPlace(
            navigationType: .linkActivated,
            targetHost: "app.slack.com",
            openerHost: nil
        ))
    }

    // MARK: - Link routing (belongsToService)

    func testBelongsToServiceKeepsSlackWorkspacesInApp() {
        // Same registrable domain, subdomain differs — Slack switching
        // workspaces must stay in-app rather than spawning a new window.
        XCTAssertTrue(WebViewCoordinator.belongsToService("app.slack.com", serviceHost: "app.slack.com"))
        XCTAssertTrue(WebViewCoordinator.belongsToService("myteam.slack.com", serviceHost: "app.slack.com"))
        XCTAssertTrue(WebViewCoordinator.belongsToService("app.slack.com", serviceHost: "myteam.slack.com"))
    }

    func testBelongsToServiceSeparatesGoogleProducts() {
        // Shared-umbrella domain: a Docs/Drive link must NOT be treated as part
        // of the Gmail service (the reported "Google Docs opened in Gmail" bug).
        XCTAssertFalse(WebViewCoordinator.belongsToService("docs.google.com", serviceHost: "mail.google.com"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("drive.google.com", serviceHost: "mail.google.com"))
        // The exact same host is still the same service.
        XCTAssertTrue(WebViewCoordinator.belongsToService("mail.google.com", serviceHost: "mail.google.com"))
        XCTAssertTrue(WebViewCoordinator.belongsToService("docs.google.com", serviceHost: "docs.google.com"))
    }

    func testBelongsToServiceRejectsUnrelatedDomains() {
        XCTAssertFalse(WebViewCoordinator.belongsToService("example.com", serviceHost: "slack.com"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("notion.so", serviceHost: "mail.google.com"))
    }

    func testBelongsToServiceIgnoresWWWAndCase() {
        XCTAssertTrue(WebViewCoordinator.belongsToService("www.notion.so", serviceHost: "notion.so"))
        XCTAssertTrue(WebViewCoordinator.belongsToService("APP.SLACK.COM", serviceHost: "app.slack.com"))
    }

    func testBelongsToServiceSeparatesSharedHostingTenants() {
        // Multi-tenant hosting suffixes: each label under the suffix is a
        // DIFFERENT owner, so an attacker sibling must NOT be treated as part of
        // a user's service (which would load its page in the service's
        // authenticated web view). The naive registrable-domain reduction
        // collapsed both to the bare suffix (e.g. "vercel.app") and returned true.
        XCTAssertFalse(WebViewCoordinator.belongsToService("evil.vercel.app", serviceHost: "team.vercel.app"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("attacker.github.io", serviceHost: "myproject.github.io"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("evil.pages.dev", serviceHost: "app.pages.dev"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("evil.workers.dev", serviceHost: "api.workers.dev"))
        // A window.open target on the same tenant is still the same service.
        XCTAssertTrue(WebViewCoordinator.belongsToService("team.vercel.app", serviceHost: "team.vercel.app"))
        XCTAssertTrue(WebViewCoordinator.belongsToService("app.team.vercel.app", serviceHost: "team.vercel.app"))
    }

    func testAuthHostsAreRecognized() {
        // Identity gateways stay in-app so sign-in completes (the reported
        // "Gmail login kicked to the default browser" bug).
        XCTAssertTrue(WebViewCoordinator.isAuthHost("accounts.google.com"))
        XCTAssertTrue(WebViewCoordinator.isAuthHost("login.microsoftonline.com"))
        XCTAssertTrue(WebViewCoordinator.isAuthHost("appleid.apple.com"))
        // Case- and www-insensitive, and subdomains of a gateway still match.
        XCTAssertTrue(WebViewCoordinator.isAuthHost("ACCOUNTS.GOOGLE.COM"))
        XCTAssertTrue(WebViewCoordinator.isAuthHost("eu.login.microsoftonline.com"))
        // Ordinary product hosts are not auth gateways.
        XCTAssertFalse(WebViewCoordinator.isAuthHost("mail.google.com"))
        XCTAssertFalse(WebViewCoordinator.isAuthHost("teams.cloud.microsoft"))
        XCTAssertFalse(WebViewCoordinator.isAuthHost("docs.google.com"))
        XCTAssertFalse(WebViewCoordinator.isAuthHost("example.com"))
    }

    func testAuthHostExemptionLeavesUmbrellaSeparationIntact() {
        // The exemption is layered on top of belongsToService, not baked into
        // it: Google products stay separate for ordinary link routing.
        XCTAssertFalse(WebViewCoordinator.belongsToService("accounts.google.com", serviceHost: "mail.google.com"))
        XCTAssertFalse(WebViewCoordinator.belongsToService("docs.google.com", serviceHost: "mail.google.com"))
    }

    // MARK: - Download destination

    func testSanitizedDownloadFilenameStripsPathParts() {
        // A crafted name must not be able to escape the Downloads folder.
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename("../../etc/passwd"), "passwd")
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename("report.pdf"), "report.pdf")
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename("a/b/c.txt"), "c.txt")
    }

    func testSanitizedDownloadFilenameFallsBackWhenEmpty() {
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename(""), "download")
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename("   "), "download")
        XCTAssertEqual(WebViewCoordinator.sanitizedDownloadFilename("/"), "download")
    }

    func testNonCollidingURLReturnsBaseWhenFree() {
        let dir = URL(fileURLWithPath: "/Users/x/Downloads")
        let url = WebViewCoordinator.nonCollidingURL(in: dir, filename: "a.txt", fileExists: { _ in false })
        XCTAssertEqual(url.lastPathComponent, "a.txt")
    }

    func testNonCollidingURLAppendsIndexOnCollision() {
        let dir = URL(fileURLWithPath: "/Users/x/Downloads")
        // "a.txt" and "a (1).txt" are taken; the next free name is "a (2).txt".
        let taken: Set<String> = ["a.txt", "a (1).txt"]
        let url = WebViewCoordinator.nonCollidingURL(
            in: dir,
            filename: "a.txt",
            fileExists: { taken.contains($0.lastPathComponent) }
        )
        XCTAssertEqual(url.lastPathComponent, "a (2).txt")
    }

    func testNonCollidingURLHandlesExtensionlessNames() {
        let dir = URL(fileURLWithPath: "/Users/x/Downloads")
        let taken: Set<String> = ["README"]
        let url = WebViewCoordinator.nonCollidingURL(
            in: dir,
            filename: "README",
            fileExists: { taken.contains($0.lastPathComponent) }
        )
        XCTAssertEqual(url.lastPathComponent, "README (1)")
    }

    private func httpResponse(headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://example.com/file")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    func testIsAttachmentDetectsDisposition() {
        XCTAssertTrue(WebViewCoordinator.isAttachment(
            httpResponse(headers: ["Content-Disposition": "attachment; filename=\"report.pdf\""])
        ))
        // Case-insensitive on the header value.
        XCTAssertTrue(WebViewCoordinator.isAttachment(
            httpResponse(headers: ["Content-Disposition": "ATTACHMENT"])
        ))
    }

    func testIsAttachmentFalseForInlineOrMissing() {
        XCTAssertFalse(WebViewCoordinator.isAttachment(
            httpResponse(headers: ["Content-Disposition": "inline"])
        ))
        // Only the disposition type counts, not a filename that holds the word.
        XCTAssertFalse(WebViewCoordinator.isAttachment(
            httpResponse(headers: ["Content-Disposition": "inline; filename=\"attachment.pdf\""])
        ))
        XCTAssertFalse(WebViewCoordinator.isAttachment(httpResponse(headers: [:])))
        // A non-HTTP response has no headers to inspect.
        let url = URL(string: "https://example.com")!
        XCTAssertFalse(WebViewCoordinator.isAttachment(
            URLResponse(url: url, mimeType: "application/pdf", expectedContentLength: 1, textEncodingName: nil)
        ))
    }

    // MARK: - Passkey notice

    func testNeedsPasskeyNoticeDefaultsTrueForNewService() {
        // A freshly created service has never seen the notice.
        let service = ServiceInstance(label: "Test", url: "https://example.com")
        XCTAssertTrue(service.needsPasskeyNotice)
    }

    func testNeedsPasskeyNoticeFalseOnceSeen() {
        let service = ServiceInstance(label: "Test", url: "https://example.com", hasSeenPasskeyNotice: true)
        XCTAssertFalse(service.needsPasskeyNotice)
    }

    // MARK: - Content blocker

    // MARK: - Dark Reader

    func testDarkInjectionTruthTable() {
        typealias I = DarkReaderSupport.DarkInjection
        // `.themed` only when the mode is On AND the app is dark; every other
        // combination of mode × appDark is `.none`.
        XCTAssertEqual(DarkReaderSupport.injection(mode: .on, appDark: true), I.themed)
        XCTAssertEqual(DarkReaderSupport.injection(mode: .on, appDark: false), I.none)
        XCTAssertEqual(DarkReaderSupport.injection(mode: .off, appDark: true), I.none)
        XCTAssertEqual(DarkReaderSupport.injection(mode: .off, appDark: false), I.none)
    }

    /// Runs the catalog's Gmail `badgeJS` against a stub Gmail DOM. `hiddenUnread`
    /// models the unread rows Gmail leaves mounted outside the visible list after
    /// you visit another label — the ones that made a document-wide row count read
    /// 99+ over a 2-unread inbox. Returns nil when the expression yields null,
    /// which `pollBadge` treats as "no reading" and never writes.
    private func evaluateGmailBadge(
        hash: String,
        ariaLabels: [String],
        visibleUnread: Int,
        hiddenUnread: Int
    ) -> Int? {
        guard let js = ServiceCatalog.shared.entry(for: "gmail")?.badgeJS else {
            XCTFail("Gmail catalog entry should define badgeJS")
            return nil
        }
        guard let context = JSContext() else {
            XCTFail("Could not create a JSContext")
            return nil
        }
        var jsError: String?
        context.exceptionHandler = { _, exception in
            jsError = exception?.toString() ?? "unknown JS exception"
        }
        let labels = (try? String(data: JSONEncoder().encode(ariaLabels), encoding: .utf8) ?? "[]") ?? "[]"
        // The hidden main is listed first on purpose: the expression has to skip a
        // stale container rather than take whichever one comes back first.
        let prelude = """
        var location = { hash: \(jsQuoted(hash)) };
        var aria = \(labels).map(function (l) { return { getAttribute: function () { return l; } }; });
        function rows(n) { var a = []; for (var i = 0; i < n; i++) { a.push({}); } return a; }
        function main(count, visible) {
            return {
                offsetParent: visible ? {} : null,
                querySelectorAll: function (sel) { return sel === 'tr.zA.zE' ? rows(count) : []; }
            };
        }
        var document = { querySelectorAll: function (sel) {
            if (sel === '[aria-label]') { return aria; }
            if (sel === 'div[role=main]') { return [main(\(hiddenUnread), false), main(\(visibleUnread), true)]; }
            if (sel === 'tr.zA.zE') { return rows(\(visibleUnread + hiddenUnread)); }
            return [];
        } };
        """
        let result = context.evaluateScript(prelude + "\n" + js)
        if let jsError { XCTFail("Gmail badgeJS threw: \(jsError)") }
        guard let result, result.isNumber else { return nil }
        return Int(result.toInt32())
    }

    private func jsQuoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        return "'\(escaped)'"
    }

    func testGmailBadgeReportsInboxUnreadNotCachedRowsFromOtherLabels() {
        // Gmail keeps a visited label's list mounted after you navigate away, so a
        // document-wide `tr.zA.zE` count kept adding Spam's unread to the badge —
        // measured live as all=101 / visible=2 back in a 2-unread inbox, which the
        // icon showed as 99+. The badge now reads Gmail's own Inbox nav count,
        // which stays put no matter which label is on screen.
        let aria = ["Inbox 2 unread", "Spam 161 unread", "Updates 1987 unread has menu"]

        XCTAssertEqual(
            evaluateGmailBadge(hash: "#inbox", ariaLabels: aria, visibleUnread: 2, hiddenUnread: 99), 2,
            "99 unread rows left over from Spam must not reach the badge"
        )
        XCTAssertEqual(
            evaluateGmailBadge(hash: "#spam", ariaLabels: aria, visibleUnread: 99, hiddenUnread: 2), 2,
            "browsing Spam must not make the badge report Spam's unread"
        )
        XCTAssertEqual(
            evaluateGmailBadge(hash: "#inbox", ariaLabels: ["Inbox 1,987 unread"], visibleUnread: 0, hiddenUnread: 0), 1987,
            "a grouped thousands separator must parse, not truncate to 1"
        )
        // An inbox with nothing unread drops the label's count, and reading that
        // as 0 is what authoritatively clears the badge.
        XCTAssertEqual(
            evaluateGmailBadge(hash: "#inbox", ariaLabels: ["Inbox", "Spam 161 unread"], visibleUnread: 0, hiddenUnread: 99), 0,
            "an empty inbox should clear the badge"
        )
    }

    func testGmailBadgeFallsBackToVisibleRowsAndWithholdsWhenItCannotTell() {
        // If Gmail ever stops labelling the nav item, counting unread rows inside
        // the *visible* list still gets the inbox right — the stale container is
        // excluded by offsetParent.
        XCTAssertEqual(
            evaluateGmailBadge(hash: "#inbox", ariaLabels: [], visibleUnread: 2, hiddenUnread: 99), 2,
            "the fallback must count only the visible list"
        )
        XCTAssertEqual(
            evaluateGmailBadge(hash: "", ariaLabels: [], visibleUnread: 3, hiddenUnread: 50), 3,
            "an empty hash is the inbox too"
        )
        // Outside the inbox with no label to read, the visible list belongs to some
        // other view and counting it would be wrong. Yielding null (not 0) leaves
        // the last good badge alone instead of clearing it.
        XCTAssertNil(
            evaluateGmailBadge(hash: "#spam", ariaLabels: [], visibleUnread: 99, hiddenUnread: 2),
            "with no inbox count available, the badge should go unwritten"
        )
    }

    /// A page shaped like Gmail after you visit Spam and come back: the inbox list
    /// on screen, plus the Spam list still mounted and hidden. `hiddenUnread` rows
    /// are the ones a document-wide count wrongly picked up.
    private func fakeGmailHTML(visibleUnread: Int, hiddenUnread: Int, read: Int = 10) -> String {
        func rows(_ unread: Int, read: Int = 0) -> String {
            let unreadRows = (0..<unread).map { _ in "<tr class='zA zE'><td>unread</td></tr>" }
            let readRows = (0..<read).map { _ in "<tr class='zA yO'><td>read</td></tr>" }
            return "<table>" + (unreadRows + readRows).joined() + "</table>"
        }
        return """
        <html><body>
        <div role="navigation">
          <a href="#inbox" aria-label="Inbox \(visibleUnread) unread">Inbox</a>
          <a href="#spam" aria-label="Spam \(hiddenUnread) unread">Spam</a>
        </div>
        <div role="main">\(rows(visibleUnread, read: read))</div>
        <div role="main" style="display:none">\(rows(hiddenUnread))</div>
        </body></html>
        """
    }

    /// Waits for the fixture's own markup, not `document.readyState` — the initial
    /// empty document reads "complete" before `loadHTMLString` has replaced it, so
    /// polling readyState races through and every query comes back empty.
    private func waitForFixture(_ webView: WKWebView) async throws {
        for _ in 0..<100 {
            let mains = try? await webView.evaluateJavaScript("document.querySelectorAll('div[role=main]').length") as? Int
            if let mains, mains > 0 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Fake Gmail page never finished loading")
    }

    /// The page is pinned to visible, and a real `visibilitychange` is
    /// swallowed, until the quit release. Then it reads hidden and gets both the
    /// `visibilitychange` and the `pagehide` it saves its state on.
    func testVisibilityOverrideReleasesThePageForQuit() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(
            source: UserScriptManager.makeVisibilityOverrideScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.loadHTMLString("""
        <html><body><div role="main"></div><script>
        window.seen = [];
        document.addEventListener('visibilitychange', () => seen.push('visibility:' + document.visibilityState));
        window.addEventListener('pagehide', () => seen.push('pagehide'));
        document.dispatchEvent(new Event('visibilitychange'));
        </script></body></html>
        """, baseURL: URL(string: "https://web.whatsapp.com/"))
        try await waitForFixture(webView)

        let before = try await webView.evaluateJavaScript("[document.hidden, seen.join(',')].join('|')") as? String
        XCTAssertEqual(before, "false|", "pinned visible, and a visibilitychange before the release is swallowed")

        _ = try await webView.evaluateJavaScript(UserScriptManager.quitReleaseJS)
        let after = try await webView.evaluateJavaScript("[document.hidden, seen.join(',')].join('|')") as? String
        XCTAssertEqual(after, "true|visibility:hidden,pagehide")

        _ = try await webView.evaluateJavaScript(UserScriptManager.quitReleaseJS)
        let again = try await webView.evaluateJavaScript("seen.length") as? Int
        XCTAssertEqual(again, 2, "a second release sends nothing more")
    }

    /// The tracker counts a write transaction until it completes or aborts,
    /// leaves read-only ones out, and counts an open until it succeeds.
    func testWriteTrackerCountsOpenIndexedDBWrites() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: UserScriptManager.makeWriteTrackerScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.loadHTMLString("<html><body><div role=\"main\"></div></body></html>", baseURL: URL(string: "https://web.whatsapp.com/"))
        try await waitForFixture(webView)

        let result = try await webView.callAsyncJavaScript("""
            const request = indexedDB.open('chorus-test', 1);
            const opening = __chorusPendingWrites();
            request.onupgradeneeded = () => request.result.createObjectStore('s');
            const db = await new Promise((resolve, reject) => {
                request.onsuccess = () => resolve(request.result);
                request.onerror = () => reject(request.error);
            });
            const opened = __chorusPendingWrites();
            const write = db.transaction('s', 'readwrite');
            write.objectStore('s').put(1, 'k');
            const writing = __chorusPendingWrites();
            db.transaction('s', 'readonly');
            const reading = __chorusPendingWrites();
            await new Promise(resolve => { write.oncomplete = resolve; });
            const written = __chorusPendingWrites();
            const aborted = db.transaction('s', 'readwrite');
            aborted.objectStore('s').put(2, 'k');
            await new Promise(resolve => { aborted.onabort = resolve; aborted.abort(); });
            return [opening, opened, writing, reading, written, __chorusPendingWrites()].join(',');
            """, contentWorld: .page) as? String
        XCTAssertEqual(result, "1,0,1,1,0,0")

        let query = try await webView.evaluateJavaScript(UserScriptManager.pendingWritesJS) as? Int
        XCTAssertEqual(query, 0)
    }

    /// The storage watch reports what a page found at load, an upgrade, an
    /// open that failed, a write that aborted on an error, a deleted database
    /// and a page error that mentions storage. A transaction the page aborts
    /// itself, and an error about something else, are left out.
    func testStorageWatchReportsIndexedDBTrouble() async throws {
        final class Box: @unchecked Sendable { var events: [PageStorageEvent] = [] }
        let box = Box()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let serviceID = UUID()
        config.userContentController.add(
            StorageEventHandler(serviceID: serviceID) { id, event in
                XCTAssertEqual(id, serviceID)
                box.events.append(event)
            },
            name: UserScriptManager.storageEventHandlerName
        )
        config.userContentController.addUserScript(WKUserScript(
            source: UserScriptManager.makeStorageWatchScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.loadHTMLString("<html><body><div role=\"main\"></div></body></html>", baseURL: URL(string: "https://web.whatsapp.com/"))
        try await waitForFixture(webView)

        _ = try await webView.callAsyncJavaScript("""
            const open = (version) => new Promise((resolve, reject) => {
                const request = indexedDB.open('model-storage', version);
                request.onupgradeneeded = () => {
                    if (!request.result.objectStoreNames.contains('s')) { request.result.createObjectStore('s'); }
                };
                request.onsuccess = () => resolve(request.result);
                request.onerror = (e) => { e.preventDefault(); reject(request.error); };
            });
            const db = await open(2);
            try { await open(1); } catch (e) {}
            const failing = db.transaction('s', 'readwrite');
            failing.objectStore('s').add(1, 'k');
            failing.objectStore('s').add(2, 'k');
            await new Promise(resolve => { failing.onabort = resolve; failing.oncomplete = resolve; });
            const mine = db.transaction('s', 'readwrite');
            await new Promise(resolve => { mine.onabort = resolve; mine.abort(); });
            db.close();
            await new Promise(resolve => { indexedDB.deleteDatabase('model-storage').onsuccess = resolve; });
            console.error('Database error: could not open model-storage');
            console.error('network down');
            return true;
            """, contentWorld: .page)

        for _ in 0..<40 where !box.events.contains(where: { $0.kind == "pageError" }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        let kinds = box.events.map(\.kind)
        XCTAssertEqual(kinds.filter { $0 != "inventory" }, ["upgrade", "openError", "txAbort", "delete", "pageError"])
        XCTAssertTrue(kinds.contains("inventory"))

        let upgrade = box.events.first { $0.kind == "upgrade" }
        XCTAssertEqual(upgrade?.database, "model-storage")
        XCTAssertEqual(upgrade?.oldVersion, 0)
        XCTAssertEqual(upgrade?.newVersion, 2)
        XCTAssertEqual(box.events.first { $0.kind == "openError" }?.errorName, "VersionError")
        XCTAssertEqual(box.events.first { $0.kind == "txAbort" }?.errorName, "ConstraintError")
        XCTAssertEqual(box.events.first { $0.kind == "delete" }?.database, "model-storage")
        XCTAssertEqual(box.events.first { $0.kind == "pageError" }?.detail, "error: Database error: could not open model-storage")
        XCTAssertTrue(box.events.allSatisfy { $0.host == "web.whatsapp.com" })
    }

    /// A message body becomes an event only when it names a known kind, and
    /// the page's text is cut to length. The host is never taken from the page.
    func testPageStorageEventDecodeChecksTheBody() throws {
        XCTAssertNil(PageStorageEvent.decode(42))
        XCTAssertNil(PageStorageEvent.decode("not json"))
        XCTAssertNil(PageStorageEvent.decode(#"{"kind":"somethingElse"}"#))

        let long = String(repeating: "x", count: 5000)
        let event = try XCTUnwrap(PageStorageEvent.decode(#"{"kind":"delete","database":"\#(long)","detail":"\#(long)","host":"evil.example"}"#))
        XCTAssertEqual(event.database?.count, PageStorageEvent.maxNameLength)
        XCTAssertEqual(event.detail?.count, PageStorageEvent.maxDetailLength)
        XCTAssertNil(event.host)
    }

    /// The log appends one JSON line per event and trims to the newest lines.
    func testPageStorageLogAppendsAndTrims() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: PageStorageLog.fileName)
        let service = UUID()
        for index in 0..<5 {
            PageStorageLog.append(.init(
                at: Date(timeIntervalSince1970: TimeInterval(index)), pid: 7, service: service.uuidString,
                label: "WhatsApp", event: PageStorageEvent(kind: "delete", database: "db\(index)")
            ), to: file)
        }
        var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines[0].contains(#""database":"db0""#))
        XCTAssertTrue(lines[0].contains(#""label":"WhatsApp""#))

        PageStorageLog.trim(file, keeping: 2)
        lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains(#""database":"db3""#))
    }

    /// Settled needs no open write and an unchanged stamp for the whole quiet
    /// window; either kind of activity starts the window again.
    func testWriteSettleWaitsOutTheQuietWindow() {
        var settle = WriteSettle<Int>(quietWindow: .milliseconds(300))
        let start = ContinuousClock.now
        XCTAssertFalse(settle.observe(pending: 0, stamp: 1, at: start), "a first reading has nothing to compare")
        XCTAssertFalse(settle.observe(pending: 0, stamp: 1, at: start + .milliseconds(200)))
        XCTAssertFalse(settle.observe(pending: 0, stamp: 2, at: start + .milliseconds(400)), "a file changed")
        XCTAssertFalse(settle.observe(pending: 0, stamp: 2, at: start + .milliseconds(600)))
        XCTAssertTrue(settle.observe(pending: 0, stamp: 2, at: start + .milliseconds(700)))

        var busy = WriteSettle<Int>(quietWindow: .milliseconds(300))
        XCTAssertFalse(busy.observe(pending: 1, stamp: 1, at: start))
        XCTAssertFalse(busy.observe(pending: 1, stamp: 1, at: start + .seconds(1)), "a page still writing")
        XCTAssertFalse(busy.observe(pending: 0, stamp: 1, at: start + .milliseconds(1100)))
        XCTAssertFalse(busy.observe(pending: 0, stamp: 1, at: start + .milliseconds(1300)))
        XCTAssertTrue(busy.observe(pending: 0, stamp: 1, at: start + .milliseconds(1400)))
    }

    /// The stamp sees a write to a database or its WAL, ignores the `-shm`
    /// index and the folders outside IndexedDB, and reads a missing store as
    /// empty.
    func testIndexedDBStampSeesWritesUnderOriginsOnly() throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("chorus-stamp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: store) }
        let origin = store.appendingPathComponent("Origins/top/frame")
        let database = origin.appendingPathComponent("IndexedDB/abc")
        let workers = origin.appendingPathComponent("ServiceWorkers")
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workers, withIntermediateDirectories: true)
        try Data(count: 10).write(to: database.appendingPathComponent("IndexedDB.sqlite3"))

        let first = IndexedDBFiles.stamp(under: [store])
        XCTAssertEqual(first.files, 1)
        XCTAssertEqual(first.bytes, 10)

        try Data(count: 5).write(to: database.appendingPathComponent("IndexedDB.sqlite3-shm"))
        try Data(count: 50).write(to: workers.appendingPathComponent("script"))
        XCTAssertEqual(IndexedDBFiles.stamp(under: [store]), first)

        try Data(count: 7).write(to: database.appendingPathComponent("IndexedDB.sqlite3-wal"))
        XCTAssertNotEqual(IndexedDBFiles.stamp(under: [store]), first)

        XCTAssertEqual(IndexedDBFiles.stamp(under: [store.appendingPathComponent("missing")]), IndexedDBFiles.Stamp())
    }

    func testGmailBadgeInRealWebViewIgnoresCachedRowsFromOtherLabels() async throws {
        // The JSC tests above check the expression's logic; this one runs it
        // through the real path — WebKit's engine, the catalog string, and
        // NotificationManager's poll — against a page shaped like the DOM that
        // produced the bug.
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadHTMLString(fakeGmailHTML(visibleUnread: 2, hiddenUnread: 99), baseURL: URL(string: "https://mail.google.com/mail/u/0/#inbox"))
        try await waitForFixture(webView)

        // The fixture reproduces the bug: the old expression still reads 101 here.
        let documentWide = try await webView.evaluateJavaScript("document.querySelectorAll('tr.zA.zE').length") as? Int
        XCTAssertEqual(documentWide, 101, "fixture should hold the 101 unread rows that made the badge read 99+")

        let badgeManager = BadgeManager()
        let notifications = NotificationManager(badgeManager: badgeManager)
        let entry = ServiceCatalog.shared.entry(for: "gmail")
        let serviceID = UUID()
        await notifications.pollNow(for: serviceID, webView: webView, isMuted: false, showBadge: true, catalogEntry: entry)

        XCTAssertEqual(badgeManager.badgeCount(for: serviceID), 2, "the badge should report the inbox's 2, not the page's 101")
    }

    func testGmailBadgeInRealWebViewWorksInAZeroFrameWebView() async throws {
        // The offscreen badge fetcher builds its web view with a .zero frame, where
        // layout-dependent reads like offsetParent can't be trusted. The nav-label
        // path doesn't touch layout, so a hibernated service still reads its inbox
        // count — worth pinning, because the row-counting fallback would not.
        let webView = WKWebView(frame: .zero)
        webView.loadHTMLString(fakeGmailHTML(visibleUnread: 3, hiddenUnread: 99), baseURL: URL(string: "https://mail.google.com/mail/u/0/#inbox"))
        try await waitForFixture(webView)

        guard let js = ServiceCatalog.shared.entry(for: "gmail")?.badgeJS else {
            return XCTFail("Gmail catalog entry should define badgeJS")
        }
        let count = try await webView.evaluateJavaScript(js) as? Int
        XCTAssertEqual(count, 3, "an offscreen view should still read the inbox count from the nav label")
    }

    func testDarkModeMigrationFromLegacyFlag() {
        // Explicit mode wins.
        XCTAssertEqual(ServiceInstance(label: "x", url: "https://e.com", darkModeRaw: "off").darkMode, .off)
        XCTAssertEqual(ServiceInstance(label: "x", url: "https://e.com", darkModeRaw: "on").darkMode, .on)
        // Legacy force-dark maps to On.
        XCTAssertEqual(ServiceInstance(label: "x", url: "https://e.com", forceDarkMode: true).darkMode, .on)
        // A stored "auto" (from before manual-only) and nothing set both resolve
        // to Off — manual theming is opt-in, so a service that rode the old auto
        // mode stops theming until the user turns it back on.
        XCTAssertEqual(ServiceInstance(label: "x", url: "https://e.com", darkModeRaw: "auto").darkMode, .off)
        XCTAssertEqual(ServiceInstance(label: "x", url: "https://e.com").darkMode, .off)
    }

    func testAnnoyanceBlockingDefaultsFalse() {
        XCTAssertFalse(AppPreferences().annoyanceBlockingEnabledEffective)
        XCTAssertTrue(AppPreferences(annoyanceBlockingEnabled: true).annoyanceBlockingEnabledEffective)
    }

    func testDarkReaderBootstrapEnablesOnlyWhenDark() {
        let dark = DarkReaderSupport.bootstrapScript(enable: true)
        XCTAssertTrue(dark.contains("DarkReader.enable"))
        XCTAssertTrue(dark.contains("setFetchMethod(window.fetch)"))

        let light = DarkReaderSupport.bootstrapScript(enable: false)
        XCTAssertFalse(light.contains("DarkReader.enable("))
        XCTAssertTrue(light.contains("setFetchMethod(window.fetch)"))
    }

    func testDarkReaderAntiFlashSetsDarkBackground() {
        let s = DarkReaderSupport.antiFlashScript()
        XCTAssertTrue(s.contains("chorus-dr-antiflash"))
        XCTAssertTrue(s.contains("#1a1a1a"))
    }

    func testDarkReaderLoadCoverRevealsAndSelfRemoves() {
        let s = DarkReaderSupport.antiFlashScript()
        // The cover is an opaque overlay on top of everything, not a background
        // style, so it hides Dark Reader's washed intermediate pass, not just a
        // white flash.
        XCTAssertTrue(s.contains("z-index:2147483647"))
        // It reveals once the page stops mutating and removes itself afterward.
        XCTAssertTrue(s.contains("MutationObserver"))
        XCTAssertTrue(s.contains("removeChild"))
        // An absolute failsafe guarantees it can never trap the view.
        XCTAssertTrue(s.contains("setTimeout(reveal, FAILSAFE_MS)"))
        // Interaction is restored the instant the fade begins.
        XCTAssertTrue(s.contains("pointerEvents = 'none'"))
        // The cover is visual only, never modal: it's click-through from creation
        // so a page that settles before it reveals stays usable underneath
        // instead of having its input swallowed by the overlay.
        XCTAssertTrue(s.contains("pointer-events:none"))
        // Theming is always baked at document-start now (no detection verdict to
        // wait for), so the cover begins settling immediately.
        XCTAssertTrue(s.contains("beginSettle();"))
    }

    func testDarkReaderLoadCoverSettleCapIsConfigurable() {
        XCTAssertTrue(DarkReaderSupport.antiFlashScript(settleCapMs: 6000).contains("SETTLE_CAP_MS = 6000"))
    }

    func testDarkReaderCoverHooksAreWired() {
        let cover = DarkReaderSupport.antiFlashScript()
        // The cover exposes the dismiss hook its live caller reaches across the
        // shared isolated-world globals; disabling theming tears it down.
        XCTAssertTrue(cover.contains("window.__chorusCoverDismiss"))
        XCTAssertTrue(DarkReaderSupport.disableJS.contains("__chorusCoverDismiss"))
    }

    func testContentBlockingEnabledDefaultsTrue() {
        // nil (existing installs / fresh) resolves to enabled.
        XCTAssertTrue(AppPreferences().contentBlockingEnabledEffective)
        XCTAssertFalse(AppPreferences(contentBlockingEnabled: false).contentBlockingEnabledEffective)
    }

    func testBlocklistIdentifierIsStableAndContentAddressed() {
        let a = BlocklistSupport.identifier(prefix: "hz", forJSON: "[1,2,3]")
        let b = BlocklistSupport.identifier(prefix: "hz", forJSON: "[1,2,3]")
        let c = BlocklistSupport.identifier(prefix: "hz", forJSON: "[1,2,4]")
        XCTAssertEqual(a, b)                 // same JSON → same id (cache hit)
        XCTAssertNotEqual(a, c)              // changed JSON → new id (recompile)
        XCTAssertTrue(a.hasPrefix("hz-"))
    }

    func testBlocklistRuleCountAndChunkingGuard() throws {
        let json = "[{\"x\":1},{\"x\":2},{\"x\":3}]"
        XCTAssertEqual(try BlocklistSupport.ruleCount(inJSON: json), 3)
        XCTAssertFalse(BlocklistSupport.needsChunking(count: 3, cap: 5))
        XCTAssertTrue(BlocklistSupport.needsChunking(count: 6, cap: 5))
    }

    func testBlocklistChunkUnderCapReturnsSingle() throws {
        let json = "[{\"x\":1},{\"x\":2}]"
        let chunks = try BlocklistSupport.chunk(json: json, cap: 10)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first, json)
    }

    func testBlocklistChunkSplitsOverCapPreservingTotal() throws {
        let rules = (0..<7).map { "{\"x\":\($0)}" }.joined(separator: ",")
        let json = "[\(rules)]"
        let chunks = try BlocklistSupport.chunk(json: json, cap: 3)
        XCTAssertEqual(chunks.count, 3)  // 3 + 3 + 1
        let total = try chunks.reduce(0) { $0 + (try BlocklistSupport.ruleCount(inJSON: $1)) }
        XCTAssertEqual(total, 7)
    }

    func testBlocklistChunkRejectsNonArray() {
        XCTAssertThrowsError(try BlocklistSupport.chunk(json: "{\"not\":\"an array\"}"))
    }

    // MARK: - Rail layout preference

    func testRailLayoutParsesFromStoredValueWithSidebarFallback() {
        XCTAssertEqual(AppPreferences(railLayoutRaw: nil).railLayout, .sidebar)
        XCTAssertEqual(AppPreferences(railLayoutRaw: "sidebar").railLayout, .sidebar)
        XCTAssertEqual(AppPreferences(railLayoutRaw: "topBars").railLayout, .topBars)
        XCTAssertEqual(AppPreferences(railLayoutRaw: "allServices").railLayout, .allServices)
        XCTAssertEqual(AppPreferences(railLayoutRaw: "garbage").railLayout, .sidebar)
    }

    /// `hybrid` reads as `hybrid` again. The build that retired it never
    /// shipped, so any store holding this raw value belongs to someone who
    /// picked the two-rail arrangement and never left it — resolving it to
    /// anything else would move them off a layout they chose.
    func testHybridReadsAsItselfRatherThanTheLayoutThatReplacedIt() {
        XCTAssertEqual(AppPreferences(railLayoutRaw: "hybrid").railLayout, .hybrid)
        XCTAssertEqual(RailLayout.resolving("hybrid"), .hybrid)
    }

    /// Four cases, so the Settings picker offers four.
    func testRailLayoutHasFourCases() {
        XCTAssertEqual(
            RailLayout.allCases.map(\.rawValue),
            ["sidebar", "topBars", "hybrid", "allServices"]
        )
    }

    func testOnlyBarLayoutsHostNavigationInTheRail() {
        XCTAssertFalse(RailLayout.sidebar.hasTopBar)
        XCTAssertFalse(RailLayout.allServices.hasTopBar)
        XCTAssertTrue(RailLayout.topBars.hasTopBar)
        XCTAssertTrue(RailLayout.hybrid.hasTopBar)
    }

    // MARK: - Space strip width (hybrid layout)

    func testSpaceStripHasAWidthForEachNameSetting() {
        XCTAssertEqual(SpaceStripMetrics.width(showingNames: true), SpaceStripMetrics.namedWidth)
        XCTAssertEqual(SpaceStripMetrics.width(showingNames: false), SpaceStripMetrics.compactWidth)
        XCTAssertGreaterThan(SpaceStripMetrics.namedWidth, SpaceStripMetrics.compactWidth)
    }

    /// The traffic lights sit over the strip. The compact strip is narrower than
    /// they are, so they overhang onto the service bar and it has to start clear
    /// of what is left — the fix the retired hybrid layout already had. The named
    /// strip swallows them, and the bar starts flush.
    func testServiceBarClearsTheTrafficLightsOverhangingTheCompactStrip() {
        let lights = SpaceStripMetrics.trafficLightsWidth
        XCTAssertEqual(lights, 82)
        XCTAssertEqual(
            SpaceStripMetrics.barLeadingInset(
                stripWidth: SpaceStripMetrics.width(showingNames: false),
                lightsWidth: lights
            ),
            30
        )
        XCTAssertEqual(
            SpaceStripMetrics.barLeadingInset(
                stripWidth: SpaceStripMetrics.width(showingNames: true),
                lightsWidth: lights
            ),
            0
        )
    }

    /// The traffic-light move measured on a real window, so CI checks it on
    /// macOS 14 and 15, where nobody can look. A window shaped like Chorus's
    /// (hidden title, content under the title bar) gets the positioner; then
    /// the test reads where AppKit put the buttons, before and after a resize,
    /// and asks the window which view a click low in the band would reach. That
    /// last one is what the bar's tabs need: the taller title bar must not take
    /// the click.
    @MainActor
    func testTrafficLightsLandInTheBandOnARealWindow() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView = content
        let positioner = TrafficLightsPositioner.PositionerView(bandHeight: ChorusCard.topBand)
        positioner.frame = content.bounds
        content.addSubview(positioner)
        window.orderFrontRegardless()
        defer { window.close() }

        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
        func assertLightsCentred(_ label: String) throws {
            let band = ChorusCard.topBand
            let height = window.frame.height
            let buttons = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
                try XCTUnwrap(window.standardWindowButton($0), label)
            }
            let frames = buttons.map { $0.convert($0.bounds, to: nil) }
            for frame in frames {
                // Window coordinates run up from the bottom edge.
                XCTAssertEqual(height - frame.midY, band / 2, accuracy: 1.5, "\(label): centre line")
            }
            XCTAssertEqual(frames[0].midX, band / 2, accuracy: 1.5, "\(label): first light's x")
            XCTAssertLessThan(frames[0].maxX, frames[1].minX, "\(label): lights overlap")
            XCTAssertLessThan(frames[2].maxX, SpaceStripMetrics.trafficLightsWidth, "\(label): lights pass the reserve")
        }

        settle()
        try assertLightsCentred("after first layout")

        window.setContentSize(NSSize(width: 1100, height: 720))
        settle()
        try assertLightsCentred("after resize")

        // A click low in the band, away from the lights, reaches the content.
        let frameView = try XCTUnwrap(content.superview)
        let point = NSPoint(x: 500, y: window.frame.height - ChorusCard.topBand + 8)
        let hit = frameView.hitTest(frameView.convert(point, from: nil))
        XCTAssertTrue(hit.map { $0 === content || $0.isDescendant(of: content) } ?? false,
                      "a click in the band hit \(String(describing: hit)) instead of the content")
    }

    /// The lights sit on the band's centre line, as far in from the side as
    /// down from the top, at AppKit's own spacing, and end inside the width
    /// the bars leave for them.
    func testTrafficLightsAreCentredInTheTopBand() {
        let origins = TrafficLightsLayout.origins(
            bandHeight: ChorusCard.topBand,
            buttonSize: CGSize(width: 14, height: 16),
            pitch: 20
        )
        XCTAssertEqual(origins.count, 3)
        XCTAssertEqual(origins.map(\.y), [18, 18, 18])
        XCTAssertEqual(origins.map(\.x), [19, 39, 59])
        // The first light's centre is 26 in from the side and 26 down.
        XCTAssertEqual(origins[0].x + 7, ChorusCard.topBand / 2)
        XCTAssertLessThan(origins[2].x + 14, SpaceStripMetrics.trafficLightsWidth)
        XCTAssertEqual(UnifiedRailView.barHeight, ChorusCard.topBand)
    }

    /// Glass is Off unless asked for, falls back to Off for anything it does
    /// not recognise, and is Off everywhere under Reduce Transparency. The
    /// picker's three names are distinct.
    func testWindowGlassStyleDefaultsAndFallbacks() {
        XCTAssertEqual(WindowGlassStyle.defaultStyle, .off)
        XCTAssertEqual(WindowGlassStyle.resolve(nil), .off)
        XCTAssertEqual(WindowGlassStyle.resolve("frosted"), .off)
        XCTAssertEqual(WindowGlassStyle.resolve("clear"), .clear)
        for style in WindowGlassStyle.allCases {
            XCTAssertEqual(style.effective(reduceTransparency: true), .off)
        }
        XCTAssertEqual(Set(WindowGlassStyle.allCases.map(\.displayName)).count, 3)
        XCTAssertEqual(WindowGlassStyle.regular.effective(reduceTransparency: false),
                       WindowGlassStyle.isGlassAvailable ? .regular : .off)
    }

    /// Only a reorder animates: the same rows in a new order. A space switch
    /// brings in different rows and must not play the spring.
    func testReorderKeyChangesOnlyForAReorder() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(ReorderKey(ids: [a, b]), ReorderKey(ids: [a, b]))
        XCTAssertNotEqual(ReorderKey(ids: [a, b]), ReorderKey(ids: [b, a]))
        XCTAssertEqual(ReorderKey(ids: [a, b]), ReorderKey(ids: [a, c]))
        XCTAssertEqual(ReorderKey(ids: [a, b]), ReorderKey(ids: [a, b, c]))
        XCTAssertEqual(ReorderKey(ids: [a, a]), ReorderKey(ids: [a, b]))
    }

    // MARK: - Notice shape, radius scale, selection against focus (build step 7)

    /// Eight radii down to three. The point of the scale is that there is
    /// nowhere else to go, so a fourth value is the thing the test catches.
    func testRadiusScaleHasExactlyThreeValues() {
        XCTAssertEqual(Set(ChorusRadius.allValues), [4, 8, 14])
        XCTAssertEqual(ChorusRadius.icon, 4)
        XCTAssertEqual(ChorusRadius.control, 8)
        XCTAssertEqual(ChorusRadius.surface, 14)
    }

    /// Three severities, and the tone has to carry the difference: same fill
    /// weight throughout, a different tint and a different icon per severity.
    func testNoticeSeveritiesAreDistinctInToneAndIcon() {
        let all = NoticeSeverity.allCases
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(Set(all.map(\.systemImage)).count, 3)
        // One fill weight for all three: the spec's point is that the fill does
        // not carry severity, the icon and the rule do.
        XCTAssertEqual(Set(all.map(\.fillOpacity)).count, 1)
    }

    /// Selection and keyboard focus must never be drawn the same way. The audit's
    /// finding was that `focusEffectDisabled()` deleted the focus signal instead
    /// of reshaping it; a fill for one and a ring for the other is the reshape.
    func testSelectionAndFocusNeverDrawTheSameMark() {
        XCTAssertEqual(RowMark(isSelected: true, isFocused: false), RowMark(fill: .selected, ring: false))
        XCTAssertEqual(RowMark(isSelected: false, isFocused: true), RowMark(fill: .none, ring: true))
        XCTAssertEqual(RowMark(isSelected: true, isFocused: true), RowMark(fill: .selected, ring: true))
        XCTAssertEqual(RowMark(isSelected: false, isFocused: false), RowMark(fill: .none, ring: false))
    }

    /// Hover is a third, quieter thing, and selection outranks it — a selected
    /// row under the pointer should not change weight.
    func testHoverIsOutrankedBySelection() {
        XCTAssertEqual(RowMark(isSelected: false, isFocused: false, isHovering: true).fill, .hover)
        XCTAssertEqual(RowMark(isSelected: true, isFocused: false, isHovering: true).fill, .selected)
    }

    /// Nothing a person reads in the chrome is set below 12 points.
    func testChromeTypeHasATwelvePointFloor() {
        XCTAssertGreaterThanOrEqual(ChorusType.captionSize, 12)
        XCTAssertGreaterThanOrEqual(ChorusType.labelSize, ChorusType.captionSize)
    }

    /// Reduce Motion turns every chrome movement off, not just some of them.
    func testReduceMotionDropsChromeAnimations() {
        XCTAssertNil(ChorusMotion.animation(ChorusMotion.sidebar, reduceMotion: true))
        XCTAssertNil(ChorusMotion.animation(ChorusMotion.reorder, reduceMotion: true))
        XCTAssertNotNil(ChorusMotion.animation(ChorusMotion.sidebar, reduceMotion: false))
    }

    // MARK: - Service health (build step 6)

    /// A load starting always means loading, including a retry after a failure —
    /// otherwise the orange dot would sit there through a successful reload.
    func testServiceHealthStartingALoadAlwaysMeansLoading() {
        XCTAssertEqual(ServiceHealth.live.next(.startedLoading), .loading)
        XCTAssertEqual(ServiceHealth.failed.next(.startedLoading), .loading)
        XCTAssertEqual(ServiceHealth.loading.next(.startedLoading), .loading)
    }

    func testServiceHealthFinishingALoadClearsBothLoadingAndFailed() {
        XCTAssertEqual(ServiceHealth.loading.next(.finishedLoading), .live)
        XCTAssertEqual(ServiceHealth.failed.next(.finishedLoading), .live)
        XCTAssertEqual(ServiceHealth.live.next(.finishedLoading), .live)
    }

    /// Stop, a replacing navigation or a download ends a load with neither
    /// callback. The ring must come down, and an earlier failure must stay.
    func testServiceHealthStoppingALoadClearsTheRingButNotAFailure() {
        XCTAssertEqual(ServiceHealth.loading.next(.stoppedLoading), .live)
        XCTAssertEqual(ServiceHealth.live.next(.stoppedLoading), .live)
        XCTAssertEqual(ServiceHealth.failed.next(.stoppedLoading), .failed)
    }

    /// A download or a URL WebKit can't show is not a connection failure, so the
    /// page stays instead of "Unable to connect". A real network error does not.
    func testProvisionalFailuresThatKeepTheCurrentPage() {
        let cancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        let download = NSError(domain: "WebKitErrorDomain", code: 102)
        let cannotShow = NSError(domain: "WebKitErrorDomain", code: 101)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertTrue(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: cancelled, hasCommittedPage: true))
        XCTAssertTrue(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: download, hasCommittedPage: true))
        XCTAssertTrue(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: cannotShow, hasCommittedPage: true))
        XCTAssertFalse(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: offline, hasCommittedPage: true))
    }

    /// On a first load there is no page to keep, so a download or an unshowable
    /// URL there is a service that never came up and must say so. A Stop is
    /// still a Stop.
    func testWithNoCommittedPageOnlyACancelKeepsTheBlankView() {
        let cancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        let download = NSError(domain: "WebKitErrorDomain", code: 102)
        let cannotShow = NSError(domain: "WebKitErrorDomain", code: 101)
        XCTAssertTrue(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: cancelled, hasCommittedPage: false))
        XCTAssertFalse(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: download, hasCommittedPage: false))
        XCTAssertFalse(WebViewCoordinator.keepsCurrentPage(afterProvisionalFailure: cannotShow, hasCommittedPage: false))
    }

    func testServiceHealthFailureWins() {
        XCTAssertEqual(ServiceHealth.loading.next(.failed), .failed)
        XCTAssertEqual(ServiceHealth.live.next(.failed), .failed)
    }

    /// Signed-out detection is deliberately not built (there is no general signal
    /// for it — see the spec). The case exists so the rail can draw it, but no
    /// navigation event may ever produce it, and nothing should quietly start.
    func testNoNavigationEventEverProducesSignedOut() {
        for start in [ServiceHealth.live, .loading, .failed, .signedOut] {
            for event in ServiceHealth.Event.allCases {
                XCTAssertNotEqual(start.next(event), .signedOut, "\(start) + \(event) produced signedOut")
            }
        }
    }

    /// Only `live` draws nothing. The other three each need a mark, and each mark
    /// needs a shape of its own — colour alone fails a red-green colour-blind
    /// user, which is the app's own standard.
    func testOnlyLiveDrawsNoDotAndEveryOtherStateHasItsOwnShape() {
        XCTAssertFalse(ServiceHealth.live.drawsDot)
        XCTAssertTrue(ServiceHealth.loading.drawsDot)
        XCTAssertTrue(ServiceHealth.failed.drawsDot)
        XCTAssertTrue(ServiceHealth.signedOut.drawsDot)

        let shapes = [ServiceHealth.loading, .failed, .signedOut].map(\.dotShape)
        XCTAssertEqual(Set(shapes).count, 3, "two health states share a silhouette")
    }

    /// The state has to reach VoiceOver in words, not only as a coloured dot.
    func testSpokenLabelCarriesHealthInWords() {
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Slack", badgeCount: 0, isHibernated: false, isMuted: false, health: .live),
            "Slack"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Slack", badgeCount: 0, isHibernated: false, isMuted: false, health: .loading),
            "Slack, loading"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Slack", badgeCount: 3, isHibernated: false, isMuted: false, health: .failed),
            "Slack, 3 unread, failed to load"
        )
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Slack", badgeCount: 0, isHibernated: false, isMuted: true, health: .signedOut),
            "Slack, muted, signed out"
        )
    }

    func testSpokenLabelSaysWhenAServiceIsPlayingAudio() {
        XCTAssertEqual(
            ServiceAccessibility.label(name: "Spotify", badgeCount: 0, isHibernated: false, isMuted: false, isPlayingAudio: true),
            "Spotify, playing audio"
        )
    }

    // MARK: - Media on switch-away

    /// Leaving a service in a call must not silence it: the other person would
    /// go quiet while the microphone kept sending. Leaving one that is playing
    /// music must not stop the music. Anything else is paused.
    func testSwitchingAwayKeepsCallsAndAudioPlaying() {
        XCTAssertFalse(WebViewPool.suspendsMediaOnSwitchAway(isCapturing: true, isPlayingAudio: false), "a call keeps its sound")
        XCTAssertFalse(WebViewPool.suspendsMediaOnSwitchAway(isCapturing: false, isPlayingAudio: true), "music keeps playing")
        XCTAssertTrue(WebViewPool.suspendsMediaOnSwitchAway(isCapturing: false, isPlayingAudio: false), "a quiet page is paused")
    }

    // MARK: - Space header and palette (build step 4)

    // The two tests that pinned the palette's ⌘ digits are gone with the digits
    // themselves (1.5.19). They pinned arithmetic that was never reached: the
    // menu owns ⌘1–⌘9 for service switching and dispatches first, so the
    // palette's key handler never saw them. Both tests passed the whole time,
    // which is the point worth remembering — a green test over a function
    // nothing calls says nothing about the feature.

    func testSpacePaletteSubtitleCountsServices() {
        XCTAssertEqual(SpacePalette.subtitle(serviceCount: 0), "No services")
        XCTAssertEqual(SpacePalette.subtitle(serviceCount: 1), "1 service")
        XCTAssertEqual(SpacePalette.subtitle(serviceCount: 4), "4 services")
    }

    /// VoiceOver hears everything the row shows: name, how many services, the
    /// unread count, and mute. Mirrors `ServiceAccessibility.label`.
    func testSpacePaletteRowSpokenLabelFoldsInCountBadgeAndMute() {
        XCTAssertEqual(
            SpacePalette.rowLabel(name: "Work", serviceCount: 3, badgeCount: 0, isMuted: false),
            "Work, 3 services"
        )
        XCTAssertEqual(
            SpacePalette.rowLabel(name: "Work", serviceCount: 1, badgeCount: 1, isMuted: false),
            "Work, 1 service, 1 unread"
        )
        XCTAssertEqual(
            SpacePalette.rowLabel(name: "Work", serviceCount: 2, badgeCount: 7, isMuted: true),
            "Work, 2 services, 7 unread, muted"
        )
    }

    /// The header says where you are and that it opens something. The trait is
    /// applied by the view; this pins the words.
    func testSpaceHeaderSpokenLabelFoldsInBadgeAndMute() {
        XCTAssertEqual(SpaceHeader.label(spaceName: "Work", badgeCount: 0, isMuted: false), "Work")
        XCTAssertEqual(SpaceHeader.label(spaceName: "Work", badgeCount: 1, isMuted: false), "Work, 1 unread")
        XCTAssertEqual(SpaceHeader.label(spaceName: "Work", badgeCount: 12, isMuted: true), "Work, 12 unread, muted")
    }

    /// With no space resolved the header still draws rather than collapsing the
    /// rail, and it says so.
    func testSpaceHeaderLabelWithoutASpace() {
        XCTAssertEqual(SpaceHeader.label(spaceName: nil, badgeCount: 0, isMuted: false), "No space")
    }

    func testAppearanceModeParsesFromStoredValueWithSystemFallback() {
        XCTAssertEqual(AppPreferences(appearanceModeRaw: nil).appearanceMode, .system)
        XCTAssertEqual(AppPreferences(appearanceModeRaw: "system").appearanceMode, .system)
        XCTAssertEqual(AppPreferences(appearanceModeRaw: "light").appearanceMode, .light)
        XCTAssertEqual(AppPreferences(appearanceModeRaw: "dark").appearanceMode, .dark)
        XCTAssertEqual(AppPreferences(appearanceModeRaw: "garbage").appearanceMode, .system)
    }

    // MARK: - Notification grouping by space

    /// A fresh in-memory store. `NotificationGrouping.grouped` now skips links
    /// whose service has no `modelContext` (a dangling or never-inserted model),
    /// so these tests must use live, inserted models rather than detached ones.
    /// Returns the container — the caller must hold it for the test's duration;
    /// using only its `mainContext` after the container deallocates crashes.
    private func makeGroupingContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Space.self, ServiceInstance.self, SpaceServiceLink.self, RailDivider.self, ServiceGroup.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// Links an already-inserted service to an already-inserted space by
    /// inserting a join row; SwiftData maintains both relationship sides.
    @discardableResult
    private func link(_ service: ServiceInstance, to space: Space, sortOrder: Int, in ctx: ModelContext) -> SpaceServiceLink {
        let link = SpaceServiceLink(sortOrder: sortOrder, space: space, service: service)
        // Insert only if the relationships did not already pull it in. When both
        // ends are in the context, building the link wires the inverses and the
        // link is registered with them; inserting again is a second registration,
        // which macOS 26 tolerates and macOS 14 traps on. When the ends are
        // detached the link is not registered and the insert is what it needs.
        if link.modelContext == nil {
            ctx.insert(link)
        }
        return link
    }

    func testNotificationGroupingIsFlatAndHeaderlessWhenNoSpacesHaveMembers() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let a = ServiceInstance(label: "Zulip", url: "https://z.example")
        let b = ServiceInstance(label: "Asana", url: "https://a.example")
        let empty = Space(name: "Empty", emoji: "📭", sortOrder: 0)
        [a, b].forEach(ctx.insert)
        ctx.insert(empty)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [empty], services: [a, b])

        XCTAssertFalse(result.showsHeaders)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertNil(result.groups[0].space)
        // Flat bucket is sorted by label.
        XCTAssertEqual(result.groups[0].services.map(\.label), ["Asana", "Zulip"])
    }

    func testNotificationGroupingFollowsSpaceOrderThenLinkOrder() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let work = Space(name: "Work", emoji: "🏢", sortOrder: 0)
        let play = Space(name: "Play", emoji: "🎮", sortOrder: 1)
        let slack = ServiceInstance(label: "Slack", url: "https://s.example")
        let gmail = ServiceInstance(label: "Gmail", url: "https://g.example")
        let discord = ServiceInstance(label: "Discord", url: "https://d.example")
        [work, play].forEach(ctx.insert)
        [slack, gmail, discord].forEach(ctx.insert)
        // Add gmail first but at a higher sortOrder to prove link order wins.
        link(gmail, to: work, sortOrder: 1, in: ctx)
        link(slack, to: work, sortOrder: 0, in: ctx)
        link(discord, to: play, sortOrder: 0, in: ctx)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [work, play], services: [slack, gmail, discord])

        XCTAssertTrue(result.showsHeaders)
        XCTAssertEqual(result.groups.map { $0.space?.name }, ["Work", "Play"])
        XCTAssertEqual(result.groups[0].services.map(\.label), ["Slack", "Gmail"])
        XCTAssertEqual(result.groups[1].services.map(\.label), ["Discord"])
    }

    func testNotificationGroupingPutsUngroupedServicesInTrailingBucket() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let work = Space(name: "Work", emoji: "🏢", sortOrder: 0)
        let slack = ServiceInstance(label: "Slack", url: "https://s.example")
        let loose2 = ServiceInstance(label: "Notion", url: "https://n.example")
        let loose1 = ServiceInstance(label: "Figma", url: "https://f.example")
        ctx.insert(work)
        [slack, loose2, loose1].forEach(ctx.insert)
        link(slack, to: work, sortOrder: 0, in: ctx)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [work], services: [slack, loose2, loose1])

        XCTAssertTrue(result.showsHeaders)
        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.groups[0].space?.name, "Work")
        XCTAssertNil(result.groups[1].space)  // the ungrouped bucket, last
        XCTAssertEqual(result.groups[1].services.map(\.label), ["Figma", "Notion"])
    }

    func testNotificationGroupingSkipsSpacesWithNoServices() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let full = Space(name: "Full", emoji: "📥", sortOrder: 0)
        let empty = Space(name: "Empty", emoji: "📭", sortOrder: 1)
        let slack = ServiceInstance(label: "Slack", url: "https://s.example")
        [full, empty].forEach(ctx.insert)
        ctx.insert(slack)
        link(slack, to: full, sortOrder: 0, in: ctx)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [full, empty], services: [slack])

        XCTAssertEqual(result.groups.map { $0.space?.name }, ["Full"])
    }

    func testNotificationGroupingRepeatsServiceInEachSpace() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let home = Space(name: "Home", emoji: "🏠", sortOrder: 0)
        let design = Space(name: "Design", emoji: "🎨", sortOrder: 1)
        let slack = ServiceInstance(label: "Slack", url: "https://s.example")
        [home, design].forEach(ctx.insert)
        ctx.insert(slack)
        link(slack, to: home, sortOrder: 0, in: ctx)
        link(slack, to: design, sortOrder: 0, in: ctx)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [home, design], services: [slack])

        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.groups[0].services.map(\.label), ["Slack"])
        XCTAssertEqual(result.groups[1].services.map(\.label), ["Slack"])
        // Same underlying object under both headers, so toggles stay in sync.
        XCTAssertTrue(result.groups[0].services[0] === result.groups[1].services[0])
        // No ungrouped bucket when every service belongs to a space.
        XCTAssertFalse(result.groups.contains { $0.space == nil })
    }

    func testNotificationGroupingPutsGlobalServicesInTheirOwnFirstGroup() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let work = Space(name: "Work", emoji: "💼", sortOrder: 0)
        let slack = ServiceInstance(label: "Slack", url: "https://s.example")
        let calendar = ServiceInstance(label: "Calendar", url: "https://c.example")
        let loose = ServiceInstance(label: "Loose", url: "https://l.example")
        ctx.insert(work)
        [slack, calendar, loose].forEach(ctx.insert)
        calendar.isGlobal = true
        calendar.globalSortOrder = 0
        link(slack, to: work, sortOrder: 0, in: ctx)
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [work], services: [slack, calendar, loose])

        XCTAssertTrue(result.showsHeaders)
        XCTAssertEqual(result.groups.count, 3)
        XCTAssertTrue(result.groups[0].isGlobal)
        XCTAssertEqual(result.groups[0].services.map(\.label), ["Calendar"])
        XCTAssertEqual(result.groups[1].space?.name, "Work")
        // A link-less service that is not global keeps the "Ungrouped" bucket.
        XCTAssertFalse(result.groups[2].isGlobal)
        XCTAssertNil(result.groups[2].space)
        XCTAssertEqual(result.groups[2].services.map(\.label), ["Loose"])
    }

    func testNotificationGroupingShowsHeadersWhenOnlyGlobalsExist() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext
        let empty = Space(name: "Empty", emoji: "📭", sortOrder: 0)
        let calendar = ServiceInstance(label: "Calendar", url: "https://c.example")
        ctx.insert(empty)
        ctx.insert(calendar)
        calendar.isGlobal = true
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [empty], services: [calendar])

        XCTAssertTrue(result.showsHeaders)
        XCTAssertEqual(result.groups.map(\.isGlobal), [true])
    }

    /// Exercises the dangling-link guard: a link whose service has no
    /// `modelContext` (a deleted or never-inserted model — the crash class the
    /// A link whose service is gone must be skipped, not grouped.
    ///
    /// The dangling link is made by clearing `service` on a real, saved link,
    /// which is only expressible because that relationship is optional now. The
    /// earlier version of this test fabricated one from three never-inserted
    /// models instead, and that turned out to be untestable ground rather than a
    /// clever shortcut: detached @Model objects wired to each other crash macOS
    /// 14 outright, in several different ways depending on which one you fix
    /// first. Nulling the reference is both supported and closer to what the
    /// store actually holds after a service is deleted.
    func testNotificationGroupingSkipsLinkWhoseServiceIsGone() throws {
        let container = try makeGroupingContainer()
        let ctx = container.mainContext

        let live = Space(name: "Live", emoji: "✅", sortOrder: 0)
        let alpha = ServiceInstance(label: "Alpha", url: "https://a.example")
        let ghost = Space(name: "Ghost", emoji: "👻", sortOrder: 1)
        let beta = ServiceInstance(label: "Beta", url: "https://b.example")
        ctx.insert(live); ctx.insert(alpha); ctx.insert(ghost); ctx.insert(beta)
        try ctx.save()

        link(alpha, to: live, sortOrder: 0, in: ctx)
        let dangling = link(beta, to: ghost, sortOrder: 0, in: ctx)
        try ctx.save()

        dangling.service = nil
        try ctx.save()

        let result = NotificationGrouping.grouped(spaces: [live, ghost], services: [alpha, beta])

        // Ghost is the point: its one link leads nowhere, so it has no members
        // and does not appear as a space at all. Without the guard it would show
        // up looking populated.
        XCTAssertFalse(
            result.groups.contains { $0.space?.name == "Ghost" },
            "a space whose only link is dangling must not be grouped"
        )
        XCTAssertEqual(result.groups.first?.space?.name, "Live")
        XCTAssertEqual(result.groups.first?.services.map(\.label), ["Alpha"])

        // Beta lands in the ungrouped bucket, and that is right rather than a
        // leak: it is a real service that now belongs to no space, which is
        // exactly what the bucket is for. What must not happen is Beta being
        // listed under a named space.
        XCTAssertFalse(
            result.groups.contains { $0.space != nil && $0.services.contains { $0.label == "Beta" } },
            "Beta must not be listed under any space"
        )
        XCTAssertTrue(
            result.groups.contains { $0.space == nil && $0.services.contains { $0.label == "Beta" } },
            "a service with no live link belongs in the ungrouped bucket"
        )
    }

    // MARK: - Move service to space

    func testEligibleSpaceIDsExcludesCurrentMemberships() {
        let a = UUID(), b = UUID(), c = UUID()
        // A service that lives in `a` can be moved to `b` and `c`, not `a`.
        XCTAssertEqual(
            SpaceMove.eligibleSpaceIDs(allSpaceIDs: [a, b, c], memberSpaceIDs: [a]),
            [b, c]
        )
        // Order follows `allSpaceIDs` (the sorted space rail).
        XCTAssertEqual(
            SpaceMove.eligibleSpaceIDs(allSpaceIDs: [c, a, b], memberSpaceIDs: [a]),
            [c, b]
        )
    }

    func testEligibleSpaceIDsEmptyWhenServiceIsEverywhere() {
        let a = UUID(), b = UUID()
        // Already a member of every space → nothing to move into (menu falls
        // back to "New Space…" only).
        XCTAssertEqual(
            SpaceMove.eligibleSpaceIDs(allSpaceIDs: [a, b], memberSpaceIDs: [a, b]),
            []
        )
        // No spaces at all → nothing eligible.
        XCTAssertEqual(
            SpaceMove.eligibleSpaceIDs(allSpaceIDs: [], memberSpaceIDs: [a]),
            []
        )
    }

    /// Exercises the SwiftData reassignment behind `ServiceSidebarView.moveService`
    /// against a real in-memory store: repointing a link's `space` relocates the
    /// service between spaces (the source space loses it, the target gains it at
    /// the tail) and never leaves the service with zero or duplicate links.
    func testMoveServiceRelocatesLinkBetweenSpacesAtTail() throws {
        let container = try ModelContainer(
            for: Space.self, ServiceInstance.self, SpaceServiceLink.self, RailDivider.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ctx = container.mainContext

        let spaceA = Space(name: "A", emoji: "🅰️", sortOrder: 0)
        let spaceB = Space(name: "B", emoji: "🅱️", sortOrder: 1)
        let moving = ServiceInstance(label: "Slack", url: "https://s.example")
        let residentOfB = ServiceInstance(label: "Gmail", url: "https://g.example")
        [spaceA, spaceB].forEach(ctx.insert)
        [moving, residentOfB].forEach(ctx.insert)

        let movingLink = SpaceServiceLink(sortOrder: 0, space: spaceA, service: moving)
        let bLink = SpaceServiceLink(sortOrder: 0, space: spaceB, service: residentOfB)
        [movingLink, bLink].forEach(ctx.insert)
        try ctx.save()

        // Replicate moveService: compute the target's tail order *before*
        // repointing, then reassign the link's space.
        let before = try ctx.fetch(FetchDescriptor<SpaceServiceLink>())
        let targetOrders = before.filter { $0.space?.id == spaceB.id }.map(\.sortOrder)
        movingLink.sortOrder = (targetOrders.max() ?? -1) + 1
        movingLink.space = spaceB
        try ctx.save()

        let after = try ctx.fetch(FetchDescriptor<SpaceServiceLink>())
        let inA = after.filter { $0.space?.id == spaceA.id }
        let inB = after.filter { $0.space?.id == spaceB.id }.sorted { $0.sortOrder < $1.sortOrder }

        XCTAssertTrue(inA.isEmpty, "source space should hold no links after the move")
        XCTAssertEqual(inB.map { $0.service?.label }, ["Gmail", "Slack"], "moved service lands at the tail of the target")
        XCTAssertEqual(inB.last?.sortOrder, 1)
        // The service keeps exactly one link: no orphan, no double-link.
        XCTAssertEqual(after.filter { $0.service?.id == moving.id }.count, 1)
    }

    // MARK: - Media permission resolution

    func testMediaEffectivePolicyPrefersServiceThenGlobalThenAsk() {
        // Explicit service value wins over the global default.
        XCTAssertEqual(MediaPermissionResolver.effectivePolicy(serviceRaw: "allow", globalRaw: "deny"), .allow)
        // Falls back to the global default when the service has no value.
        XCTAssertEqual(MediaPermissionResolver.effectivePolicy(serviceRaw: nil, globalRaw: "deny"), .deny)
        // Falls back to .ask when neither is set, or either is unparseable.
        XCTAssertEqual(MediaPermissionResolver.effectivePolicy(serviceRaw: nil, globalRaw: nil), .ask)
        XCTAssertEqual(MediaPermissionResolver.effectivePolicy(serviceRaw: "garbage", globalRaw: nil), .ask)
    }

    func testMediaResolveSingleTypeReadsTheMatchingField() {
        // .camera reads only the camera field.
        XCTAssertEqual(MediaPermissionResolver.resolve(.camera, camera: .allow, microphone: .deny), .grant)
        XCTAssertEqual(MediaPermissionResolver.resolve(.camera, camera: .deny, microphone: .allow), .deny)
        XCTAssertEqual(MediaPermissionResolver.resolve(.camera, camera: .ask, microphone: .allow), .ask)
        // .microphone reads only the microphone field.
        XCTAssertEqual(MediaPermissionResolver.resolve(.microphone, camera: .allow, microphone: .deny), .deny)
        XCTAssertEqual(MediaPermissionResolver.resolve(.microphone, camera: .deny, microphone: .allow), .grant)
        XCTAssertEqual(MediaPermissionResolver.resolve(.microphone, camera: .allow, microphone: .ask), .ask)
    }

    func testMediaResolveCameraAndMicrophoneIsMostRestrictive() {
        // Grant only when BOTH allow.
        XCTAssertEqual(MediaPermissionResolver.resolve(.cameraAndMicrophone, camera: .allow, microphone: .allow), .grant)
        // Deny if EITHER denies (deny beats ask and allow).
        XCTAssertEqual(MediaPermissionResolver.resolve(.cameraAndMicrophone, camera: .deny, microphone: .allow), .deny)
        XCTAssertEqual(MediaPermissionResolver.resolve(.cameraAndMicrophone, camera: .ask, microphone: .deny), .deny)
        // Ask if EITHER asks and neither denies.
        XCTAssertEqual(MediaPermissionResolver.resolve(.cameraAndMicrophone, camera: .ask, microphone: .allow), .ask)
        XCTAssertEqual(MediaPermissionResolver.resolve(.cameraAndMicrophone, camera: .allow, microphone: .ask), .ask)
    }

    func testMediaPolicyAccessorsDefaultToAskAndRoundTrip() {
        let service = ServiceInstance(label: "S", url: "https://s.example")
        // Unset → .ask, and the raw stays nil so resolution can fall back to global.
        XCTAssertEqual(service.cameraPolicy, .ask)
        XCTAssertEqual(service.microphonePolicy, .ask)
        XCTAssertNil(service.cameraPolicyRaw)
        XCTAssertNil(service.microphonePolicyRaw)
        // Setting pins the raw string.
        service.cameraPolicy = .allow
        service.microphonePolicy = .deny
        XCTAssertEqual(service.cameraPolicyRaw, "allow")
        XCTAssertEqual(service.microphonePolicyRaw, "deny")
        XCTAssertEqual(service.cameraPolicy, .allow)
        XCTAssertEqual(service.microphonePolicy, .deny)
    }

    func testMediaAskedFieldsGatesByRequestKind() {
        // A mic-only request with BOTH fields unset (.ask) marks ONLY the mic as
        // asked — so answering the prompt can never silently pin the camera to
        // Allow (the cross-device over-grant this guards).
        var asked = MediaPermissionResolver.askedFields(.microphone, camera: .ask, microphone: .ask)
        XCTAssertFalse(asked.camera)
        XCTAssertTrue(asked.microphone)
        // Camera-only request → only the camera.
        asked = MediaPermissionResolver.askedFields(.camera, camera: .ask, microphone: .ask)
        XCTAssertTrue(asked.camera)
        XCTAssertFalse(asked.microphone)
        // Combined request marks a field only when it's actually .ask; an
        // already-explicit field is left out so it isn't overwritten.
        asked = MediaPermissionResolver.askedFields(.cameraAndMicrophone, camera: .ask, microphone: .allow)
        XCTAssertTrue(asked.camera)
        XCTAssertFalse(asked.microphone)
        asked = MediaPermissionResolver.askedFields(.cameraAndMicrophone, camera: .ask, microphone: .ask)
        XCTAssertTrue(asked.camera)
        XCTAssertTrue(asked.microphone)
    }

    func testCaptureOriginTrustSeparatesSharedHostingSuffixes() {
        typealias C = WebViewCoordinator
        // Exact host, and same registrable domain for a normal domain — trusted
        // (e.g. Slack workspace subdomains).
        XCTAssertTrue(C.belongsToService("app.slack.com", serviceHost: "app.slack.com"))
        XCTAssertTrue(C.belongsToService("huddle.slack.com", serviceHost: "app.slack.com"))
        // Different owners sharing a multi-tenant hosting suffix — NOT trusted
        // (this is the grant-leak the fix closes).
        XCTAssertFalse(C.belongsToService("attacker.web.app", serviceHost: "alice.web.app"))
        XCTAssertFalse(C.belongsToService("evil.github.io", serviceHost: "myapp.github.io"))
        // Same tenant under a shared suffix (its own subdomain) — trusted.
        XCTAssertTrue(C.belongsToService("sub.alice.web.app", serviceHost: "alice.web.app"))
        // Cross registrable domain — not trusted (fails safe; pre-existing).
        XCTAssertFalse(C.belongsToService("messenger.com", serviceHost: "facebook.com"))
        // Shared-umbrella domains keep the exact-host rule.
        XCTAssertFalse(C.belongsToService("docs.google.com", serviceHost: "mail.google.com"))
        XCTAssertTrue(C.belongsToService("mail.google.com", serviceHost: "mail.google.com"))
        // Empty host — not trusted.
        XCTAssertFalse(C.belongsToService("", serviceHost: "alice.web.app"))
    }

    func testMediaPromptCopyNamesTheRealRequester() {
        // The service's own origin — the prompt names the service.
        let own = AppState.MediaPermissionRequest(
            id: UUID(), serviceLabel: "Slack", originHost: nil, camAsked: false, micAsked: true)
        XCTAssertEqual(own.title, "Allow Slack to use your microphone?")
        XCTAssertTrue(own.message.hasPrefix("Slack wants to use your microphone"))
        // A cross-domain origin — the prompt names the ORIGIN (not the service),
        // and the body says which service opened it, so it can't spoof the service.
        let foreign = AppState.MediaPermissionRequest(
            id: UUID(), serviceLabel: "Messenger", originHost: "messenger.com", camAsked: true, micAsked: true)
        XCTAssertEqual(foreign.title, "Allow messenger.com to use your camera and microphone?")
        XCTAssertTrue(foreign.message.hasPrefix("messenger.com, opened by Messenger"))
    }

    func testBackgroundServiceCannotOpenAWindowWithoutAClick() {
        typealias C = WebViewCoordinator
        XCTAssertTrue(C.refusesBackgroundWindow(navigationType: .other, openerIsPopup: false, serviceOnScreen: false),
                      "a background page's window.open on a timer is refused")
        XCTAssertFalse(C.refusesBackgroundWindow(navigationType: .other, openerIsPopup: false, serviceOnScreen: true),
                       "the service on screen may open windows by script, as sign-in buttons do")
        XCTAssertFalse(C.refusesBackgroundWindow(navigationType: .linkActivated, openerIsPopup: false, serviceOnScreen: false),
                       "a clicked link is the user's own doing")
        XCTAssertFalse(C.refusesBackgroundWindow(navigationType: .other, openerIsPopup: true, serviceOnScreen: false),
                       "a sign-in popup keeps working after the user switches services")
    }

    func testForeignCaptureOutcomeNeverGrantsAForeignOriginSilently() {
        // A foreign MAIN-frame origin prompts, naming the real origin, even for a
        // call vendor whose service is pinned to Allow. A crafted sign-in link
        // (`evil.example/login?redirect_uri=<the service>`) stays in the service's
        // frame, so that page must not inherit the service's grant.
        XCTAssertEqual(
            AppState.foreignCaptureOutcome(isMainFrame: true, originHost: "messenger.com"),
            .promptNamingOrigin)
        XCTAssertEqual(
            AppState.foreignCaptureOutcome(isMainFrame: true, originHost: "evil.example.com"),
            .promptNamingOrigin)

        // A third-party SUBFRAME fails closed.
        XCTAssertEqual(
            AppState.foreignCaptureOutcome(isMainFrame: false, originHost: "messenger.com"),
            .deny)

        // An empty origin fails closed.
        XCTAssertEqual(
            AppState.foreignCaptureOutcome(isMainFrame: true, originHost: ""),
            .deny)
    }

    func testShouldBustCachesOnlyAfterAVersionChange() {
        // Fresh install (no previous version) — nothing stale to bust.
        XCTAssertFalse(AppState.shouldBustCachesOnLaunch(previousVersion: nil, currentVersion: "1.5.3"))
        // Normal relaunch on the same version — no bust.
        XCTAssertFalse(AppState.shouldBustCachesOnLaunch(previousVersion: "1.5.3", currentVersion: "1.5.3"))
        // Updated to a new version — bust the icon caches.
        XCTAssertTrue(AppState.shouldBustCachesOnLaunch(previousVersion: "1.5.2", currentVersion: "1.5.3"))
        // Unknown current version (missing Info key) — don't bust spuriously.
        XCTAssertFalse(AppState.shouldBustCachesOnLaunch(previousVersion: "1.5.2", currentVersion: ""))
    }

    // MARK: - Store pre-migration snapshots

    /// Makes a throwaway directory holding a fake `default.store` triple and
    /// returns the store URL. The caller removes the directory when done.
    private func makeFakeStore() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-snapshot-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = dir.appending(path: "default.store")
        for suffix in ["", "-wal", "-shm"] {
            try Data("db\(suffix)".utf8).write(to: URL(fileURLWithPath: store.path + suffix))
        }
        return store
    }

    private func snapshotFiles(besides store: URL) -> [String] {
        let dir = store.deletingLastPathComponent()
        let prefix = store.lastPathComponent + StoreRepair.snapshotInfix
        let all = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return all.filter { $0.hasPrefix(prefix) }.sorted()
    }

    func testSnapshotCopiesTheWholeStoreTriple() throws {
        let store = try makeFakeStore()
        defer { try? FileManager.default.removeItem(at: store.deletingLastPathComponent()) }

        StoreRepair.snapshot(at: store, stamp: "1000000000")

        let made = snapshotFiles(besides: store)
        XCTAssertEqual(made, [
            "default.store.snapshot-1000000000.bak",
            "default.store.snapshot-1000000000.bak-shm",
            "default.store.snapshot-1000000000.bak-wal",
        ])
    }

    func testPruneKeepsOnlyTheMostRecentSnapshots() throws {
        let store = try makeFakeStore()
        defer { try? FileManager.default.removeItem(at: store.deletingLastPathComponent()) }

        // Five snapshots, oldest to newest by their fixed-width stamp.
        for stamp in ["1000000001", "1000000002", "1000000003", "1000000004", "1000000005"] {
            StoreRepair.snapshot(at: store, stamp: stamp)
        }
        StoreRepair.pruneSnapshots(at: store, keeping: 2)

        // Only the two newest triples survive (3 files each).
        let survivors = snapshotFiles(besides: store)
        XCTAssertEqual(survivors.count, 6)
        XCTAssertTrue(survivors.allSatisfy { $0.contains("1000000004") || $0.contains("1000000005") })
    }

    func testBackupOnlyRunsWhenTheVersionChanges() throws {
        let store = try makeFakeStore()
        defer { try? FileManager.default.removeItem(at: store.deletingLastPathComponent()) }
        let suite = "chorus-snapshot-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // First launch on 1.5.7 — snapshot taken.
        StoreRepair.backupBeforeMigrationIfNeeded(at: store, version: "1.5.7", defaults: defaults, keeping: 3)
        XCTAssertEqual(snapshotFiles(besides: store).count, 3)

        // Relaunch, same version — no new snapshot.
        StoreRepair.backupBeforeMigrationIfNeeded(at: store, version: "1.5.7", defaults: defaults, keeping: 3)
        XCTAssertEqual(snapshotFiles(besides: store).count, 3)

        // New version installed — snapshot the pre-migration state again.
        StoreRepair.backupBeforeMigrationIfNeeded(at: store, version: "1.5.8", defaults: defaults, keeping: 3)
        XCTAssertEqual(snapshotFiles(besides: store).count, 6)
    }

    func testBackupIsANoOpWhenNoStoreExistsYet() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-snapshot-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = dir.appending(path: "default.store")  // never created
        let suite = "chorus-snapshot-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        StoreRepair.backupBeforeMigrationIfNeeded(at: store, version: "1.5.7", defaults: defaults, keeping: 3)
        XCTAssertEqual(snapshotFiles(besides: store).count, 0)
    }

    // MARK: - VersionedSchema migration

    /// Go/no-go for the enum-nested layout: SwiftData must resolve each nested
    /// `@Model` to its bare class name, else a real store won't match the
    /// declared version. (Verified here on this machine's macOS; the 14.0 target
    /// still needs a real-device pass per the plan — entity naming is a
    /// compile-time behavior so this is a fair proxy, the migration race is not.)
    func testVersionedSchemaEntityNamesAreBare() {
        let schemas: [(String, Schema)] = [
            ("V1_5_11", Schema(versionedSchema: ChorusSchemaV1_5_11.self)),
            ("V1_5_12", Schema(versionedSchema: ChorusSchemaV1_5_12.self)),
            ("V1_5_13", Schema(versionedSchema: ChorusSchemaV1_5_13.self)),
            ("V1_5_19", Schema(versionedSchema: ChorusSchemaV1_5_19.self)),
            ("VCurrent", Schema(versionedSchema: ChorusSchemaVCurrent.self)),
        ]
        for (label, schema) in schemas {
            let names = Set(schema.entities.map(\.name))
            for expected in ["ServiceInstance", "Space", "SpaceServiceLink", "AppPreferences"] {
                XCTAssertTrue(names.contains(expected), "\(label) entity names not bare: \(names)")
            }
        }
    }

    /// The plan's versions strictly increase and its stages connect every
    /// consecutive pair with no gap.
    func testMigrationPlanShapeIsContiguousAndIncreasing() {
        let versions = ChorusMigrationPlan.schemas.map { $0.versionIdentifier }
        XCTAssertEqual(versions, versions.sorted(), "versionIdentifiers must be in increasing order")
        XCTAssertEqual(Set(versions).count, versions.count, "versionIdentifiers must be unique")
        XCTAssertEqual(
            ChorusMigrationPlan.stages.count,
            ChorusMigrationPlan.schemas.count - 1,
            "need exactly one stage between each consecutive version"
        )
    }

    /// Drift guard: the current stored shape is pinned here. If this fails, a
    /// stored property changed on a model — freeze the prior shape as a new
    /// `ChorusSchemaV…`, bump `ChorusSchemaVCurrent`, add a stage + fixture, then
    /// update these sets. Turns "forgot to version a schema change" into a red
    /// test. `AppPreferences` is covered because the historical versioned schemas
    /// share a FROZEN copy of it — this catches drift between that frozen copy and
    /// the live model.
    func testCurrentStoredShapeIsPinned() throws {
        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        func entity(_ name: String) throws -> Schema.Entity {
            try XCTUnwrap(schema.entities.first { $0.name == name }, "no entity \(name)")
        }

        let service = try entity("ServiceInstance")
        XCTAssertEqual(
            Set(service.attributes.map(\.name)),
            [
                "id", "label", "url", "customIconData", "fetchedIconData", "faviconFetchedAt",
                "catalogEntryID", "isMuted", "showBadge", "neverHibernate", "userAgent",
                "dataStoreIdentifier", "pageZoom", "osNotificationsEnabled", "customCSS",
                "forceDarkMode", "darkModeRaw", "cameraPolicyRaw", "microphonePolicyRaw",
                "openExternalLinksInApp", "stayActiveInBackground", "hasSeenPasskeyNotice",
                "hibernationPolicyRaw", "hibernateAfterMinutes", "createdAt", "lastAccessedAt",
                "isGlobal", "globalSortOrder", "customJS", "locationPolicyRaw",
            ],
            "ServiceInstance stored attributes changed without a new schema version"
        )
        XCTAssertEqual(
            Set(service.relationships.map(\.name)), ["spaceLinks"],
            "ServiceInstance relationships changed without a new schema version"
        )

        XCTAssertEqual(
            Set(try entity("Space").attributes.map(\.name)),
            ["id", "name", "emoji", "sortOrder", "isMuted", "createdAt"],
            "Space stored attributes changed without a new schema version"
        )
        let divider = try entity("RailDivider")
        XCTAssertEqual(
            Set(divider.attributes.map(\.name)),
            ["id", "kindRaw", "spaceID", "sortOrder", "createdAt"],
            "RailDivider stored attributes changed without a new schema version"
        )
        // A divider names its space by id. A relationship here would change
        // Space's stored shape and bring the cascade differences between macOS
        // 14, 15 and 26 with it.
        XCTAssertTrue(divider.relationships.isEmpty, "RailDivider must not hold relationships")
        let group = try entity("ServiceGroup")
        XCTAssertEqual(
            Set(group.attributes.map(\.name)),
            ["id", "spaceID", "name", "createdAt"],
            "ServiceGroup stored attributes changed without a new schema version"
        )
        XCTAssertTrue(group.relationships.isEmpty, "ServiceGroup must not hold relationships")
        let link = try entity("SpaceServiceLink")
        XCTAssertEqual(
            Set(link.attributes.map(\.name)),
            ["id", "sortOrder", "groupID"],
            "SpaceServiceLink stored attributes changed without a new schema version"
        )
        // Both ends must stay optional. Non-optional is what made a cascade
        // delete trap on macOS 15 and kill the app on deleting a space, and the
        // attribute set above cannot see it because a relationship is not an
        // attribute — so assert it directly.
        for name in ["space", "service"] {
            let relationship = try XCTUnwrap(
                link.relationships.first { $0.name == name },
                "SpaceServiceLink lost its \(name) relationship"
            )
            XCTAssertTrue(
                relationship.isOptional,
                "SpaceServiceLink.\(name) must stay optional: a .cascade delete has to clear it, and SwiftData traps on macOS 15 when it cannot"
            )
        }

        // Control, so the check above cannot pass vacuously: the frozen 1.5.13
        // shape is the same relationships NOT optional, and `isOptional` has to
        // tell them apart or it is measuring nothing.
        let frozenLink = try XCTUnwrap(
            Schema(versionedSchema: ChorusSchemaV1_5_13.self).entities.first { $0.name == "SpaceServiceLink" }
        )
        for name in ["space", "service"] {
            let relationship = try XCTUnwrap(frozenLink.relationships.first { $0.name == name })
            XCTAssertFalse(
                relationship.isOptional,
                "the frozen 1.5.13 shape is meant to be the non-optional one"
            )
        }
        XCTAssertEqual(
            Set(try entity("AppPreferences").attributes.map(\.name)),
            [
                "id", "appPresenceMode", "launchAtLogin", "globalKeyboardShortcutsEnabled",
                "showBadgeCountInDock", "autoDismissCookieBanners", "selectedSpaceID",
                "selectedServiceID", "defaultZoom", "scheduledDNDEnabled", "dndStartMinutes",
                "dndEndMinutes", "appLockEnabled", "lockOnLaunch", "lockOnSleep", "railLayoutRaw",
                "appearanceModeRaw", "contentBlockingEnabled", "annoyanceBlockingEnabled",
                "defaultCameraPolicyRaw", "defaultMicrophonePolicyRaw", "googleFaviconFallbackEnabled",
                "autoHibernateIdleEnabled", "autoHibernateIdleMinutes",
                "lockAfterIdleMinutes", "hideNotificationText",
            ],
            "AppPreferences stored attributes changed — freeze its historical shape before editing (see ChorusSchema.swift)"
        )
    }

    /// Guards that the shared frozen `AppPreferences` still matches the live model,
    /// the specific drift the review flagged: the historical versioned schemas
    /// reference the frozen copy, so if the live `AppPreferences` gains a field
    /// and the frozen copy isn't updated with a new version, a real old store
    /// stops matching its declared version. Compare their attribute sets directly.
    func testFrozenAppPreferencesMatchesLiveModel() {
        let frozen = Schema([ChorusSchemaV1_5_30.AppPreferences.self])
        let live = Schema([AppPreferences.self])
        let frozenAttrs = Set((frozen.entities.first?.attributes ?? []).map(\.name))
        let liveAttrs = Set((live.entities.first?.attributes ?? []).map(\.name))
        // The two fields 1.5.38 added; the 1.5.30 copy must not have them.
        let addedSince1_5_30: Set<String> = ["lockAfterIdleMinutes", "hideNotificationText"]
        XCTAssertEqual(
            frozenAttrs.union(addedSince1_5_30), liveAttrs,
            "frozen AppPreferences drifted from live — if you added a settings field, freeze the prior shape and add a new schema version"
        )
        // The 1.5.11 copy that versions up to 1.5.29 share is the same shape.
        let oldest = Schema([ChorusSchemaV1_5_11.AppPreferences.self])
        XCTAssertEqual(Set((oldest.entities.first?.attributes ?? []).map(\.name)), frozenAttrs)
        // The settings have not changed since 1.5.38.
        let latest = Schema([ChorusSchemaV1_5_38.AppPreferences.self])
        XCTAssertEqual(Set((latest.entities.first?.attributes ?? []).map(\.name)), liveAttrs)
    }

    /// The incident path. Write a store at the 1.5.11 shape, reopen it at the
    /// current shape through the plan, and assert every row and field survives —
    /// with the fields added after 1.5.11 defaulting correctly. Proves the stage
    /// mapping is lossless (not that the field race is gone — see the plan).
    func testMigratesFrom1_5_11PreservingAllData() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-migr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "default.store")

        let serviceID = UUID(), spaceID = UUID(), linkID = UUID()

        // 1) Seed a store at the 1.5.11 shape (no migration plan).
        try autoreleasepool {
            let schema = Schema(versionedSchema: ChorusSchemaV1_5_11.self)
            let config = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext
            let space = ChorusSchemaV1_5_11.Space(id: spaceID, name: "Work", emoji: "🏢", sortOrder: 3)
            space.isMuted = true
            let service = ChorusSchemaV1_5_11.ServiceInstance(id: serviceID, label: "Gmail", url: "https://mail.google.com")
            // Set EVERY 1.5.11 stored field to a distinct non-default value, so a
            // stage that silently dropped a pre-existing column would fail below.
            service.customIconData = Data([1, 2, 3])
            service.fetchedIconData = Data([4, 5, 6])
            service.faviconFetchedAt = Date(timeIntervalSince1970: 1_000_000)
            service.catalogEntryID = "gmail"
            service.isMuted = true
            service.showBadge = false
            service.neverHibernate = true
            service.userAgent = "CustomUA/1.0"
            service.pageZoom = 1.25
            service.osNotificationsEnabled = false
            service.customCSS = "body { color: red; }"
            service.forceDarkMode = true
            service.darkModeRaw = "on"
            service.cameraPolicyRaw = "deny"
            service.microphonePolicyRaw = "allow"
            service.openExternalLinksInApp = true
            service.hasSeenPasskeyNotice = true
            ctx.insert(space); ctx.insert(service)
            try ctx.save()
            // Link after the ends are committed; see makeDeleteFixture.
            let link = ChorusSchemaV1_5_11.SpaceServiceLink(id: linkID, sortOrder: 5, space: space, service: service)
            if link.modelContext == nil { ctx.insert(link) }
            try ctx.save()
        }

        // 2) Reopen at the current shape through the plan.
        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, migrationPlan: ChorusMigrationPlan.self, configurations: [config])
        let ctx = container.mainContext

        let services = try ctx.fetch(FetchDescriptor<ServiceInstance>())
        XCTAssertEqual(services.count, 1)
        let s = try XCTUnwrap(services.first)
        XCTAssertEqual(s.id, serviceID)
        XCTAssertEqual(s.label, "Gmail")
        XCTAssertEqual(s.url, "https://mail.google.com")
        XCTAssertEqual(s.customIconData, Data([1, 2, 3]))
        XCTAssertEqual(s.fetchedIconData, Data([4, 5, 6]))
        XCTAssertEqual(s.faviconFetchedAt, Date(timeIntervalSince1970: 1_000_000))
        XCTAssertEqual(s.catalogEntryID, "gmail")
        XCTAssertTrue(s.isMuted)
        XCTAssertFalse(s.showBadge)
        XCTAssertTrue(s.neverHibernate)
        XCTAssertEqual(s.userAgent, "CustomUA/1.0")
        XCTAssertEqual(s.pageZoom, 1.25)
        XCTAssertEqual(s.osNotificationsEnabled, false)
        XCTAssertEqual(s.customCSS, "body { color: red; }")
        XCTAssertEqual(s.forceDarkMode, true)
        XCTAssertEqual(s.darkModeRaw, "on")
        XCTAssertEqual(s.cameraPolicyRaw, "deny")
        XCTAssertEqual(s.microphonePolicyRaw, "allow")
        XCTAssertEqual(s.openExternalLinksInApp, true)
        XCTAssertEqual(s.hasSeenPasskeyNotice, true)
        // Added after 1.5.11 → nil on disk, resolving to their documented defaults.
        XCTAssertNil(s.stayActiveInBackground)
        XCTAssertNil(s.hibernationPolicyRaw)
        XCTAssertNil(s.hibernateAfterMinutes)
        XCTAssertFalse(s.staysActiveInBackgroundEffective)
        XCTAssertEqual(s.hibernationPolicyEffective, .never)  // legacy neverHibernate == true

        let spaces = try ctx.fetch(FetchDescriptor<Space>())
        XCTAssertEqual(spaces.count, 1)
        let sp = try XCTUnwrap(spaces.first)
        XCTAssertEqual(sp.id, spaceID)
        XCTAssertEqual(sp.name, "Work")
        XCTAssertEqual(sp.sortOrder, 3)
        XCTAssertTrue(sp.isMutedEffective)

        let links = try ctx.fetch(FetchDescriptor<SpaceServiceLink>())
        XCTAssertEqual(links.count, 1)
        let l = try XCTUnwrap(links.first)
        XCTAssertEqual(l.sortOrder, 5)
        XCTAssertEqual(l.space?.id, spaceID)
        XCTAssertEqual(l.service?.id, serviceID)
    }

    /// The second stage (1.5.12 → current). A 1.5.12 store already has
    /// `stayActiveInBackground`; it must survive, and only the hibernation fields
    /// should arrive as nil.
    func testMigratesFrom1_5_12PreservingAllData() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-migr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "default.store")

        let serviceID = UUID()

        try autoreleasepool {
            let schema = Schema(versionedSchema: ChorusSchemaV1_5_12.self)
            let config = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext
            let service = ChorusSchemaV1_5_12.ServiceInstance(id: serviceID, label: "Teams", url: "https://teams.microsoft.com")
            service.stayActiveInBackground = true
            ctx.insert(service)
            try ctx.save()
        }

        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, migrationPlan: ChorusMigrationPlan.self, configurations: [config])
        let ctx = container.mainContext

        let s = try XCTUnwrap(try ctx.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertEqual(s.id, serviceID)
        XCTAssertEqual(s.label, "Teams")
        XCTAssertEqual(s.stayActiveInBackground, true)
        XCTAssertTrue(s.staysActiveInBackgroundEffective)
        XCTAssertNil(s.hibernationPolicyRaw)
        XCTAssertNil(s.hibernateAfterMinutes)
    }

    /// 1.5.13 (the shape 1.5.13 to 1.5.18 shipped) opens at the current shape
    /// with its links intact, and both ends of every link still resolve.
    ///
    /// This is the stage that relaxes `SpaceServiceLink.space` and `.service` to
    /// optional. Dropping a constraint should carry every row across untouched,
    /// and the assertions below are about the ends specifically, because a
    /// migration that quietly nulled them would leave a store full of links
    /// pointing at nothing — which reads exactly like the data loss this project
    /// has already had twice.
    func testMigratesFrom1_5_13PreservingLinkEnds() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-migr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "default.store")

        let serviceID = UUID(), spaceID = UUID(), linkID = UUID()

        try autoreleasepool {
            let schema = Schema(versionedSchema: ChorusSchemaV1_5_13.self)
            let config = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext
            let space = ChorusSchemaV1_5_13.Space(id: spaceID, name: "Work", emoji: "🏢", sortOrder: 3)
            let service = ChorusSchemaV1_5_13.ServiceInstance(id: serviceID, label: "Slack", url: "https://slack.com")
            service.hibernationPolicyRaw = "never"
            service.hibernateAfterMinutes = 42
            ctx.insert(space); ctx.insert(service)
            try ctx.save()
            // Link after the ends are committed; see makeDeleteFixture.
            let link = ChorusSchemaV1_5_13.SpaceServiceLink(id: linkID, sortOrder: 7, space: space, service: service)
            if link.modelContext == nil { ctx.insert(link) }
            try ctx.save()
        }

        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, migrationPlan: ChorusMigrationPlan.self, configurations: [config])
        let ctx = container.mainContext

        let link = try XCTUnwrap(try ctx.fetch(FetchDescriptor<SpaceServiceLink>()).first)
        XCTAssertEqual(link.id, linkID)
        XCTAssertEqual(link.sortOrder, 7)
        XCTAssertEqual(link.space?.id, spaceID, "the migration must not drop the link's space")
        XCTAssertEqual(link.service?.id, serviceID, "the migration must not drop the link's service")
        XCTAssertNotNil(link.liveEnds, "both ends must still resolve after the migration")

        let service = try XCTUnwrap(try ctx.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertEqual(service.hibernationPolicyRaw, "never")
        XCTAssertEqual(service.hibernateAfterMinutes, 42)
        XCTAssertEqual(service.spaceLinks.count, 1, "the inverse must survive too")
    }

    // MARK: - Deleting either end of a link
    //
    // Two things are pinned across the three tests below, learned in this order.
    //
    // The trap came first. `Space.serviceLinks` and `ServiceInstance.spaceLinks`
    // both cascade, so a delete has to clear the link's reference, and while
    // those references were non-optional macOS 15 trapped rather than allow it —
    //
    //   Cannot remove Chorus.Space from relationship space on
    //   Chorus.SpaceServiceLink because an appropriate default value is not
    //   configured
    //
    // — which killed the app on deleting a space. Optional ends fixed that.
    //
    // Then macOS 14 showed the second thing. With optional ends it does not
    // trap, but it does not take the link either: the row survives with its
    // `space` nulled, the dangling state `StoreRepair.repairDanglingLinks` cleans up after. So
    // the app deletes links explicitly and does not lean on the rule, and these
    // assert the end state rather than the mechanism — the mechanism is exactly
    // what differs between 14, 15 and 26.
    //
    // One container per test, deliberately. Holding several at once collides on
    // macOS 14 with "Duplicate registration attempt for object with id ...
    // SpaceServiceLink": the pre-save temporary ids are registered process-wide
    // there, and separate store URLs do not separate them.

    private func makeDeleteFixture() throws -> (ModelContainer, Space, ServiceInstance, SpaceServiceLink) {
        let schema = Schema([ServiceInstance.self, Space.self, SpaceServiceLink.self, AppPreferences.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let ctx = container.mainContext
        // Insert and commit the two ends BEFORE building the link. Constructing
        // a link wires the inverse, so `space.serviceLinks` already holds it;
        // inserting the space afterwards cascades that link into the context and
        // the explicit `insert(link)` then registers it a second time. macOS 26
        // tolerates the double registration and macOS 14 traps on it —
        // "Duplicate registration attempt for object with id ... SpaceServiceLink"
        // — taking the whole suite down. This is the order the other tests here
        // already use.
        let space = Space(name: "Doomed", emoji: "📦", sortOrder: 0)
        let service = ServiceInstance(label: "only-here", url: "https://a.example", catalogEntryID: "a")
        ctx.insert(space)
        ctx.insert(service)
        try ctx.save()

        let link = SpaceServiceLink(sortOrder: 0, space: space, service: service)
        if link.modelContext == nil {
            ctx.insert(link)
        }
        try ctx.save()
        return (container, space, service, link)
    }

    /// `AppState.deleteSpace`: the links, the orphaned service, then the space.
    func testDeleteSpaceOrderingLeavesNothingBehind() throws {
        let (container, space, service, link) = try makeDeleteFixture()
        let ctx = container.mainContext
        ctx.delete(link)
        ctx.delete(service)
        ctx.delete(space)
        try ctx.save()

        XCTAssertTrue(try ctx.fetch(FetchDescriptor<SpaceServiceLink>()).isEmpty)
        XCTAssertTrue(try ctx.fetch(FetchDescriptor<Space>()).isEmpty)
        XCTAssertTrue(try ctx.fetch(FetchDescriptor<ServiceInstance>()).isEmpty)
    }

    /// `UnifiedRailView.deleteService`: the service's links, then the service,
    /// with the space left standing.
    func testDeleteServiceOrderingLeavesTheSpaceStanding() throws {
        let (container, _, service, link) = try makeDeleteFixture()
        let ctx = container.mainContext
        ctx.delete(link)
        ctx.delete(service)
        try ctx.save()

        XCTAssertTrue(try ctx.fetch(FetchDescriptor<SpaceServiceLink>()).isEmpty)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Space>()).count, 1, "the space must survive its service")
    }

    /// The bare deletes, with no link cleanup, must still not trap — this is the
    /// regression guard for the macOS 15 crash itself. Whatever survives has to
    /// read as dangling rather than fault, which is what the optional ends buy.
    func testBareDeletesNeverTrapAndLeaveOnlyReadableLinks() throws {
        let (container, space, service, _) = try makeDeleteFixture()
        let ctx = container.mainContext
        ctx.delete(space)
        try ctx.save()
        ctx.delete(service)
        try ctx.save()

        for link in try ctx.fetch(FetchDescriptor<SpaceServiceLink>()) {
            XCTAssertNil(link.liveEnds, "a link that outlived both ends must read as dangling, not fault")
        }
    }

    /// Opens a COPY of a real store through the migration plan and reports what
    /// came through. Skipped unless `CHORUS_REAL_STORE_COPY` names a directory.
    ///
    /// Every synthetic migration test here builds its own fixture, so they prove
    /// the stages are correct about stores this file wrote. They cannot prove
    /// anything about the store a real install has accumulated across versions,
    /// and that is the store a release actually has to migrate. This repo has
    /// lost a user's spaces and services twice, so before shipping a schema
    /// change the release check is: copy the live store triple somewhere else,
    /// point this at it, and read the counts.
    ///
    /// Copy all three files. A store copied without its `-wal` and `-shm` cannot
    /// be opened read-only (`CANTOPEN`), which is the trap that once made the
    /// auto-restore blind to perfectly good backups.
    ///
    ///     CHORUS_REAL_STORE_COPY=/tmp/copy xcodebuild test … \
    ///       -only-testing:ChorusTests/ChorusTests/testMigratesARealStoreCopy
    ///
    /// Never point it at the live store. It opens read-write through the plan,
    /// which migrates in place.
    func testMigratesARealStoreCopy() throws {
        // A file rather than an environment variable. These tests are app-hosted,
        // and neither a bare nor a TEST_RUNNER_-prefixed variable on the
        // xcodebuild command line reaches the hosted process — both were tried.
        // A path in a file always arrives.
        let marker = "/tmp/chorus-real-store-copy"
        guard let raw = try? String(contentsOfFile: marker, encoding: .utf8) else {
            throw XCTSkip("write a directory holding a COPY of default.store to \(marker)")
        }
        let dir = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(fileURLWithPath: dir).appending(path: "default.store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "no default.store in \(dir)")

        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, migrationPlan: ChorusMigrationPlan.self, configurations: [config])
        let ctx = container.mainContext

        let spaces = try ctx.fetch(FetchDescriptor<Space>())
        let services = try ctx.fetch(FetchDescriptor<ServiceInstance>())
        let links = try ctx.fetch(FetchDescriptor<SpaceServiceLink>())

        print("REAL STORE: \(spaces.count) spaces, \(services.count) services, \(links.count) links")
        for space in spaces.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let members = space.serviceLinks.compactMap(\.liveService).map(\.label)
            print("  \(space.emoji) \(space.name): \(members.joined(separator: ", "))")
        }

        XCTAssertFalse(spaces.isEmpty, "the migration must not empty the store")
        XCTAssertFalse(services.isEmpty, "the migration must not empty the store")

        // The stage under test relaxes the link's two ends. If it had nulled them
        // instead of carrying them, every link would read as dangling — which is
        // what losing the data would look like from here.
        let dangling = links.filter { $0.liveEnds == nil }
        XCTAssertTrue(
            dangling.isEmpty,
            "\(dangling.count) of \(links.count) links lost an end in the migration"
        )
    }

    /// The REAL production provenance. Every field store today was written by the
    /// old `AppState.init`, which used a PLAIN `Schema([...])` (no version), not a
    /// `VersionedSchema`. This seeds a store exactly that way — a plain `Schema`
    /// over the 1.5.11-shaped types — then opens it through the versioned plan,
    /// the way the upgraded app will. It must open with data intact, NOT throw
    /// (which would strand every existing user in the in-memory fallback). Locks
    /// in CI what the local real-snapshot check proved by hand.
    func testMigratesFromPlainSchemaProductionStore() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "chorus-migr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "default.store")

        let serviceID = UUID(), spaceID = UUID()

        // Seed with a PLAIN Schema of the 1.5.11-shaped types — production's exact
        // write path (plain Schema, older shape), not Schema(versionedSchema:).
        try autoreleasepool {
            let schema = Schema([
                ChorusSchemaV1_5_11.ServiceInstance.self,
                ChorusSchemaV1_5_11.Space.self,
                ChorusSchemaV1_5_11.SpaceServiceLink.self,
                ChorusSchemaV1_5_11.AppPreferences.self,
            ])
            let config = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext
            let space = ChorusSchemaV1_5_11.Space(id: spaceID, name: "Work", emoji: "🏢", sortOrder: 1)
            let service = ChorusSchemaV1_5_11.ServiceInstance(id: serviceID, label: "Gmail", url: "https://mail.google.com")
            let link = ChorusSchemaV1_5_11.SpaceServiceLink(id: UUID(), sortOrder: 0, space: space, service: service)
            let prefs = ChorusSchemaV1_5_11.AppPreferences(id: UUID())
            ctx.insert(space); ctx.insert(service); ctx.insert(link); ctx.insert(prefs)
            try ctx.save()
        }

        // Open through the plan, as the upgraded production app does.
        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, migrationPlan: ChorusMigrationPlan.self, configurations: [config])
        let ctx = container.mainContext

        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<Space>()), 1, "plain-Schema store must not migrate to empty")
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ServiceInstance>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<SpaceServiceLink>()), 1)
        let s = try XCTUnwrap(try ctx.fetch(FetchDescriptor<ServiceInstance>()).first)
        XCTAssertEqual(s.id, serviceID)
        XCTAssertEqual(s.label, "Gmail")
    }

    // MARK: - Store content and the default-seed fingerprint

    /// `holdsMore` ranks by services first, then spaces, and is false for equal
    /// content — the comparison both the ranking and the offer rule depend on.
    func testHoldsMoreRanksServicesThenSpaces() {
        let big = StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: [])
        let fewerServices = StoreContent(spaces: 9, services: 12, links: 12, spaceNames: [], serviceLabels: [])
        let sameServicesFewerSpaces = StoreContent(spaces: 2, services: 13, links: 13, spaceNames: [], serviceLabels: [])

        XCTAssertTrue(big.holdsMore(than: fewerServices), "more services wins even with fewer spaces")
        XCTAssertTrue(big.holdsMore(than: sameServicesFewerSpaces), "equal services falls through to spaces")
        XCTAssertFalse(big.holdsMore(than: big), "equal content is not more")
        XCTAssertFalse(fewerServices.holdsMore(than: big))
    }

    /// The fingerprint must match the seed exactly and nothing else.
    func testUntouchedSeedFingerprint() {
        let seed = StoreContent(
            spaces: 2,
            services: 7,
            links: 7,
            spaceNames: DefaultSeed.spaces.map(\.name),
            serviceLabels: DefaultSeed.allServiceLabels
        )
        XCTAssertTrue(seed.looksLikeUntouchedSeed, "the exact seed shape must match")

        var labels = DefaultSeed.allServiceLabels
        labels.append("Notion")
        let plusOne = StoreContent(spaces: 2, services: 8, links: 8, spaceNames: DefaultSeed.spaces.map(\.name), serviceLabels: labels)
        XCTAssertFalse(plusOne.looksLikeUntouchedSeed, "one added service means the user has touched it")

        let renamed = StoreContent(spaces: 2, services: 7, links: 7, spaceNames: ["Personal", "Clients"], serviceLabels: DefaultSeed.allServiceLabels)
        XCTAssertFalse(renamed.looksLikeUntouchedSeed, "a renamed space means the user has touched it")

        let empty = StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])
        XCTAssertFalse(empty.looksLikeUntouchedSeed, "an empty store is empty, not seeded")
        XCTAssertTrue(empty.isEmpty)
    }

    /// The fingerprint must recognize a store built from the seed lists the
    /// seeder uses. If someone edits one seed list and not the fingerprint, this
    /// goes red.
    func testSeededStoreIsFingerprintedAsSeed() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-seedprint-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        let config = ModelConfiguration(schema: Self.storeSchema, url: storeURL)
        let container = try ModelContainer(for: Self.storeSchema, configurations: [config])
        let ctx = container.mainContext
        let spaces = DefaultSeed.spaces.enumerated().map { index, entry in
            Space(name: entry.name, emoji: entry.emoji, sortOrder: index)
        }
        for space in spaces { ctx.insert(space) }
        for (index, entry) in DefaultSeed.personalServices.enumerated() {
            let service = ServiceInstance(label: entry.label, url: entry.url, catalogEntryID: entry.catalogID)
            ctx.insert(service)
            ctx.insert(SpaceServiceLink(sortOrder: index, space: spaces[0], service: service))
        }
        for (index, entry) in DefaultSeed.workServices.enumerated() {
            let service = ServiceInstance(label: entry.label, url: entry.url, catalogEntryID: entry.catalogID)
            ctx.insert(service)
            ctx.insert(SpaceServiceLink(sortOrder: index, space: spaces[1], service: service))
        }
        try ctx.save()

        let content = StoreContent(
            spaces: try ctx.fetchCount(FetchDescriptor<Space>()),
            services: try ctx.fetchCount(FetchDescriptor<ServiceInstance>()),
            links: try ctx.fetchCount(FetchDescriptor<SpaceServiceLink>()),
            spaceNames: try ctx.fetch(FetchDescriptor<Space>()).map(\.name),
            serviceLabels: try ctx.fetch(FetchDescriptor<ServiceInstance>()).map(\.label)
        )
        XCTAssertTrue(content.looksLikeUntouchedSeed, "a store built from DefaultSeed must fingerprint as the seed")
    }

    /// Reading a store file must report its real counts and return nil
    /// (unknown) rather than zero for anything it cannot read. WAL visibility
    /// is covered separately, by `testReadContentSeesCommittedRowsStillInTheWAL`.
    func testReadContentCountsRowsAndDistinguishesUnknown() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-readcontent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 3)
        let content = try XCTUnwrap(StoreInventory.readContent(at: storeURL))
        XCTAssertEqual(content.spaces, 3)
        XCTAssertEqual(content.services, 0, "makePopulatedStore inserts spaces only")
        XCTAssertEqual(Set(content.spaceNames), ["S0", "S1", "S2"], "names come back for the fingerprint")

        // A missing file is unknown, not empty.
        XCTAssertNil(StoreInventory.readContent(at: dir.appendingPathComponent("nope.sqlite")))

        // A file that is not a database is unknown.
        let garbage = dir.appendingPathComponent("garbage.sqlite")
        try "not a database".write(to: garbage, atomically: true, encoding: .utf8)
        XCTAssertNil(StoreInventory.readContent(at: garbage))

        // A database with an unrecognized schema is unknown, never zero.
        let alien = dir.appendingPathComponent("alien.sqlite")
        _ = try Self.runSQLite(alien, "CREATE TABLE ZOTHER (x INTEGER);")
        XCTAssertNil(StoreInventory.readContent(at: alien))
    }

    /// Guards the exact regression this reader exists to avoid. See
    /// `StoreInventory.openReadOnly`'s doc for the full rule: a plain open
    /// never uses `immutable=1` when a `-wal` sibling exists, because a `.bak`
    /// can sit beside a `-wal` holding committed-but-uncheckpointed rows, and
    /// an immutable open would silently under-count it. `makePopulatedStore`
    /// alone can't prove that: its container deallocates at the end of the
    /// call, and SQLite auto-checkpoints (folds the WAL into the main file) on
    /// the last close, so by the time `readContent` runs the row is very likely
    /// already in the main file either way. This test holds a second, writable
    /// connection open for the duration — so nothing checkpoints — commits a
    /// row through it, and shows `readContent` counts that row while a control
    /// connection opened with `immutable=1` does not. This test's store keeps a
    /// real `-wal` file the whole time, so `openReadOnly`'s narrow immutable
    /// fallback (which only applies when no `-wal` sibling exists) must not
    /// engage here; if `readContent` ever used `immutable=1` while a `-wal`
    /// with real rows is present, this goes red.
    func testReadContentSeesCommittedRowsStillInTheWAL() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-wal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 2)

        // A second, writable connection, held open for the rest of the test.
        // The last connection to close is what triggers SQLite's
        // checkpoint-on-close, so keeping this one open is what keeps the row
        // below in the -wal file rather than folded into the main store.
        var writer: OpaquePointer?
        guard sqlite3_open_v2(storeURL.path, &writer, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let writer else {
            XCTFail("could not open a writable connection to the test store")
            return
        }
        defer { sqlite3_close(writer) }

        XCTAssertEqual(Self.execSQL(writer, "PRAGMA journal_mode=WAL;"), SQLITE_OK)
        XCTAssertEqual(Self.execSQL(writer, """
            INSERT INTO ZSPACE (Z_ENT, Z_OPT, ZSORTORDER, ZEMOJI, ZNAME)
            SELECT Z_ENT, 1, 99, '🌊', 'WAL-only' FROM ZSPACE LIMIT 1;
            """), SQLITE_OK, "the insert this test depends on must commit")

        // The row above is committed but, with `writer` still open, sitting in
        // the -wal file rather than the main one.
        let content = try XCTUnwrap(StoreInventory.readContent(at: storeURL))
        XCTAssertEqual(content.spaces, 3, "readContent must see the row committed to the WAL")
        XCTAssertTrue(content.spaceNames.contains("WAL-only"))

        // Control: an immutable=1 open of the same file ignores the WAL, so it
        // must see fewer spaces than readContent did. Without this contrast, a
        // regression that added immutable=1 to readContent could pass the
        // assertion above for the wrong reason (an early, coincidental
        // checkpoint) and this test would not catch it.
        var immutableDB: OpaquePointer?
        let uri = "file:\(storeURL.path)?immutable=1"
        guard sqlite3_open_v2(uri, &immutableDB, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let immutableDB else {
            XCTFail("could not open an immutable connection to the test store")
            return
        }
        defer { sqlite3_close(immutableDB) }

        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(immutableDB, "SELECT COUNT(*) FROM ZSPACE;", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        let immutableCount = Int(sqlite3_column_int64(stmt, 0))
        XCTAssertLessThan(immutableCount, content.spaces, "an immutable=1 open must not see the WAL-only row")
    }

    /// Runs one SQL statement to completion via `sqlite3_exec`, for test setup
    /// that needs a live, writable connection rather than the one-shot CLI
    /// `runSQLite` uses. Returns the SQLite result code.
    @discardableResult
    private static func execSQL(_ db: OpaquePointer, _ sql: String) -> Int32 {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    // MARK: - Candidate enumeration

    /// Enumeration must find all four backup families plus the live store,
    /// parse stamps, and mark an unreadable file as unknown rather than empty.
    func testCandidateEnumerationCoversAllBackupFamilies() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-inventory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Live store with 1 space; a 4-space snapshot; a 2-space prerestore; a
        // 3-space corrupt-family backup; a 5-space prepick-family backup (the
        // aside `applyPendingRestore` writes); and one unreadable snapshot.
        try makePopulatedStore(at: storeURL, spaces: 4)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.5.11+20")
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 2)
        try Self.copyStoreTriple(from: storeURL, to: dir.appendingPathComponent("store.sqlite.prerestore-1700000500.bak"))
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 3)
        try Self.copyStoreTriple(from: storeURL, to: dir.appendingPathComponent("store.sqlite.corrupt-1700000600.bak"))
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 5)
        try Self.copyStoreTriple(from: storeURL, to: dir.appendingPathComponent("store.sqlite.prepick-1700000700.bak"))
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 1)
        try "not a database".write(
            to: dir.appendingPathComponent("store.sqlite.snapshot-1700000900-1.5.12+21.bak"),
            atomically: true,
            encoding: .utf8
        )

        let live = try XCTUnwrap(StoreInventory.readContent(at: storeURL))
        let found = StoreInventory.candidates(for: storeURL, liveContent: live)

        XCTAssertEqual(found.count, 6, "live + snapshot + prerestore + corrupt + prepick + unreadable snapshot")
        XCTAssertEqual(found.filter { $0.kind == .live }.count, 1)
        XCTAssertEqual(found.first { $0.kind == .live }?.content?.spaces, 1)

        let snapshot = try XCTUnwrap(found.first { $0.kind == .snapshot(version: "1.5.11+20") })
        XCTAssertEqual(snapshot.content?.spaces, 4)
        XCTAssertEqual(snapshot.takenAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(snapshot.isRestorable)

        XCTAssertEqual(found.first { $0.kind == .prerestore }?.content?.spaces, 2)
        XCTAssertEqual(found.first { $0.kind == .corrupt }?.content?.spaces, 3)
        XCTAssertEqual(found.first { $0.kind == .prepick }?.content?.spaces, 5, "the .prepick- family must be recognized as its own kind, not folded into .corrupt")
        XCTAssertTrue(try XCTUnwrap(found.first { $0.kind == .prepick }).isRestorable)

        let unreadable = try XCTUnwrap(found.first { $0.kind == .snapshot(version: "1.5.12+21") })
        XCTAssertNil(unreadable.content, "an unreadable candidate is unknown, not empty")
        XCTAssertFalse(unreadable.isRestorable, "unknown content is never restorable")
    }

    /// Review Finding 4: the displayed list must rank backups by completeness
    /// (the same rule `best(among:)` uses), not by filename. A `.corrupt-`
    /// backup — damaged by definition, so it can never be preselected — must
    /// never sort above a `.snapshot-` holding more content just because
    /// ".corrupt-" sorts before ".snapshot-" lexically.
    func testCandidatesOrdersBackupsByCompletenessNotFilename() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        // A fuller snapshot (5 spaces) and a thinner corrupt-family backup (1
        // space). Alphabetically ".corrupt-" < ".snapshot-", so a filename sort
        // would put the corrupt one first; completeness must not.
        try makePopulatedStore(at: storeURL, spaces: 5)
        try Self.copyStoreTriple(from: storeURL, to: dir.appendingPathComponent("store.sqlite.snapshot-1700000000-1.5.11+20.bak"))
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 1)
        try Self.copyStoreTriple(from: storeURL, to: dir.appendingPathComponent("store.sqlite.corrupt-1700000600.bak"))

        let live = try XCTUnwrap(StoreInventory.readContent(at: storeURL))
        let found = StoreInventory.candidates(for: storeURL, liveContent: live)

        XCTAssertEqual(found.first?.kind, .live, "the live row must always lead regardless of ranking")

        let snapshotIndex = try XCTUnwrap(found.firstIndex { $0.kind == .snapshot(version: "1.5.11+20") })
        let corruptIndex = try XCTUnwrap(found.firstIndex { $0.kind == .corrupt })
        XCTAssertLessThan(
            snapshotIndex, corruptIndex,
            "a fuller snapshot must sort above a corrupt-family backup, not below it by filename"
        )
    }

    /// A backup whose file header still says WAL-mode but whose `-wal` sibling
    /// is gone (exactly what `StoreRepair.snapshot` produces when it copies a
    /// store after a clean checkpoint, since it only copies suffixes that
    /// exist) must still be readable. A bare `SQLITE_OPEN_READONLY` open of
    /// such a file fails with SQLITE_CANTOPEN on this SQLite build, because a
    /// read-only connection can't create the `-shm` it needs — the exact bug
    /// this task found, reachable in production through both readers that
    /// share `StoreInventory.openReadOnly`. Regression guard: this must fail
    /// if the fallback is removed.
    func testMainFileOnlyWALBackupIsReadableThroughBothReaders() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-walonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 3)
        // Strip any `-wal`/`-shm` siblings explicitly, so the fixture is a
        // WAL-mode-headed main file with no siblings regardless of exactly
        // when SQLite's own checkpoint-on-close removed them.
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: storeURL.path + "-wal"),
            "precondition: no -wal sibling present"
        )

        let content = try XCTUnwrap(
            StoreInventory.readContent(at: storeURL),
            "a main-file-only WAL-mode backup must still be readable"
        )
        XCTAssertEqual(content.spaces, 3)

        XCTAssertEqual(
            StoreRepair.spaceCount(at: storeURL), 3,
            "spaceCount must share the same fallback as StoreInventory.readContent"
        )
    }

    /// Ranking takes the fullest restorable backup, breaks ties on recency, and
    /// ignores the live store, damaged files, and unreadable files.
    func testBestCandidateRanksContentThenRecency() {
        let dir = URL(fileURLWithPath: "/tmp/ranking")
        func candidate(
            _ name: String,
            _ kind: StoreCandidate.Kind,
            spaces: Int,
            services: Int,
            at stamp: TimeInterval,
            damaged: Bool = false,
            unknown: Bool = false
        ) -> StoreCandidate {
            StoreCandidate(
                url: dir.appendingPathComponent(name),
                kind: kind,
                takenAt: Date(timeIntervalSince1970: stamp),
                content: unknown ? nil : StoreContent(spaces: spaces, services: services, links: services, spaceNames: [], serviceLabels: []),
                isDamaged: damaged
            )
        }

        let fullOld = candidate("a", .snapshot(version: "1.5.11+20"), spaces: 4, services: 13, at: 1_000)
        let thinNew = candidate("b", .snapshot(version: "1.5.14+23"), spaces: 2, services: 7, at: 9_000)
        let fullNewer = candidate("c", .prerestore, spaces: 4, services: 13, at: 5_000)
        let live = candidate("live", .live, spaces: 9, services: 99, at: 9_999)
        let damaged = candidate("d", .snapshot(version: nil), spaces: 8, services: 40, at: 9_500, damaged: true)
        let unknown = candidate("e", .snapshot(version: nil), spaces: 0, services: 0, at: 9_600, unknown: true)

        let best = StoreInventory.best(among: [fullOld, thinNew, fullNewer, live, damaged, unknown])
        XCTAssertEqual(best, fullNewer, "equal content must break the tie on recency, and live/damaged/unknown are excluded")

        XCTAssertEqual(
            StoreInventory.best(among: [thinNew, fullOld]),
            fullOld,
            "more content beats more recent"
        )
        XCTAssertNil(StoreInventory.best(among: [live, damaged, unknown]), "nothing restorable means no winner")
    }

    /// Two candidates tying on all four ranking keys must still have one settled
    /// order. `sorted(by:)` is not stable, and `best(among:)` takes the first of
    /// a sort, so a comparator that calls tied candidates equivalent hands the
    /// decision to whatever order `contentsOfDirectory` happened to return: the
    /// sheet's rows could shuffle between openings, and the preselected winner
    /// (and with it the decline key) could change launch to launch. The old
    /// filename sort was at least deterministic; the tiebreak below restores
    /// that without giving up ranking by completeness.
    func testRankingBreaksTiesDeterministicallyOnFilename() {
        let dir = URL(fileURLWithPath: "/tmp/ranking-ties")
        func candidate(_ name: String, _ kind: StoreCandidate.Kind) -> StoreCandidate {
            StoreCandidate(
                url: dir.appendingPathComponent(name),
                kind: kind,
                takenAt: Date(timeIntervalSince1970: 1_700_000_000),
                content: StoreContent(spaces: 2, services: 7, links: 7, spaceNames: [], serviceLabels: []),
                isDamaged: false
            )
        }
        // Same spaces, same services, same links, same instant — every ranking
        // key ties, so only the filename can separate them.
        let a = candidate("store.sqlite.prepick-1700000000.bak", .prepick)
        let b = candidate("store.sqlite.snapshot-1700000000-1.0.0.bak", .snapshot(version: "1.0.0"))

        XCTAssertNotEqual(
            StoreInventory.isRankedAbove(a, b), StoreInventory.isRankedAbove(b, a),
            "candidates tying on every key must still rank one above the other, not compare as equivalent"
        )
        XCTAssertEqual(
            StoreInventory.best(among: [a, b]), StoreInventory.best(among: [b, a]),
            "the winner must not depend on the order the directory listing happened to produce"
        )
        XCTAssertEqual(
            [a, b].sorted(by: StoreInventory.isRankedAbove).map(\.id),
            [b, a].sorted(by: StoreInventory.isRankedAbove).map(\.id),
            "the displayed order must be the same whichever way the list arrives"
        )
    }

    /// Preselection is narrower than ranking: it only fires when the live store
    /// holds nothing of the user's, and never picks a corrupt-family backup.
    func testPreselectionOnlyWhenLiveStoreHoldsNothingOfTheUsers() {
        let dir = URL(fileURLWithPath: "/tmp/preselect")
        let backup = StoreCandidate(
            url: dir.appendingPathComponent("s.bak"),
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: Date(timeIntervalSince1970: 1_000),
            content: StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        let corruptBackup = StoreCandidate(
            url: dir.appendingPathComponent("c.bak"),
            kind: .corrupt,
            takenAt: Date(timeIntervalSince1970: 2_000),
            content: StoreContent(spaces: 9, services: 40, links: 40, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        let empty = StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])
        let seeded = StoreContent(
            spaces: 2, services: 7, links: 7,
            spaceNames: DefaultSeed.spaces.map(\.name),
            serviceLabels: DefaultSeed.allServiceLabels
        )
        let usersOwn = StoreContent(spaces: 3, services: 10, links: 10, spaceNames: ["Home", "Work", "Side"], serviceLabels: [])

        XCTAssertEqual(StoreInventory.preselection(among: [backup], liveContent: empty), backup, "empty live store: preselect")
        XCTAssertEqual(StoreInventory.preselection(among: [backup], liveContent: seeded), backup, "seeded live store: preselect")
        XCTAssertEqual(StoreInventory.preselection(among: [backup], liveContent: nil), backup, "unreadable live store: preselect")
        XCTAssertNil(
            StoreInventory.preselection(among: [backup], liveContent: usersOwn),
            "the user's own data must never be silently preselected over"
        )
        XCTAssertNil(
            StoreInventory.preselection(among: [corruptBackup], liveContent: empty),
            "a corrupt-family backup is never preselected"
        )

        // An empty but valid backup cannot be preselected: it holds no more than
        // the live store, even when both are empty.
        let emptyBackup = StoreCandidate(
            url: dir.appendingPathComponent("empty.bak"),
            kind: .snapshot(version: "1.5.14"),
            takenAt: Date(timeIntervalSince1970: 8_000),
            content: empty,
            isDamaged: false
        )
        XCTAssertNil(
            StoreInventory.preselection(among: [emptyBackup], liveContent: empty),
            "empty backup holds no more than empty live store and is not preselected"
        )
    }

    /// Review Finding 6 (Tier 2): a `.corrupt` winner must not suppress
    /// preselection outright — the next-best non-corrupt candidate should be
    /// offered instead. Preselection only ever runs when the live store holds
    /// nothing of the user's, which is exactly when handing back "nothing
    /// selected" (a disabled button) is worst.
    func testPreselectionFallsThroughPastACorruptWinnerToTheNextBest() {
        let dir = URL(fileURLWithPath: "/tmp/preselect-fallthrough")
        // The fullest candidate overall is corrupt, so without the fallthrough
        // fix `best(among:)` would pick it and preselection would bail entirely.
        let corruptWinner = StoreCandidate(
            url: dir.appendingPathComponent("c.bak"),
            kind: .corrupt,
            takenAt: Date(timeIntervalSince1970: 5_000),
            content: StoreContent(spaces: 9, services: 40, links: 40, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        let nextBest = StoreCandidate(
            url: dir.appendingPathComponent("s.bak"),
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: Date(timeIntervalSince1970: 1_000),
            content: StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        let empty = StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])

        XCTAssertEqual(
            StoreInventory.preselection(among: [corruptWinner, nextBest], liveContent: empty),
            nextBest,
            "a corrupt winner must fall through to the next-best non-corrupt candidate, not suppress preselection entirely"
        )
    }

    /// The offer rule: two triggers, and the case that must stay silent.
    func testOfferRuleTriggersAndSilence() {
        let dir = URL(fileURLWithPath: "/tmp/offer")
        let backup = StoreCandidate(
            url: dir.appendingPathComponent("s.bak"),
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: Date(timeIntervalSince1970: 1_000),
            content: StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        let seeded = StoreContent(
            spaces: 2, services: 7, links: 7,
            spaceNames: DefaultSeed.spaces.map(\.name),
            serviceLabels: DefaultSeed.allServiceLabels
        )
        let partial = StoreContent(spaces: 1, services: 4, links: 4, spaceNames: ["Home"], serviceLabels: [])
        let record = StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: [])

        // Trigger 1: below the record, with a backup that covers the gap.
        XCTAssertEqual(
            StoreInventory.offer(liveContent: partial, best: backup, record: record, declinedKeys: []),
            .belowRecord
        )

        // Trigger 2: no record yet, and the live store is the untouched seed.
        // This is the already-lost user's first launch on a build that records.
        XCTAssertEqual(
            StoreInventory.offer(liveContent: seeded, best: backup, record: nil, declinedKeys: []),
            .nothingToLose
        )

        // The case that must stay silent: the user deleted spaces on purpose, so
        // the record matches what is there, and their store is their own.
        XCTAssertNil(
            StoreInventory.offer(liveContent: partial, best: backup, record: partial, declinedKeys: []),
            "a store matching its record is not loss, even with a fuller backup"
        )

        // The user deleted everything: the record (which never holds an empty
        // store) still says what they had. Their mark silences the offer, and
        // without it the same store is offered a restore.
        let empty = StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])
        let lastGlobals = StoreContent(spaces: 0, services: 11, links: 0, spaceNames: [], serviceLabels: [])
        XCTAssertEqual(
            StoreInventory.offer(liveContent: empty, best: backup, record: lastGlobals, declinedKeys: []),
            .belowRecord
        )
        XCTAssertNil(
            StoreInventory.offer(liveContent: empty, best: backup, record: lastGlobals, declinedKeys: [], emptiedOnPurpose: true),
            "a store the user emptied is their choice"
        )
        XCTAssertEqual(
            StoreInventory.offer(liveContent: partial, best: backup, record: record, declinedKeys: [], emptiedOnPurpose: true),
            .belowRecord,
            "the mark speaks only for an empty store"
        )
        XCTAssertEqual(
            StoreInventory.offer(liveContent: nil, best: backup, record: record, declinedKeys: [], emptiedOnPurpose: true),
            .belowRecord,
            "an unreadable store is not known to be empty"
        )

        // No backup that holds more means nothing to offer.
        let thin = StoreCandidate(
            url: dir.appendingPathComponent("t.bak"),
            kind: .snapshot(version: nil),
            takenAt: nil,
            content: StoreContent(spaces: 1, services: 2, links: 2, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )
        XCTAssertNil(StoreInventory.offer(liveContent: partial, best: thin, record: record, declinedKeys: []))
        XCTAssertNil(StoreInventory.offer(liveContent: partial, best: nil, record: record, declinedKeys: []))

        // A remembered decline silences the same pairing.
        let key = StoreInventory.declineKey(live: partial, candidate: backup)
        XCTAssertNil(
            StoreInventory.offer(liveContent: partial, best: backup, record: record, declinedKeys: [key]),
            "a declined pairing must not ask again"
        )
        // A different live state is a different pairing, so it may ask again.
        XCTAssertNotNil(
            StoreInventory.offer(liveContent: seeded, best: backup, record: record, declinedKeys: [key])
        )

        // An unreadable live store (liveContent: nil) but a record on file: the
        // record branch for unknown live content fires directly.
        XCTAssertEqual(
            StoreInventory.offer(liveContent: nil, best: backup, record: record, declinedKeys: []),
            .belowRecord
        )

        // An unreadable live store and no record: this pins current behavior.
        // "Unknown" is deliberately treated as "nothing to lose" here, because
        // the outcome is an offer the user can decline, not an automatic action.
        XCTAssertEqual(
            StoreInventory.offer(liveContent: nil, best: backup, record: nil, declinedKeys: []),
            .nothingToLose,
            "an unreadable live store with no record is treated as nothing to lose here, since the result is a declinable offer, not an automatic restore"
        )

        // The coverage bypass: with liveContent nil there is nothing to compare
        // against, so even `thin` -- which fails the "holds more" gate against a
        // concrete live store above -- is not suppressed by that gate here.
        XCTAssertEqual(
            StoreInventory.offer(liveContent: nil, best: thin, record: nil, declinedKeys: []),
            .nothingToLose,
            "an unknown live store means there is nothing to compare against, so the coverage gate must not suppress even a thin backup"
        )
    }

    /// The record round-trips through the string form kept in UserDefaults.
    func testContentRecordRoundTrip() throws {
        let content = StoreContent(spaces: 4, services: 13, links: 13, spaceNames: [], serviceLabels: [])
        let encoded = StoreInventory.encodeRecord(content)
        let decoded = try XCTUnwrap(StoreInventory.decodeRecord(encoded))
        XCTAssertEqual(decoded.spaces, 4)
        XCTAssertEqual(decoded.services, 13)
        XCTAssertEqual(decoded.links, 13)

        XCTAssertNil(StoreInventory.decodeRecord("garbage"), "an unparseable record is no record")
        XCTAssertNil(StoreInventory.decodeRecord("4-13"), "a short record is no record")
        XCTAssertNil(StoreInventory.decodeRecord(""))
    }

    /// The pending filename comes from UserDefaults, which is external input, so
    /// it must be validated before any file operation uses it.
    func testValidatedRestoreNameRejectsAnythingUnexpected() {
        let store = "default.store"
        XCTAssertEqual(
            StoreRepair.validatedRestoreName("default.store.snapshot-1700000000-1.5.11+20.bak", storeName: store),
            "default.store.snapshot-1700000000-1.5.11+20.bak"
        )
        XCTAssertEqual(
            StoreRepair.validatedRestoreName("default.store.prerestore-1700000000.bak", storeName: store),
            "default.store.prerestore-1700000000.bak"
        )
        XCTAssertEqual(
            StoreRepair.validatedRestoreName("default.store.prepick-1700000000.bak", storeName: store),
            "default.store.prepick-1700000000.bak",
            "the prepick family (a prior deliberate restore's aside) must itself be walkable-back-from"
        )
        XCTAssertNil(StoreRepair.validatedRestoreName("../../etc/passwd", storeName: store), "no traversal")
        XCTAssertNil(StoreRepair.validatedRestoreName("/tmp/default.store.snapshot-1.bak", storeName: store), "no absolute paths")
        XCTAssertNil(StoreRepair.validatedRestoreName("default.store.snapshot-1/../x.bak", storeName: store), "no separators")
        XCTAssertNil(StoreRepair.validatedRestoreName("default.store", storeName: store), "the live store is not a backup")
        XCTAssertNil(StoreRepair.validatedRestoreName("other.store.snapshot-1.bak", storeName: store), "must belong to this store")
        XCTAssertNil(StoreRepair.validatedRestoreName("default.store.snapshot-1.txt", storeName: store), "must be a .bak")
        XCTAssertNil(StoreRepair.validatedRestoreName("", storeName: store))
    }

    /// Applying a pending restore must copy the chosen backup into place, always
    /// set the current store aside first, and clear the key so a crash cannot
    /// leave it looping.
    func testApplyPendingRestoreCopiesAndAlwaysBacksUp() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-pending-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 4)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.0.0")
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 1)
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 1, "precondition: live store thinned out")

        defaults.set("store.sqlite.snapshot-1700000000-1.0.0.bak", forKey: StoreRepair.pendingRestoreKey)
        XCTAssertTrue(StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults))

        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 4, "the chosen backup must be in place")
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must be cleared")

        let asideCount = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite.prepick-") && $0.hasSuffix(".bak") }
            .count
        XCTAssertEqual(asideCount, 1, "the thinned store must have been set aside, in its own .prepick- family (not .prerestore-, which restoreFromSnapshot's sentinel checks)")

        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.hasPrefix("store.sqlite.prerestore-") }
                .isEmpty,
            "a deliberate restore must never write into the .prerestore- family that restoreFromSnapshot's sentinel watches"
        )

        // A second apply with no key set is a no-op.
        XCTAssertFalse(StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults))

        // A rejected filename must clear the key and change nothing.
        defaults.set("../escape.bak", forKey: StoreRepair.pendingRestoreKey)
        XCTAssertFalse(StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults))
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey))
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 4, "a rejected name must not touch the store")
    }

    /// The revert branch (the chosen backup turns out unreadable) must put the
    /// previous store back exactly, and must not leave the CHOSEN BACKUP's
    /// `-wal` sitting beside the reverted main file. `copyTriple` used to skip
    /// removing a destination suffix whenever the source lacked it, which is
    /// harmless for the aside copy (a fresh path) but not for the revert: if
    /// the aside has no `-wal` (the normal post-clean-shutdown state) and the
    /// chosen backup's replace step left one behind, the revert would restore
    /// the old main file while leaving that foreign `-wal` in place — and
    /// SQLite does not bind a WAL to a specific database, so the next open
    /// would replay those frames onto the wrong store.
    func testApplyPendingRestoreRevertsWithoutLeavingAForeignWAL() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-revert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // The live store, in the normal post-clean-shutdown shape: real data,
        // no `-wal`/`-shm` siblings. This is what the aside copy will capture.
        try makePopulatedStore(at: storeURL, spaces: 3)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path + "-wal"), "precondition: no -wal sibling")
        let before = try XCTUnwrap(StoreRepair.spaceCount(at: storeURL), "precondition: live store is readable")
        XCTAssertEqual(before, 3)

        // A validly-named, but garbage, chosen backup — readContent will fail
        // on it — WITH a `-wal` sibling of its own. This is the "foreign WAL"
        // that must not survive the revert.
        let backupName = "store.sqlite.corrupt-1700001000.bak"
        let backupURL = dir.appendingPathComponent(backupName)
        try "not a database".write(to: backupURL, atomically: true, encoding: .utf8)
        try "someone else's WAL frames".write(
            to: URL(fileURLWithPath: backupURL.path + "-wal"),
            atomically: true,
            encoding: .utf8
        )

        defaults.set(backupName, forKey: StoreRepair.pendingRestoreKey)
        XCTAssertFalse(
            StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults),
            "an unreadable chosen backup must report failure"
        )

        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must still be cleared even on revert")
        XCTAssertEqual(
            StoreRepair.spaceCount(at: storeURL), before,
            "the revert must restore exactly what was live before the attempt"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: storeURL.path + "-wal"),
            "no foreign -wal from the rejected backup may remain beside the reverted store"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: storeURL.path + "-shm"),
            "no foreign -shm from the rejected backup may remain beside the reverted store"
        )
    }

    /// The missing-source branch: a filename that passes validation (it names
    /// one of the backup families and belongs to this store) but whose file is
    /// no longer on disk. This must return false, clear the key so it can't
    /// loop, and leave the live store completely untouched — no aside copy, no
    /// partial write.
    func testApplyPendingRestoreMissingSourceLeavesStoreUntouched() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        let before = try XCTUnwrap(StoreRepair.spaceCount(at: storeURL))

        // Validly named for this store, but never written to disk.
        let missingName = "store.sqlite.snapshot-1700009999-1.9.9.bak"
        XCTAssertNotNil(
            StoreRepair.validatedRestoreName(missingName, storeName: storeURL.lastPathComponent),
            "precondition: the name itself must pass validation"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(missingName).path))

        defaults.set(missingName, forKey: StoreRepair.pendingRestoreKey)
        XCTAssertFalse(StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults))

        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must be cleared")
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), before, "a missing source must not touch the store")

        let anyAsideFiles = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite.prepick-") }
        XCTAssertTrue(anyAsideFiles.isEmpty, "a missing source must return before any aside copy is made")
    }

    /// Review Finding 1: `copyTriple`'s `Bool` return is the mechanism the fix
    /// depends on, so it is tested directly rather than only indirectly through
    /// `applyPendingRestore`. A real copy into an existing directory succeeds;
    /// a destination inside a directory that does not exist cannot be written
    /// to, so `copyItem` throws and this must report failure, not silently
    /// swallow it the way the old `Void`-returning version did.
    func testCopyTripleReportsSuccessAndFailure() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-copytriple-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appendingPathComponent("source.sqlite")
        try "some store bytes".write(to: sourceURL, atomically: true, encoding: .utf8)

        let goodDestination = dir.appendingPathComponent("dest.sqlite")
        XCTAssertTrue(
            StoreRepair.copyTriple(from: sourceURL.path, to: goodDestination.path, label: "test-good"),
            "a real copy into an existing directory must report success"
        )
        XCTAssertEqual(try String(contentsOf: goodDestination, encoding: .utf8), "some store bytes")

        let badDestination = dir.appendingPathComponent("does-not-exist").appendingPathComponent("dest.sqlite")
        XCTAssertFalse(
            StoreRepair.copyTriple(from: sourceURL.path, to: badDestination.path, label: "test-bad"),
            "a destination inside a directory that doesn't exist must report failure, not silently succeed"
        )
    }

    /// Review Finding 1, the false-success half. The apply step's `removeItem`
    /// on the live store's own main file is made to fail here by setting the
    /// `uchg` (immutable) flag, which blocks deletion even for the file's
    /// owner (verified empirically on this filesystem: `FileManager
    /// .removeItem` fails with "Operation not permitted" under it, the same
    /// failure shape a real permissions or flag problem would produce).
    /// `copyItem` then throws "file already exists" because the (still
    /// present) destination was never actually removed. Before the fix,
    /// `applyPendingRestore` only checked whether `storeURL` still read
    /// afterward — and it did, because it was untouched — so this reported
    /// success having changed nothing. `copyTriple`'s return value now catches
    /// this directly.
    func testApplyPendingRestoreReportsFailureWhenTheLiveFileResistsRemoval() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-uchg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        // `copyItem` carries BSD flags across, so the aside copy of the live file
        // can arrive holding `UF_IMMUTABLE` too — and a directory holding an
        // immutable file cannot be removed. Clear the flag on every entry, not
        // just the live file, or this fixture survives the run in the temp
        // directory and `try?` hides that it did.
        defer {
            let fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                _ = chflags(dir.appendingPathComponent(name).path, 0)
            }
            _ = chflags(dir.path, 0)
            try? fm.removeItem(at: dir)
        }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        let before = try XCTUnwrap(StoreRepair.spaceCount(at: storeURL), "precondition: live store is readable")
        XCTAssertEqual(before, 2)

        StoreRepair.snapshot(at: storeURL, stamp: "1700002000-1.0.0")
        let snapshotName = "store.sqlite.snapshot-1700002000-1.0.0.bak"
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(snapshotName).path),
            "precondition: the snapshot to restore from must exist"
        )

        // Lock the live main file so the apply step's own removeItem fails.
        XCTAssertEqual(
            chflags(storeURL.path, UInt32(UF_IMMUTABLE)), 0,
            "precondition: chflags uchg must succeed on this filesystem, or this test cannot exercise the bug"
        )
        defer { _ = chflags(storeURL.path, 0) }

        defaults.set(snapshotName, forKey: StoreRepair.pendingRestoreKey)
        let result = StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults)

        XCTAssertFalse(
            result,
            "a removeItem failure during apply must be reported as failure, not masked by a stale-but-readable store"
        )
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must still be cleared")
        // Reading (unlike removing or writing) is unaffected by `uchg`, so this
        // is safe to check before the flag is cleared by the `defer` above.
        XCTAssertEqual(
            StoreRepair.spaceCount(at: storeURL), before,
            "the store must still hold its original content -- the apply must not have silently done nothing while reporting success"
        )
    }

    /// A live store that will not open is one of the main situations this picker
    /// exists to rescue, so a restore over one has to go through. The aside copy
    /// of an unreadable store is itself unreadable -- a faithful copy of a
    /// corrupt file is a corrupt file -- so gating the restore on the ASIDE
    /// being readable refused exactly the case the feature was built for. And it
    /// refused it on every launch forever, because the pending key is cleared
    /// before the file work: the user picks a backup, the app restarts, nothing
    /// happens, and there is nothing left to retry.
    func testApplyPendingRestoreWorksWhenTheLiveStoreCannotBeRead() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-unreadable-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 3)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        StoreRepair.snapshot(at: storeURL, stamp: "1700003000-1.0.0")
        let snapshotName = "store.sqlite.snapshot-1700003000-1.0.0.bak"
        XCTAssertEqual(
            StoreInventory.readContent(at: dir.appendingPathComponent(snapshotName))?.spaces, 3,
            "precondition: the chosen backup must be readable and hold the data"
        )

        // Now make the live store unopenable, which is what the user reaches for
        // the picker to escape.
        try "not a database".write(to: storeURL, atomically: true, encoding: .utf8)
        XCTAssertNil(
            StoreInventory.readContent(at: storeURL),
            "precondition: the live store must not be readable"
        )

        defaults.set(snapshotName, forKey: StoreRepair.pendingRestoreKey)
        XCTAssertTrue(
            StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults),
            "a restore over an unreadable live store must go through -- refusing it strands the user on the store they asked to escape"
        )
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 3, "the chosen backup must be in place")
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must be cleared")

        // The unreadable store is still kept, byte for byte: a corrupt copy is
        // exactly the way back to what the user had, so it is worth keeping even
        // though nothing can read it.
        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite.prepick-") && $0.hasSuffix(".bak") }
        XCTAssertEqual(asides.count, 1, "the unreadable store must still have been set aside")
        XCTAssertEqual(
            try String(contentsOf: dir.appendingPathComponent(asides[0]), encoding: .utf8),
            "not a database",
            "the aside must be a byte-for-byte copy of what was replaced"
        )
    }

    /// Review Finding 1's own case: the aside copy itself failing. No
    /// `FileManager` seam is needed to reach it -- a containing directory the
    /// process cannot write to blocks every copy into it while leaving the store
    /// perfectly readable (reads need only `r-x`). Nothing may touch the live
    /// store once the way back could not be written.
    ///
    /// Scope, measured rather than assumed: this is a scenario guard, not a
    /// test of the aside gate in isolation. An unwritable directory also stops
    /// the apply step's own copy, so the closing "did the result read?" gate
    /// reaches the same refusal on its own -- removing both aside checks leaves
    /// this test green. The discriminating case is
    /// `testApplyPendingRestoreRefusesWhenOnlyTheAsidesWALFailsToCopy` below,
    /// where the directory stays writable and only the aside is incomplete.
    func testApplyPendingRestoreRefusesWhenTheAsideCannotBeWritten() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-aside-fail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer {
            _ = chmod(dir.path, 0o700)
            try? FileManager.default.removeItem(at: dir)
        }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // A 2-space backup and a 1-space live store, so a restore that wrongly
        // went ahead would be visible in the count afterward.
        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700004000-1.0.0")
        let snapshotName = "store.sqlite.snapshot-1700004000-1.0.0.bak"
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 1)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: storeURL.path + "-wal"),
            "precondition: no -wal sibling, so the store stays readable through a read-only directory"
        )
        XCTAssertEqual(StoreRepair.spaceCount(at: storeURL), 1, "precondition: live store thinned out")

        // Read and traverse, but not write: the aside copy cannot land.
        XCTAssertEqual(chmod(dir.path, 0o500), 0, "precondition: chmod must succeed on this filesystem")
        XCTAssertNotEqual(
            access(dir.path, W_OK), 0,
            "precondition: the directory must be unwritable, or this test cannot make the aside copy fail"
        )

        defaults.set(snapshotName, forKey: StoreRepair.pendingRestoreKey)
        XCTAssertFalse(
            StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults),
            "an aside copy that could not be written must stop the restore"
        )
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must still be cleared")
        XCTAssertEqual(
            StoreRepair.spaceCount(at: storeURL), 1,
            "with no way back written, the live store must still hold exactly what it held"
        )
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.hasPrefix("store.sqlite.prepick-") }
                .isEmpty,
            "nothing could be written, so no aside may be left claiming otherwise"
        )
    }

    /// The subtle half of Finding 1, and the reason the aside step must keep
    /// `copyTriple`'s result instead of only re-reading the aside afterward: a
    /// copy that fails on the `-wal` alone leaves an aside with no `-wal`
    /// sibling, and `openReadOnly` applies its `immutable=1` fallback precisely
    /// BECAUSE no `-wal` is there. So the aside reads fine while missing the
    /// committed-but-uncheckpointed rows the live `-wal` holds, a readability
    /// check waves it through, and the apply then deletes that `-wal` -- real
    /// data loss, of exactly the kind the finding was about.
    func testApplyPendingRestoreRefusesWhenOnlyTheAsidesWALFailsToCopy() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-aside-partial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        defer {
            _ = chmod(walURL.path, 0o600)
            try? FileManager.default.removeItem(at: dir)
        }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        StoreRepair.snapshot(at: storeURL, stamp: "1700005000-1.0.0")
        let snapshotName = "store.sqlite.snapshot-1700005000-1.0.0.bak"
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")
        try Self.insertSpaces(storeURL, count: 1)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }

        // Stand in for the partial `ENOSPC`: a `-wal` beside the live store that
        // the copy will attempt and fail on, while the main file copies fine.
        try "rows only this -wal knows about".write(to: walURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(chmod(walURL.path, 0o000), 0, "precondition: chmod must succeed on this filesystem")
        XCTAssertNotEqual(
            access(walURL.path, R_OK), 0,
            "precondition: the -wal must be unreadable, or its copy cannot be made to fail"
        )
        let liveBytesBefore = try Data(contentsOf: storeURL)

        defaults.set(snapshotName, forKey: StoreRepair.pendingRestoreKey)
        XCTAssertFalse(
            StoreRepair.applyPendingRestore(at: storeURL, defaults: defaults),
            "an aside missing a suffix that failed to copy is not a way back, so the restore must stop"
        )
        XCTAssertNil(defaults.string(forKey: StoreRepair.pendingRestoreKey), "the key must still be cleared")
        XCTAssertEqual(
            try Data(contentsOf: storeURL), liveBytesBefore,
            "the live store must be untouched, byte for byte"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: walURL.path),
            "the live -wal must survive: its committed rows were never captured by the aside"
        )

        // The half-written aside reads fine, which is the whole point: a
        // readability check on it cannot catch this, only the copy's own result.
        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("store.sqlite.prepick-") && $0.hasSuffix(".bak") }
        XCTAssertEqual(asides.count, 1, "the main file did copy, so one aside primary exists")
        let asideURL = dir.appendingPathComponent(asides[0])
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: asideURL.path + "-wal"),
            "the -wal copy is the one that failed, so the aside has no -wal sibling"
        )
        XCTAssertNotNil(
            StoreInventory.readContent(at: asideURL),
            "the incomplete aside still READS -- pinning why readability is the wrong predicate here"
        )
    }

    /// End to end through AppState's own helpers: a store thinned out below its
    /// record, with a fuller backup present, must produce an offer whose
    /// preselected candidate is that backup.
    func testEvaluateStoreRecoveryOffersTheFullestBackup() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-evaluate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 4)
        StoreRepair.snapshot(at: storeURL, stamp: "1700000000-1.5.11+20")
        _ = try Self.runSQLite(storeURL, "DELETE FROM ZSPACE;")

        let live = StoreInventory.readContent(at: storeURL)
        let candidates = StoreInventory.candidates(for: storeURL, liveContent: live)
        let best = StoreInventory.best(among: candidates)
        let record = StoreContent(spaces: 4, services: 0, links: 0, spaceNames: [], serviceLabels: [])

        XCTAssertEqual(
            StoreInventory.offer(liveContent: live, best: best, record: record, declinedKeys: []),
            .belowRecord
        )
        XCTAssertEqual(
            StoreInventory.preselection(among: candidates, liveContent: live)?.content?.spaces,
            4,
            "the 4-space snapshot must be preselected over an emptied live store"
        )
    }

    /// Pins the five independent guards `recordStoreContent` relies on, without
    /// standing up a live `AppState` (the suite deliberately never constructs
    /// one). A store that lost all its spaces but kept its services is the
    /// partial-loss shape that matters most here: it is not `isEmpty`, so only
    /// the offer-outstanding and restore-scheduled guards stop it from being
    /// recorded over while an offer (or an already-accepted pick) about that
    /// very loss is still live.
    func testShouldRecordContentGuardsNilEmptyFallbackOutstandingOfferAndScheduledRestore() {
        let partialLoss = StoreContent(spaces: 0, services: 5, links: 5, spaceNames: [], serviceLabels: [])
        let empty = StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])

        XCTAssertFalse(
            AppState.shouldRecordContent(nil, offerOutstanding: false, isInMemoryFallback: false, restoreScheduled: false),
            "unreadable (nil) content is unknown, never recorded as if it were empty"
        )
        XCTAssertFalse(
            AppState.shouldRecordContent(empty, offerOutstanding: false, isInMemoryFallback: false, restoreScheduled: false),
            "an empty store must never overwrite the record"
        )
        XCTAssertFalse(
            AppState.shouldRecordContent(partialLoss, offerOutstanding: true, isInMemoryFallback: false, restoreScheduled: false),
            "a partial-loss store with an offer still outstanding must not be recorded over"
        )
        XCTAssertTrue(
            AppState.shouldRecordContent(partialLoss, offerOutstanding: false, isInMemoryFallback: false, restoreScheduled: false),
            "the same partial-loss store, once no offer is outstanding (including right after a decline), must record normally"
        )
        XCTAssertFalse(
            AppState.shouldRecordContent(partialLoss, offerOutstanding: false, isInMemoryFallback: true, restoreScheduled: false),
            "the in-memory-fallback container is a throwaway; its content must never be recorded"
        )
        XCTAssertFalse(
            AppState.shouldRecordContent(partialLoss, offerOutstanding: false, isInMemoryFallback: false, restoreScheduled: true),
            "review Finding 3: a restore waiting to apply at the next launch must not have the store's about-to-change shape recorded over the evidence of loss"
        )
    }

    /// The filename a choice writes must be one the launch path will accept.
    /// This is the seam between the picker and `applyPendingRestore`, and a
    /// mismatch here would silently do nothing on the next launch.
    func testChosenCandidateNameSurvivesValidation() {
        let storeURL = URL(fileURLWithPath: "/tmp/whatever/default.store")
        let cases: [(name: String, kind: StoreCandidate.Kind)] = [
            ("default.store.snapshot-1700000000-1.5.11+20.bak", .snapshot(version: "1.5.11+20")),
            ("default.store.prerestore-1700000500.bak", .prerestore),
            ("default.store.corrupt-1700000600.bak", .corrupt),
            ("default.store.prepick-1700000700.bak", .prepick),
        ]
        for (name, kind) in cases {
            let candidate = StoreCandidate(
                url: storeURL.deletingLastPathComponent().appendingPathComponent(name),
                kind: kind,
                takenAt: nil,
                content: StoreContent(spaces: 1, services: 1, links: 1, spaceNames: [], serviceLabels: []),
                isDamaged: false
            )
            XCTAssertEqual(
                StoreRepair.validatedRestoreName(candidate.url.lastPathComponent, storeName: storeURL.lastPathComponent),
                name,
                "a candidate the picker can show must be one the launch path accepts"
            )
            XCTAssertTrue(
                candidate.isRestorable,
                "every candidate this test claims the picker can show must actually be restorable"
            )
        }
    }

    /// A quit requested while a sheet is attached is refused by AppKit and
    /// dropped, not deferred. The picker hit this for real: it quit from inside
    /// its own sheet, so the app stayed running, the relaunch poller expired,
    /// and the restore only landed when the user next opened Chorus by hand.
    /// Every quit now closes the sheets first.
    func testClosesAnAttachedSheetBeforeQuitting() {
        XCTAssertEqual(
            SheetQuit.step(sheetAttached: true, tries: 0), .pressEscape,
            "a quit through an attached sheet is dropped, so the sheet has to go first"
        )
        XCTAssertEqual(SheetQuit.step(sheetAttached: true, tries: 1), .pressEscape)
    }

    /// An alert with only an OK button ignores Escape, so AppKit's own sheets
    /// are ended directly once Escape alone has had a few tries.
    func testEndsAppKitSheetsOnceEscapeHasNotWorked() {
        XCTAssertEqual(SheetQuit.step(sheetAttached: true, tries: SheetQuit.escapeOnlyTries - 1), .pressEscape)
        XCTAssertEqual(
            SheetQuit.step(sheetAttached: true, tries: SheetQuit.escapeOnlyTries),
            .pressEscapeAndEndAppKitSheets
        )
    }

    /// Nothing in the way means quit now: waiting on every quit would add a
    /// delay to every quit.
    func testQuitsImmediatelyWithNoSheetAttached() {
        XCTAssertEqual(SheetQuit.step(sheetAttached: false, tries: 0), .quit)
        XCTAssertEqual(
            SheetQuit.step(sheetAttached: false, tries: 99), .quit,
            "no sheet is no sheet, whatever the try count"
        )
    }

    /// The wait is bounded. A sheet that never closes must not hold the quit
    /// forever; past the bound Chorus gives up rather than send a quit AppKit
    /// would drop.
    func testStopsWaitingForASheetThatNeverCloses() {
        XCTAssertEqual(
            SheetQuit.step(sheetAttached: true, tries: SheetQuit.maxTries), .giveUp,
            "an unbounded wait would leave the app up with a restore pending"
        )
    }

    /// A second quit while the first is saving pages would make
    /// `applicationShouldTerminate` answer `.terminateNow` and cut the save
    /// short, so it joins the first instead of starting its own.
    func testASecondQuitJoinsTheFirst() {
        XCTAssertTrue(SheetQuit.startsQuit(alreadyQuitting: false))
        XCTAssertFalse(SheetQuit.startsQuit(alreadyQuitting: true))
    }

    /// `scheduleRestore` is the guards-plus-write half of `chooseStoreRestore`,
    /// hoisted out to a `nonisolated static` so it's testable without building
    /// an `AppState` (the suite deliberately never does). A restorable
    /// candidate whose filename belongs to this store must write exactly the
    /// name the launch path (`StoreRepair.applyPendingRestore`) will look for.
    func testScheduleRestoreWritesValidNameForRestorableCandidate() {
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let storeURL = URL(fileURLWithPath: "/tmp/whatever/default.store")
        let name = "default.store.snapshot-1700000000-1.5.11+20.bak"
        let candidate = StoreCandidate(
            url: storeURL.deletingLastPathComponent().appendingPathComponent(name),
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: nil,
            content: StoreContent(spaces: 2, services: 3, links: 3, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )

        // A fresh start chosen earlier and still waiting must not set this
        // restore aside the moment it lands.
        defaults.set(true, forKey: StoreRepair.pendingResetKey)
        XCTAssertTrue(AppState.scheduleRestore(candidate, storeName: storeURL.lastPathComponent, defaults: defaults))
        XCTAssertEqual(
            defaults.string(forKey: StoreRepair.pendingRestoreKey),
            name,
            "the written key must be exactly what applyPendingRestore validates against"
        )
        XCTAssertFalse(defaults.bool(forKey: StoreRepair.pendingResetKey), "the latest choice wins")
    }

    /// A non-restorable candidate (here: damaged) must write nothing at all —
    /// not merely return false. A partial write that later gets overwritten by
    /// coincidence would hide this bug, so the key's absence is asserted
    /// directly rather than inferred from the return value.
    func testScheduleRestoreWritesNothingForNonRestorableCandidate() {
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let storeURL = URL(fileURLWithPath: "/tmp/whatever/default.store")
        let name = "default.store.corrupt-1700000600.bak"
        let damagedCandidate = StoreCandidate(
            url: storeURL.deletingLastPathComponent().appendingPathComponent(name),
            kind: .corrupt,
            takenAt: nil,
            content: StoreContent(spaces: 1, services: 1, links: 1, spaceNames: [], serviceLabels: []),
            isDamaged: true
        )

        XCTAssertFalse(AppState.scheduleRestore(damagedCandidate, storeName: storeURL.lastPathComponent, defaults: defaults))
        XCTAssertNil(
            defaults.string(forKey: StoreRepair.pendingRestoreKey),
            "a damaged candidate must not schedule a restore"
        )
    }

    /// A candidate whose filename `validatedRestoreName` rejects (wrong store
    /// prefix here) must also write nothing, even though `isRestorable` itself
    /// only looks at damage/content/liveness and would pass it.
    func testScheduleRestoreWritesNothingForFilenameValidationFailure() {
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let storeURL = URL(fileURLWithPath: "/tmp/whatever/default.store")
        let wrongStoreName = "other.store.snapshot-1700000000-1.5.11+20.bak"
        let candidate = StoreCandidate(
            url: storeURL.deletingLastPathComponent().appendingPathComponent(wrongStoreName),
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: nil,
            content: StoreContent(spaces: 2, services: 3, links: 3, spaceNames: [], serviceLabels: []),
            isDamaged: false
        )

        XCTAssertFalse(AppState.scheduleRestore(candidate, storeName: storeURL.lastPathComponent, defaults: defaults))
        XCTAssertNil(
            defaults.string(forKey: StoreRepair.pendingRestoreKey),
            "a filename that doesn't belong to this store must not schedule a restore"
        )
    }

    // MARK: - Picker row labels (StoreCandidate.displayTitle / displayDetail)

    private static let labelDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private func labelCandidate(
        kind: StoreCandidate.Kind,
        takenAt: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        content: StoreContent?,
        isDamaged: Bool = false
    ) -> StoreCandidate {
        StoreCandidate(
            url: URL(fileURLWithPath: "/tmp/labels/default.store"),
            kind: kind,
            takenAt: takenAt,
            content: content,
            isDamaged: isDamaged
        )
    }

    /// `displayTitle` is exhaustive over every `Kind`, including both shapes of
    /// `.snapshot` (a parsed version, and a name that didn't parse one).
    func testDisplayTitleCoversEveryKind() {
        let some = StoreContent(spaces: 1, services: 1, links: 1, spaceNames: [], serviceLabels: [])
        XCTAssertEqual(labelCandidate(kind: .live, content: some).displayTitle, "Your data now")
        XCTAssertEqual(labelCandidate(kind: .snapshot(version: "1.5.11+20"), content: some).displayTitle, "Backup from before 1.5.11+20")
        XCTAssertEqual(labelCandidate(kind: .snapshot(version: nil), content: some).displayTitle, "Backup from before an update")
        XCTAssertEqual(labelCandidate(kind: .prerestore, content: some).displayTitle, "Backup from an earlier restore")
        XCTAssertEqual(labelCandidate(kind: .corrupt, content: some).displayTitle, "Backup from before a repair")
        XCTAssertEqual(labelCandidate(kind: .prepick, content: some).displayTitle, "Your data before you restored a backup")
    }

    /// A backup's detail line pluralizes spaces/services independently and
    /// leads with the filename-parsed date.
    func testDisplayDetailPluralizesCountsAndLeadsWithDate() {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let when = Self.labelDateFormatter.string(from: stamp)

        let singular = labelCandidate(
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: stamp,
            content: StoreContent(spaces: 1, services: 1, links: 1, spaceNames: [], serviceLabels: [])
        )
        XCTAssertEqual(singular.displayDetail, "\(when) — 1 space, 1 service")

        let plural = labelCandidate(
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: stamp,
            content: StoreContent(spaces: 3, services: 4, links: 4, spaceNames: [], serviceLabels: [])
        )
        XCTAssertEqual(plural.displayDetail, "\(when) — 3 spaces, 4 services")
    }

    /// A backup with no parseable stamp reads "date unknown" rather than
    /// omitting the date clause outright.
    func testDisplayDetailUnknownDateFallsBackToDateUnknown() {
        let candidate = labelCandidate(
            kind: .prerestore,
            takenAt: nil,
            content: StoreContent(spaces: 2, services: 5, links: 5, spaceNames: [], serviceLabels: [])
        )
        XCTAssertEqual(candidate.displayDetail, "date unknown — 2 spaces, 5 services")
    }

    /// Review Finding 5: a backup that is empty but readable — all-zero
    /// content — is still restorable, so its detail line must say exactly what
    /// it holds, not something that reads like "can't be read". This string is
    /// the only thing telling a user they are about to restore over good data
    /// with literally nothing, and it also pins the empty-vs-unreadable
    /// distinction: this must never collapse into the nil-content case above.
    func testDisplayDetailZeroContentBackupReadsZeroSpacesZeroServices() {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let when = Self.labelDateFormatter.string(from: stamp)
        let candidate = labelCandidate(
            kind: .snapshot(version: "1.5.11+20"),
            takenAt: stamp,
            content: StoreContent(spaces: 0, services: 0, links: 0, spaceNames: [], serviceLabels: [])
        )
        XCTAssertEqual(candidate.displayDetail, "\(when) — 0 spaces, 0 services")
    }

    /// An unreadable backup (`content == nil`, which the real candidate
    /// builder always pairs with `isDamaged == true`) reads "can't be read"
    /// with no separate damaged marker appended — the marker only applies
    /// when there IS a count to attach it to, so the two can never double up.
    func testDisplayDetailNilContentReadsCantBeReadWithoutDoubledDamagedMarker() {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let when = Self.labelDateFormatter.string(from: stamp)
        let candidate = labelCandidate(kind: .corrupt, takenAt: stamp, content: nil, isDamaged: true)
        XCTAssertEqual(candidate.displayDetail, "\(when) — can't be read")
    }

    /// A damaged file that could still be read gets the marker exactly once,
    /// after the counts.
    func testDisplayDetailDamagedButReadableAddsMarkerOnce() {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let when = Self.labelDateFormatter.string(from: stamp)
        let candidate = labelCandidate(
            kind: .snapshot(version: nil),
            takenAt: stamp,
            content: StoreContent(spaces: 1, services: 2, links: 2, spaceNames: [], serviceLabels: []),
            isDamaged: true
        )
        XCTAssertEqual(candidate.displayDetail, "\(when) — 1 space, 2 services — damaged")
    }

    /// Review Finding 4: the live row's `takenAt` is the store file's mtime,
    /// not a real snapshot stamp, and under WAL journaling that can trail the
    /// store's actual last write — showing it invites restoring the wrong
    /// copy. The live row must omit the date and show counts only, with or
    /// without a readable `content`.
    func testDisplayDetailLiveRowOmitsDateRegardlessOfContent() {
        let withContent = labelCandidate(
            kind: .live,
            takenAt: Date(timeIntervalSince1970: 1_700_000_000),
            content: StoreContent(spaces: 3, services: 10, links: 10, spaceNames: [], serviceLabels: [])
        )
        XCTAssertEqual(withContent.displayDetail, "3 spaces, 10 services")

        let unreadable = labelCandidate(
            kind: .live,
            takenAt: Date(timeIntervalSince1970: 1_700_000_000),
            content: nil
        )
        XCTAssertEqual(unreadable.displayDetail, "can't be read")
    }

    // MARK: - Moving the store out of the shared default path

    /// A scratch pair of folders standing in for `Application Support` and the
    /// `Chorus` folder inside it.
    private func makeRelocationDirs(_ label: String) throws -> (support: URL, legacy: URL, scoped: URL) {
        let support = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return (
            support,
            support.appendingPathComponent("default.store"),
            support.appendingPathComponent("Chorus").appendingPathComponent("default.store")
        )
    }

    /// Stands in for the store another app leaves at the shared path. Modelled
    /// on the real thing: Bartender 6's store has one entity, `WidgetSettings`,
    /// and none of Chorus's tables.
    private static func makeForeignStore(at url: URL) throws {
        _ = try runSQLite(url, """
            CREATE TABLE ZWIDGETSETTINGS (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, ZTITLE VARCHAR);
            """)
    }

    /// The ordinary upgrade: Chorus's own store and its backups move into the
    /// app's folder, and the old path is left clean.
    func testRelocationMovesOurStoreAndItsBackupsIntoTheAppsFolder() throws {
        let (support, legacy, scoped) = try makeRelocationDirs("relocate-ours")
        defer { try? FileManager.default.removeItem(at: support) }

        try makePopulatedStore(at: legacy, spaces: 3)
        StoreRepair.snapshot(at: legacy, stamp: "1700000000-1.0.0")

        XCTAssertEqual(StoreRelocation.resolveStoreURL(legacy: legacy, scoped: scoped), scoped)
        XCTAssertEqual(StoreRepair.spaceCount(at: scoped), 3, "the store's data must arrive intact")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "the old store must not be left behind")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: scoped.path + ".snapshot-1700000000-1.0.0.bak"),
            "backups must follow the store, or the recovery picker loses sight of them"
        )
        XCTAssertNotNil(
            StoreRepair.newestRestorableSnapshot(for: scoped),
            "the moved snapshot must still be found from the new path"
        )
    }

    /// The state this whole change exists to survive: another app's store is
    /// sitting at the shared path. It must be left exactly where it is —
    /// moving or migrating it would destroy that app's data the same way it
    /// destroyed Chorus's — while Chorus's own backups still come along.
    func testRelocationLeavesAnotherAppsStoreAloneAndTakesOnlyTheBackups() throws {
        let (support, legacy, scoped) = try makeRelocationDirs("relocate-foreign")
        defer { try? FileManager.default.removeItem(at: support) }

        // Build a Chorus store, snapshot it, then replace the live file with a
        // foreign one — precisely what the collision leaves on disk.
        try makePopulatedStore(at: legacy, spaces: 4)
        StoreRepair.snapshot(at: legacy, stamp: "1700000000-1.0.0")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: legacy.path + suffix))
        }
        try Self.makeForeignStore(at: legacy)

        XCTAssertEqual(StoreRelocation.resolveStoreURL(legacy: legacy, scoped: scoped), scoped)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path), "the other app's store must be left in place")
        XCTAssertEqual(
            try Self.runSQLite(legacy, "SELECT count(*) FROM sqlite_master WHERE name = 'ZWIDGETSETTINGS';")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            "1",
            "the other app's schema must be untouched"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: scoped.path), "a foreign store must not be adopted as ours")
        XCTAssertNotNil(
            StoreRepair.newestRestorableSnapshot(for: scoped),
            "Chorus's own backups must still move, since they are the only way back"
        )
    }

    /// End-to-end proof that the collision is recoverable: relocate past a
    /// foreign store, then open. The user has had data, there is no live store
    /// at the new path, and the snapshot that moved with it must be restored
    /// rather than seeded over.
    func testRelocatingPastAForeignStoreThenOpeningRestoresTheUsersData() throws {
        let (support, legacy, scoped) = try makeRelocationDirs("relocate-recover")
        defer { try? FileManager.default.removeItem(at: support) }
        let suite = "chorus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        try makePopulatedStore(at: legacy, spaces: 4)
        StoreRepair.snapshot(at: legacy, stamp: "1700000000-1.0.0")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: legacy.path + suffix))
        }
        try Self.makeForeignStore(at: legacy)
        defaults.set(true, forKey: AppState.hasEverHadDataKey)

        let url = StoreRelocation.resolveStoreURL(legacy: legacy, scoped: scoped)
        let config = ModelConfiguration(schema: Self.storeSchema, url: url)
        let (container, outcome) = AppState.loadContainer(schema: Self.storeSchema, config: config, defaults: defaults)

        guard case .restoredFromSnapshot = outcome else {
            return XCTFail("expected .restoredFromSnapshot, got \(outcome)")
        }
        XCTAssertEqual(
            try container.mainContext.fetchCount(FetchDescriptor<Space>()), 4,
            "the spaces the other app wiped must come back from the snapshot"
        )
    }

    /// Once moved, the old path is never read again. An older build of Chorus
    /// run in between could leave a store there, and importing it would
    /// overwrite newer data with older.
    func testRelocationIgnoresTheOldPathOnceTheAppsFolderHasAStore() throws {
        let (support, legacy, scoped) = try makeRelocationDirs("relocate-idempotent")
        defer { try? FileManager.default.removeItem(at: support) }

        try FileManager.default.createDirectory(at: scoped.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makePopulatedStore(at: scoped, spaces: 1)
        try makePopulatedStore(at: legacy, spaces: 9)

        XCTAssertEqual(StoreRelocation.resolveStoreURL(legacy: legacy, scoped: scoped), scoped)
        XCTAssertEqual(StoreRepair.spaceCount(at: scoped), 1, "the store already in place must win")
        XCTAssertEqual(StoreRepair.spaceCount(at: legacy), 9, "and the old path must be left alone, not consumed")
    }

    // MARK: - Keeping chat services live outside the active space

    private func makeService(label: String, catalogID: String?) -> ServiceInstance {
        ServiceInstance(label: label, url: "https://example.com", catalogEntryID: catalogID)
    }

    /// A chat service the active-space preload doesn't cover must still be kept
    /// live — it is the only way it can post a notification banner. A non-chat
    /// service must not be, and one already covered must not be preloaded twice.
    func testChatServicesOutsideTheActiveSpaceAreKeptLive() {
        let slack = makeService(label: "Slack", catalogID: "slack")
        let coveredSlack = makeService(label: "Slack (this space)", catalogID: "slack")
        let reddit = makeService(label: "Reddit", catalogID: "reddit")
        let custom = makeService(label: "Custom chat", catalogID: nil)

        let chosen = AppState.criticalServicesToKeepLive(
            among: [slack, coveredSlack, reddit, custom],
            covered: [coveredSlack.id],
            limit: 5
        )
        XCTAssertEqual(chosen.map(\.id), [slack.id], "only the uncovered chat service is kept live")
    }

    /// The cap exists because these are exempt from eviction: without it a user
    /// with many chat services would pin every slot in the pool. It must also
    /// pick the SAME ones each launch, or a different set would be kept live
    /// every time the app started.
    func testKeepLiveSelectionIsCappedAndStable() {
        let services = (0..<12).map { makeService(label: "Slack \($0)", catalogID: "slack") }

        let first = AppState.criticalServicesToKeepLive(among: services, covered: [], limit: 5)
        XCTAssertEqual(first.count, 5, "the cap must bound how many are kept live")
        XCTAssertLessThan(
            AppState.maxCrossSpaceCriticalServices, 15,
            "the cap must stay below the pool's maxLoaded or the LRU sweep has nothing to reclaim"
        )

        let shuffled = AppState.criticalServicesToKeepLive(among: services.shuffled(), covered: [], limit: 5)
        XCTAssertEqual(first.map(\.id), shuffled.map(\.id), "the same services must win the cap regardless of fetch order")
    }

    /// The badge sweep renders a hidden copy of each service it covers. For a
    /// chat service that copy is a second client on the same session, which can
    /// sign WhatsApp Web out, so chat services must never be swept.
    func testBadgeSweepSkipsChatServices() {
        let whatsapp = makeService(label: "WhatsApp", catalogID: "whatsapp")
        let reddit = makeService(label: "Reddit", catalogID: "reddit")
        let hidden = makeService(label: "Reddit (no badge)", catalogID: "reddit")
        hidden.showBadge = false

        XCTAssertFalse(AppState.badgeSweepIncludes(whatsapp, hasLiveWebView: false), "a chat service must not get a hidden copy")
        XCTAssertTrue(AppState.badgeSweepIncludes(reddit, hasLiveWebView: false))
        XCTAssertFalse(AppState.badgeSweepIncludes(reddit, hasLiveWebView: true), "a live web view already polls its badge")
        XCTAssertFalse(AppState.badgeSweepIncludes(hidden, hasLiveWebView: false))
    }

    // MARK: - Protecting a live service's cookies

    /// The tombstone list lives in UserDefaults and the services live in the
    /// store, so restoring a backup can bring back a service whose data store is
    /// still tombstoned from when it was deleted. Wiping it would log the user
    /// out of a service they can see. The stale tombstone must be dropped.
    func testTombstoneForALiveServiceIsDroppedNotHonoured() {
        let live = UUID()
        let genuinelyDeleted = UUID()

        let result = AppState.reconciledTombstones(
            tombstoned: [live, genuinelyDeleted],
            claimed: [live, UUID()]
        )
        XCTAssertEqual(result.dropped, [live], "a tombstone whose service exists again is wrong and must be dropped")
        XCTAssertEqual(result.keep, [genuinelyDeleted], "a real orphan must still be reclaimed")
    }

    /// An unreadable store yields no claims. Treating that as "nothing is
    /// claimed" would mark every store on disk as garbage and wipe every login
    /// the user has, so it must reclaim nothing at all.
    func testUnreferencedStoresReclaimsNothingWhenTheStoreCannotBeRead() {
        let onDisk: Set<UUID> = [UUID(), UUID(), UUID()]
        XCTAssertEqual(
            AppState.unreferencedDataStoreIdentifiers(onDisk: onDisk, claimed: []), [],
            "an empty claim set means unknown, never 'all of them are garbage'"
        )
    }

    /// The leak this closes: a store no service points at, left behind when a
    /// service row vanished without going through a delete.
    func testUnreferencedStoresFindsTheOnesNoServiceClaims() {
        let claimedA = UUID(), claimedB = UUID(), stranded = UUID()
        XCTAssertEqual(
            AppState.unreferencedDataStoreIdentifiers(
                onDisk: [claimedA, claimedB, stranded],
                claimed: [claimedA, claimedB]
            ),
            [stranded]
        )
    }

    func testWebsiteDataStoreDirectoryIsScopedToTheBundle() {
        let dir = AppState.websiteDataStoreDirectory(bundleID: "com.example.App")
        XCTAssertEqual(dir?.lastPathComponent, "WebsiteDataStore")
        XCTAssertEqual(dir?.deletingLastPathComponent().lastPathComponent, "com.example.App")
        XCTAssertNil(AppState.websiteDataStoreDirectory(bundleID: nil))
        XCTAssertNil(AppState.websiteDataStoreDirectory(bundleID: ""))
    }

    /// The signal that gates both destructive reclaim paths. It has to be read
    /// from the raw file before the open path repairs the damage away.
    func testHasDanglingLinksSeesDamageAndClearsAfterRepair() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chorus-damaged-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storeURL = dir.appendingPathComponent("store.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        try makePopulatedStore(at: storeURL, spaces: 2)
        XCTAssertFalse(StoreRepair.hasDanglingLinks(at: storeURL), "a healthy store is not damaged")

        // A link pointing at a space that isn't there — what a lost Space row
        // leaves behind.
        _ = try Self.runSQLite(storeURL, """
            INSERT INTO ZSPACESERVICELINK (Z_PK, Z_ENT, Z_OPT, ZSPACE, ZSERVICE, ZSORTORDER)
            VALUES (9001, 3, 1, 8888, 9999, 0);
            """)
        XCTAssertTrue(StoreRepair.hasDanglingLinks(at: storeURL), "a dangling link must be reported as damage")

        StoreRepair.repairDanglingLinks(at: storeURL)
        XCTAssertFalse(StoreRepair.hasDanglingLinks(at: storeURL), "and must read clean once repaired")
    }

    // MARK: - The notification interception script

    /// Pulls the injected notification script out of a configured controller.
    @MainActor
    private func notificationScriptSource() throws -> String {
        let manager = UserScriptManager()
        let controller = WKUserContentController()
        manager.installUserScripts(
            for: makeService(label: "Slack", catalogID: "slack").id,
            customCSS: nil,
            darkInjection: .none,
            stayActiveInBackground: false,
            on: controller
        )
        return try XCTUnwrap(
            controller.userScripts.map(\.source).first { $0.contains("chorusNotification") },
            "no notification interception script was installed"
        )
    }

    /// The shim replaces `window.Notification`, so it has to keep the API it
    /// replaced: instances must still satisfy `instanceof`, and the statics the
    /// original carried must survive. The first version dropped both.
    func testNotificationShimKeepsPrototypeAndStatics() throws {
        let context = try XCTUnwrap(JSContext(), "Could not create a JSContext")
        var posted: [String] = []
        let record: @convention(block) (String) -> Void = { posted.append($0) }

        context.evaluateScript("var window = this; var posted = [];")
        context.setObject(record, forKeyedSubscript: "chorusPost" as NSString)
        context.evaluateScript("""
            window.webkit = { messageHandlers: { chorusNotification: { postMessage: function(m) { chorusPost(m); } } } };
            function Notification(title, options) { this.title = title; }
            Notification.prototype.close = function() { this.closed = true; };
            Notification.maxActions = 2;
            Notification.permission = 'default';
            window.Notification = Notification;
            """)

        context.evaluateScript(try notificationScriptSource())

        XCTAssertEqual(
            context.evaluateScript("(new window.Notification('hi', {body: 'b'})) instanceof window.Notification")?.toBool(),
            true,
            "instanceof must still hold — a site that feature-detects this way breaks otherwise"
        )
        XCTAssertEqual(
            context.evaluateScript("typeof (new window.Notification('hi')).close")?.toString(), "function",
            "the prototype's methods must still be reachable"
        )
        XCTAssertEqual(
            context.evaluateScript("window.Notification.maxActions")?.toInt32(), 2,
            "statics the original carried must be copied across"
        )
        XCTAssertEqual(
            context.evaluateScript("window.Notification.permission")?.toString(), "granted",
            "and Chorus's own overrides must win over the copied ones"
        )
        XCTAssertEqual(posted.count, 2, "each constructed notification is forwarded once")
        XCTAssertTrue(posted[0].contains("\"body\":\"b\""), "the payload must carry the body")
    }

    /// The path that was not covered at all. Web apps raise notifications
    /// through the service worker registration rather than the constructor, so
    /// without this they never reached Chorus.
    func testNotificationShimForwardsServiceWorkerNotifications() throws {
        let context = try XCTUnwrap(JSContext(), "Could not create a JSContext")
        var posted: [String] = []
        let record: @convention(block) (String) -> Void = { posted.append($0) }

        context.evaluateScript("var window = this;")
        context.setObject(record, forKeyedSubscript: "chorusPost" as NSString)
        context.evaluateScript("""
            window.webkit = { messageHandlers: { chorusNotification: { postMessage: function(m) { chorusPost(m); } } } };
            var showCalls = 0;
            function ServiceWorkerRegistration() {}
            ServiceWorkerRegistration.prototype.showNotification = function(t, o) { showCalls++; return 'orig'; };
            window.ServiceWorkerRegistration = ServiceWorkerRegistration;
            """)

        context.evaluateScript(try notificationScriptSource())

        let returned = context.evaluateScript("""
            (new ServiceWorkerRegistration()).showNotification('Nico', {body: 'sent a message'});
            """)?.toString()
        XCTAssertEqual(returned, "orig", "the original call must still run and its result be passed through")
        XCTAssertEqual(context.evaluateScript("showCalls")?.toInt32(), 1, "exactly once — not swallowed, not doubled")
        XCTAssertEqual(posted.count, 1, "and the notification must reach Chorus")
        XCTAssertTrue(posted[0].contains("\"title\":\"Nico\""))
    }

    /// A page that has torn the bridge down must not take the site's own
    /// notification call with it.
    func testNotificationShimSurvivesAMissingBridge() throws {
        let context = try XCTUnwrap(JSContext(), "Could not create a JSContext")
        context.evaluateScript("""
            var window = this;
            window.webkit = undefined;
            function Notification(title) { this.title = title; }
            window.Notification = Notification;
            """)
        context.evaluateScript(try notificationScriptSource())

        XCTAssertEqual(
            context.evaluateScript("(new window.Notification('hi')).title")?.toString(), "hi",
            "the original constructor must still run when the bridge is gone"
        )
        XCTAssertNil(context.exception, "and no exception must escape into the page")
    }

    /// A fresh install has nothing at either path, and must simply open in the
    /// app's folder without any of the move machinery running.
    func testRelocationOnAFreshInstallOpensInTheAppsFolder() throws {
        let (support, legacy, scoped) = try makeRelocationDirs("relocate-fresh")
        defer { try? FileManager.default.removeItem(at: support) }

        XCTAssertEqual(StoreRelocation.resolveStoreURL(legacy: legacy, scoped: scoped), scoped)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scoped.path), "nothing is created until the container opens")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: scoped.deletingLastPathComponent().path),
            "the folder itself must exist so the container can be created in it"
        )
    }

    #if DEBUG
    /// The demo-recording remote reads a verb and its argument, keeps the
    /// spaces inside a service label, and ignores anything it does not know,
    /// so a typo in a script does nothing rather than something wrong.
    func testDemoControlParsesItsCommands() {
        XCTAssertEqual(DemoControl.parse("bumpBadge Slack"), .bumpBadge(label: "Slack"))
        XCTAssertEqual(DemoControl.parse("  bumpBadge Google Chat \n"), .bumpBadge(label: "Google Chat"))
        for layout in RailLayout.allCases {
            XCTAssertEqual(DemoControl.parse("setRailLayout \(layout.rawValue)"), .setRailLayout(layout))
        }
        XCTAssertNil(DemoControl.parse("setRailLayout sideways"))
        XCTAssertNil(DemoControl.parse("bumpBadge"))
        XCTAssertNil(DemoControl.parse("bumpBadge   "))
        XCTAssertNil(DemoControl.parse("deleteEverything now"))
        XCTAssertNil(DemoControl.parse(""))
    }
    #endif

    func testAppPresenceModeFlagsMatchDockAndMenuBar() {
        XCTAssertTrue(AppPresenceMode.dock.showsInDock)
        XCTAssertFalse(AppPresenceMode.dock.showsInMenuBar)

        XCTAssertFalse(AppPresenceMode.menuBar.showsInDock)
        XCTAssertTrue(AppPresenceMode.menuBar.showsInMenuBar)

        XCTAssertTrue(AppPresenceMode.both.showsInDock)
        XCTAssertTrue(AppPresenceMode.both.showsInMenuBar)
    }

    @MainActor
    func testAppStateApplyPresenceModeUpdatesShowMenuBarExtra() {
        let state = AppState()
        state.applyPresenceMode(.dock)
        XCTAssertFalse(state.showMenuBarExtra)

        state.applyPresenceMode(.menuBar)
        XCTAssertTrue(state.showMenuBarExtra)

        state.applyPresenceMode(.both)
        XCTAssertTrue(state.showMenuBarExtra)

        state.applyPresenceMode(.dock)
        XCTAssertFalse(state.showMenuBarExtra)
    }

    /// SwiftUI tells the app when the user drags the icon off the menu bar. In
    /// "Menu bar only" that icon is the only way in, so the Dock icon comes back.
    @MainActor
    func testRemovingTheOnlyIconBringsBackTheDockIcon() {
        let state = AppState()
        defer { state.applyPresenceMode(.dock) }
        state.applyPresenceMode(.menuBar)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        state.menuBarIconPresenceChanged(to: false)
        XCTAssertFalse(state.showMenuBarExtra)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)

        state.applyPresenceMode(.menuBar)
        XCTAssertTrue(state.showMenuBarExtra, "choosing the menu bar again puts the icon back")
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    /// SwiftUI may write the value it already has. That is not the user
    /// removing the icon.
    @MainActor
    func testRepeatedMenuBarIconWritesChangeNothing() {
        let state = AppState()
        defer { state.applyPresenceMode(.dock) }
        state.applyPresenceMode(.menuBar)
        state.menuBarIconPresenceChanged(to: true)
        XCTAssertTrue(state.showMenuBarExtra)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    /// Closing the window keeps Chorus running, with or without a menu bar icon.
    @MainActor
    func testClosingTheLastWindowDoesNotQuit() {
        let delegate: NSApplicationDelegate = ChorusAppDelegate()
        XCTAssertEqual(delegate.applicationShouldTerminateAfterLastWindowClosed?(NSApp), false)
    }
}
