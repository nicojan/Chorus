import SwiftUI

/// The two alerts that ask for Accessibility: one after a Mac app is added,
/// one at launch when a Mac app is still waiting on it. Both hand over to
/// `AccessibilityGuide`. A modifier of its own to keep `ContentView.body`
/// short enough for the macOS 15 runner's compiler.
struct AccessibilityAlerts: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content
            .alert(
                "Allow Accessibility?",
                isPresented: Binding(
                    get: { appState.accessibilityExplanationAppName != nil },
                    set: { if !$0 { appState.accessibilityExplanationAppName = nil } }
                ),
                presenting: appState.accessibilityExplanationAppName
            ) { _ in
                Button("Continue") { AccessibilityGuide.shared.show() }
                Button("Not Now", role: .cancel) {}
            } message: { name in
                Text("Chorus uses it to show \(name)'s unread count and keep its window in place. It never reads what's in your apps.")
            }
            .alert(
                "Allow Accessibility?",
                isPresented: Binding(
                    get: { appState.accessibilityLaunchAppNames != nil },
                    set: { if !$0 { appState.accessibilityLaunchAppNames = nil } }
                ),
                presenting: appState.accessibilityLaunchAppNames
            ) { _ in
                Button("Continue") { AccessibilityGuide.shared.show() }
                Button("Not Now", role: .cancel) {}
                Button("Don't Ask Again") { AppState.stopAskingForAccessibilityAtLaunch() }
            } message: { names in
                Text(Self.launchMessage(names))
            }
    }

    private static func launchMessage(_ names: [String]) -> String {
        names.count == 1
            ? String(localized: "\(names[0]) needs it to show its unread count and stay in place.")
            : String(localized: "\(names.formatted(.list(type: .and))) need it to show unread counts and stay in place.")
    }
}
