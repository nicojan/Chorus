import AppKit
@testable import Chorus
import XCTest

/// Removing an extension deletes its settings and what it stored, so a stray
/// Return must not do it.
@MainActor
final class RemoveExtensionQuestionTests: XCTestCase {
    /// AppKit gives Return to the button whose key equivalent is Return.
    func testReturnCancels() throws {
        let question = RemoveExtensionQuestion(name: "Bitwarden")
        let returnButton = try XCTUnwrap(question.alert.buttons.first { $0.keyEquivalent == "\r" }, "no default button")
        XCTAssertEqual(returnButton.title, "Cancel")
        XCTAssertFalse(question.removes(response(to: returnButton, in: question)))
    }

    /// Escape presses the button that claims it, or else the question's own
    /// key handler, which `ask` installs while it runs.
    func testEscapeCancels() async throws {
        let question = RemoveExtensionQuestion(name: "Bitwarden")
        if let escapeButton = question.alert.buttons.first(where: { $0.keyEquivalent == "\u{1b}" }) {
            XCTAssertFalse(question.removes(response(to: escapeButton, in: question)))
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        var answer: NSApplication.ModalResponse?
        question.alert.beginSheetModal(for: window) { answer = $0 }
        for _ in 0..<30 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(100)) }
        let sheet = try XCTUnwrap(window.attachedSheet, "the question never came up")
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: sheet.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertNil(question.handleEscape(escape), "Escape went past the question")
        for _ in 0..<30 where answer == nil { try await Task.sleep(for: .milliseconds(100)) }
        let pressed = answer
        if pressed == nil { window.endSheet(sheet, returnCode: .cancel) }
        XCTAssertFalse(question.removes(try XCTUnwrap(pressed, "Escape did nothing")))
    }

    func testRemoveIsMarkedDestructiveAndRemoves() throws {
        let question = RemoveExtensionQuestion(name: "Bitwarden")
        let remove = try XCTUnwrap(question.alert.buttons.first { $0.title == "Remove" })
        XCTAssertTrue(remove.hasDestructiveAction)
        XCTAssertTrue(question.removes(response(to: remove, in: question)))
    }

    /// The whole path, as Remove… runs it: the question up, Escape typed.
    /// Return is left to `testReturnCancels`: AppKit hands a window its key
    /// equivalents only while the app is active, and a test must not take
    /// the focus from whatever the Mac is doing.
    func testTypedEscapeCancels() throws {
        for (key, code) in [("\u{1b}", UInt16(53))] {
            let question = RemoveExtensionQuestion(name: "Bitwarden")
            var typed = false
            let type = Timer(timeInterval: 0.5, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: question.alert.window.windowNumber, context: nil,
                        characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
                    )
                    typed = event != nil
                    event.map { NSApp.postEvent($0, atStart: false) }
                }
            }
            // Ends a question nothing answered, so a failure cannot hang the run.
            var gaveUp = false
            let giveUp = Timer(timeInterval: 4, repeats: false) { _ in
                MainActor.assumeIsolated {
                    gaveUp = true
                    NSApp.abortModal()
                }
            }
            RunLoop.main.add(type, forMode: .modalPanel)
            RunLoop.main.add(giveUp, forMode: .modalPanel)
            let removed = question.ask()
            giveUp.invalidate()
            XCTAssertTrue(typed)
            XCTAssertFalse(gaveUp, "key \(code) did nothing")
            XCTAssertFalse(removed, "key \(code) removed the extension")
        }
    }

    /// Keys meant for other windows, and other keys, pass through.
    func testOtherKeysPassThrough() throws {
        let question = RemoveExtensionQuestion(name: "Bitwarden")
        let other = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertNotNil(question.handleEscape(other))
    }

    func testTheQuestionNamesTheExtension() {
        XCTAssertEqual(RemoveExtensionQuestion(name: "Bitwarden").alert.messageText, "Remove Bitwarden?")
    }

    /// What `runModal` returns when `button` is pressed: AppKit numbers the
    /// answers in the order the buttons were added.
    private func response(to button: NSButton, in question: RemoveExtensionQuestion) -> NSApplication.ModalResponse {
        let index = question.alert.buttons.firstIndex(of: button) ?? 0
        return NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
    }
}
