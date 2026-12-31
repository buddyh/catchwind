import SwiftUI

/// Start a button-first window or sheet without preselecting a button. AppKit
/// can then draw its normal focus ring as soon as the user navigates with Tab.
struct InitialWindowFocus: NSViewRepresentable {
    func makeNSView(context: Context) -> Observer { Observer() }
    func updateNSView(_ nsView: Observer, context: Context) {}

    final class Observer: NSView {
        private var presented = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            center.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            presented = false
            guard let window else { return }
            center.addObserver(self, selector: #selector(startWithoutSelection),
                               name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(self, selector: #selector(reset),
                               name: NSWindow.willCloseNotification, object: window)
            if window.isKeyWindow { startWithoutSelection() }
        }

        // The settings window survives closing. Only reset for a new presentation,
        // preserving deliberate focus across app switches and sheet dismissal.
        @objc private func reset() { presented = false }

        @objc private func startWithoutSelection() {
            guard !presented else { return }
            presented = true
            // SwiftUI can choose its initial key view later in this activation,
            // especially when launching from the menu bar as an accessory app.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, self.presented, let window, self.window === window,
                      !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(nil)
            }
        }
    }
}
