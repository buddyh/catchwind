import AppKit
import ApplicationServices
import Carbon.HIToolbox
import DictationCore

/// Inserts dictated text by pasting. Puts the user's clipboard back afterwards
/// unless Settings says to leave the dictated text on it.
@MainActor
final class TextInserter {
    private let settings: SettingsStore

    init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    enum Outcome: Equatable {
        case pasted
        case leftOnClipboard(String)
        case refused(String)
    }

    /// Delay before restoring the clipboard, so the target app has read the paste.
    private let restoreDelay: Duration = .milliseconds(400)

    /// Record which app and field had focus. Call on hotkey down.
    func snapshotFocus() -> FocusSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused)
        guard status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return FocusSnapshot(processID: pid, elementID: nil, isSecureField: false)
        }
        let element = focused as! AXUIElement
        return FocusSnapshot(processID: pid, elementID: Int(CFHash(element)), isSecureField: isSecure(element))
    }

    /// `accepted` runs as soon as the text is accepted for pasting or the
    /// clipboard, before any wait to restore the clipboard, and never for
    /// refused text.
    /// `interrupted` leaves the text on the clipboard instead of pasting it.
    func insert(_ text: String, startedIn start: FocusSnapshot?, interrupted: Bool = false,
                accepted: () -> Void = {}) async -> Outcome {
        let decision = InsertionPolicy.decide(
            atKeyDown: start,
            now: snapshotFocus(),
            secureInputActive: IsSecureEventInputEnabled(),
            interrupted: interrupted
        )
        let pasteboard = NSPasteboard.general
        if case .refuse = decision {} else { accepted() }

        switch decision {
        case let .refuse(reason):
            return .refused(reason)

        case let .clipboardOnly(reason):
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return .leftOnClipboard(reason)

        case .paste:
            // Read the setting once, so a change mid-paste can't drop the saved clipboard.
            let restore = settings.restoreClipboard
            let saved = restore ? savePasteboard(pasteboard) : []
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            let ours = pasteboard.changeCount
            sendCommandV()
            guard restore else { return .pasted }
            try? await Task.sleep(for: restoreDelay)
            if ClipboardRestorePolicy.shouldRestore(changeCountAfterOurWrite: ours, currentChangeCount: pasteboard.changeCount) {
                restorePasteboard(pasteboard, items: saved)
            }
            return .pasted
        }
    }

    private func isSecure(_ element: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
           let subrole = subrole as? String, subrole == (kAXSecureTextFieldSubrole as String) {
            return true
        }
        return false
    }

    private func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }

    private func savePasteboard(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { dict[type] = data }
            }
            return dict
        }
    }

    private func restorePasteboard(_ pb: NSPasteboard, items: [[NSPasteboard.PasteboardType: Data]]) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        let restored = items.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            return item
        }
        pb.writeObjects(restored)
    }
}
