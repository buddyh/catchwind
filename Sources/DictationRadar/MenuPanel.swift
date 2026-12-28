import AppKit
import SwiftUI

/// The panel under the menu bar icon.
///
/// It never activates the app, so the app you dictate into keeps its place.
/// It does take the keyboard while open, so it must close before text is pasted.
@MainActor
final class MenuPanel: NSObject, NSWindowDelegate {
    private let panel: KeyPanel
    private let model: AppModel
    private weak var button: NSStatusBarButton?
    private var clickMonitor: Any?
    private var lastClosed = ContinuousClock.now - .seconds(1)

    init(model: AppModel, button: NSStatusBarButton?) {
        self.model = model
        self.button = button
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.close() }
    }

    func toggle() { panel.isVisible ? close() : show() }

    func close() {
        guard panel.isVisible else { return }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        panel.orderOut(nil)
        lastClosed = .now
        panel.contentView = nil // stops the drawing
        button?.highlight(false)
    }

    /// Wait until macOS has given the keyboard back to the app behind the panel.
    func waitForKeyboardReturn() async {
        let left = Duration.milliseconds(150) - (.now - lastClosed)
        if left > .zero { try? await Task.sleep(for: left) }
    }

    private func show() {
        guard let buttonFrame else { return }
        model.refresh()
        let hosting = NSHostingView(rootView: MenuPanelView(model: model) { [weak self] in self?.close() })
        panel.contentView = hosting
        let size = hosting.fittingSize
        var origin = NSPoint(x: buttonFrame.midX - size.width / 2, y: buttonFrame.minY - size.height - 6)
        if let screen = button?.window?.screen?.visibleFrame {
            origin.x = max(screen.minX + 8, min(origin.x, screen.maxX - size.width - 8))
            origin.y = max(screen.minY + 8, origin.y)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil) // no button starts out selected
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeUnlessOnButton() }
        }
        // The button drops its highlight when this click ends.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.button?.highlight(true)
        }
    }

    func windowDidResignKey(_ notification: Notification) { closeUnlessOnButton() }

    /// A click on the icon also ends up in `toggle`, which would open the panel again.
    private func closeUnlessOnButton() {
        if let buttonFrame, NSMouseInRect(NSEvent.mouseLocation, buttonFrame, false), NSEvent.pressedMouseButtons != 0 { return }
        close()
    }

    private var buttonFrame: NSRect? {
        guard let button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}

private final class KeyPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

struct MenuPanelView: View {
    let model: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WindlineView(mode: model.dictation.windline, levels: model.levels)
                .frame(height: 76)
            VStack(alignment: .leading, spacing: 10) {
                state
                    .font(.callout)
                    .foregroundStyle(.secondary)
                transcript
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            if let notice = model.notices.first {
                Divider()
                NoticeRow(notice: notice, model: model, beforeAction: close)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
            }
            Divider()
            HStack(spacing: 12) {
                Button("Open") { go(to: .today) }.accessibilityLabel("Open Catchwind")
                Button("Leaderboard") { go(to: .radar) }
                Button("Settings") { go(to: .general) }
                    .keyboardShortcut(",")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .font(.system(size: 13))
        .frame(width: 332)
        .background(Color.paper)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .tint(.wind)
    }

    private func go(to pane: SettingsPane) {
        close()
        model.open(pane)
    }

    @ViewBuilder private var state: some View {
        switch model.dictation {
        case .ready:
            if model.readyToDictate { HotkeyHint(model: model) }
            else { Text("Catchwind") }
        case .transcribing: Text("Transcribing on this Mac")
        case .listening, .handsFree:
            HStack(spacing: 14) {
                Text(model.dictation == .handsFree ? "Hands-free" : "Listening")
                Spacer()
                Button(model.settings.copyOnly ? "Stop and Copy" : "Stop and Paste") {
                    close()
                    model.stopDictation()
                }
                Button("Cancel") {
                    close()
                    model.cancelDictation()
                }
            }
        }
    }

    @ViewBuilder private var transcript: some View {
        if let last = model.history.first {
            Text(last.text)
                .font(.words(18))
                .lineSpacing(3)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            TranscriptActions(item: last, model: model) { go(to: .today) }
        } else {
            Text(model.settings.keepHistory ? "Your words will show here." : "History is off.")
                .font(.words(18))
                .foregroundStyle(.secondary)
        }
    }
}
