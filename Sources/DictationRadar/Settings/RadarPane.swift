import DictationCore
import SwiftUI

struct RadarPane: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                RadarStatusHeader(model: model)
                if let candidate = model.radarTesting {
                    if case .downloading(let progress) = model.models.first(where: { $0.id == candidate.id })?.status {
                        ProgressView(value: progress) {
                            Text("Downloading \(candidate.displayName)…")
                        } currentValueLabel: {
                            Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                        }
                    } else {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(model.comparing ? "Testing both models on this Mac…" : "Checking \(candidate.displayName)…")
                        }
                    }
                } else if let problem = model.radarTestError {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout).textSelection(.enabled)
                }
            }

            if let suggestion = model.suggestion {
                Section {
                    let installed = model.models.contains { $0.id == suggestion.modelID && $0.status == .installed }
                    SuggestionCard(suggestion: suggestion, enabled: model.canSwitchFromLeaderboard,
                                   installed: installed,
                                   use: { model.chooseLeaderboardModel(suggestion.modelID, !installed) },
                                   test: model.trySuggestion,
                                   snooze: model.snoozeSuggestion,
                                   dismiss: model.dismissSuggestion)
                }
            }

            LeaderboardSection(model: model)

            if model.activeModelUnscored {
                FormFooter("Your current model has no comparable Open ASR score. You can switch to a ranked model above.")
            }

            Section {
                Toggle(isOn: $settings.upgradeAlerts) {
                    Text("Show better models in the menu bar")
                    Text("Catchwind checks for more accurate, faster or smaller models. You decide when to switch.")
                }
                if settings.upgradeAlerts {
                    Toggle("Also send macOS notifications", isOn: Binding(
                        get: { settings.modelBanners }, set: { model.setModelBanners($0) }))
                        .disabled(model.requestingBanners)
                    if let problem = model.notificationProblem {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Picker(selection: $settings.radarSizeLimit) {
                    ForEach(RadarSizeLimit.allCases, id: \.self) { Text($0.displayName) }
                } label: {
                    Text("Largest download to suggest")
                    if let oversizedText { Text(oversizedText) }
                }
            } footer: {
                FormFooter((settings.language == "en" ? "" : "Leaderboard scores are for English, so they may not hold for your language. ")
                    + "Catchwind checks Open ASR daily. A model must qualify for 48 hours. New suggestions appear at most once every 14 days.")
            }

            if !model.dismissed.isEmpty {
                Section {
                    ForEach(model.dismissed) { item in
                        HStack {
                            Text(item.displayName)
                            Spacer()
                            Button("Restore") { model.restoreDismissed(item.id) }
                        }
                    }
                } header: {
                    Text("Not suggested")
                } footer: {
                    FormFooter("You chose not to hear about these models. Restore one to let Catchwind suggest it again.")
                }
            }
            VoiceSection(model: model)
        }
        .settingsForm()
        // Leaving the pane ends a voice recording, so the mic never stays on unseen. This sits on the
        // Form, not the Section: a Section's rows disappear whenever they scroll out of view.
        .onDisappear { if model.voiceRecordingPrompt != nil { model.stopVoiceRecording() } }
    }

    /// Names the best model that only the size limit holds back.
    private var oversizedText: String? {
        model.overSizeLimit.first.map { "\($0.displayName) is better, but its size (\($0.sizeText)) is over this limit." }
    }
}

/// Score publication, source verification and local sync have different clocks.
private struct RadarStatusHeader: View {
    let model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let status = LeaderboardSyncStatus(model: model, now: context.date)
            HStack(spacing: 14) {
                RadarScope(sweeping: model.radarChecking,
                           blips: model.suggestion == nil ? [] : [.init(angle: 128, distance: 0.58, bright: true)])
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if status.warning {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        Text(status.title).font(.headline)
                    }
                    Text(status.source).font(.callout)
                    Text(status.device).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button(model.radarChecking ? "Checking…" : "Check Now", action: model.checkRadarNow)
                    .disabled(model.radarChecking)
                    .help("Sync the latest Open ASR results available from Catchwind")
            }
            .padding(.vertical, 4)
        }
    }
}

/// The current suggestion, with the three ways to answer it.
private struct SuggestionCard: View {
    let suggestion: AppModel.Suggestion
    let enabled: Bool
    let installed: Bool
    let use: () -> Void
    let test: (RadarTestRequest) -> Void
    let snooze: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Label("\(suggestion.kind) model found", systemImage: "scope")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.wind)
                Text(suggestion.displayName)
                    .font(.title2.weight(.semibold))
            }

            HStack(alignment: .top, spacing: 18) {
                ForEach(suggestion.figures, id: \.self) { item in
                    figure(item.value, unit: item.unit, caption: item.caption)
                    Divider().frame(height: 34)
                }
                figure(suggestion.sizeText, unit: nil, caption: installed ? "on disk" : "download")
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                let request = RadarTestRequest(modelID: suggestion.modelID, installed: installed)
                Button(installed ? "Use Model" : "Download and Use", action: use)
                    .buttonStyle(.borderedProminent)
                    .tint(.windFill)
                    .disabled(!enabled)
                Button(request.title) { test(request) }.disabled(!enabled)
                Button("Remind Me in a Week", action: snooze)
                Spacer()
                Button("Don't Suggest", action: dismiss)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            Text("Testing is optional. It compares both models on this Mac without switching.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .listRowBackground(Color.wind.opacity(0.07))
    }

    private func figure(_ value: String, unit: String?, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title3.weight(.semibold).monospacedDigit())
                if let unit {
                    Text(unit).font(.callout).foregroundStyle(.secondary)
                }
            }
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

/// Sentences the user reads aloud once, so Download and Test can count
/// each model's mistakes on their own voice.
private struct VoiceSection: View {
    let model: AppModel

    var body: some View {
        @Bindable var model = model
        let prompts = model.voicePrompts
        let recording = model.voiceRecordingPrompt
        let index = min(max(0, model.voicePromptIndex), max(0, prompts.count - 1))
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Sentence \(index + 1) of \(prompts.count)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    if model.voiceRecorded.contains(index) {
                        Label("Recorded", systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.green)
                    }
                    Spacer()
                    Text("\(model.voiceRecorded.count) of \(prompts.count) recorded")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(prompts.indices.contains(index) ? prompts[index] : "")
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if recording != nil {
                        Button {
                            model.stopVoiceRecording()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        Text("Read the sentence, then press Stop.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            model.startVoiceRecording(index)
                        } label: {
                            Label(model.voiceRecorded.contains(index) ? "Record Again" : "Record",
                                  systemImage: "mic.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.windFill)
                        .disabled(!model.canStartVoiceSample)
                    }
                    Spacer()
                    Button { model.voicePromptIndex = index - 1; model.voiceMessage = nil } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(index == 0 || recording != nil)
                    .accessibilityLabel("Previous sentence")
                    Button { model.voicePromptIndex = index + 1; model.voiceMessage = nil } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(index + 1 >= prompts.count || recording != nil)
                    .accessibilityLabel("Next sentence")
                }
                if let message = model.voiceMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.vertical, 6)
            if model.voiceHasFiles || !model.voiceRecorded.isEmpty {
                HStack {
                    Spacer()
                    Button("Delete Recordings", role: .destructive) { model.deleteVoiceRecordings() }
                }
            }
        } header: {
            Text("Your voice")
        } footer: {
            FormFooter("Read these once. The local test runs both models on your recordings and counts each one's word errors. The recordings stay in a private folder on this Mac and are never uploaded.")
        }
    }
}
