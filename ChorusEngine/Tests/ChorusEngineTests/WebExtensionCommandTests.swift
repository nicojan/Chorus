import AppKit
import WebKit
import XCTest
@testable import ChorusEngine

/// An extension's keyboard shortcut, with Raindrop.io's `commands` entry.
@MainActor
final class WebExtensionCommandTests: XCTestCase {
    func testAShortcutReachesTheExtension() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let root = FileManager.default.temporaryDirectory.appending(path: "ext-command-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = root.appending(path: "package", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "manifest.json": """
            { "manifest_version": 3, "name": "Command Probe", "version": "1.0", "permissions": ["storage"],
              "background": { "scripts": ["background.js"] },
              "commands": { "_execute_action": {}, "open_raindrop_web": { "description": "Open" },
                "save_page": { "description": "Save", "suggested_key": { "default": "Alt+X", "mac": "MacCtrl+X" } } } }
            """,
            "background.js": """
            let heard = [];
            chrome.commands.onCommand.addListener((name) => { heard.push(name); });
            chrome.runtime.onMessage.addListener((message, sender, respond) => { respond(heard.join()); });
            """,
            "page.html": "<title>Page</title>",
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        let library = WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory))
        let host = WebExtensionHost(storageIdentifier: nil)
        host.isActive = true
        let record = WebExtensionRecord(source: .package(folder: try library.importPackage(from: folder)), name: "Command Probe",
                                        grantedPermissions: ["storage"], grantedMatchPatterns: [])
        try await host.load(record, library: library)
        defer { host.unload(record.id) }

        XCTAssertFalse(host.performCommand(for: try press("x", .command, code: 7), order: [record.id]))
        XCTAssertFalse(host.performCommand(for: try press("X", [.control, .shift], code: 7), order: [record.id]), "an extra modifier is another shortcut")
        XCTAssertFalse(host.performCommand(for: try press("x", .control, code: 7), order: []), "an extension not listed hears nothing")
        XCTAssertTrue(host.performCommand(for: try press("x", .control, code: 7), order: [record.id]))

        let context = try XCTUnwrap(host.contexts[record.id])
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: try XCTUnwrap(context.webViewConfiguration))
        page.load(URLRequest(url: context.baseURL.appending(path: "page.html")))
        var heard: String?
        for _ in 0..<50 where heard?.isEmpty != false {
            heard = try? await page.callAsyncJavaScript("return await chrome.runtime.sendMessage('heard')", contentWorld: .page) as? String
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(heard, "save_page")
    }

    private func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, code: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
        ))
    }
}
