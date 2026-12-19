import SwiftUI

/// Shows the Plus sheet for `appState.plusRequest` when the request names
/// this window. Each window, and each sheet that holds a gate, attaches one.
struct PlusSheetPresenter: ViewModifier {
    @Environment(AppState.self) private var appState
    let window: PlusRequest.Window

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { appState.plusRequest?.window == window },
            set: { shown in if !shown, appState.plusRequest?.window == window { appState.finishPlusRequest() } }
        ), onDismiss: { appState.plusSheetDidDismiss() }) {
            PlusSheet()
                .environment(appState)
                .coveredWhenLocked()
        }
    }
}

extension View {
    func plusSheet(in window: PlusRequest.Window) -> some View {
        modifier(PlusSheetPresenter(window: window))
    }
}

/// What a gate shows when its feature is closed: the feature, its trial, the
/// two ways to buy it, and the two ways to bring in a license already bought.
struct PlusSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

    var body: some View {
        let request = appState.plusRequest
        VStack(alignment: .leading, spacing: 16) {
            header(request?.feature)
            if let notice = request?.notice { PlusNoticeView(notice: notice) }
            if let feature = request?.feature { trialRow(feature) }
            buyRow(request?.feature)
            Divider()
            PlusLicenseEntry()
            HStack {
                Spacer()
                Button(continueTitle(request)) { appState.finishPlusRequest() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func header(_ feature: PremiumFeature?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: feature?.systemImage ?? "plus.circle")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.map { "\($0.title) is part of Chorus Plus" } ?? "Chorus Plus")
                    .font(.headline)
                Text(feature?.summary ?? String(localized: "A few extra features, each with a free trial. Everything else in Chorus stays free."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func trialRow(_ feature: PremiumFeature) -> some View {
        switch appState.plus.access(feature) {
        case .locked(trialAvailable: true):
            HStack {
                Text("Try it free for 14 days. Nothing you set up goes away when the trial ends.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Start Trial") { appState.startPlusTrial(feature) }
            }
        case .locked(trialAvailable: false):
            Text(trialEndedText(feature))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private func trialEndedText(_ feature: PremiumFeature) -> String {
        guard let start = appState.plus.trialStart(feature) else { return String(localized: "Your trial has ended.") }
        let end = start.addingTimeInterval(TrialLedger.length).formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Your trial ended on \(end). What you set up during it is still here.")
    }

    private func buyRow(_ feature: PremiumFeature?) -> some View {
        HStack {
            if let feature {
                Button("Buy \(feature.title): US$3") { openURL(AppState.plusBuyURL(feature)) }
            }
            Button("Buy All Features: US$10") { openURL(AppState.plusBuyURL(nil)) }
            Spacer()
        }
    }

    private func continueTitle(_ request: PlusRequest?) -> String {
        guard let feature = request?.feature, appState.plusPendingAction != nil else { return String(localized: "Close") }
        return appState.plus.isEntitled(feature) ? String(localized: "Continue") : String(localized: "Not Now")
    }
}

/// Paste a license, or trade a receipt's key for one.
struct PlusLicenseEntry: View {
    @Environment(AppState.self) private var appState
    @State private var token = ""
    @State private var key = ""
    @State private var restoring = false
    @State private var notice: PlusNotice?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Already bought it?").font(.subheadline.weight(.semibold))
            HStack {
                TextField("License (starts with CHORUS1)", text: $token)
                    .textFieldStyle(.roundedBorder)
                Button("Activate") {
                    notice = appState.activatePlusLicense(token: token)
                    if notice?.isError == false { token = "" }
                }
                .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                TextField("Key from your receipt (CHORUS-…)", text: $key)
                    .textFieldStyle(.roundedBorder)
                Button(restoring ? "Restoring…" : "Restore") {
                    restoring = true
                    Task {
                        notice = await appState.restorePlus(key: key)
                        if notice?.isError == false { key = "" }
                        restoring = false
                    }
                }
                .disabled(restoring || key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let notice { PlusNoticeView(notice: notice) }
        }
    }
}

struct PlusNoticeView: View {
    let notice: PlusNotice

    var body: some View {
        Label(notice.message, systemImage: notice.isError ? "exclamationmark.triangle" : "checkmark.seal")
            .foregroundStyle(notice.isError ? Color.orange : Color.green)
            .fixedSize(horizontal: false, vertical: true)
    }
}
