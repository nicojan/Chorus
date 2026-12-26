import AppKit
import XCTest
@testable import Chorus

@MainActor
final class ExtensionShortcutsTests: XCTestCase {
    private func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, code: UInt16, repeats: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: repeats, keyCode: code
        ))
    }

    private func menu(_ key: String, _ modifiers: NSEvent.ModifierFlags, enabled: Bool = true) -> NSMenu {
        let inner = NSMenu()
        inner.autoenablesItems = false
        let item = NSMenuItem(title: "Item", action: nil, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.isEnabled = enabled
        inner.addItem(item)
        let outer = NSMenu()
        let holder = NSMenuItem(title: "Menu", action: nil, keyEquivalent: "")
        holder.submenu = inner
        outer.addItem(holder)
        return outer
    }

    func testChorusKeepsItsOwnShortcuts() throws {
        let lock = try press("L", [.command, .shift], code: 37)
        XCTAssertTrue(ExtensionShortcuts.isTaken(lock, in: menu("l", [.command, .shift])))
        XCTAssertTrue(ExtensionShortcuts.isTaken(lock, in: menu("L", .command)), "uppercase means Shift")
        XCTAssertFalse(ExtensionShortcuts.isTaken(lock, in: menu("l", .command)))
    }

    func testADisabledItemLeavesItsShortcut() throws {
        let lock = try press("L", [.command, .shift], code: 37)
        XCTAssertFalse(ExtensionShortcuts.isTaken(lock, in: menu("l", [.command, .shift], enabled: false)))
    }

    func testTheServicesMenuTakesNothing() throws {
        let press = try press("Y", [.command, .shift], code: 16)
        let main = menu("y", [.command, .shift])
        XCTAssertTrue(ExtensionShortcuts.isTaken(press, in: main, services: nil))
        XCTAssertFalse(ExtensionShortcuts.isTaken(press, in: main, services: main.items[0].submenu))
    }

    func testOnlyAPressWithAModifierIsACandidate() throws {
        XCTAssertTrue(ExtensionShortcuts.isCandidate(try press("x", .control, code: 7)))
        XCTAssertFalse(ExtensionShortcuts.isCandidate(try press("x", [], code: 7)))
        XCTAssertFalse(ExtensionShortcuts.isCandidate(try press("X", .shift, code: 7)))
        XCTAssertFalse(ExtensionShortcuts.isCandidate(try press("x", .control, code: 7, repeats: true)))
    }
}
