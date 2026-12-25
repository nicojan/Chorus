import AppKit
import ServiceManagement
import os

@MainActor
final class AppPresenceManager {
    private static let logger = Logger(subsystem: "com.nicojan.Chorus", category: "AppPresence")

    func apply(mode: AppPresenceMode) {
        NSApp.setActivationPolicy(mode.showsInDock ? .regular : .accessory)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Self.logger.error("Launch at login error: \(error.localizedDescription)")
        }
    }

    var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }
}
