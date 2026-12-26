import CryptoKit
import Foundation
import Observation

/// Whether Chorus Plus is switched on in this build.
enum PlusConfig {
    /// Off until the license Worker and the Polar store are live. While off,
    /// every feature is open and nobody is marked founder or not.
    static let shipsEnabled = false
    /// Debug builds can switch Plus on to test it: `defaults write
    /// com.nicojan.Chorus.debug chorus.plus.debugEnabled -bool YES`, then relaunch.
    static let debugEnableKey = "chorus.plus.debugEnabled"

    static func isEnabled(defaults: UserDefaults, isDebug: Bool) -> Bool {
        if isDebug, defaults.bool(forKey: debugEnableKey) { return true }
        return shipsEnabled
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

/// Why a feature is open or not, in the order Entitlements checks them.
enum PlusAccess: Equatable {
    /// Plus is switched off in this build: everything is open.
    case plusOff
    case licensed(License)
    /// Installed before Plus existed: everything is open, for good.
    case founder
    case trial(ends: Date)
    /// Debug builds only: the "unlock everything" override.
    case debugOverride
    /// Closed. `trialAvailable` is false once the feature's trial has ended.
    case locked(trialAvailable: Bool)

    var isOpen: Bool {
        if case .locked = self { return false }
        return true
    }
}

/// Debug-only switches for testing Plus on a Mac that is already a founder.
enum PlusDebugOverride: String, CaseIterable, Identifiable {
    case none
    /// Ignore the founder mark, as on a fresh install.
    case simulateNewInstall
    /// Open every feature, after license, founder and trial have had their say.
    case unlockAll

    var id: String { rawValue }
}

/// Decides which Plus features are open: a license first, then the founder
/// mark, then a running trial, then (Debug only) an override. Licenses, trial
/// dates and the founder mark live in UserDefaults; nothing goes in SwiftData.
@MainActor
@Observable
final class Entitlements {
    static let licensesKey = "chorus.plus.licenses"
    static let founderKey = "chorus.plus.founder"
    static let debugOverrideKey = "chorus.plus.debugOverride"
    /// The newest signed list of refunded orders, and when Chorus last fetched one.
    static let revokedKey = "chorus.plus.revoked"
    static let revokedCheckedKey = "chorus.plus.revokedCheckedAt"
    /// How often a Mac that holds a license fetches the list.
    static let revocationCheckInterval: TimeInterval = 86_400
    /// Written by every launch since 1.5.3 (`AppState.recordLaunchVersionAndCheckUpdate`).
    static let lastRunVersionKey = "chorus.lastRunAppVersion"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trustedKeys: [Curve25519.Signing.PublicKey]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let ledger: TrialLedger
    let enabled: Bool
    let isDebug: Bool

    /// Every license that verifies, refunded ones included, so Settings can
    /// show them. `access` skips those `isRevoked` names.
    private(set) var licenses: [License]
    private(set) var revocations: RevocationList?
    private(set) var isFounder: Bool
    /// Bumped when a trial starts, so views that read `access` redraw.
    private var trialRevision = 0

    var debugOverride: PlusDebugOverride {
        didSet {
            defaults.set(debugOverride.rawValue, forKey: Self.debugOverrideKey)
            onAccessChanged?()
        }
    }

    /// Called when a feature may have opened without a license or trial being
    /// added: a newer list lifted a refund, or the Debug override changed.
    /// AppState starts what launch held back.
    @ObservationIgnored var onAccessChanged: (() -> Void)?

    init(
        defaults: UserDefaults = .standard,
        trustedKeys: [Curve25519.Signing.PublicKey] = PlusKeys.trusted,
        enabled: Bool,
        isDebug: Bool = PlusConfig.isDebugBuild,
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.trustedKeys = trustedKeys
        self.enabled = enabled
        self.isDebug = isDebug
        self.now = now
        self.ledger = TrialLedger(defaults: defaults, now: now)
        let stored = defaults.stringArray(forKey: Self.licensesKey) ?? []
        self.licenses = stored.compactMap { try? License(token: $0, trustedKeys: trustedKeys) }
        let storedList = defaults.string(forKey: Self.revokedKey)
        let heldList = storedList.flatMap { try? RevocationList(token: $0, trustedKeys: trustedKeys) }
        self.revocations = heldList
        // A held list that no longer verifies (its key left this build) is
        // gone, so fetch a new one rather than wait out the day.
        if storedList != nil, heldList == nil { defaults.removeObject(forKey: Self.revokedCheckedKey) }
        self.isFounder = defaults.object(forKey: Self.founderKey) as? Bool ?? false
        self.debugOverride = PlusDebugOverride(rawValue: defaults.string(forKey: Self.debugOverrideKey) ?? "") ?? .none
    }

    /// Settles, once, whether this Mac ran Chorus before Plus: a stored
    /// `chorus.lastRunAppVersion` means it did. Must run before launch
    /// overwrites that key. Returns nil, and decides nothing, while Plus is
    /// off, so every install from before the switch counts as a founder.
    @discardableResult
    static func resolveFounder(defaults: UserDefaults, enabled: Bool) -> Bool? {
        if let settled = defaults.object(forKey: founderKey) as? Bool { return settled }
        guard enabled else { return nil }
        let founder = earlierLaunchKeys.contains { defaults.object(forKey: $0) != nil }
        defaults.set(founder, forKey: founderKey)
        return founder
    }

    /// Keys an earlier launch leaves behind. `chorus.lastRunAppVersion` dates
    /// from 1.5.3; AppKit's autosave of the main window's frame and Sparkle's
    /// first-launch flag date from 1.0. All three are written after AppState
    /// is built, so a fresh install has none of them when this runs.
    static let earlierLaunchKeys = [lastRunVersionKey, "NSWindow Frame main", "SUHasLaunchedBefore"]

    func access(_ feature: PremiumFeature) -> PlusAccess {
        _ = trialRevision
        guard enabled else { return .plusOff }
        if let license = licenses.first(where: { $0.covers(feature) && !isRevoked($0) }) { return .licensed(license) }
        let ignoreFounder = isDebug && debugOverride == .simulateNewInstall
        if isFounder, !ignoreFounder { return .founder }
        switch ledger.state(feature) {
        case .active(let ends): return .trial(ends: ends)
        case .notStarted:
            return isDebug && debugOverride == .unlockAll ? .debugOverride : .locked(trialAvailable: true)
        case .ended:
            return isDebug && debugOverride == .unlockAll ? .debugOverride : .locked(trialAvailable: false)
        }
    }

    func isEntitled(_ feature: PremiumFeature) -> Bool {
        access(feature).isOpen
    }

    func startTrial(_ feature: PremiumFeature) {
        ledger.start(feature)
        trialRevision += 1
    }

    func trialStart(_ feature: PremiumFeature) -> Date? {
        ledger.startDate(feature)
    }

    /// Checks the token and stores it. Throws `LicenseError` and stores
    /// nothing when the token does not verify.
    /// A token that is signed but that this build cannot use (a newer format,
    /// or only features it lacks) is kept too, for a later version to read.
    @discardableResult
    func addLicense(token: String) throws -> License {
        let license: License
        do {
            license = try License(token: token, trustedKeys: trustedKeys)
            if isRevoked(license) { throw LicenseError.refunded }
        } catch let error as LicenseError where error == .unsupportedVersion || error == .noFeatures {
            keepForLater(String(token.filter { !$0.isWhitespace }))
            throw error
        }
        if let existing = licenses.first(where: { $0.token == license.token }) { return existing }
        // The Worker signs a purchase again on every restore, with a new
        // issue date: one order keeps one row.
        let replaced = licenses.filter { !($0.order != nil && $0.order == license.order && $0.coversAll == license.coversAll && $0.features == license.features) }
        licenses = replaced + [license]
        persistLicenses()
        // The token may have been saved before a refund the held list
        // predates: check again within the hour, not in a day.
        if license.order != nil { defaults.removeObject(forKey: Self.revokedCheckedKey) }
        return license
    }

    /// True when the license's order was refunded in full.
    func isRevoked(_ license: License) -> Bool {
        revocations?.revokes(license) ?? false
    }

    /// Takes a signed list of refunded orders unless the one already held is
    /// newer, so an old copy cannot bring a refunded license back, nor a newer
    /// list be undone. Returns whether it took the list. Throws `LicenseError`
    /// when the list does not verify.
    @discardableResult
    func applyRevocations(token: String) throws -> Bool {
        let list = try RevocationList(token: token, trustedKeys: trustedKeys)
        if let held = revocations, held.issued > list.issued { return false }
        revocations = list
        defaults.set(list.token, forKey: Self.revokedKey)
        onAccessChanged?()
        return true
    }

    /// Whether to fetch the list now: Plus is on, this Mac holds a license,
    /// and the last fetch was a day ago or more (or in the future, after the
    /// clock was set back). A Mac with no license never asks.
    var revocationCheckDue: Bool {
        guard enabled, !licenses.isEmpty else { return false }
        guard let last = defaults.object(forKey: Self.revokedCheckedKey) as? Date else { return true }
        let elapsed = now().timeIntervalSince(last)
        return elapsed < 0 || elapsed >= Self.revocationCheckInterval
    }

    func markRevocationsChecked() {
        defaults.set(now(), forKey: Self.revokedCheckedKey)
    }

    private func keepForLater(_ token: String) {
        let stored = defaults.stringArray(forKey: Self.licensesKey) ?? []
        guard !stored.contains(token) else { return }
        defaults.set(stored + [token], forKey: Self.licensesKey)
    }

    func removeLicense(_ license: License) {
        licenses = licenses.filter { $0.token != license.token }
        persistLicenses()
    }

    private func persistLicenses() {
        // Keep stored tokens this build cannot verify (a sandbox license on a
        // Release build): another build may still trust them.
        let unverified = (defaults.stringArray(forKey: Self.licensesKey) ?? []).filter { token in
            (try? License(token: token, trustedKeys: trustedKeys)) == nil
        }
        defaults.set(unverified + licenses.map(\.token), forKey: Self.licensesKey)
    }
}
