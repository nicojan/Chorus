import AppKit
import ApplicationServices
import SwiftUI

/// Opens System Settings at Accessibility and floats a small panel beside its
/// window holding Chorus's icon, which can be dragged straight into the list.
/// Saves hunting for Chorus in Finder or under the list's + button. The panel
/// follows the Settings window, and closes once Chorus is allowed, when
/// Settings quits, or after ten minutes.
@MainActor
final class AccessibilityGuide {
    static let shared = AccessibilityGuide()

    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    private static let settingsBundleID = "com.apple.systempreferences"
    private static let pollInterval: TimeInterval = 0.5
    private static let giveUpAfter: TimeInterval = 600
    private static let gap: CGFloat = 12

    private var panel: NSPanel?
    private let model = GuideModel()
    private var timer: Timer?
    private var startedAt = Date()
    /// Settings has been seen running since `show`, so its quitting means
    /// the person is done with it.
    private var sawSettings = false

    private init() {}

    /// Opens the Accessibility list with the drag panel beside it. Does
    /// nothing when Chorus is already allowed.
    func show() {
        guard !AXIsProcessTrusted() else { return }
        if let url = Self.settingsURL { NSWorkspace.shared.open(url) }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        startedAt = Date()
        sawSettings = false
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
    }

    private func tick() {
        if AXIsProcessTrusted() {
            close()
            NSApp.activate()
            return
        }
        guard Date().timeIntervalSince(startedAt) < Self.giveUpAfter else { return close() }
        guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsBundleID).first else {
            if sawSettings { close() }
            return
        }
        sawSettings = true
        guard let panel else { return }
        guard let frame = Self.mainWindowFrame(of: settings.processIdentifier) else {
            // Minimized or on another Space: hide until it comes back.
            panel.orderOut(nil)
            return
        }
        let (origin, side) = Self.placement(for: panel.frame.size, beside: frame)
        if model.side != side { model.side = side }
        panel.setFrameOrigin(origin)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let hosting = NSHostingView(rootView: AccessibilityGuideView(model: model) { [weak self] in self?.close() })
        hosting.setFrameSize(hosting.fittingSize)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        return panel
    }

    /// The largest normal window System Settings has on screen, in Cocoa
    /// coordinates. Window bounds need no Screen Recording permission.
    private static func mainWindowFrame(of pid: pid_t) -> CGRect? {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let bounds = list.compactMap { info -> CGRect? in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary)
            else { return nil }
            return rect
        }
        guard let top = bounds.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        // Window bounds use a top-left origin on the primary screen.
        return CGRect(x: top.minX, y: primary.frame.maxY - top.maxY, width: top.width, height: top.height)
    }

    /// To the right of the Settings window, else its left, else below it,
    /// whichever first fits on its screen; otherwise the screen's corner.
    /// The side says which way the arrow points.
    private static func placement(for size: CGSize, beside window: CGRect) -> (CGPoint, GuideModel.Side) {
        let screen = NSScreen.screens.first { $0.frame.intersects(window) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? window
        let centeredY = window.midY - size.height / 2
        let candidates: [(CGPoint, GuideModel.Side)] = [
            (CGPoint(x: window.maxX + gap, y: centeredY), .right),
            (CGPoint(x: window.minX - gap - size.width, y: centeredY), .left),
            (CGPoint(x: window.midX - size.width / 2, y: window.minY - gap - size.height), .below),
        ]
        return candidates.first { visible.contains(CGRect(origin: $0.0, size: size)) }
            ?? (CGPoint(x: visible.maxX - size.width - gap, y: visible.minY + gap), .right)
    }
}

/// Which side of the Settings window the panel sits on.
@Observable
private final class GuideModel {
    enum Side { case right, left, below }
    var side: Side = .right
}

private struct AccessibilityGuideView: View {
    let model: GuideModel
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if model.side == .left {
                closeButton
                caption
                DraggableAppIcon().frame(width: 56, height: 56)
                GuideArrow(side: model.side)
            } else {
                GuideArrow(side: model.side)
                DraggableAppIcon().frame(width: 56, height: 56)
                caption
                closeButton
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Drag into the list").font(.headline)
            Text("Then turn it on.").font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

/// An arrow pointing at the Settings window that nudges toward it, still
/// when Reduce Motion is on.
private struct GuideArrow: View {
    let side: GuideModel.Side
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nudged = false

    private var symbol: String {
        switch side {
        case .right: "arrow.left"
        case .left: "arrow.right"
        case .below: "arrow.up"
        }
    }

    private var offset: CGSize {
        guard nudged else { return .zero }
        switch side {
        case .right: return CGSize(width: -6, height: 0)
        case .left: return CGSize(width: 6, height: 0)
        case .below: return CGSize(width: 0, height: -6)
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.tint)
            .frame(width: 28, height: 28)
            .offset(offset)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { nudged = true }
            }
    }
}

/// Chorus's icon as a drag source carrying the app's own file, which the
/// Accessibility list takes as if it came from Finder.
private struct DraggableAppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        private var mouseDownEvent: NSEvent?

        override var intrinsicContentSize: NSSize { NSSize(width: 64, height: 64) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            icon.draw(in: bounds)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            mouseDownEvent = event
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownEvent else { return }
            mouseDownEvent = nil
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: icon)
            beginDraggingSession(with: [item], event: start, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}
