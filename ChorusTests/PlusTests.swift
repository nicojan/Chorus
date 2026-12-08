import XCTest
import CryptoKit
@testable import Chorus

/// Chorus Plus: the license token, trials, founders and the order in which they
/// grant a feature. The token format is in docs/internal/PLUS-LICENSE.md.
@MainActor
final class PlusTests: XCTestCase {
    // A fixed test key. Its public half is also trusted by Debug builds
    // (`PlusKeys.testPublicKey`), so a token signed here activates there too.
    static let testKey = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 7, count: 32))
    static let otherKey = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 9, count: 32))

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        suiteName = "PlusTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    static func b64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func token(_ json: String, signer: Curve25519.Signing.PrivateKey = testKey, prefix: String = "CHORUS1") -> String {
        let payload = Data(json.utf8)
        let sig = try! signer.signature(for: payload)
        return "\(prefix).\(b64url(payload)).\(b64url(sig))"
    }

    static func token(features: [String], order: String = "ord_1") -> String {
        let list = features.map { "\"\($0)\"" }.joined(separator: ",")
        return token(#"{"v":1,"features":[\#(list)],"order":"\#(order)","issued":"2026-12-06T18:00:00Z"}"#)
    }

    private var trusted: [Curve25519.Signing.PublicKey] { [Self.testKey.publicKey] }

    private func makeEntitlements(enabled: Bool = true, isDebug: Bool = false) -> Entitlements {
        Entitlements(defaults: defaults, trustedKeys: trusted, enabled: enabled, isDebug: isDebug, now: { [unowned self] in self.now })
    }

    // MARK: - License

    /// The exact string the license Worker's test suite signs with the same
    /// test seed (release/license-worker, the shared fixture). Ed25519 in Node
    /// is deterministic, so the Worker pins this string byte for byte; here
    /// the app must accept it as is, which locks the format across the two.
    static let workerFixture = "CHORUS1.eyJ2IjoxLCJmZWF0dXJlcyI6WyJleHRlbnNpb25zIl0sIm9yZGVyIjoib3JkX2ZpeHR1cmUiLCJpc3N1ZWQiOiIyMDI2LTEyLTA2VDE4OjAwOjAwWiJ9.mlQXR8hQsxEZJ3CIwK4yxoGA3lJZF_p-10574xzJqKH8rfUO6dl5-90QoorlH4ZLP_MVeWNrklVl3JLos8wDCg"

    func testAcceptsTheWorkersFixtureByteForByte() throws {
        let license = try License(token: Self.workerFixture, trustedKeys: [PlusKeys.testPublicKey])
        XCTAssertEqual(license.features, [.extensions])
        XCTAssertEqual(license.order, "ord_fixture")
        XCTAssertEqual(license.issued, ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z"))
        // One changed signature character must break it, so the pass above
        // is the signature's doing.
        let tampered = String(Self.workerFixture.dropLast()) + "A"
        XCTAssertThrowsError(try License(token: tampered, trustedKeys: [PlusKeys.testPublicKey]))
    }

    func testParsesASignedLicense() throws {
        let license = try License(token: Self.token(features: ["extensions"], order: "ord_42"), trustedKeys: trusted)
        XCTAssertEqual(license.features, [.extensions])
        XCTAssertFalse(license.coversAll)
        XCTAssertEqual(license.order, "ord_42")
        XCTAssertEqual(license.issued, ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z"))
        XCTAssertTrue(license.covers(.extensions))
        XCTAssertFalse(license.covers(.macApps))
    }

    func testAllCoversEveryFeature() throws {
        let license = try License(token: Self.token(features: ["all"]), trustedKeys: trusted)
        XCTAssertTrue(license.coversAll)
        for feature in PremiumFeature.allCases { XCTAssertTrue(license.covers(feature), "\(feature)") }
    }

    func testUnknownFeatureIdsAreSkipped() throws {
        let license = try License(token: Self.token(features: ["macApps", "teleport"]), trustedKeys: trusted)
        XCTAssertEqual(license.features, [.macApps])
    }

    func testOnlyUnknownFeaturesIsRefused() {
        XCTAssertThrowsError(try License(token: Self.token(features: ["teleport"]), trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .noFeatures)
        }
    }

    func testRefusesAnotherKeysSignature() {
        let forged = Self.token(#"{"v":1,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#, signer: Self.otherKey)
        XCTAssertThrowsError(try License(token: forged, trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .badSignature)
        }
    }

    func testRefusesAnEditedPayload() {
        let good = Self.token(features: ["extensions"])
        let parts = good.split(separator: ".").map(String.init)
        let edited = Self.b64url(Data(#"{"v":1,"features":["all"],"order":"ord_1","issued":"2026-12-06T18:00:00Z"}"#.utf8))
        XCTAssertThrowsError(try License(token: "\(parts[0]).\(edited).\(parts[2])", trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .badSignature)
        }
    }

    func testRefusesWithNoTrustedKeys() {
        XCTAssertThrowsError(try License(token: Self.token(features: ["all"]), trustedKeys: [])) {
            XCTAssertEqual($0 as? LicenseError, .badSignature)
        }
    }

    func testRefusesAnotherVersion() {
        let v2 = Self.token(#"{"v":2,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#)
        XCTAssertThrowsError(try License(token: v2, trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .unsupportedVersion)
        }
    }

    /// A later format may drop or rename `features`; its version still says
    /// "update Chorus", so the token is kept rather than called not a license.
    func testALaterVersionWithOtherFieldsStillReadsAsALaterVersion() {
        let v2 = Self.token(#"{"v":2,"grants":["all"],"order":"x"}"#)
        XCTAssertThrowsError(try License(token: v2, trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .unsupportedVersion)
        }
        let e = makeEntitlements()
        XCTAssertThrowsError(try e.addLicense(token: v2))
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [v2])
    }

    func testALaterListFormatReadsAsALaterVersion() {
        let v2 = Self.token(#"{"v":2,"refunds":[{"order":"x"}]}"#, prefix: RevocationList.prefix)
        XCTAssertThrowsError(try RevocationList(token: v2, trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .unsupportedVersion)
        }
    }

    func testRefusesMalformedTokens() {
        let good = Self.token(features: ["all"])
        let parts = good.split(separator: ".").map(String.init)
        for bad in ["", "CHORUS1", "CHORUS1..", "CHORUS2.\(parts[1]).\(parts[2])", "CHORUS1.\(parts[1])", "CHORUS1.!!!.\(parts[2])", "\(good).extra"] {
            XCTAssertThrowsError(try License(token: bad, trustedKeys: trusted), bad) {
                XCTAssertEqual($0 as? LicenseError, .malformed, bad)
            }
        }
        let notJSON = Self.token("hello")
        XCTAssertThrowsError(try License(token: notJSON, trustedKeys: trusted)) {
            XCTAssertEqual($0 as? LicenseError, .malformed)
        }
    }

    func testAcceptsSurroundingWhitespace() throws {
        XCTAssertNoThrow(try License(token: "  \(Self.token(features: ["all"]))\n", trustedKeys: trusted))
    }

    func testDebugTrustsTheTestKey() {
        XCTAssertEqual(PlusKeys.testPublicKey.rawRepresentation, Self.testKey.publicKey.rawRepresentation)
        #if DEBUG
        XCTAssertTrue(PlusKeys.trusted.contains { $0.rawRepresentation == Self.testKey.publicKey.rawRepresentation })
        #endif
    }

    // MARK: - Activation URL

    func testReadsTheLicenseFromAnActivationURL() {
        let token = Self.token(features: ["all"])
        let scheme = PlusActivation.scheme
        #if DEBUG
        XCTAssertEqual(scheme, "chorus-debug", "a Debug build never takes the release scheme")
        XCTAssertNil(PlusActivation.licenseToken(from: URL(string: "chorus://activate?license=\(token)")!))
        #endif
        let url = URL(string: "\(scheme)://activate?license=\(token)")!
        XCTAssertEqual(PlusActivation.licenseToken(from: url), token)
        XCTAssertNil(PlusActivation.licenseToken(from: URL(string: "\(scheme)://other?license=\(token)")!))
        XCTAssertNil(PlusActivation.licenseToken(from: URL(string: "https://activate?license=\(token)")!))
        XCTAssertNil(PlusActivation.licenseToken(from: URL(string: "\(scheme)://activate")!))
    }

    // MARK: - Trials

    func testATrialRunsFourteenDaysFromItsStart() {
        let ledger = TrialLedger(defaults: defaults, now: { [unowned self] in self.now })
        XCTAssertEqual(ledger.state(.extensions), .notStarted)
        let start = ledger.start(.extensions)
        XCTAssertEqual(start, now)
        XCTAssertEqual(ledger.state(.extensions), .active(ends: now.addingTimeInterval(14 * 86_400)))
        XCTAssertEqual(ledger.state(.macApps), .notStarted, "each feature has its own trial")

        now = now.addingTimeInterval(14 * 86_400 - 1)
        XCTAssertEqual(ledger.state(.extensions), .active(ends: start.addingTimeInterval(14 * 86_400)))
        now = now.addingTimeInterval(1)
        XCTAssertEqual(ledger.state(.extensions), .ended)
    }

    func testStartingATrialAgainKeepsTheFirstDate() {
        let ledger = TrialLedger(defaults: defaults, now: { [unowned self] in self.now })
        let first = ledger.start(.customJavaScript)
        now = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(ledger.start(.customJavaScript), first)
        now = now.addingTimeInterval(20 * 86_400)
        XCTAssertEqual(ledger.start(.customJavaScript), first, "an ended trial does not restart")
        XCTAssertEqual(ledger.state(.customJavaScript), .ended)
    }

    func testTrialsSurviveANewLedger() {
        _ = TrialLedger(defaults: defaults, now: { [unowned self] in self.now }).start(.everySpace)
        let again = TrialLedger(defaults: defaults, now: { [unowned self] in self.now })
        XCTAssertEqual(again.startDate(.everySpace), now)
    }

    func testDaysLeftRoundsUp() {
        XCTAssertEqual(TrialLedger.daysLeft(until: now.addingTimeInterval(14 * 86_400), now: now), 14)
        XCTAssertEqual(TrialLedger.daysLeft(until: now.addingTimeInterval(86_400 + 1), now: now), 2)
        XCTAssertEqual(TrialLedger.daysLeft(until: now.addingTimeInterval(60), now: now), 1)
        XCTAssertEqual(TrialLedger.daysLeft(until: now.addingTimeInterval(-60), now: now), 0)
    }

    // MARK: - Founders

    func testAnInstallThatRanBeforeIsAFounder() {
        defaults.set("1.5.38", forKey: "chorus.lastRunAppVersion")
        XCTAssertEqual(Entitlements.resolveFounder(defaults: defaults, enabled: true), true)
        // The mark outlives the version key, which launch overwrites next.
        defaults.removeObject(forKey: "chorus.lastRunAppVersion")
        XCTAssertEqual(Entitlements.resolveFounder(defaults: defaults, enabled: true), true)
    }

    func testAFreshInstallIsNotAFounderEvenAfterItsFirstLaunch() {
        XCTAssertEqual(Entitlements.resolveFounder(defaults: defaults, enabled: true), false)
        defaults.set("1.6.0", forKey: "chorus.lastRunAppVersion")
        XCTAssertEqual(Entitlements.resolveFounder(defaults: defaults, enabled: true), false)
    }

    func testNothingIsDecidedWhilePlusIsOff() {
        // A build with Plus switched off must not mark anyone: everyone who
        // installs before Plus goes live is a founder.
        XCTAssertNil(Entitlements.resolveFounder(defaults: defaults, enabled: false))
        defaults.set("1.5.39", forKey: "chorus.lastRunAppVersion")
        XCTAssertEqual(Entitlements.resolveFounder(defaults: defaults, enabled: true), true)
    }

    // MARK: - Entitlements

    func testOffMeansEverythingIsOpen() {
        let e = makeEntitlements(enabled: false)
        for feature in PremiumFeature.allCases {
            XCTAssertEqual(e.access(feature), .plusOff)
            XCTAssertTrue(e.isEntitled(feature))
        }
    }

    func testAFreshInstallIsLockedWithATrialOnOffer() {
        let e = makeEntitlements()
        XCTAssertEqual(e.access(.extensions), .locked(trialAvailable: true))
        XCTAssertFalse(e.isEntitled(.extensions))
    }

    func testAFounderHasEverything() {
        defaults.set("1.5.30", forKey: "chorus.lastRunAppVersion")
        _ = Entitlements.resolveFounder(defaults: defaults, enabled: true)
        let e = makeEntitlements()
        for feature in PremiumFeature.allCases { XCTAssertEqual(e.access(feature), .founder) }
    }

    func testALicenseWinsOverFounderAndTrial() throws {
        defaults.set("1.5.30", forKey: "chorus.lastRunAppVersion")
        _ = Entitlements.resolveFounder(defaults: defaults, enabled: true)
        let e = makeEntitlements()
        let license = try e.addLicense(token: Self.token(features: ["macApps"]))
        XCTAssertEqual(e.access(.macApps), .licensed(license))
        XCTAssertEqual(e.access(.extensions), .founder)
    }

    func testAStartedTrialGrantsUntilItEnds() {
        let e = makeEntitlements()
        e.startTrial(.everySpace)
        XCTAssertEqual(e.access(.everySpace), .trial(ends: now.addingTimeInterval(14 * 86_400)))
        XCTAssertTrue(e.isEntitled(.everySpace))
        XCTAssertEqual(e.access(.macApps), .locked(trialAvailable: true))
        now = now.addingTimeInterval(15 * 86_400)
        XCTAssertEqual(e.access(.everySpace), .locked(trialAvailable: false))
        XCTAssertFalse(e.isEntitled(.everySpace))
    }

    func testLicensesPersistAndDeduplicate() throws {
        let token = Self.token(features: ["extensions"])
        let e = makeEntitlements()
        _ = try e.addLicense(token: token)
        _ = try e.addLicense(token: " \(token) ")
        XCTAssertEqual(e.licenses.count, 1)
        let reopened = makeEntitlements()
        XCTAssertEqual(reopened.licenses.map(\.order), ["ord_1"])
        XCTAssertTrue(reopened.isEntitled(.extensions))
    }

    func testARefusedTokenStoresNothing() {
        let e = makeEntitlements()
        let forged = Self.token(#"{"v":1,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#, signer: Self.otherKey)
        XCTAssertThrowsError(try e.addLicense(token: forged))
        XCTAssertTrue(e.licenses.isEmpty)
        XCTAssertNil(defaults.object(forKey: Entitlements.licensesKey))
    }

    func testAStoredTokenThatNoLongerVerifiesIsIgnored() {
        // A token signed by a key this build does not trust (a sandbox license
        // in a Release build) is kept on disk but grants nothing.
        defaults.set([Self.token(#"{"v":1,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#, signer: Self.otherKey)], forKey: Entitlements.licensesKey)
        let e = makeEntitlements()
        XCTAssertTrue(e.licenses.isEmpty)
        XCTAssertEqual(e.access(.extensions), .locked(trialAvailable: true))
    }

    func testRemovingALicense() throws {
        let e = makeEntitlements()
        let license = try e.addLicense(token: Self.token(features: ["all"]))
        e.removeLicense(license)
        XCTAssertTrue(e.licenses.isEmpty)
        XCTAssertEqual(makeEntitlements().licenses, [])
    }

    func testDebugOverridesOnlyApplyToDebugBuilds() {
        defaults.set("1.5.30", forKey: "chorus.lastRunAppVersion")
        _ = Entitlements.resolveFounder(defaults: defaults, enabled: true)

        let debug = makeEntitlements(isDebug: true)
        debug.debugOverride = .simulateNewInstall
        XCTAssertEqual(debug.access(.extensions), .locked(trialAvailable: true), "the founder mark is ignored")
        debug.debugOverride = .unlockAll
        XCTAssertEqual(makeEntitlements(isDebug: true).access(.extensions), .founder, "a founder never reaches the override")

        let release = makeEntitlements(isDebug: false)
        release.debugOverride = .simulateNewInstall
        XCTAssertEqual(release.access(.extensions), .founder)
    }

    func testUnlockAllIsTheLastResortInDebug() {
        let e = makeEntitlements(isDebug: true)
        e.debugOverride = .unlockAll
        XCTAssertEqual(e.access(.macApps), .debugOverride)
        let release = makeEntitlements(isDebug: false)
        XCTAssertEqual(release.access(.macApps), .locked(trialAvailable: true))
    }

    func testIsEnabledFollowsTheDebugSwitchOnlyInDebug() {
        XCTAssertEqual(PlusConfig.isEnabled(defaults: defaults, isDebug: true), PlusConfig.shipsEnabled)
        defaults.set(true, forKey: PlusConfig.debugEnableKey)
        XCTAssertTrue(PlusConfig.isEnabled(defaults: defaults, isDebug: true))
        XCTAssertEqual(PlusConfig.isEnabled(defaults: defaults, isDebug: false), PlusConfig.shipsEnabled)
    }

    // MARK: - Review follow-ups

    func testOlderInstallsWithoutTheVersionKeyAreFoundersToo() {
        // Builds before 1.5.3 never wrote chorus.lastRunAppVersion. AppKit's
        // window autosave and Sparkle's first-launch flag date from 1.0, and
        // both are written after AppState is built, so a fresh install has
        // neither when the check runs.
        for (key, value) in [("NSWindow Frame main", "100 100 800 600 0 0 1920 1080 " as Any), ("SUHasLaunchedBefore", true as Any)] {
            let name = "PlusTests-founder-\(UUID().uuidString)"
            let other = UserDefaults(suiteName: name)!
            other.set(value, forKey: key)
            XCTAssertEqual(Entitlements.resolveFounder(defaults: other, enabled: true), true, key)
            other.removePersistentDomain(forName: name)
        }
    }

    func testTheSamePurchaseSignedAgainReplacesTheOldLicense() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(#"{"v":1,"features":["extensions"],"order":"ord_7","issued":"2026-12-06T18:00:00Z"}"#))
        let again = try e.addLicense(token: Self.token(#"{"v":1,"features":["extensions"],"order":"ord_7","issued":"2026-12-09T09:00:00Z"}"#))
        XCTAssertEqual(e.licenses, [again], "a restore of the same order does not add a second row")
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [again.token])
        _ = try e.addLicense(token: Self.token(#"{"v":1,"features":["macApps"],"order":"ord_8","issued":"2026-12-06T18:00:00Z"}"#))
        XCTAssertEqual(e.licenses.count, 2)
    }

    func testTokensThisBuildCannotVerifyAreKeptOnChange() throws {
        let foreign = Self.token(#"{"v":1,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#, signer: Self.otherKey)
        defaults.set([foreign], forKey: Entitlements.licensesKey)
        let e = makeEntitlements()
        let mine = try e.addLicense(token: Self.token(features: ["extensions"]))
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [foreign, mine.token])
        e.removeLicense(mine)
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [foreign])
    }

    func testASignedLicenseForALaterVersionIsKeptForLater() {
        let later = Self.token(#"{"v":2,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#)
        let e = makeEntitlements()
        XCTAssertThrowsError(try e.addLicense(token: later))
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [later], "an update can read it without the buyer finding it again")
        let unknownFeature = Self.token(features: ["teleport"])
        XCTAssertThrowsError(try e.addLicense(token: unknownFeature))
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey), [later, unknownFeature])
        let forged = Self.token(#"{"v":1,"features":["all"],"order":"x","issued":"2026-12-06T18:00:00Z"}"#, signer: Self.otherKey)
        XCTAssertThrowsError(try e.addLicense(token: forged))
        XCTAssertEqual(defaults.stringArray(forKey: Entitlements.licensesKey)?.count, 2, "an unsigned token is never kept")
    }

    func testALicenseWithNoOrderStillWorks() throws {
        let license = try License(token: Self.token(#"{"v":1,"features":["all"]}"#), trustedKeys: trusted)
        XCTAssertNil(license.order)
        XCTAssertNil(license.issued)
    }

    func testALicenseBrokenAcrossLinesStillReads() throws {
        let token = Self.token(features: ["all"])
        let mid = token.index(token.startIndex, offsetBy: 30)
        let wrapped = String(token[..<mid]) + "\n  " + String(token[mid...])
        XCTAssertEqual(try License(token: wrapped, trustedKeys: trusted).token, token)
    }

    func testAnEndedTrialStaysEndedWhenTheClockGoesBack() {
        let ledger = TrialLedger(defaults: defaults, now: { [unowned self] in self.now })
        let start = now
        ledger.start(.macApps)
        now = start.addingTimeInterval(20 * 86_400)
        XCTAssertEqual(ledger.state(.macApps), .ended)
        now = start.addingTimeInterval(86_400)
        XCTAssertEqual(ledger.state(.macApps), .ended)
    }

    /// Started with the clock a year ahead, then the clock put right: the
    /// trial runs 14 days from the first time Chorus sees the right time, not
    /// a year and 14 days, so the gate agrees with "14 days left" in Settings.
    func testATrialStartedWithTheClockAheadRunsFourteenDaysOnceTheClockIsRight() {
        let ledger = TrialLedger(defaults: defaults, now: { [unowned self] in self.now })
        let real = now
        now = real.addingTimeInterval(365 * 86_400)
        ledger.start(.extensions)
        now = real
        XCTAssertEqual(ledger.state(.extensions), .active(ends: real.addingTimeInterval(14 * 86_400)))
        XCTAssertEqual(ledger.startDate(.extensions), real, "the start is moved back, so a new ledger agrees")
        now = real.addingTimeInterval(14 * 86_400)
        XCTAssertEqual(ledger.state(.extensions), .ended)
    }

    func testDaysLeftNeverShowsMoreThanATrial() {
        XCTAssertEqual(TrialLedger.daysLeft(until: now.addingTimeInterval(400 * 86_400), now: now), 14)
    }

    func testReleaseTrustsOnlyProductionKeysAndThoseParse() {
        XCTAssertFalse(PlusKeys.trusted(isDebug: false).contains { $0.rawRepresentation == PlusKeys.testPublicKey.rawRepresentation })
        XCTAssertTrue(PlusKeys.trusted(isDebug: true).contains { $0.rawRepresentation == PlusKeys.testPublicKey.rawRepresentation })
        XCTAssertEqual(PlusKeys.trusted(isDebug: false).count, PlusKeys.productionPublicKeys.count, "every production key string parses")
        XCTAssertEqual(PlusKeys.trusted(isDebug: true).count, PlusKeys.sandboxPublicKeys.count + 1, "every sandbox key string parses")
        if PlusConfig.shipsEnabled {
            XCTAssertFalse(PlusKeys.productionPublicKeys.isEmpty, "Plus cannot ship on with no key to check licenses against")
        }
    }

    /// The public half of the pair whose seed is the sandbox Worker's
    /// LICENSE_SIGNING_KEY (licenses-sandbox.nicojan.com, deployed 2026-12-06).
    static let deployedSandboxVerifier = "E1Qs67OG6oT+ehbipCKwFeUBd3Lx5U4RRdmPQJDqLgw="

    func testDebugTrustsTheDeployedSandboxKeyAndReleaseDoesNot() throws {
        let raw = try XCTUnwrap(Data(base64Encoded: Self.deployedSandboxVerifier))
        XCTAssertTrue(PlusKeys.trusted(isDebug: true).contains { $0.rawRepresentation == raw })
        XCTAssertFalse(PlusKeys.trusted(isDebug: false).contains { $0.rawRepresentation == raw })
    }

    /// The public half of the pair whose seed is the production Worker's
    /// LICENSE_SIGNING_KEY (licenses.nicojan.com, deployed 2026-12-08).
    static let deployedProductionVerifier = "882IIg0S+pUIAWNPuXf8UafWtxwHYoVCoHXiYcpFatw="

    func testReleaseTrustsTheDeployedProductionKeyAndDebugDoesNot() throws {
        let raw = try XCTUnwrap(Data(base64Encoded: Self.deployedProductionVerifier))
        XCTAssertTrue(PlusKeys.trusted(isDebug: false).contains { $0.rawRepresentation == raw })
        XCTAssertFalse(PlusKeys.trusted(isDebug: true).contains { $0.rawRepresentation == raw })
    }

    // MARK: - The gate

    func testOffRunsTheActionAtOnceAndShowsNothing() {
        let gate = PlusGate(entitlements: makeEntitlements(enabled: false))
        var ran = 0
        gate.withPlus(.everySpace) { ran += 1 }
        XCTAssertEqual(ran, 1, "with Plus off a gate behaves as it did before Plus")
        XCTAssertNil(gate.request)
    }

    func testAnOpenFeatureRunsTheActionAtOnce() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(features: ["macApps"]))
        let gate = PlusGate(entitlements: e)
        var ran = 0
        gate.withPlus(.macApps, in: .addService) { ran += 1 }
        XCTAssertEqual(ran, 1)
        XCTAssertNil(gate.request)
    }

    func testAClosedFeatureAsksAndHoldsTheAction() {
        let gate = PlusGate(entitlements: makeEntitlements())
        var ran = 0
        gate.withPlus(.extensions, in: .settings) { ran += 1 }
        XCTAssertEqual(ran, 0)
        XCTAssertEqual(gate.request?.feature, .extensions)
        XCTAssertEqual(gate.request?.window, .settings)
    }

    func testNotNowDropsTheAction() {
        let gate = PlusGate(entitlements: makeEntitlements())
        var ran = 0
        gate.withPlus(.extensions) { ran += 1 }
        gate.finish()
        XCTAssertNil(gate.request)
        gate.sheetDidDismiss()
        XCTAssertEqual(ran, 0, "closing without a trial or a license does nothing")
    }

    func testATrialRunsTheActionOnlyAfterTheSheetHasGone() {
        let e = makeEntitlements()
        let gate = PlusGate(entitlements: e)
        var opened: [PremiumFeature] = []
        gate.onFeatureOpened = { opened.append($0) }
        var ran = 0
        gate.withPlus(.everySpace) { ran += 1 }
        gate.startTrial(.everySpace)
        XCTAssertNil(gate.request, "the sheet closes")
        XCTAssertEqual(ran, 0, "not while it is still closing")
        XCTAssertEqual(opened, [.everySpace])
        gate.sheetDidDismiss()
        XCTAssertEqual(ran, 1)
        gate.sheetDidDismiss()
        XCTAssertEqual(ran, 1, "once")
    }

    func testALicenseThenContinueRunsTheAction() throws {
        let e = makeEntitlements()
        let gate = PlusGate(entitlements: e)
        var ran = 0
        gate.withPlus(.customJavaScript) { ran += 1 }
        _ = try e.addLicense(token: Self.token(features: ["all"]))
        gate.finish()
        gate.sheetDidDismiss()
        XCTAssertEqual(ran, 1)
    }

    func testANewRequestReplacesTheHeldAction() {
        let gate = PlusGate(entitlements: makeEntitlements())
        var first = 0, second = 0
        gate.withPlus(.extensions) { first += 1 }
        gate.withPlus(.macApps) { second += 1 }
        gate.startTrial(.macApps)
        gate.sheetDidDismiss()
        XCTAssertEqual(first, 0)
        XCTAssertEqual(second, 1)
    }

    func testClearingForgetsEverything() {
        let gate = PlusGate(entitlements: makeEntitlements())
        var ran = 0
        gate.withPlus(.extensions) { ran += 1 }
        gate.startTrial(.extensions)
        gate.clear()
        gate.sheetDidDismiss()
        XCTAssertEqual(ran, 0)
        XCTAssertNil(gate.request)
    }
}

// MARK: - Refunded orders

extension PlusTests {
    /// The list the license Worker's test suite signs with the shared test
    /// seed (release/license-worker/test/token.test.mjs, REVOKED_FIXTURE).
    static let revocationFixture = "CHORUSREVOKED1.eyJ2IjoxLCJraW5kIjoicmV2b2tlZCIsIm9yZGVycyI6WyJvcmRfZml4dHVyZSJdLCJpc3N1ZWQiOiIyMDI2LTEyLTA2VDE4OjAwOjAwWiJ9.XGqZb8sCAakaBaWxiQ5aX8MVh0lSSXzkMOUJdy8cnNiRjDNA4AUk36JaX1bceQ6lT_wPtk8nayz4bDZLOwNuAg"

    static func revocations(_ orders: [String], issued: String = "2026-12-07T18:00:00Z", signer: Curve25519.Signing.PrivateKey = testKey) -> String {
        let list = orders.map { "\"\($0)\"" }.joined(separator: ",")
        return token(#"{"v":1,"kind":"revoked","orders":[\#(list)],"issued":"\#(issued)"}"#, signer: signer, prefix: RevocationList.prefix)
    }

    func testAcceptsTheWorkersRevocationFixture() throws {
        let list = try RevocationList(token: Self.revocationFixture, trustedKeys: [PlusKeys.testPublicKey])
        XCTAssertEqual(list.orders, ["ord_fixture"])
        XCTAssertEqual(list.issued, ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z"))
    }

    func testAListIsNeverALicenseAndALicenseIsNeverAList() {
        XCTAssertThrowsError(try License(token: Self.revocationFixture, trustedKeys: [PlusKeys.testPublicKey]))
        XCTAssertThrowsError(try RevocationList(token: Self.workerFixture, trustedKeys: [PlusKeys.testPublicKey]))
        // The right prefix on a license's payload and signature still fails: no "kind".
        let parts = Self.workerFixture.split(separator: ".")
        let relabelled = "\(RevocationList.prefix).\(parts[1]).\(parts[2])"
        XCTAssertThrowsError(try RevocationList(token: relabelled, trustedKeys: [PlusKeys.testPublicKey]))
    }

    func testAListFromAnotherKeyIsRefused() {
        let e = makeEntitlements()
        XCTAssertThrowsError(try e.applyRevocations(token: Self.revocations(["ord_1"], signer: Self.otherKey)))
        XCTAssertNil(defaults.object(forKey: Entitlements.revokedKey))
    }

    func testARefundedLicenseStopsGrantingButStaysListed() throws {
        let e = makeEntitlements()
        let license = try e.addLicense(token: Self.token(features: ["extensions"], order: "ord_1"))
        _ = try e.addLicense(token: Self.token(features: ["macApps"], order: "ord_2"))
        XCTAssertTrue(try e.applyRevocations(token: Self.revocations(["ORD_1"])))
        XCTAssertEqual(e.access(.extensions), .locked(trialAvailable: true))
        XCTAssertTrue(e.isEntitled(.macApps))
        XCTAssertTrue(e.isRevoked(license))
        XCTAssertEqual(e.licenses.count, 2, "Settings still shows it, marked refunded")
        let reopened = makeEntitlements()
        XCTAssertFalse(reopened.isEntitled(.extensions))
        XCTAssertTrue(reopened.isEntitled(.macApps))
    }

    func testAnOlderListNeverReplacesANewerOne() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(features: ["extensions"], order: "ord_1"))
        XCTAssertTrue(try e.applyRevocations(token: Self.revocations([], issued: "2026-12-08T00:00:00Z")))
        XCTAssertFalse(try e.applyRevocations(token: Self.revocations(["ord_1"], issued: "2026-12-07T00:00:00Z")))
        XCTAssertTrue(e.isEntitled(.extensions))
    }

    func testANewerListCanLiftARevocation() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(features: ["extensions"], order: "ord_1"))
        try e.applyRevocations(token: Self.revocations(["ord_1"], issued: "2026-12-07T00:00:00Z"))
        XCTAssertFalse(e.isEntitled(.extensions))
        try e.applyRevocations(token: Self.revocations([], issued: "2026-12-08T00:00:00Z"))
        XCTAssertTrue(e.isEntitled(.extensions))
    }

    /// A newer list that lifts a revocation must say so, so AppState can start
    /// the extensions launch held back rather than wait for a restart.
    func testTakingANewerListSaysAccessChanged() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(features: ["extensions"], order: "ord_1"))
        try e.applyRevocations(token: Self.revocations(["ord_1"], issued: "2026-12-07T00:00:00Z"))
        var calls = 0
        e.onAccessChanged = { calls += 1 }
        try e.applyRevocations(token: Self.revocations([], issued: "2026-12-08T00:00:00Z"))
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(try e.applyRevocations(token: Self.revocations(["ord_1"], issued: "2026-12-07T00:00:00Z")))
        XCTAssertEqual(calls, 1, "a list it turned down changes nothing")
    }

    func testChangingTheDebugOverrideSaysAccessChanged() {
        let e = makeEntitlements(isDebug: true)
        var calls = 0
        e.onAccessChanged = { calls += 1 }
        e.debugOverride = .unlockAll
        XCTAssertEqual(calls, 1)
    }

    func testAddingARefundedLicenseIsRefused() throws {
        let e = makeEntitlements()
        try e.applyRevocations(token: Self.revocations(["ord_1"]))
        XCTAssertThrowsError(try e.addLicense(token: Self.token(features: ["all"], order: "ord_1"))) { error in
            XCTAssertEqual(error as? LicenseError, .refunded)
        }
        XCTAssertTrue(e.licenses.isEmpty)
        XCTAssertNil(defaults.object(forKey: Entitlements.licensesKey))
    }

    func testALicenseWithNoOrderIsNeverRevoked() throws {
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(#"{"v":1,"features":["extensions"],"issued":"2026-12-06T18:00:00Z"}"#))
        try e.applyRevocations(token: Self.revocations([""]))
        XCTAssertTrue(e.isEntitled(.extensions))
    }

    func testTheListIsAskedForOnlyWithALicenseAndAtMostDaily() throws {
        XCTAssertFalse(makeEntitlements(enabled: false).revocationCheckDue)
        let e = makeEntitlements()
        XCTAssertFalse(e.revocationCheckDue, "a Mac with no license never asks")
        _ = try e.addLicense(token: Self.token(features: ["extensions"]))
        XCTAssertTrue(e.revocationCheckDue)
        e.markRevocationsChecked()
        now = now.addingTimeInterval(23 * 3600)
        XCTAssertFalse(e.revocationCheckDue)
        now = now.addingTimeInterval(2 * 3600)
        XCTAssertTrue(e.revocationCheckDue)
        e.markRevocationsChecked()
        now = now.addingTimeInterval(-3 * 86_400)
        XCTAssertTrue(e.revocationCheckDue, "a clock set back does not stop the check")
    }

    func testReadsTheListFromTheServersReply() {
        XCTAssertEqual(RevocationList.token(fromReply: Data(#"{"list":"CHORUSREVOKED1.a.b"}"#.utf8)), "CHORUSREVOKED1.a.b")
        XCTAssertNil(RevocationList.token(fromReply: Data(#"{"error":"x"}"#.utf8)))
        XCTAssertNil(RevocationList.token(fromReply: Data("not json".utf8)))
    }

    // MARK: - Test runs and held extensions

    func testATestRunNeverFetchesTheListOfRefundedOrders() {
        // App-hosted tests build an AppState from the Debug defaults, which can
        // hold Plus and a license: the hourly check must stay off there.
        XCTAssertFalse(AppState.checksPlusRevocations())
        XCTAssertFalse(AppState.checksPlusRevocations(environment: ["XCTestConfigurationFilePath": "/x"]))
        XCTAssertTrue(AppState.checksPlusRevocations(environment: [:]))
    }

    func testAHeldExtensionSaysItIsNotRunning() {
        XCTAssertEqual(ExtensionRowText.status(failure: nil, isEnabled: true, isHeld: true, details: "Safari extension"), "Not running without Chorus Plus")
        XCTAssertEqual(ExtensionRowText.status(failure: nil, isEnabled: true, isHeld: false, details: "Safari extension"), "Safari extension")
        XCTAssertEqual(ExtensionRowText.status(failure: nil, isEnabled: false, isHeld: true, details: "Safari extension"), "Off")
        XCTAssertEqual(ExtensionRowText.status(failure: "Broke", isEnabled: true, isHeld: true, details: "Safari extension"), "Broke")
    }

    func testAHeldExtensionsSwitchReadsAsHeldToVoiceOver() {
        XCTAssertEqual(ExtensionRowText.switchValue(isEnabled: true, isHeld: true), "On, not running without Chorus Plus")
        XCTAssertEqual(ExtensionRowText.switchValue(isEnabled: true, isHeld: false), "On")
        XCTAssertEqual(ExtensionRowText.switchValue(isEnabled: false, isHeld: true), "Off")
    }

    func testANewLicenseMakesTheNextListCheckDue() throws {
        // A token saved before its refund, pasted in after the last fetch,
        // must not work for the rest of the day.
        let e = makeEntitlements()
        _ = try e.addLicense(token: Self.token(features: ["extensions"], order: "ord_1"))
        e.markRevocationsChecked()
        XCTAssertFalse(e.revocationCheckDue)
        _ = try e.addLicense(token: Self.token(features: ["customJavaScript"], order: "ord_2"))
        XCTAssertTrue(e.revocationCheckDue)
    }

    func testAStoredListThatNoLongerVerifiesMakesTheCheckDue() throws {
        let first = makeEntitlements()
        _ = try first.addLicense(token: Self.token(features: ["extensions"]))
        first.markRevocationsChecked()
        defaults.set(Self.revocations(["ord_1"], signer: Self.otherKey), forKey: Entitlements.revokedKey)
        XCTAssertTrue(makeEntitlements().revocationCheckDue)
    }

    func testPlusNeverShipsWithoutAProductionKey() {
        XCTAssertTrue(!PlusConfig.shipsEnabled || !PlusKeys.productionPublicKeys.isEmpty,
                      "Release builds trust only productionPublicKeys: with none, every license fails")
    }
}
