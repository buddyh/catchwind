import AppKit
import ApplicationServices
import Carbon.HIToolbox
import DictationCore

/// Inserts dictated text by pasting. Puts the user's clipboard back afterwards
/// unless Settings says to leave the dictated text on it.
@MainActor
final class TextInserter {
    private let settings: SettingsStore

    private let pasteboard: NSPasteboard
    private let readFocus: @MainActor () -> FocusSnapshot?
    private let secureInput: @MainActor () -> Bool
    private let postPaste: @MainActor (Int32) -> Bool

    init(settings: SettingsStore = .shared, pasteboard: NSPasteboard = .general,
         readFocus: @escaping @MainActor () -> FocusSnapshot? = { TextInserter.focus() },
         secureInput: @escaping @MainActor () -> Bool = { IsSecureEventInputEnabled() },
         postPaste: @escaping @MainActor (Int32) -> Bool = TextInserter.sendCommandV) {
        self.settings = settings
        self.pasteboard = pasteboard
        self.readFocus = readFocus
        self.secureInput = secureInput
        self.postPaste = postPaste
    }

    enum Outcome: Equatable {
        case pasted
        case leftOnClipboard(String)
        case copyFailed(String)
        case refused(String)
    }

    /// Delay before restoring the clipboard, so the target app has read the paste.
    private let restoreDelay: Duration = .milliseconds(400)
    private var pendingRestore: Task<Void, Never>?

    /// A password must stay protected even when the app or its window can't be queried.
    private static let protectedFocus = FocusSnapshot(processID: -1, elementID: nil, isSecureField: true)

    /// Record which app and field had focus. Call on hotkey down.
    func snapshotFocus() -> FocusSnapshot? {
        if secureInput() { return Self.protectedFocus }
        let result = readFocus()
        return secureInput() ? Self.protectedFocus : result
    }

    /// A stalled target must not hold the status menu open while we wait for AX.
    static func focusForMenu() -> FocusSnapshot? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        return focus(timeout: 0.04)
    }

    private static func focus(timeout: Float? = nil) -> FocusSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        if let timeout, AXUIElementSetMessagingTimeout(appElement, timeout) != .success { return nil }
        var timedOut = false
        func read(_ key: String) -> AXUIElement? {
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(appElement, key as CFString, &value)
            if status == .cannotComplete { timedOut = true }
            guard status == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        let field = read(kAXFocusedUIElementAttribute)
        if timedOut { return protectedFocus }
        if let field {
            if let timeout, AXUIElementSetMessagingTimeout(field, timeout) != .success { return nil }
            if isSecure(field) { return protectedFocus }
        }
        let window = read(kAXFocusedWindowAttribute)
        if timedOut { return nil }
        return FocusSnapshot(processID: pid, elementID: field.map { Int(CFHash($0)) },
                             isSecureField: false, windowID: window.map { Int(CFHash($0)) })
    }

    /// `accepted` runs as soon as the text is accepted for pasting or the
    /// clipboard, before any wait to restore the clipboard, and never for
    /// refused text.
    /// `interrupted` leaves the text on the clipboard instead of pasting it.
    func insert(_ text: String, startedIn start: FocusSnapshot?, interrupted: Bool = false,
                explicitPaste: Bool = false, accepted: () -> Void = {}) async -> Outcome {
        // Manual and live pastes share this inserter. Take the next snapshot only
        // after the previous paste has given the clipboard back to its owner.
        while let pendingRestore { await pendingRestore.value }
        func destination() -> InsertionDecision {
            let target = InsertionPolicy.decide(atKeyDown: start, now: readFocus(),
                                                secureInputActive: secureInput(), interrupted: interrupted)
            guard target == .paste, settings.copyOnly, !explicitPaste else { return target }
            return .clipboardOnly(reason: "Copied to the clipboard.")
        }
        var decision = destination()
        let restore = settings.restoreClipboard
        let oldCount = pasteboard.changeCount
        // Reading promised pasteboard data may take time. Check the destination again after that
        // read, before touching history, replacing the clipboard or posting any keystrokes.
        let saved = restore && decision == .paste ? savePasteboard(pasteboard) : []
        if restore && decision == .paste { decision = destination() }
        if case .refuse(let reason) = decision { return .refused(reason) }
        guard oldCount == pasteboard.changeCount else {
            accepted()
            return .copyFailed("The clipboard changed. Nothing was pasted.")
        }
        let cleared = pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            if pasteboard.changeCount == cleared && !saved.isEmpty { restorePasteboard(pasteboard, items: saved) }
            accepted()
            return .copyFailed("Couldn't copy the dictation. Nothing was pasted.")
        }
        if case let .clipboardOnly(reason) = decision {
            accepted()
            return .leftOnClipboard(reason)
        }
        let ours = pasteboard.changeCount
        guard let start, postPaste(start.processID) else {
            accepted()
            return .leftOnClipboard("Couldn't paste into this app. The text is on the clipboard.")
        }
        accepted()
        guard restore else { return .pasted }
        let restoreTask = Task {
            try? await Task.sleep(for: restoreDelay)
            if ClipboardRestorePolicy.shouldRestore(changeCountAfterOurWrite: ours, currentChangeCount: pasteboard.changeCount) {
                restorePasteboard(pasteboard, items: saved)
            }
            pendingRestore = nil
        }
        pendingRestore = restoreTask
        await restoreTask.value
        return .pasted
    }

    private static func isSecure(_ element: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if status == .cannotComplete { return true }
        if status == .success,
           let subrole = subrole as? String, subrole == (kAXSecureTextFieldSubrole as String) {
            return true
        }
        return false
    }

    private static func sendCommandV(to pid: Int32) -> Bool {
        guard AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              !IsSecureEventInputEnabled() else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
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
