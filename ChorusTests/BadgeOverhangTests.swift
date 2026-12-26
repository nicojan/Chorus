import SwiftUI
import XCTest
@testable import Chorus

/// A corner badge hangs outside its cell, and the bar's scrolling row cut it
/// off once the tabs no longer fit.
@MainActor
final class BadgeOverhangTests: XCTestCase {
    func testScrollingTabRowShowsTheWholeBadge() throws {
        // A blank cell with a mark where a corner badge hangs: 5 points above it.
        let cell = Color.clear
            .frame(width: 36, height: 32)
            .overlay(alignment: .topTrailing) {
                Color.red.frame(width: 16, height: 16).offset(x: 5, y: -5)
            }
        let row = FadingTabScrollView {
            HStack(spacing: 4) {
                ForEach(0..<20, id: \.self) { _ in cell }
            }
        }
        XCTAssertEqual(NSHostingView(rootView: row).fittingSize.height, 32, "the room for badges must not move the tabs")

        let size = CGSize(width: 200, height: 52)
        let host = NSHostingView(rootView: row.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)

        // The first badge's middle column. The cell's top is 10 points down.
        let scale = CGFloat(bitmap.pixelsHigh) / size.height
        func alpha(atY y: CGFloat) -> CGFloat {
            bitmap.colorAt(x: Int(33 * scale), y: Int(y * scale))?.alphaComponent ?? 0
        }
        XCTAssertGreaterThan(alpha(atY: 14), 0.9, "the badge inside the cell")
        XCTAssertGreaterThan(alpha(atY: 6), 0.9, "the badge above the cell")
        XCTAssertLessThan(alpha(atY: 2), 0.1, "nothing above the badge")
    }
}
