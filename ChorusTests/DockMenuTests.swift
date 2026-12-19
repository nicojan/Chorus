import AppKit
import XCTest
@testable import Chorus

/// ⌘W closes the main window for good, and the Dock's Show All Windows lists
/// only windows that exist, so the Dock menu needs its own way back.
@MainActor
final class DockMenuTests: XCTestCase {
    private func showItem(in delegate: ChorusAppDelegate) -> NSMenuItem? {
        delegate.applicationDockMenu(NSApplication.shared)?.items.first {
            $0.action == #selector(ChorusAppDelegate.showMainWindowFromDockMenu(_:))
        }
    }

    func testDockMenuOffersTheMainWindow() {
        let delegate = ChorusAppDelegate()
        let item = showItem(in: delegate)
        XCTAssertEqual(item?.title, "Show Chorus Window")
        XCTAssertTrue(item?.target === delegate)
    }

    func testShowingAClosedWindowOpensIt() {
        let delegate = ChorusAppDelegate()
        var opened = 0
        delegate.openMainWindow = { opened += 1 }
        delegate.findMainWindow = { nil }
        delegate.showMainWindow()
        XCTAssertEqual(opened, 1)
    }
}
