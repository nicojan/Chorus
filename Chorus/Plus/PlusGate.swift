import Foundation
import Observation

/// The Plus sheet's state: which feature a gate asked for, in which window,
/// and what that gate does once the feature opens. AppState owns one.
@MainActor
@Observable
final class PlusGate {
    @ObservationIgnored let entitlements: Entitlements
    /// Called when a trial starts, so AppState can start what launch held back.
    @ObservationIgnored var onFeatureOpened: (PremiumFeature) -> Void = { _ in }

    var request: PlusRequest?
    /// What the gate behind `request` does once its feature opens.
    @ObservationIgnored private(set) var pendingAction: (() -> Void)?
    /// The held action, waiting for the sheet to finish closing.
    @ObservationIgnored private var actionAfterDismiss: (() -> Void)?

    init(entitlements: Entitlements) {
        self.entitlements = entitlements
    }

    /// Runs `action` when `feature` is open, at once, as before Plus.
    /// Otherwise shows the Plus sheet, and runs `action` after it closes if a
    /// trial started or a license arrived meanwhile.
    func withPlus(_ feature: PremiumFeature, in window: PlusRequest.Window = .main, _ action: @escaping () -> Void) {
        guard !entitlements.isEntitled(feature) else {
            action()
            return
        }
        pendingAction = action
        actionAfterDismiss = nil
        request = PlusRequest(feature: feature, window: window)
    }

    func show(in window: PlusRequest.Window = .main, notice: PlusNotice? = nil) {
        pendingAction = nil
        actionAfterDismiss = nil
        request = PlusRequest(feature: nil, window: window, notice: notice)
    }

    func startTrial(_ feature: PremiumFeature) {
        entitlements.startTrial(feature)
        onFeatureOpened(feature)
        finish()
    }

    /// Closes the sheet. The held action waits for `sheetDidDismiss`: what it
    /// presents next (a dialog, a sheet, an open panel) needs the window free.
    func finish() {
        let feature = request?.feature
        let action = pendingAction
        request = nil
        pendingAction = nil
        guard let feature, let action else { return }
        actionAfterDismiss = { [weak self] in
            guard let self, self.entitlements.isEntitled(feature) else { return }
            action()
        }
    }

    /// The sheet's onDismiss.
    func sheetDidDismiss() {
        let action = actionAfterDismiss
        actionAfterDismiss = nil
        action?()
    }

    func clear() {
        request = nil
        pendingAction = nil
        actionAfterDismiss = nil
    }
}
