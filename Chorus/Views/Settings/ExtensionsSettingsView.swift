import AppKit
import ChorusEngine
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Extensions: the extensions the user added, and the ways to add
/// one.
struct ExtensionsSettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var sheet: ExtensionSheet?
    @State private var errorMessage: String?
    @State private var isWorking = false

    private var manager: ExtensionManager { appState.extensions }

    var body: some View {
        if manager.isSupported {
            content
        } else {
            ContentUnavailableView(
                "Extensions need macOS 15.4",
                systemImage: "puzzlepiece.extension",
                description: Text("Update macOS to use web extensions in Chorus.")
            )
        }
    }

    private var content: some View {
        Form {
            if manager.needsRestart {
                Section {
                    HStack {
                        Text("Pages open now get extensions when Chorus restarts.")
                        Spacer()
                        Button("Restart Chorus") { appState.restartForExtensions() }
                    }
                }
            }

            if manager.isHeldForPlus, manager.records.contains(where: \.isEnabled), !appState.plus.isEntitled(.extensions) {
                Section {
                    HStack {
                        Text("Your extensions are kept but not running. Extensions are part of Chorus Plus.")
                        Spacer()
                        Button("Chorus Plus\u{2026}") { appState.withPlus(.extensions, in: .settings) {} }
                    }
                }
            }

            Section {
                if manager.records.isEmpty {
                    Text("No extensions yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.records) { record in
                        ExtensionRow(record: record) { remove(record) }
                    }
                }
            } header: {
                Text("Extensions")
            } footer: {
                Text("An extension that needs its Mac app can't reach it from Chorus: macOS lets only Safari do that. Where an extension comes in a Chrome version that works alone, such as Bitwarden's, add that one.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("Add Safari Extension\u{2026}") {
                        appState.withPlus(.extensions, in: .settings) { sheet = .safariList }
                    }
                    Button("Add from a Folder or File\u{2026}") {
                        appState.withPlus(.extensions, in: .settings) { pickPackage() }
                    }
                    if isWorking { ProgressView().controlSize(.small) }
                }
            } footer: {
                Text("A file can be a .zip, .crx or .xpi, or a folder with a manifest.json in it.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .safariList:
                SafariExtensionPicker(isAdded: manager.contains) { found in
                    self.sheet = nil
                    inspect(.appExtension(path: found.path))
                }
            case .confirm(let pending):
                ExtensionConfirmSheet(pending: pending) { agreed in
                    self.sheet = nil
                    finish(pending, agreed: agreed)
                }
            }
        }
        .alert("Chorus couldn't add the extension", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func pickPackage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, .zip] + ["crx", "xpi"].compactMap { UTType(filenameExtension: $0) }
        panel.message = String(localized: "Choose an extension folder, or a .zip, .crx or .xpi file.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isWorking = true
        Task {
            do {
                let source = try await manager.importPackage(at: url)
                inspect(source)
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func inspect(_ source: WebExtensionRecord.Source) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let summary = try await manager.inspect(source)
                sheet = .confirm(PendingExtension(source: source, summary: summary))
            } catch {
                manager.discard(source)
                errorMessage = ExtensionManager.describe(error)
            }
        }
    }

    private func finish(_ pending: PendingExtension, agreed: Bool) {
        guard agreed else {
            manager.discard(pending.source)
            return
        }
        Task { await manager.add(pending.source, summary: pending.summary) }
    }

    private func remove(_ record: WebExtensionRecord) {
        guard RemoveExtensionQuestion(name: record.name).ask() else { return }
        Task {
            let dataRemoved = await manager.remove(record.id)
            if !dataRemoved {
                errorMessage = String(localized: "Chorus removed \(record.name), but couldn't reach the settings it stored, because its files are missing or damaged. They stay on this Mac.")
            }
        }
    }
}

/// The question asked before an extension and everything it stored go.
///
/// Cancel is the default button, so Return keeps the extension: removing it
/// cannot be undone. Remove sits to its left, marked destructive.
@MainActor
struct RemoveExtensionQuestion {
    let alert = NSAlert()

    init(name: String) {
        alert.messageText = String(localized: "Remove \(name)?")
        alert.informativeText = String(localized: "Chorus deletes the extension's settings and anything it stored.")
        // The first button added is the rightmost. AppKit gives a button
        // named Cancel the Escape key, so it is made the default by hand, and
        // Escape is caught while the question is up.
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\r"
        let remove = alert.addButton(withTitle: String(localized: "Remove"))
        remove.hasDestructiveAction = true
    }

    /// Asks, and answers whether to remove.
    func ask() -> Bool {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleEscape(event)
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        return removes(alert.runModal())
    }

    /// Presses Cancel for an Escape typed in the question; passes every other
    /// key on.
    func handleEscape(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 53, event.window === alert.window, let cancel = alert.buttons.first else { return event }
        cancel.performClick(nil)
        return nil
    }

    /// Whether the answer was Remove, the second button.
    func removes(_ response: NSApplication.ModalResponse) -> Bool {
        response == .alertSecondButtonReturn
    }
}

/// An extension read and waiting for the user to agree to it.
struct PendingExtension: Identifiable {
    let id = UUID()
    let source: WebExtensionRecord.Source
    let summary: WebExtensionSummary
}

private enum ExtensionSheet: Identifiable {
    case safariList
    case confirm(PendingExtension)

    var id: String {
        switch self {
        case .safariList: return "safari"
        case .confirm(let pending): return pending.id.uuidString
        }
    }
}

/// One added extension: its icon, name, state, an on/off switch, and a menu
/// with its settings page and Remove.
private struct ExtensionRow: View {
    let record: WebExtensionRecord
    let onRemove: () -> Void
    @Environment(AppState.self) private var appState

    private var manager: ExtensionManager { appState.extensions }

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(details?.name ?? record.name)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(manager.failures[record.id] == nil ? Color.secondary : Color.red)
                    .lineLimit(2)
            }
            Spacer()
            Toggle("On", isOn: Binding(
                get: { record.isEnabled },
                set: { value in
                    guard value else {
                        Task { await manager.setEnabled(record.id, false) }
                        return
                    }
                    appState.withPlus(.extensions, in: .settings) {
                        Task { await manager.setEnabled(record.id, true) }
                    }
                }
            ))
            .labelsHidden()
            .accessibilityLabel(record.name)
            .accessibilityValue(ExtensionRowText.switchValue(isEnabled: record.isEnabled, isHeld: isHeld))
            .toggleStyle(.switch)
            .controlSize(.small)
            // Rebuilt when the Plus sheet comes and goes, so a refused switch
            // does not stay on screen as On.
            .id(appState.plusRequest?.id)
            Menu {
                if hasOptions {
                    Button("Extension Settings\u{2026}") { openOptions() }
                }
                Button("Remove\u{2026}", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(record.name)")
        }
    }

    private var details: (name: String?, version: String?, icon: NSImage?)? {
        guard #available(macOS 15.4, *), let host = manager.host, host.loadedIDs.contains(record.id) else { return nil }
        return host.details(for: record.id)
    }

    private var hasOptions: Bool {
        guard #available(macOS 15.4, *), let host = manager.host else { return false }
        return host.loadedIDs.contains(record.id) && host.hasOptionsPage(record.id)
    }

    private func openOptions() {
        guard #available(macOS 15.4, *) else { return }
        manager.host?.openOptionsPage(record.id)
    }

    /// Launch held the extensions back and Plus still does not cover them.
    private var isHeld: Bool {
        manager.isHeldForPlus && !appState.plus.isEntitled(.extensions)
    }

    private var status: String {
        let source: String
        switch record.source {
        case .appExtension: source = String(localized: "Safari extension")
        case .package: source = String(localized: "Added from a file")
        }
        let version = details?.version.map { String(localized: "Version \($0)") + " · " } ?? ""
        return ExtensionRowText.status(failure: manager.failures[record.id], isEnabled: record.isEnabled, isHeld: isHeld, details: version + source)
    }

    @ViewBuilder
    private var icon: some View {
        if let image = details?.icon {
            Image(nsImage: image).resizable().frame(width: 24, height: 24)
        } else {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 18))
                .frame(width: 24, height: 24)
                .foregroundStyle(.secondary)
        }
    }
}

/// The words an extension's row shows and reads out. A held extension keeps
/// its switch on, since it runs once Plus covers extensions, but says it is
/// not running.
enum ExtensionRowText {
    static let held = String(localized: "Not running without Chorus Plus")

    static func status(failure: String?, isEnabled: Bool, isHeld: Bool, details: String) -> String {
        if let failure { return failure }
        guard isEnabled else { return String(localized: "Off") }
        return isHeld ? held : details
    }

    static func switchValue(isEnabled: Bool, isHeld: Bool) -> String {
        guard isEnabled else { return String(localized: "Off") }
        return isHeld ? String(localized: "On, not running without Chorus Plus") : String(localized: "On")
    }
}
