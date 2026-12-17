import AppKit
import DictationCore

/// "Download and Test": fetch the candidate, time it against the active model
/// on this Mac, then ask before switching. Nothing switches without a click.
@MainActor
enum TryCandidateFlow {
    static func run(_ candidate: RadarCandidate, models: ModelManager, flash: @escaping (String) -> Void) async {
        guard !models.isTesting else {
            flash("A model test is already running")
            return
        }
        guard let active = models.activeModel, models.isLoaded(active) else {
            flash("Load a model first")
            return
        }
        models.isTesting = true
        defer { models.isTesting = false }
        do {
            flash("Downloading \(candidate.model.displayName)…")
            try await models.prepare(candidate.model)
            flash("Timing both models on this Mac…")
            let result = try await ABTester.run(
                activePath: models.store.fileURL(for: active).path,
                candidatePath: models.store.fileURL(for: candidate.model).path
            )
            if ask(candidate: candidate, active: active, result: result) {
                models.isTesting = false
                await models.select(candidate.model)
            }
        } catch is CancellationError {
            flash("Busy with another model change")
        } catch {
            flash((error as? LocalizedError)?.errorDescription ?? "Couldn't test \(candidate.model.displayName)")
        }
    }

    /// Returns true when the user chooses to switch.
    private static func ask(candidate: RadarCandidate, active: CatalogModel, result: ABTester.Result) -> Bool {
        let v = result.verdict
        let alert = NSAlert()
        alert.messageText = v.passes
            ? "Ready to switch to \(candidate.model.displayName)"
            : "\(candidate.model.displayName) is slower on this Mac than the switch rule allows"
        alert.informativeText = """
        Accuracy (Open ASR Leaderboard reference): \(String(format: "%.2f", candidate.gain)) points lower average WER than \(active.displayName), better on \(candidate.setWins) of \(candidate.setCount) test sets.

        Measured on this Mac (median of \(ABTester.runs) runs):
        3 s clip: \(ms(result.active.shortMedian)) now, \(ms(result.candidate.shortMedian)) with the new model (\(delta(v.shortDeltaMs)))
        11 s clip: \(ms(result.active.longMedian)) now, \(ms(result.candidate.longMedian)) with the new model (\(delta(v.longDeltaMs)))

        You can go back any time with Models > Revert.
        """
        // Return keeps the current model: switching always takes a deliberate click.
        alert.addButton(withTitle: v.passes ? "Not Now" : "Keep Current Model")
        let switchButton = alert.addButton(withTitle: v.passes ? "Switch" : "Switch Anyway")
        switchButton.keyEquivalent = ""
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func ms(_ value: Double) -> String { String(format: "%.0f ms", value) }
    private static func delta(_ value: Double) -> String { String(format: "%+.0f ms", value) }
}
