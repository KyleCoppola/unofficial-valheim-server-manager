import AppKit

/// Original geometric artwork shared by the app-icon generator and menu bar.
/// No game logo, game asset, third-party font, or external artwork is used.
enum UVSMBrandMark {
    static func draw(in bounds: NSRect, color: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let scale = min(bounds.width, bounds.height) / 32
        let transform = NSAffineTransform()
        transform.translateX(by: bounds.midX - 16 * scale, yBy: bounds.midY - 16 * scale)
        transform.scale(by: scale)
        transform.concat()
        color.setStroke(); color.setFill()

        // An angular Norse-inspired frame, with a tower-like center.
        let frame = NSBezierPath()
        frame.move(to: NSPoint(x: 8, y: 29))
        frame.line(to: NSPoint(x: 24, y: 29))
        frame.line(to: NSPoint(x: 27, y: 25))
        frame.line(to: NSPoint(x: 27, y: 10))
        frame.line(to: NSPoint(x: 23, y: 5))
        frame.line(to: NSPoint(x: 16, y: 1.5))
        frame.line(to: NSPoint(x: 9, y: 5))
        frame.line(to: NSPoint(x: 5, y: 10))
        frame.line(to: NSPoint(x: 5, y: 25))
        frame.close()
        frame.lineWidth = 2
        frame.lineJoinStyle = .round
        frame.stroke()
        for y: CGFloat in [19, 11] {
            let rack = NSBezierPath(roundedRect: NSRect(x: 9, y: y, width: 14, height: 5), xRadius: 1, yRadius: 1)
            rack.lineWidth = 1.8
            rack.stroke()
            NSBezierPath(ovalIn: NSRect(x: 11, y: y + 1.75, width: 1.5, height: 1.5)).fill()
            let slot = NSBezierPath()
            slot.move(to: NSPoint(x: 16, y: y + 2.5))
            slot.line(to: NSPoint(x: 20.5, y: y + 2.5))
            slot.lineWidth = 1.5; slot.lineCapStyle = .round; slot.stroke()
        }
    }

    static func menuImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 19), flipped: false) { rect in
            draw(in: rect.insetBy(dx: 0.5, dy: 0.5), color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }
}
