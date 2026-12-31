import AppKit

/// Reuse the app's small icon representations without resizing the Dock icon.
@MainActor
enum MenuBarIcon {
    static let ready = makeIcon()
    static let upgrade = makeIcon(showUpgrade: true)

    private static func makeIcon(showUpgrade: Bool = false) -> NSImage {
        let icon = Bundle.main.url(forResource: "Catchwind", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            icon.draw(in: rect)
            if showUpgrade {
                let badge = NSRect(x: 10, y: 0, width: 10, height: 10)
                NSColor(srgbRed: 0, green: 0.39, blue: 0.41, alpha: 1).setFill()
                NSBezierPath(ovalIn: badge).fill()
                NSColor.white.setFill()
                NSRect(x: 12, y: 4, width: 6, height: 2).fill()
                NSRect(x: 14, y: 2, width: 2, height: 6).fill()
            }
            return true
        }
        image.accessibilityDescription = showUpgrade ? "Catchwind, model suggestion available" : "Catchwind"
        return image
    }
}
