import DictationCore
import Foundation

/// Keep the displayed action and its target together. A file or suggestion
/// can change after the menu opens, before the user chooses the item.
struct RadarTestRequest {
    let modelID: String
    let installed: Bool

    var title: String { installed ? "Test on This Mac" : "Download and Test" }
    var allowDownload: Bool { !installed }
}

/// "Download and Test" verifies the candidate before timing it. Selection is
/// a separate, explicit action on the same sheet as Models > Compare.
@MainActor
enum TryCandidateFlow {
    static func run(_ candidate: RadarCandidate, models: ModelManager, model: AppModel,
                    allowDownload: Bool = false, voice: VoiceSampleStore = ABTester.voiceStore) async {
        guard !models.isDictating() else {
            models.onMessage?("Finish recording before testing a model")
            return
        }
        guard !models.isTesting, !models.isBusy, model.canPresentComparison else {
            models.onMessage?("Finish the current operation before testing a model")
            return
        }
        // Open now, in response to the click. Never activate the app at the end of a download.
        model.open(.radar)
        guard model.comparison == nil else { return }
        guard let active = models.activeModel, models.isLoaded(active) else {
            model.radarTestError = "Choose a working model in Models before starting a test."
            return
        }
        guard active.id != candidate.model.id else { return }
        model.radarTestError = nil
        model.radarTesting = candidate.model
        models.isTesting = true
        defer {
            model.radarTesting = nil
            model.comparing = false
            models.isTesting = false
        }
        do {
            try await models.prepare(candidate.model, allowDownload: allowDownload)
            model.comparing = true
            let result = try await model.testModels(
                activePath: models.store.fileURL(for: active).path,
                candidatePath: models.store.fileURL(for: candidate.model).path,
                voice: voice
            )
            model.comparison = ModelComparison(active: active, candidate: candidate.model, result: result,
                                               recommendation: candidate)
        } catch is CancellationError {
            // A cancelled test has no verdict and never changes the selection.
        } catch ModelStoreError.notInstalled {
            model.radarTestError = "The model file changed or moved. Choose Download and Test to get a new copy."
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            model.radarTestError = "Couldn’t test \(candidate.model.displayName). \(reason) Your current model is still in use."
        }
    }
}
