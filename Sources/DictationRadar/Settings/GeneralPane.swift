import SwiftUI
import DictationCore

struct GeneralPane: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                HotkeyPicker(preference: $settings.hotkeyPreference, recording: model.shortcutRecording)
                CustomShortcutRow(preference: $settings.hotkeyPreference, recording: model.shortcutRecording)
                Picker("Mode", selection: $settings.hotkeyMode) {
                    ForEach(HotkeyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Dictation key")
            }

            Section {
                DictationSteps(key: settings.hotkey, mode: settings.hotkeyMode, copyOnly: settings.copyOnly)
            } header: {
                Text("How to dictate")
            }

            Section {
                Picker("Microphone", selection: microphone) {
                    Text("System default").tag(String?.none)
                    Divider()
                    ForEach(model.microphones) { Text($0.name).tag(String?.some($0.id)) }
                    if let id = settings.microphoneID, !model.microphones.contains(where: { $0.id == id }) {
                        Text("\(settings.microphoneName ?? "Chosen microphone") (not connected)").tag(String?.some(id))
                    }
                }
                Picker(selection: $settings.handsFreeLimit) {
                    ForEach(HandsFreeLimit.allCases, id: \.self) { Text($0.displayName).tag($0) }
                } label: {
                    Text("Hands-free time limit")
                    Text("Turns the microphone off if you forget it. Your words go to the clipboard.")
                }
                Toggle(isOn: $settings.playSounds) {
                    Text("Play sounds")
                    Text("A short sound when the microphone turns on and off.")
                }
            } header: {
                Text("Microphone")
            }

            Section {
                Picker(selection: $settings.language) {
                    ForEach(model.languages, id: \.self) { Text(DictationLanguage.name($0)).tag($0) }
                } label: {
                    Text("Language")
                    if model.detectsLanguage {
                        Text("Phonon detects the spoken language. This choice filters models on the leaderboard.")
                        if model.languageFallback != nil {
                            Text("Phonon doesn’t support your choice. Choose another model in Models.")
                                .foregroundStyle(.orange)
                        }
                    } else if let used = model.languageFallback {
                        Text("Your current model doesn't have it, so \(DictationLanguage.name(used)) is used. Choose another model in Models.")
                            .foregroundStyle(.orange)
                    }
                }
                Picker(selection: $settings.wordForWord) {
                    Text("Clean").tag(false)
                    Text("Word for word").tag(true)
                } label: {
                    Text("Style")
                    Text("Clean leaves out filler words such as “um”. Only Cohere models have this choice.")
                }
            } header: {
                Text("Text")
            }

            Section {
                Picker("After dictation", selection: $settings.copyOnly) {
                    Text("Paste into app").tag(false)
                    Text("Copy only").tag(true)
                }
                .pickerStyle(.segmented)
                if settings.copyOnly {
                    Text("Dictation replaces the clipboard. Paste when you're ready with Command-V.")
                        .foregroundStyle(.secondary)
                } else {
                    Toggle(isOn: $settings.restoreClipboard) {
                        Text("Restore clipboard after pasting")
                        Text("The app pastes with Command-V, then puts back what you had copied.")
                    }
                }
            }

            Section {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text("Launch at login")
                }
                if model.launchAtLoginNeedsApproval {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text("Waiting for your approval in System Settings.")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Button("Open Login Items") { model.openLoginItemsSettings() }
                    }
                }
            }
        }
        .settingsForm()
        .onDisappear { model.shortcutRecording.cancel() }
    }

    /// Saves the name too, to show it while the microphone isn't connected.
    private var microphone: Binding<String?> {
        Binding(
            get: { model.settings.microphoneID },
            set: { id in
                if let name = model.microphones.first(where: { $0.id == id })?.name { model.settings.microphoneName = name }
                model.settings.microphoneID = id
            })
    }
}

/// Four keycap tiles, one per preset key.
private struct HotkeyPicker: View {
    @Binding var preference: HotkeyPreference
    let recording: ShortcutRecording

    var body: some View {
        HStack(spacing: 10) {
            ForEach(HotkeyChoice.allCases, id: \.self) { choice in
                tile(choice)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dictation key")
    }

    private func tile(_ choice: HotkeyChoice) -> some View {
        let selected = preference.hotkey == .preset(choice)
        return Button {
            recording.cancel()
            preference.select(.preset(choice))
        } label: {
            VStack(spacing: 8) {
                Keycap(label: choice.symbol, fontSize: 17)
                Text(choice.displayName)
                    .font(.callout)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.wind.opacity(0.18) : Color.primary.opacity(0.035))
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The user's own shortcut: record, change, use again or reset.
private struct CustomShortcutRow: View {
    @Binding var preference: HotkeyPreference
    let recording: ShortcutRecording

    private var isSelected: Bool {
        if case .custom = preference.hotkey { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Custom shortcut")
                Spacer(minLength: 12)
                if recording.isRecording {
                    recordingField
                    Button("Cancel") { recording.cancel() }
                } else if let custom = preference.custom {
                    keycaps(Hotkey.custom(custom).keycaps)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Hotkey.custom(custom).spokenName)
                    if isSelected {
                        StatusBadge(text: "In use", symbol: "checkmark", color: .wind)
                    } else {
                        Button("Use") { preference.select(.custom(custom)) }
                    }
                    Button("Change…", action: record)
                    Button("Reset") { preference.reset() }
                        .help("Remove the custom shortcut and go back to Right Option")
                } else {
                    Button("Record Shortcut…", action: record)
                }
            }
            if recording.isRecording {
                Text(recording.problem?.message
                     ?? "Hold modifiers and press a key, or press and release two modifiers. Esc cancels.")
                    .font(.callout)
                    .foregroundStyle(recording.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recordingField: some View {
        Group {
            if recording.held.isEmpty {
                Text("Press a shortcut").foregroundStyle(.secondary)
            } else {
                keycaps(recording.held.symbols)
            }
        }
        .frame(minWidth: 130, minHeight: 26)
        .padding(.horizontal, 8)
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.wind.opacity(0.14))
        }
    }

    private func keycaps(_ labels: [String]) -> some View {
        HStack(spacing: 4) {
            ForEach(labels, id: \.self) { Keycap(label: $0, fontSize: 12) }
        }
        .fixedSize()
    }

    private func record() {
        recording.start { preference.select($0) }
    }
}

/// Three steps that follow the chosen key and mode.
private struct DictationSteps: View {
    let key: Hotkey
    let mode: HotkeyMode
    let copyOnly: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                step(number: 1) {
                    keycaps(fontSize: 13)
                } text: {
                    mode == .hold ? "Hold \(key.label)" : "Press \(key.label)"
                }
                connector
                step(number: 2) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.wind)
                        .frame(height: 25)
                } text: {
                    "Speak"
                }
                connector
                step(number: 3) {
                    if mode == .hold {
                        Image(systemName: copyOnly ? "doc.on.clipboard" : "text.cursor")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.wind)
                            .frame(height: 25)
                    } else {
                        keycaps(fontSize: 13)
                    }
                } text: {
                    mode == .hold ? "Let go to \(copyOnly ? "copy" : "paste")" : "Press again to \(copyOnly ? "copy" : "paste")"
                }
            }
            if mode == .hold {
                HStack(spacing: 6) {
                    Text("Double-tap")
                    keycaps(fontSize: 10)
                    Text("for hands-free. Press again to stop and \(copyOnly ? "copy" : "paste").")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 6) {
                Text("Press")
                Keycap(label: "esc", fontSize: 10)
                Text("while dictating to cancel.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 6)
    }

    private func keycaps(fontSize: CGFloat) -> some View {
        HStack(spacing: 3) {
            ForEach(key.keycaps, id: \.self) { Keycap(label: $0, fontSize: fontSize) }
        }
        .fixedSize()
    }

    private var connector: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .frame(height: 25)
            .accessibilityHidden(true)
    }

    private func step(number: Int, @ViewBuilder icon: () -> some View, text: () -> String) -> some View {
        let label = text()
        return VStack(spacing: 7) {
            icon()
            Text(label)
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number): \(label)")
    }
}
