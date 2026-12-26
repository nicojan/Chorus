import SwiftUI

/// Settings > Chorus Plus: what is open and why, the licenses on this Mac,
/// and the ways to buy or bring one in.
struct PlusSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                ForEach(PremiumFeature.allCases) { feature in
                    LabeledContent {
                        HStack {
                            Text(status(feature)).foregroundStyle(.secondary)
                            if !appState.plus.isEntitled(feature) {
                                Button("Get It") { appState.withPlus(feature, in: .settings) {} }
                            }
                        }
                    } label: {
                        Label(feature.title, systemImage: feature.systemImage)
                    }
                }
            } header: {
                Text("Features")
            } footer: {
                if appState.plus.isFounder, appState.plus.debugOverride != .simulateNewInstall {
                    Text("You used Chorus before Chorus Plus existed, so every feature is yours. Thank you.")
                }
            }

            if !appState.plus.licenses.isEmpty {
                Section("Licenses on This Mac") {
                    ForEach(appState.plus.licenses) { license in
                        LabeledContent {
                            Button("Remove", role: .destructive) { appState.plus.removeLicense(license) }
                        } label: {
                            Text(license.coversAll ? String(localized: "All Features") : PremiumFeature.allCases.filter(license.covers).map(\.title).formatted(.list(type: .and)))
                            if let order = license.order {
                                Text("Order \(order)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            if appState.plus.isRevoked(license) {
                                Text("Refunded: this license no longer works.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("Buy") {
                HStack {
                    Button("Buy All Features: US$10") { openURL(AppState.plusBuyURL(nil)) }
                    Text("Or buy one feature for US$3 with its Get It button.").foregroundStyle(.secondary)
                }
            }

            Section("Already Bought It?") {
                PlusLicenseEntry()
            }

            if appState.plus.isDebug {
                Section("Debug") {
                    Picker("Override", selection: Binding(
                        get: { appState.plus.debugOverride },
                        set: { appState.plus.debugOverride = $0 }
                    )) {
                        Text("None").tag(PlusDebugOverride.none)
                        Text("Simulate a new install").tag(PlusDebugOverride.simulateNewInstall)
                        Text("Unlock everything").tag(PlusDebugOverride.unlockAll)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func status(_ feature: PremiumFeature) -> String {
        switch appState.plus.access(feature) {
        case .plusOff: String(localized: "Free in this version")
        case .licensed: String(localized: "Bought")
        case .founder: String(localized: "Yours")
        case .trial(let ends):
            TrialLedger.daysLeft(until: ends, now: .now) == 1 ? String(localized: "Trial: 1 day left") : String(localized: "Trial: \(TrialLedger.daysLeft(until: ends, now: .now)) days left")
        case .debugOverride: String(localized: "Unlocked (Debug)")
        case .locked(trialAvailable: true): String(localized: "Free trial available")
        case .locked(trialAvailable: false): String(localized: "Trial ended")
        }
    }
}
