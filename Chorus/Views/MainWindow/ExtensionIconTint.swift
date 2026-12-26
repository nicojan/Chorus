import AppKit

/// Finds toolbar icons drawn in one dark color, which vanish on a dark bar.
/// Raindrop.io's SVG has a white version for dark mode, but WebKit hands over
/// the black one whatever the appearance (macOS 27.3). Such an icon is only a
/// shape, so it can take the toolbar's own color.
enum ExtensionIconTint {
    static func isDarkShape(_ image: NSImage) -> Bool {
        let side = 18
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        var inked = 0
        for x in 0..<side {
            for y in 0..<side {
                guard let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.3 else { continue }
                inked += 1
                let parts = [color.redComponent, color.greenComponent, color.blueComponent]
                guard let low = parts.min(), let high = parts.max(), high < 0.35, high - low < 0.1 else { return false }
            }
        }
        // A full square is a picture that happens to be dark, not a shape.
        return inked > 0 && inked < side * side * 9 / 10
    }
}
