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
            flash(ABTester.voiceStore.samples().isEmpty ? "Timing both models on this Mac…" : "Testing both models on your voice…")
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
        let alert = NSAlert()
        alert.messageText = title(candidate: candidate, result: result)
        alert.informativeText = body(candidate: candidate, active: active, result: result)
        let ready = result.verdict.confirms(candidate.reason)
        // Return keeps the current model: switching always takes a deliberate click.
        alert.addButton(withTitle: ready ? "Not Now" : "Keep Current Model")
        let switchButton = alert.addButton(withTitle: ready ? "Switch" : "Switch Anyway")
        switchButton.keyEquivalent = ""
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func title(candidate: RadarCandidate, result: ABTester.Result) -> String {
        let v = result.verdict
        let name = candidate.model.displayName
        if v.confirms(candidate.reason) { return "Ready to switch to \(name)" }
        if v.passes { return "\(name) isn't faster than your current model on this Mac" }
        if v.voiceOK == false && !v.speedOK { return "\(name) made more mistakes on your voice and is slower on this Mac" }
        if v.voiceOK == false { return "\(name) made more mistakes on your voice than your current model" }
        return "\(name) is slower on this Mac than the switch rule allows"
    }

    static func body(candidate: RadarCandidate, active: CatalogModel, result: ABTester.Result) -> String {
        let v = result.verdict
        var parts: [String] = []
        if let a = result.activeVoice, let c = result.candidateVoice {
            let count = result.voiceSamples.count
            parts.append("""
            On your voice (\(count) recording\(count == 1 ? "" : "s"), \(a.errors.words) words):
            \(active.displayName): \(wer(a.errors))
            \(candidate.model.displayName): \(wer(c.errors))
            """)
        } else {
            parts.append("Not tested on your voice. Record sentences on the Radar page to add that check.")
        }
        parts.append("""
        Speed on this Mac (median of \(ABTester.runs) runs):
        3 s clip: \(ms(result.active.shortMedian)) now, \(ms(result.candidate.shortMedian)) with the new model (\(delta(v.shortDeltaMs)))
        11 s clip: \(ms(result.active.longMedian)) now, \(ms(result.candidate.longMedian)) with the new model (\(delta(v.longDeltaMs)))
        """)
        parts.append("Reference, not measured here: \(candidate.comparison(with: active.displayName))")
        parts.append("You can go back any time with Models > Revert.")
        return parts.joined(separator: "\n\n")
    }

    private static func wer(_ e: WordErrors) -> String {
        String(format: "%.1f%% word error rate (%d error%@)", e.percent, e.errors, e.errors == 1 ? "" : "s")
    }

    private static func ms(_ value: Double) -> String { String(format: "%.0f ms", value) }
    private static func delta(_ value: Double) -> String { String(format: "%+.0f ms", value) }
}
