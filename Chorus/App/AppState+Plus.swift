import AppKit
import ChorusEngine
import OSLog
import Foundation

/// A request to show the Chorus Plus sheet.
struct PlusRequest: Identifiable, Equatable {
    /// Where the sheet shows. A gate inside a sheet (Add Service, Edit
    /// Service) shows Plus from that sheet, since a window holds one sheet.
    enum Window: Equatable { case main, settings, addService, editService }

    let id = UUID()
    /// The feature the user reached for; nil when they opened Plus on purpose.
    let feature: PremiumFeature?
    /// Which window shows the sheet, so only one of them does.
    let window: Window
    /// Shown once at the top of the sheet: what a link or a restore just did.
    var notice: PlusNotice?
}

/// The outcome of an activation link, a pasted license or a restore.
struct PlusNotice: Equatable {
    let isError: Bool
    let message: String

    static func activated(_ license: License) -> PlusNotice {
        let what = license.coversAll
            ? String(localized: "every Chorus Plus feature")
            : PremiumFeature.allCases.filter(license.covers).map(\.title).formatted(.list(type: .and))
        return PlusNotice(isError: false, message: String(localized: "Thank you. This Mac now has \(what)."))
    }

    static func refused(_ error: Error) -> PlusNotice {
        let message: String = switch error as? LicenseError {
        case .badSignature: String(localized: "Chorus could not confirm this license. Copy it again from the page you bought it on, or restore it with the key from your receipt.")
        case .unsupportedVersion: String(localized: "This license needs a newer Chorus. Update Chorus, then try again.")
        case .noFeatures: String(localized: "This license is for a feature this version of Chorus does not have. Update Chorus, then try again.")
        case .refunded: String(localized: "That purchase was refunded, so its license no longer works.")
        case .malformed, nil: String(localized: "That is not a Chorus license. It starts with CHORUS1.")
        }
        return PlusNotice(isError: true, message: message)
    }
}

extension Entitlements {
    /// The app's own Entitlements: settles the founder mark first, while
    /// `chorus.lastRunAppVersion` still holds the previous launch's version.
    static func forLaunch(defaults: UserDefaults = .standard) -> Entitlements {
        let enabled = PlusConfig.isEnabled(defaults: defaults, isDebug: PlusConfig.isDebugBuild)
        resolveFounder(defaults: defaults, enabled: enabled)
        return Entitlements(defaults: defaults, enabled: enabled)
    }
}

extension AppState {
    /// Where the license Worker lives. Debug builds use the sandbox store.
    static var plusServer: URL {
        #if DEBUG
        URL(string: "https://licenses-sandbox.nicojan.com")!
        #else
        URL(string: "https://licenses.nicojan.com")!
        #endif
    }

    /// The page that sends the buyer to Polar's checkout for one feature, or
    /// for all of them when `feature` is nil.
    static func plusBuyURL(_ feature: PremiumFeature?) -> URL {
        plusServer.appending(path: "chorus/buy/\(feature?.rawValue ?? License.allFeatureID)")
    }

    func setupPlus() {
        extensions.mayRun = { [weak self] in self?.plus.isEntitled(.extensions) ?? true }
        plusGate.onFeatureOpened = { [weak self] feature in self?.featureOpened(feature) }
        // A newer refund list or the Debug override can open extensions;
        // `startHeldForPlus` does nothing unless launch held them and Plus now covers them.
        plus.onAccessChanged = { [weak self] in self?.featureOpened(.extensions) }
        // Checks the list of refunded orders soon after launch, then every
        // hour asks whether a day has passed. Ends when AppState goes.
        guard Self.checksPlusRevocations() else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            while await self?.refreshPlusRevocationsIfDue() != nil {
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// False in a test run. App-hosted tests build an AppState from the Debug
    /// defaults, which can hold Plus and a license; the check would then reach
    /// the live sandbox Worker and write its list into those defaults.
    static func checksPlusRevocations(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] == nil
    }

    /// Fetches the signed list of refunded orders when one is due. Sends
    /// nothing about this Mac or its licenses: every app gets the same list.
    /// A failure leaves the check due, so the next hour tries again.
    func refreshPlusRevocationsIfDue() async {
        guard plus.revocationCheckDue else { return }
        var request = URLRequest(url: Self.plusServer.appending(path: "chorus/revoked"))
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let token = RevocationList.token(fromReply: data)
        else { return }
        do {
            try plus.applyRevocations(token: token)
            plus.markRevocationsChecked()
        } catch {
            AppLogger.general.error("Chorus Plus: the list of refunded orders did not verify (\(String(describing: error), privacy: .public))")
        }
    }

    // The views talk to the gate through these, as they would to AppState.
    var plusRequest: PlusRequest? { plusGate.request }
    var plusPendingAction: (() -> Void)? { plusGate.pendingAction }

    func withPlus(_ feature: PremiumFeature, in window: PlusRequest.Window = .main, _ action: @escaping () -> Void) {
        plusGate.withPlus(feature, in: window, action)
    }

    func showPlus(in window: PlusRequest.Window = .main, notice: PlusNotice? = nil) {
        plusGate.show(in: window, notice: notice)
    }

    func startPlusTrial(_ feature: PremiumFeature) { plusGate.startTrial(feature) }
    func finishPlusRequest() { plusGate.finish() }
    func plusSheetDidDismiss() { plusGate.sheetDidDismiss() }

    /// Adds a license from a pasted token or an activation link.
    @discardableResult
    func activatePlusLicense(token: String) -> PlusNotice {
        do {
            let license = try plus.addLicense(token: token)
            for feature in PremiumFeature.allCases where license.covers(feature) { featureOpened(feature) }
            return .activated(license)
        } catch {
            return .refused(error)
        }
    }

    /// `chorus://activate?license=…` from the license Worker's success page.
    /// Does nothing while Plus is off. With no Plus sheet open the result
    /// shows in an alert, since another sheet may hold the window.
    func handlePlusURL(_ url: URL) -> Bool {
        guard plus.enabled, let token = PlusActivation.licenseToken(from: url) else { return false }
        let notice = activatePlusLicense(token: token)
        if var request = plusGate.request {
            request.notice = notice
            plusGate.request = request
        } else {
            let alert = NSAlert()
            alert.alertStyle = notice.isError ? .warning : .informational
            alert.messageText = notice.isError ? String(localized: "Chorus couldn't add the license") : String(localized: "Chorus Plus")
            alert.informativeText = notice.message
            alert.runModal()
        }
        return true
    }

    /// Trades the license key from a Polar receipt for a Chorus license.
    func restorePlus(key: String) async -> PlusNotice {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PlusNotice(isError: true, message: String(localized: "Paste the license key from your receipt email."))
        }
        var request = URLRequest(url: Self.plusServer.appending(path: "chorus/restore"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["key": trimmed])
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            struct Reply: Decodable { let license: String?; let error: String? }
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            if status == 200, let token = reply?.license {
                return activatePlusLicense(token: token)
            }
            if let error = reply?.error, !error.isEmpty, error.count < 200 {
                return PlusNotice(isError: true, message: error)
            }
            let message: String = switch status {
            case 429: String(localized: "Too many tries. Wait a minute, then try again.")
            case 400, 404, 422: String(localized: "Polar does not know that key. Copy it again from your receipt email.")
            case 403: String(localized: "That purchase was refunded, so its license no longer works.")
            default: String(localized: "Chorus could not reach the license server. Try again later.")
            }
            return PlusNotice(isError: true, message: message)
        } catch {
            return PlusNotice(isError: true, message: String(localized: "Chorus could not reach the license server. Check your connection, then try again."))
        }
    }

    /// A feature just opened: start what launch held back for it.
    func featureOpened(_ feature: PremiumFeature) {
        if feature == .extensions {
            Task { await extensions.startHeldForPlus() }
        }
    }
}
