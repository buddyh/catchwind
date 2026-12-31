import AppKit

/// Three contours from the speech bubble, with no tile. AppKit supplies the tint.
@MainActor
enum MenuBarIcon {
    static let ready = makeIcon()
    static let upgrade = makeIcon(showUpgrade: true)

    private static func makeIcon(showUpgrade: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { _ in
            let lines = NSBezierPath()
            lines.lineWidth = 0.83
            lines.lineCapStyle = .round
            lines.lineJoinStyle = .round
            func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
                lines.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: x1, y: y1),
                            controlPoint2: NSPoint(x: x2, y: y2))
            }

            lines.move(to: NSPoint(x: 2.8, y: 18.1))
            curve(5.2, 15.7, 4.5, 13.6, 3, 12)
            curve(-0.8, 8, 2.8, 2.4, 9.2, 1.6)
            curve(15.3, 0.9, 20.2, 5.4, 18.1, 10.9)
            curve(16.7, 14.7, 12.1, 15.7, 8.7, 15)
            curve(6.2, 14.55, 5.1, 16.85, 2.8, 18.1)
            lines.close()

            lines.move(to: NSPoint(x: 3, y: 12))
            curve(-0.24, 8.35, 3.85, 3.55, 9.75, 3.18)
            curve(15.8, 2.46, 20.15, 6.6, 17.5, 10.88)
            curve(15.8, 13.4, 12.4, 13.87, 8.9, 13.52)
            curve(6.15, 13.22, 5.6, 16.4, 2.98, 17.94)

            lines.move(to: NSPoint(x: 3, y: 12))
            curve(0.45, 8.9, 4.8, 4.5, 10.1, 4.85)
            curve(16.2, 4.4, 20, 8.2, 16.65, 10.9)
            curve(14.5, 12.8, 11.95, 12.1, 9.2, 12.1)
            curve(6.4, 12.1, 5.85, 15.4, 3.05, 17.9)
            NSColor.black.setStroke()
            lines.stroke()

            if showUpgrade, let context = NSGraphicsContext.current?.cgContext {
                // Leave a transparent gap between the plus and the contours.
                let badge = NSRect(x: 10, y: 10, width: 10, height: 10)
                context.saveGState()
                context.addEllipse(in: badge)
                context.clip()
                context.clear(badge)
                context.restoreGState()
                NSColor.black.setFill()
                NSRect(x: 12, y: 14, width: 6, height: 2).fill()
                NSRect(x: 14, y: 12, width: 2, height: 6).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = showUpgrade ? "Catchwind, model suggestion available" : "Catchwind"
        return image
    }
}
