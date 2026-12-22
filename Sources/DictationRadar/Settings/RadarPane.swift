import DictationCore
import SwiftUI

struct RadarPane: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                RadarStatusHeader(model: model)
            }

            if let suggestion = model.suggestion {
                Section {
                    SuggestionCard(suggestion: suggestion, enabled: model.canChangeModel,
                                   test: model.trySuggestion,
                                   snooze: model.snoozeSuggestion,
                                   dismiss: model.dismissSuggestion)
                }
            }

            VoiceSection(model: model)

            Section {
                Toggle(isOn: $settings.upgradeAlerts) {
                    Text("Upgrade alerts")
                    Text("Tell me when a better model is ready. The radar keeps checking when this is off.")
                }
                Picker(selection: $settings.radarSizeLimit) {
                    ForEach(RadarSizeLimit.allCases, id: \.self) { Text($0.displayName) }
                } label: {
                    Text("Largest download to suggest")
                    if let oversizedText { Text(oversizedText) }
                }
            } footer: {
                FormFooter((settings.language == "en" ? "" : "Leaderboard scores are for English, so they may not hold for your language. ")
                    + "Leaderboard scores come from the Open ASR Leaderboard and are not measured on this Mac. Download and Test measures speed here, and accuracy on your recordings if you made them. A model must stay ahead for 48 hours before you hear about it, and you get at most one alert every 14 days.")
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
                    FormFooter("You chose not to hear about these models. Restore one to let the radar suggest it again.")
                }
            }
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

/// The scope, the leaderboard version, when it last checked, and Check Now.
private struct RadarStatusHeader: View {
    let model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            RadarScope(sweeping: model.radarChecking, blips: blips)
                .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.leaderboardVersion.map { "Leaderboard \($0)" } ?? "No leaderboard yet")
                    .font(.title3.weight(.semibold))
                status
                    .font(.callout)
                if let age = model.radarDataAge {
                    dataAge(age)
                        .font(.callout)
                }
                if let summary {
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    model.checkRadarNow()
                } label: {
                    HStack(spacing: 6) {
                        if model.radarChecking {
                            ProgressView().controlSize(.small)
                        }
                        Text(model.radarChecking ? "Checking" : "Check Now")
                    }
                }
                .disabled(model.radarChecking)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var status: some View {
        if let date = model.radarLastChecked {
            HStack(spacing: 5) {
                // No green check next to a warning about old data.
                if !model.radarLastCheckOK || model.radarDataAge?.needsWarning != true {
                    Image(systemName: model.radarLastCheckOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.radarLastCheckOK ? Color.green : Color.orange)
                }
                RelativeTimeText(date: date, prefix: model.radarLastCheckOK ? "Checked for new data " : "Last check failed, ")
                    .foregroundStyle(model.radarLastCheckOK ? Color.secondary : Color.orange)
            }
        } else {
            Text("Not checked yet")
                .foregroundStyle(.secondary)
        }
    }

    /// The data can be old even when the app's own check worked.
    @ViewBuilder private func dataAge(_ age: RadarDataAge) -> some View {
        if age.needsWarning {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(age.summary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.orange)
        } else {
            Text(age.summary)
                .foregroundStyle(.secondary)
        }
    }

    private var summary: String? {
        let waiting = model.waitingOnRuntimeCount
        let waitingText = waiting == 0 ? nil
            : waiting == 1 ? "1 open model is better but not available in this app yet."
            : "\(waiting) open models are better but not available in this app yet."
        if model.radarLastChecked == nil { return "The radar checks the leaderboard every 6 hours." }
        if model.activeModelUnscored {
            return "The leaderboard data has no scores for the model you use right now, so the radar can't compare."
        }
        if model.suggestion != nil || !model.radarLastCheckOK { return waitingText }
        let none = model.settings.upgradeAlerts
            ? "Nothing to suggest right now. A better model shows here once it has led for 48 hours, at most once every 14 days."
            : "Upgrade alerts are off, so suggestions are hidden."
        return [ none, waitingText ].compactMap { $0 }.joined(separator: " ")
    }

    /// One bright blip for the suggestion, a dim one for each better
    /// open model that isn't available in this app yet. Positions are fixed so the scope doesn't jump.
    private var blips: [RadarBlip] {
        var result: [RadarBlip] = []
        if model.suggestion != nil {
            result.append(RadarBlip(angle: 128, distance: 0.58, bright: true))
        }
        let spots: [(Double, Double)] = [(236, 0.74), (304, 0.42), (178, 0.86), (20, 0.8), (272, 0.88)]
        for (angle, distance) in spots.prefix(model.waitingOnRuntimeCount) {
            result.append(RadarBlip(angle: angle, distance: distance, bright: false))
        }
        return result
    }
}

/// The current suggestion, with the three ways to answer it.
private struct SuggestionCard: View {
    let suggestion: AppModel.Suggestion
    let enabled: Bool
    let test: () -> Void
    let snooze: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Label("Better model found", systemImage: "scope")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.radar)
                Text(suggestion.displayName)
                    .font(.title2.weight(.semibold))
            }

            HStack(alignment: .top, spacing: 18) {
                figure(String(format: "%.2f", suggestion.gain), unit: "points", caption: "lower average WER")
                Divider().frame(height: 34)
                figure("\(suggestion.setWins) of \(suggestion.setCount)", unit: nil, caption: "test sets won")
                Divider().frame(height: 34)
                figure(suggestion.sizeText, unit: nil, caption: "download")
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Button("Download and Test", action: test)
                    .buttonStyle(.borderedProminent)
                    .tint(.radar)
                    .disabled(!enabled)
                Button("Remind Me in a Week", action: snooze)
                Spacer()
                Button("Don't Suggest", action: dismiss)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            Text("The test times both models on this Mac and checks both on your recordings. Nothing switches until you choose.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.radar)
                .frame(width: 3)
        }
        .listRowBackground(Color.radar.opacity(0.07))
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
                        .tint(.radar)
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
            FormFooter("Read these once. Download and Test then runs both models on your recordings and counts each one's word errors. The recordings stay in a private folder on this Mac and are never uploaded.")
        }
    }
}
