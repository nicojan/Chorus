import AppKit
import XCTest
@testable import Chorus

final class ExtensionIconTintTests: XCTestCase {
    private func image(_ draw: @escaping (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { draw($0); return true }
    }

    func testABlackShapeIsTinted() {
        XCTAssertTrue(ExtensionIconTint.isDarkShape(image { rect in
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3)).fill()
        }))
    }

    func testAnIconWithColorOrLightKeepsItsOwn() {
        XCTAssertFalse(ExtensionIconTint.isDarkShape(image { rect in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: rect).fill()
            NSColor.white.setFill()
            rect.insetBy(dx: 5, dy: 5).fill()
        }))
        XCTAssertFalse(ExtensionIconTint.isDarkShape(image { rect in
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }))
    }

    func testADarkSquareAndAnEmptyIconKeepTheirOwn() {
        XCTAssertFalse(ExtensionIconTint.isDarkShape(image { rect in NSColor.black.setFill(); rect.fill() }))
        XCTAssertFalse(ExtensionIconTint.isDarkShape(image { _ in }))
    }
}
