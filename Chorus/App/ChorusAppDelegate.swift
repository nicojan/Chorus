import AppKit

/// Holds a quit back for about a second so every live page can save first. See
/// `AppState.releasePagesForQuit`.
@MainActor
final class ChorusAppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the main window appears. Until then there are no pages to
    /// release, and a quit goes straight through.
    weak var appState: AppState? {
        didSet { deliverPendingURLs() }
    }

    /// Links that came before the main window did, such as the
    /// `chorus://activate` link that launched Chorus.
    private var pendingURLs: [URL] = []

    /// `chorus://activate?license=…`, from the license Worker's success page.
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingURLs += urls.filter { $0.scheme?.lowercased() == PlusActivation.scheme }
        guard appState == nil, !pendingURLs.isEmpty else { return deliverPendingURLs() }
        // A link that launched Chorus: the main window, whose appearance hands
        // over `appState` and with it these links, may not be up yet.
        DispatchQueue.main.async { Self.sendReopenEvent() }
    }

    private func deliverPendingURLs() {
        guard let appState, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs = []
        for url in urls where appState.handlePlusURL(url) {
            NSApp.activate()
            if NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.isVisible != true {
                openMainWindow?()
            }
        }
    }

    /// Opens the main window, from SwiftUI's `openWindow`. The main window
    /// sets it when it first appears.
    var openMainWindow: (() -> Void)?

    /// A click on the Dock icon. AppKit only reopens a window when none is
    /// visible, and the parking lot's window (`WebViewParking`) always is, so
    /// Chorus brings the main window back itself.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Until the main window has appeared once there is no `openWindow` to
        // call. Let SwiftUI handle the reopen: it opens the main window.
        guard openMainWindow != nil else { return true }
        if let main = findMainWindow(), main.isVisible { return true }
        showMainWindow()
        return false
    }

    /// The main window, open or closed. Tests swap it out.
    var findMainWindow: () -> NSWindow? = {
        NSApp.windows.first { $0.identifier?.rawValue == "main" }
    }

    /// The Dock menu. ⌘W closes the main window for good, and the Dock's Show
    /// All Windows lists only windows that exist, so without this item the
    /// menu offers no way back.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(
            title: String(localized: "Show Chorus Window"),
            action: #selector(showMainWindowFromDockMenu(_:)),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc func showMainWindowFromDockMenu(_ sender: Any?) {
        NSApp.activate()
        showMainWindow()
    }

    /// Brings the main window forward: restores it when minimized, opens it
    /// when closed. Before the window has appeared once there is no
    /// `openWindow` to call, so it sends the reopen event SwiftUI answers.
    func showMainWindow() {
        let main = findMainWindow()
        if let main, main.isMiniaturized {
            main.deminiaturize(nil)
        } else if let main, main.isVisible {
            main.makeKeyAndOrderFront(nil)
        } else if let openMainWindow {
            openMainWindow()
        } else {
            Self.sendReopenEvent()
        }
    }

    /// A login item's open event carries `keyAELaunchedAsLogInItem`, and on
    /// that launch AppKit skips the default window, so Chorus would run with
    /// nothing on screen. Sending itself the reopen event a Dock click sends
    /// opens it, through `applicationShouldHandleReopen`.
    private func openMainWindowIfLaunchedAtLogin() {
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let loginItem = OSType(keyAELaunchedAsLogInItem)
        guard launch?.eventID == AEEventID(kAEOpenApplication),
              let flag = launch?.paramDescriptor(forKeyword: keyAEPropData),
              flag.typeCodeValue == loginItem || flag.enumCodeValue == loginItem
        else { return }
        DispatchQueue.main.async { Self.sendReopenEvent() }
    }

    /// The reopen event a Dock click sends; it opens the main window through
    /// `applicationShouldHandleReopen`, or SwiftUI's own handling before then.
    private static func sendReopenEvent() {
        let reopen = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: NSAppleEventDescriptor.currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        _ = try? reopen.sendEvent(options: [.noReply], timeout: 1)
    }

    /// The handoff runs once. The second `terminate` it triggers, and any quit
    /// asked for while it runs, must not start it again.
    private var isReleasingPages = false

    /// Takes over the quit Apple Event that the Dock's Quit, a logout, Sparkle's
    /// installer and AppleScript send, so an open sheet is closed first (see
    /// `SheetQuit`). AppKit's own handler hands the quit to `terminate`, which a
    /// sheet blocks.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A test run is killed rather than quit, so it would read as a run
        // that never quit.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            QuitRecord.noteLaunch()
            PageStorageLog.trim()
        }
        openMainWindowIfLaunchedAtLogin()
        SheetQuit.beforeClosingSheets = { [weak self] in
            self?.appState?.clearPromptsForQuit()
        }
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleQuitEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEQuitApplication)
        )
    }

    /// With no sheet open, quits at once, as AppKit's handler does. With one,
    /// holds the event open while the sheets close, as AppKit holds it during
    /// a delayed quit, so a logout hears a refusal rather than waiting out its
    /// timeout on an app that said yes.
    @objc private func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let why = event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)).map(\.enumCodeValue)
        let reason = QuitRecord.Reason(quitEventReason: why)
        guard SheetQuit.hasSheet else {
            SheetQuit.quitWithNoSheet(reason: reason)
            return
        }
        let manager = NSAppleEventManager.shared()
        guard let suspension = manager.suspendCurrentAppleEvent() else {
            SheetQuit.quit(reason: reason)
            return
        }
        SheetQuit.quit(reason: reason) { quitting in
            if !quitting {
                reply.setParam(NSAppleEventDescriptor(int32: Int32(userCanceledErr)), forKeyword: keyErrorNumber)
            }
            manager.resume(withSuspensionID: suspension)
        }
    }

    /// Chorus runs on with its window closed, for badges and notifications.
    /// Without this, SwiftUI may quit an app whose only scene is a `Window`
    /// and whose menu bar icon is hidden.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let start = ContinuousClock.now
        let reason = SheetQuit.reason ?? .other
        let pages = appState?.webViewPool.loadedCount ?? 0
        if !isReleasingPages { appState?.saveSelection() }
        guard let appState, !isReleasingPages, pages > 0 else {
            // A second quit during the wait lands here too, and its line
            // shows the wait was cut short.
            QuitRecord.noteQuit(reason: reason, pages: pages, wait: nil, since: start)
            return .terminateNow
        }
        isReleasingPages = true
        Task { @MainActor in
            let wait = await appState.releasePagesForQuit()
            QuitRecord.noteQuit(reason: reason, pages: pages, wait: wait, since: start)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
