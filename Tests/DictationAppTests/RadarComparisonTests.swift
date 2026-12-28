import Foundation
import Testing
@testable import DictationCore
@testable import DictationRadar

@MainActor @Suite struct RadarComparisonTests {
    private func model(_ id: String) -> CatalogModel {
        CatalogModel(id: id, leaderboardId: id, displayName: id, license: "MIT", languages: ["en"],
                     minEngine: "0.6.0", quant: "Q8_0", file: "\(id).gguf", revision: "test",
                     url: URL(string: "https://example.invalid/model")!, sha256: String(repeating: "0", count: 64), bytes: 100)
    }

    private func result(reason: RadarReason = .moreAccurate, ms: Double = 80,
                        errors: Int? = nil) -> ModelComparison {
        let a = ClipTimings(shortClip: [40], longClip: [100])
        let b = ClipTimings(shortClip: [40], longClip: [ms])
        let verdict = ABTiming.verdict(active: a, candidate: b,
            activeVoice: errors.map { _ in WordErrors(errors: 1, words: 12) },
            candidateVoice: errors.map { WordErrors(errors: $0, words: 12) })
        let report = ABTester.Result(active: a, candidate: b, activeVoice: nil, candidateVoice: nil,
                                     voiceSamples: [], verdict: verdict)
        let other = model("new")
        let recommendation = RadarCandidate(model: other, reason: reason, averageWER: 4, gain: 1, setWins: 8, setCount: 9)
        return ModelComparison(active: model("current"), candidate: other, result: report, recommendation: recommendation)
    }

    @Test func cautionsReflectBothLocalTestsAndTheReasonRadarSuggestedAModel() {
        #expect(result().caution == nil)
        #expect(result(errors: 1).caution == nil)
        #expect(result(reason: .faster, ms: 99).caution == nil)
        #expect(result(reason: .faster, ms: 100).caution?.contains("wasn’t faster") == true)
        #expect(result(reason: .smaller, ms: 100).caution == nil)
        #expect(result(ms: 500).caution?.contains("speed target") == true)
        #expect(result(errors: 2).caution?.contains("more word errors") == true)
        let both = result(ms: 500, errors: 2)
        #expect(both.caution?.contains("more word errors") == true)
        #expect(both.caution?.contains("speed target") == true)
        var manual = both
        manual.recommendation = nil
        #expect(manual.caution == nil)
    }

    @Test func aStaleTestDoesNotOfferToSwitch() {
        let report = result()
        func row(_ id: String, _ status: AppModel.ModelStatus) -> AppModel.ModelRow {
            .init(id: id, displayName: id, detail: "", sizeText: "", status: status, isDefault: false, averageWER: nil)
        }
        #expect(report.stillCurrent(in: [row("current", .active), row("new", .installed)]))
        #expect(!report.stillCurrent(in: [row("current", .activeNotLoaded), row("new", .installed)]))
        #expect(!report.stillCurrent(in: [row("other", .active), row("new", .installed)]))
        #expect(!report.stillCurrent(in: [row("current", .active), row("new", .notInstalled)]))
        #expect(!report.stillCurrent(in: [row("current", .active)]))
    }

    @Test func recommendationsGiveVoiceOverTheCountAndRateAndNameTheReferenceSource() {
        let report = result()
        #expect(report.spokenScore(.init(errors: 1, words: 92)) == "1 word error, 1.1 percent word error rate")
        #expect(report.spokenScore(.init(errors: 0, words: 92)) == "0 word errors, 0.0 percent word error rate")
        #expect(report.reference?.hasPrefix("Leaderboard reference") == true)
        #expect(result(reason: .smaller).reference?.hasPrefix("Size from catalog, WER from leaderboard") == true)
        #expect(result(reason: .faster).reference?.hasPrefix("Speed from catalog, WER from leaderboard") == true)
    }

    @Test func aSeparateDownloadOrDictationDefersTheSwitchWithoutLosingTheTest() {
        let name = "Catchwind.Busy.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let ui = AppModel(settings: SettingsStore(defaults: defaults))
        let report = result()
        ui.comparison = report
        ui.radarTestError = "Choose a working model."
        ui.models = [
            .init(id: "current", displayName: "current", detail: "", sizeText: "", status: .active,
                  isDefault: true, averageWER: nil),
            .init(id: "new", displayName: "new", detail: "", sizeText: "", status: .installed,
                  isDefault: false, averageWER: nil)
        ]
        #expect(ui.radarTestError == nil)
        #expect(report.switchBlocked(in: ui) == nil)
        ui.canChangeModel = false
        #expect(report.switchBlocked(in: ui) != nil)
        ui.canChangeModel = true
        ui.dictation = .transcribing
        #expect(report.switchBlocked(in: ui) != nil)
        ui.dictation = .ready
        #expect(ui.comparison?.id == report.id && report.switchBlocked(in: ui) == nil)
        ui.radarTestError = "Couldn’t test the prior suggestion."
        ui.suggestion = .init(modelID: "next", displayName: "Next", kind: "Faster", figures: [], summary: "", sizeText: "")
        #expect(ui.radarTestError == nil)
    }

    @Test func cancellationBeforeTheFirstClipReleasesTheComparisonAndUpdateGate() async throws {
        let name = "Catchwind.Stop.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let ui = AppModel(settings: SettingsStore(defaults: defaults))
        let fixture = VoiceSampleStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(name))
        var states: [Bool] = []
        ui.comparisonActivityChanged = { [weak ui] active in
            states.append(active)
            if active { ui?.comparisonTask?.cancel() }
        }
        do {
            _ = try await ui.testModels(activePath: "", candidatePath: "", voice: fixture)
            Issue.record("A cancelled test must not return a verdict.")
        } catch is CancellationError {}
        #expect(ui.comparisonTask == nil && states == [true, false])
    }

    @Test func aTestFinishingOutsideSettingsWaitsForTheUserToComeBack() {
        let name = "Catchwind.Radar.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let ui = AppModel(settings: SettingsStore(defaults: defaults))
        let report = result()
        ui.comparison = report
        #expect(ui.pendingComparisonID(windowIsKey: false) == nil)
        for mode in [AppModel.Dictation.listening, .handsFree, .transcribing] {
            ui.dictation = mode
            #expect(ui.pendingComparisonID(windowIsKey: true) == nil)
        }
        ui.dictation = .ready
        ui.voiceRecordingPrompt = 0
        #expect(ui.pendingComparisonID(windowIsKey: true) == nil)
        ui.voiceRecordingPrompt = nil
        #expect(ui.pendingComparisonID(windowIsKey: true) == report.id)
        #expect(!ui.canStartVoiceSample)
        ui.comparison = nil
        #expect(ui.pendingComparisonID(windowIsKey: true) == nil)
        #expect(ui.canStartVoiceSample)
    }

    @Test func correctingAWordTemporarilyHidesTheComparisonWithoutDiscardingIt() {
        let name = "Catchwind.Radar.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let ui = AppModel(settings: SettingsStore(defaults: defaults))
        let report = result()
        ui.comparison = report
        let presented = ui.pendingComparisonID(windowIsKey: true)
        #expect(ui.presentedComparison(presented)?.id == report.id)
        ui.fixing = AppModel.HistoryItem(id: UUID(), date: Date(), text: "example", audioSeconds: 1,
                                         modelName: nil, milliseconds: 1)
        #expect(ui.presentedComparison(presented) == nil)
        ui.dismissComparison(presented)
        #expect(ui.comparison?.id == report.id)
        ui.fixing = nil
        #expect(ui.pendingComparisonID(windowIsKey: false) == nil)
        #expect(ui.pendingComparisonID(windowIsKey: true) == report.id)
        ui.dismissComparison(UUID())
        #expect(ui.comparison?.id == report.id)
        ui.dismissComparison(presented)
        #expect(ui.comparison == nil)
    }

    @Test func aRemovedModelNeverTurnsALocalTestOrSwitchIntoADownload() async throws {
        let candidate = model("removed")
        let catalog = RuntimeCatalog(schema: 1, engine: "test", engineVersion: "0.6.0", models: [candidate])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: root)
        let local = RadarTestRequest(modelID: candidate.id, installed: true)
        #expect(local.title == "Test on This Mac")
        #expect(!local.allowDownload)
        var started = false
        manager.onChange = { [weak manager] in
            if manager?.downloadFraction(for: candidate.id) != nil { started = true }
        }
        let missing = ModelStoreError.notInstalled(candidate.displayName)
        do {
            try await manager.prepare(candidate, allowDownload: local.allowDownload)
            Issue.record("Testing a missing model should fail")
        } catch let problem as ModelStoreError {
            #expect(problem == missing)
        }
        var message: String?
        manager.onMessage = { message = $0 }
        await manager.select(candidate, allowDownload: false)
        #expect(message == missing.errorDescription)
        #expect(!started && !manager.isBusy && manager.activeModel == nil)
        let absent = RadarTestRequest(modelID: candidate.id, installed: false)
        #expect(absent.title == "Download and Test")
        #expect(absent.allowDownload)
    }

    @Test func busyAndUnloadedModelsNeverStartADownloadOrSwitch() async throws {
        let name = "Catchwind.Radar.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let ui = AppModel(settings: SettingsStore(defaults: defaults))
        let report = result()
        let recommendation = try #require(report.recommendation)
        let catalog = RuntimeCatalog(schema: 1, engine: "test", engineVersion: "0.6.0",
                                     models: [report.active, report.candidate])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let manager = ModelManager(catalog: catalog, engine: TranscriptionEngine(), directory: root)
        let samples = VoiceSampleStore(directory: root.appendingPathComponent("voice"))
        var panes: [SettingsPane] = []
        var messages: [String] = []
        ui.open = { panes.append($0) }
        manager.onMessage = { messages.append($0) }
        manager.isDictating = { true }
        await TryCandidateFlow.run(recommendation, models: manager, model: ui, voice: samples)
        manager.isDictating = { false }
        manager.transcribingFile = true
        await TryCandidateFlow.run(recommendation, models: manager, model: ui, voice: samples)
        manager.transcribingFile = false
        manager.isTesting = true
        await TryCandidateFlow.run(recommendation, models: manager, model: ui, voice: samples)
        manager.isTesting = false
        #expect(panes.isEmpty && messages.count == 3)
        ui.comparison = report
        await TryCandidateFlow.run(recommendation, models: manager, model: ui, voice: samples)
        #expect(ui.comparison?.id == report.id)
        #expect(ui.radarTestError == nil)
        ui.comparison = nil
        await TryCandidateFlow.run(recommendation, models: manager, model: ui, voice: samples)
        #expect(panes == [.radar, .radar])
        #expect(ui.radarTestError?.contains("Choose a working model") == true)
        #expect(ui.radarTesting == nil && !ui.comparing && !manager.isTesting)
        #expect(manager.activeModel == nil && !manager.store.isInstalled(recommendation.model))
    }
}
