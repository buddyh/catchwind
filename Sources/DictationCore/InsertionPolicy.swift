import Foundation

/// What we knew about the focused text field when the hotkey went down.
public struct FocusSnapshot: Equatable, Sendable {
    public var processID: Int32
    /// An opaque identity for the focused accessibility element (its CFHash), if any.
    public var elementID: Int?
    /// Some apps expose only a window. A second window in the same app is a different target.
    public var windowID: Int?
    public var isSecureField: Bool

    public init(processID: Int32, elementID: Int?, isSecureField: Bool, windowID: Int? = nil) {
        self.processID = processID
        self.elementID = elementID
        self.isSecureField = isSecureField
        self.windowID = windowID
    }
}

public enum InsertionDecision: Equatable, Sendable {
    /// Paste into the field that was focused at key-down.
    case paste
    /// Focus moved, so leave the text on the clipboard and tell the user.
    case clipboardOnly(reason: String)
    /// Never type dictated text into a password field.
    case refuse(reason: String)
}

public enum InsertionPolicy {
    public static func decide(
        atKeyDown start: FocusSnapshot?,
        now current: FocusSnapshot?,
        secureInputActive: Bool,
        interrupted: Bool = false
    ) -> InsertionDecision {
        // Interrupted dictation is never typed, so where the focus is now
        // doesn't matter. The lock screen turns secure input on, and that
        // must not throw the user's words away.
        if interrupted, start?.isSecureField != true {
            return .clipboardOnly(reason: "Dictation was interrupted. The text is on the clipboard.")
        }
        if secureInputActive || start?.isSecureField == true || current?.isSecureField == true {
            return .refuse(reason: "Password field. Nothing was typed.")
        }
        guard let start, let current else {
            return .clipboardOnly(reason: "No text field found. The text is on the clipboard.")
        }
        if start.processID != current.processID {
            return .clipboardOnly(reason: "You switched apps. The text is on the clipboard.")
        }
        // If both reads lack an element, keep supporting terminals with no AX text field.
        // Losing a previously known field or window is different: we can no longer confirm it.
        if start.windowID != current.windowID || start.elementID != current.elementID {
            return .clipboardOnly(reason: "Focus moved. The text is on the clipboard.")
        }
        return .paste
    }
}

public enum ClipboardRestorePolicy {
    /// Restore the user's previous clipboard only if nobody has written to it
    /// since we placed the dictated text there.
    public static func shouldRestore(changeCountAfterOurWrite ours: Int, currentChangeCount: Int) -> Bool {
        ours == currentChangeCount
    }
}
