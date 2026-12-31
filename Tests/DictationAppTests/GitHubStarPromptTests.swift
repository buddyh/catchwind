import AppKit
import Testing
@testable import DictationRadar

@MainActor
struct GitHubStarPromptTests {
    @Test func waitsForSixAndRemembersDismissal() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: SettingsStore(defaults: defaults))
        model.settings.keepHistory = false
        let prompt = model.settings.starPrompt
        for _ in 0..<5 { prompt.recordTranscription() }
        #expect(!prompt.canWait(in: model, focused: true))
        prompt.recordTranscription()
        #expect(GitHubStarPrompt(defaults: defaults).canWait(in: model, focused: true))
        #expect(!prompt.canWait(in: model, focused: false))
        model.dictation = .listening
        #expect(!prompt.canWait(in: model, focused: true))
        model.dictation = .ready
        model.pane = .about
        #expect(!prompt.canWait(in: model, focused: true))
        model.pane = .today
        model.fileProblem = "Unreadable file"
        #expect(!prompt.canWait(in: model, focused: true))
        model.fileProblem = nil
        let wait = Task { await prompt.waitForIdle(in: model) }
        await Task.yield()
        wait.cancel()
        await wait.value
        #expect(!prompt.showing)
        await prompt.waitForIdle(in: model, delay: .milliseconds(10))
        #expect(prompt.showing)
        #expect(!prompt.canWait(in: model, focused: true))
        prompt.dismiss()
        #expect(!prompt.showing)
        let relaunched = GitHubStarPrompt(defaults: defaults)
        for _ in 0..<10 { relaunched.recordTranscription() }
        #expect(!relaunched.canWait(in: model, focused: true))
    }
}
