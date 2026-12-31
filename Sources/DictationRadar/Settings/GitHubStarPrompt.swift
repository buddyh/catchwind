import SwiftUI

/// Counts completed transcriptions locally, even with transcript history off.
/// The prompt never checks a GitHub account or sends a star on the user's behalf.
@MainActor @Observable
final class GitHubStarPrompt {
    private static let countKey = "GitHubStarTranscriptions"
    private static let dismissedKey = "GitHubStarDismissed"
    private static let threshold = 6
    private let defaults: UserDefaults
    private var count: Int
    private var dismissed: Bool
    private(set) var showing = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        count = defaults.integer(forKey: Self.countKey)
        dismissed = defaults.bool(forKey: Self.dismissedKey)
    }

    func recordTranscription() {
        guard !dismissed, count < Self.threshold else { return }
        count += 1
        defaults.set(count, forKey: Self.countKey)
    }

    func dismiss() {
        showing = false
        dismissed = true
        defaults.set(true, forKey: Self.dismissedKey)
        defaults.removeObject(forKey: Self.countKey)
    }

    func canWait(in model: AppModel, focused: Bool) -> Bool {
        focused && !dismissed && !showing && count >= Self.threshold
            && model.pane != .about && model.canPresentComparison && model.canStartVoiceSample
            && model.fileProblem == nil && !model.shortcutRecording.isRecording
    }

    /// SwiftUI cancels this wait if the window loses focus or starts work.
    func waitForIdle(in model: AppModel, delay: Duration = .seconds(30)) async {
        guard canWait(in: model, focused: true) else { return }
        var deadline = ContinuousClock.now + delay
        let monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .flagsChanged]
        ) { event in
            deadline = ContinuousClock.now + delay
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        do {
            repeat { try await Task.sleep(until: deadline, clock: .continuous) }
            while ContinuousClock.now < deadline
            try Task.checkCancellation()
            if canWait(in: model, focused: true) { showing = true }
        } catch { return }
    }
}

struct GitHubStarLink: View {
    let prompt: GitHubStarPrompt
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 6) {
            Text("Like Catchwind?")
            Button {
                prompt.dismiss()
                openURL(URL(string: "https://github.com/buddyh/catchwind")!)
            } label: {
                Label("Star us on GitHub", systemImage: "star")
            }
            .buttonStyle(.link)
            .help("Open the Catchwind repository on GitHub")
        }
    }
}
