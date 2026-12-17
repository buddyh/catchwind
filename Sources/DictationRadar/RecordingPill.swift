import AppKit

/// A small floating capsule near the bottom of the screen. It never takes
/// focus, so the app you are dictating into stays active.
@MainActor
final class RecordingPill {
    enum Mode { case listening, transcribing }

    private let panel: NSPanel
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var hideTask: Task<Void, Never>?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 150, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 17
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.frame = NSRect(x: 16, y: 12, width: 10, height: 10)

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.frame = NSRect(x: 34, y: 8, width: 110, height: 18)

        background.addSubview(dot)
        background.addSubview(label)
        panel.contentView = background
    }

    func show(_ mode: Mode) {
        hideTask?.cancel()
        switch mode {
        case .listening:
            label.stringValue = "Listening"
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        case .transcribing:
            label.stringValue = "Transcribing"
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        }
        position()
        panel.orderFrontRegardless()
    }

    /// Show a short message, then hide.
    func flash(_ message: String, seconds: Double = 2.5) {
        label.stringValue = message
        dot.layer?.backgroundColor = NSColor.systemGray.cgColor
        let width = min(420, max(150, label.intrinsicContentSize.width + 52))
        panel.setContentSize(NSSize(width: width, height: 34))
        label.frame.size.width = width - 44
        position()
        panel.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
        panel.setContentSize(NSSize(width: 150, height: 34))
        label.frame.size.width = 110
    }

    private func position() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24))
    }
}
