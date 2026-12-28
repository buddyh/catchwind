import DictationCore
import SwiftUI

/// The first page: how to dictate, what needs attention, and what was said today.
struct TodayPane: View {
    let model: AppModel
    @State private var receivingFile = false

    var body: some View {
        VStack(spacing: 0) {
            WindlineView(mode: model.dictation.windline, levels: model.levels)
                .frame(height: 84)
            ScrollView {
                // The day changes while the window is open.
                TimelineView(.everyMinute) { context in
                    page(entries: model.history.filter { Calendar.current.isDate($0.date, inSameDayAs: context.date) })
                }
            }
            Divider()
            statusLine
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard model.fileTranscript == nil else { return false }
            guard urls.count == 1, let url = urls.first, url.isFileURL else {
                model.fileProblem = "Drop one local audio or video file at a time."
                return false
            }
            model.transcribeFile(url)
            return true
        } isTargeted: { receivingFile = $0 }
        .overlay {
            if receivingFile {
                Label("Drop a recording to transcribe", systemImage: "waveform")
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .allowsHitTesting(false)
            }
        }
    }

    private func page(entries: [AppModel.HistoryItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Today")
                    .font(.words(32))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: model.openRecordingPicker) {
                    Label("Transcribe File…", systemImage: "waveform")
                }
                .disabled(!model.canOpenFilePicker)
                .help("Choose an audio or video file, or drop one on Today.")
            }
            if model.readyToDictate {
                HotkeyHint(model: model)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            if model.readyToDictate && model.settings.hotkeyMode == .hold {
                Text("Double-tap it for hands-free.")
                    .foregroundStyle(.secondary)
                    .padding(.top, 3)
            }
            ForEach(model.notices, id: \.self) { notice in
                NoticeRow(notice: notice, model: model)
                    .padding(14)
                    .background(Color.wind.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.top, 14)
            }
            if entries.isEmpty {
                    Text(model.readyToDictate ? emptyText : "To transcribe a recording, drop an audio or video file here.")
                    .foregroundStyle(.secondary)
                    .padding(.top, 34)
            } else {
                VStack(spacing: 0) {
                    ForEach(entries) { item in
                        Divider()
                        TodayEntry(item: item, model: model, isNewest: item.id == entries.first?.id)
                    }
                }
                .padding(.top, 22)
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity)
    }

    private var emptyText: String {
        if !model.settings.keepHistory { return "History is off, so what you say isn't kept here." }
        return model.history.isEmpty ? "What you dictate shows here." : "Nothing yet today. Earlier days are in History."
    }

    private var statusLine: some View {
        HStack(spacing: 24) {
            status("Model", model.activeModelName ?? "None", opens: .models)
            status("Microphone", model.microphoneLabel, opens: .general)
            status("Language", DictationLanguage.name(model.languageFallback ?? model.settings.language), opens: .general)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
    }

    private func status(_ title: String, _ value: String, opens pane: SettingsPane) -> some View {
        Button { model.pane = pane } label: {
            HStack(spacing: 5) {
                Text(title).foregroundStyle(.secondary)
                Text(value).fontWeight(.medium)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct TodayEntry: View {
    let item: AppModel.HistoryItem
    let model: AppModel
    let isNewest: Bool

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(item.date.formatted(date: .omitted, time: .shortened))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.text)
                    .font(.words(17))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TranscriptActions(item: item, model: model)
                    .opacity(isNewest || hovering ? 1 : 0.45)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: Shared with the menu bar panel

/// Copy and Fix a word, as quiet links under a transcript.
struct TranscriptActions: View {
    let item: AppModel.HistoryItem
    let model: AppModel
    /// Runs before the Fix a Word sheet, which needs the window.
    var beforeFix: () -> Void = {}

    @State private var copied = false

    var body: some View {
        HStack(spacing: 16) {
            Button(copied ? "Copied" : "Copy") {
                model.copyHistoryItem(item.id)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    copied = false
                }
            }
            Button("Fix a word") {
                beforeFix()
                model.fixing = item
            }
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.medium))
        .foregroundStyle(Color.wind)
    }
}

struct HotkeyHint: View {
    let model: AppModel

    var body: some View {
        let hold = model.settings.hotkeyMode == .hold
        HStack(spacing: 5) {
            Text(hold ? "Hold" : "Press")
            Keycap(label: model.settings.hotkey.label)
            Text(hold ? "in any app and speak." : "to start and stop.")
        }
        .accessibilityElement(children: .combine)
    }
}

struct NoticeRow: View {
    let notice: AppModel.Notice
    let model: AppModel
    /// Runs before the button's action, so the panel can close first.
    var beforeAction: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let button {
                Button {
                    beforeAction()
                    act()
                } label: {
                    Text(button)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(Color.wind)
                        .background(Color.wind.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
    }

    private var title: String {
        switch notice {
        case .setup: "Set up dictation"
        case .accessibility: "Catchwind needs Accessibility access"
        case .microphone: "Catchwind can't use the microphone"
        case .noModel: "Choose a speech model"
        case .catalogMissing: "The list of speech models is missing"
        case let .update(version): "Catchwind \(version) is ready"
        case let .modelNotLoaded(name): "\(name) didn't load"
        case .betterModel: "A better model is available"
        }
    }

    private var detail: String {
        switch notice {
        case .setup: "Allow the microphone and keyboard shortcut to dictate. Files need neither."
        case .accessibility: model.settings.copyOnly ? "It watches for your dictation key." : "It watches for your dictation key and pastes the text."
        case .microphone: "Allow it in System Settings to dictate."
        case .noModel: model.modelAvailabilityMessage ?? "Compare models for this Mac. Catchwind lets you know when a better one qualifies."
        case .catalogMissing: "This copy of the app is damaged. Install it again."
        case .update: "Install it when it suits you."
        case .modelNotLoaded: "Try it again, or choose another one."
        case let .betterModel(summary): summary
        }
    }

    private var button: String? {
        switch notice {
        case .setup: "Permissions"
        case .accessibility, .microphone: "Open Settings"
        case .noModel: model.modelAvailabilityMessage != nil || model.leaderboard.isEmpty ? "Models" : "Leaderboard"
        case .modelNotLoaded: "Models"
        case .betterModel: "View Leaderboard"
        case .catalogMissing: nil
        case .update: "Update"
        }
    }

    private func act() {
        switch notice {
        case .setup: model.open(.permissions)
        case .accessibility: model.openAccessibilitySettings()
        case .microphone: model.openMicrophoneSettings()
        case .noModel: model.open(model.modelAvailabilityMessage != nil || model.leaderboard.isEmpty ? .models : .radar)
        case .modelNotLoaded: model.open(.models)
        case .betterModel: model.open(.radar)
        case .catalogMissing: break
        case .update: model.checkForUpdates?()
        }
    }
}

extension AppModel.Dictation {
    var windline: WindlineView.Mode {
        switch self {
        case .ready: .still
        case .listening, .handsFree: .voice
        case .transcribing: .settling
        }
    }
}

extension AppModel {
    var activeModelName: String? {
        models.first { $0.status == .active || $0.status == .activeNotLoaded }?.displayName
    }

    var microphoneLabel: String {
        guard let id = settings.microphoneID else { return "System default" }
        // The app falls back to the default while the chosen one isn't connected.
        return microphones.first { $0.id == id }?.name ?? "System default"
    }
}
