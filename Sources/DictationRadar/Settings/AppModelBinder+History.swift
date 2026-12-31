import AppKit
import DictationCore

/// Keeps the transcript history: records each inserted transcript while
/// Keep History is on, fills `model.history`, and clears everything when
/// the setting is turned off.
extension AppModelBinder {
    static var historyFileURL: URL {
        ModelLocator.supportDirectory.appendingPathComponent("history.json")
    }

    func bindHistory() {
        let recorder = HistoryRecorder(model: model, file: TranscriptHistoryFile(url: Self.historyFileURL))
        // The closures below keep the recorder alive for the life of the app.
        model.copyHistoryItem = { id in recorder.copy(id) }
        model.deleteHistoryItem = { id in recorder.delete(id) }
        model.clearHistory = { recorder.clear() }

        let transcript = controller.onTranscript
        controller.onTranscript = { [weak self] text, seconds, ms, modelPath in
            transcript?(text, seconds, ms, modelPath)
            self?.model.settings.starPrompt.recordTranscription()
            recorder.record(text: text, audioSeconds: seconds, milliseconds: ms,
                            modelName: self?.modelName(forPath: modelPath))
        }

        let settingsChanged = model.settings.onChange
        model.settings.onChange = {
            settingsChanged?()
            recorder.settingsChanged()
        }
    }
}

extension AppModelBinder {
    /// The catalog name of the model whose file is at `path`.
    func modelName(forPath path: String?) -> String? {
        guard let path else { return nil }
        return models.catalog.models.first { models.store.fileURL(for: $0).path == path }?.displayName
    }
}

/// Owns the in-memory history and its file. Disk writes run in order on a
/// background queue; the one read happens at launch and is small.
@MainActor
final class HistoryRecorder {
    private let model: AppModel
    private let file: TranscriptHistoryFile
    private var history: TranscriptHistory
    private var keeping: Bool
    private let queue = DispatchQueue(label: "DictationRadar.history", qos: .utility)

    init(model: AppModel, file: TranscriptHistoryFile) {
        self.model = model
        self.file = file
        keeping = model.settings.keepHistory
        history = TranscriptHistory()
        if keeping {
            history = file.load()
        } else {
            // Left over from a run that ended before it could clear.
            do {
                try file.remove()
            } catch {
                NSLog("DictationRadar history clear at launch: %@", String(describing: error))
                model.historyDeleteFailed = true
            }
        }
        publish()
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    private var quitObserver: NSObjectProtocol?

    func record(text: String, audioSeconds: Double, milliseconds: Double, modelName: String?) {
        guard model.settings.keepHistory else { return }
        let entry = TranscriptEntry(text: text, audioSeconds: audioSeconds,
                                    modelName: modelName, milliseconds: milliseconds)
        guard history.append(entry) else { return }
        changed()
    }

    func copy(_ id: UUID) {
        guard let entry = history.entry(id: id) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(entry.text, forType: .string)
    }

    func delete(_ id: UUID) {
        if history.delete(id: id) { changed() }
    }

    /// Clears the list, then deletes the files before returning: the serial
    /// queue runs any pending save first, so nothing is written back after.
    func clear() {
        history.clear()
        publish()
        let file = self.file
        let failed: Bool = queue.sync {
            do {
                try file.remove()
                return false
            } catch {
                NSLog("DictationRadar history clear: %@", String(describing: error))
                return true
            }
        }
        if model.historyDeleteFailed != failed { model.historyDeleteFailed = failed }
    }

    /// Finish pending writes, e.g. before the app quits.
    func flush() {
        queue.sync {}
    }

    /// Turning Keep History off clears the list and the file.
    func settingsChanged() {
        let now = model.settings.keepHistory
        if keeping, !now { clear() }
        keeping = now
    }

    // MARK: Private

    private func changed() {
        publish()
        let snapshot = history, file = self.file
        queue.async {
            do {
                try file.save(snapshot)
            } catch {
                NSLog("DictationRadar history save: %@", String(describing: error))
            }
        }
    }

    private func publish() {
        let items = history.entries.map {
            AppModel.HistoryItem(id: $0.id, date: $0.date, text: $0.text, audioSeconds: $0.audioSeconds,
                                 modelName: $0.modelName, milliseconds: $0.milliseconds)
        }
        if model.history != items { model.history = items }
    }
}
