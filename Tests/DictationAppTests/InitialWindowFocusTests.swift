import AppKit
import Testing
@testable import DictationRadar

@MainActor @Suite struct InitialWindowFocusTests {
    private final class Control: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private func nextTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test func onlyTheFirstActivationOfEachPresentationClearsAutomaticFocus() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        let content = try #require(window.contentView)
        let control = Control()
        content.addSubview(control)
        content.addSubview(InitialWindowFocus.Observer())
        let center = NotificationCenter.default

        center.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(window.makeFirstResponder(control))
        await nextTurn()
        #expect(window.firstResponder === window)

        // A user's choice must survive a sheet closing or a return from another app.
        #expect(window.makeFirstResponder(control))
        center.post(name: NSWindow.didBecomeKeyNotification, object: window)
        await nextTurn()
        #expect(window.firstResponder === control)

        center.post(name: NSWindow.willCloseNotification, object: window)
        center.post(name: NSWindow.didBecomeKeyNotification, object: window)
        await nextTurn()
        #expect(window.firstResponder === window)
    }
}
