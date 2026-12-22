import SwiftUI

struct AboutPane: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            AppMark()
                .frame(width: 84, height: 84)
            Text("Catchwind")
                .font(.title2.weight(.semibold))
                .padding(.top, 16)
            Text("Version \(model.appVersion)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 2)
            Text("Local dictation for your Mac, with a radar that watches for better speech models.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 320)
                .padding(.top, 14)

            if model.updatesSupported {
                Toggle("Check for updates automatically",
                       isOn: Binding(get: { model.automaticUpdateChecks }, set: { model.setAutomaticUpdateChecks($0) }))
                    .padding(.top, 18)
                if let check = model.checkForUpdates {
                    Button("Check for Updates\u{2026}", action: check)
                        .padding(.top, 8)
                }
            }

            VStack(spacing: 8) {
                link("Source code", "https://github.com/buddyh/catchwind")
                link("Speech engine: transcribe.cpp", "https://github.com/handy-computer/transcribe.cpp")
                link("Scores: Open ASR Leaderboard", "https://huggingface.co/spaces/hf-audio/open_asr_leaderboard")
                link("Licenses and notices", "https://github.com/buddyh/catchwind/blob/main/THIRD_PARTY_NOTICES.md")
            }
            .font(.callout)
            .padding(.top, 22)

            Spacer(minLength: 24)
            Text("MIT License. Models are covered by their own licenses.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
    }

    private func link(_ title: String, _ url: String) -> some View {
        Link(title, destination: URL(string: url)!)
    }
}

/// The app's mark: the radar scope on a dark tile.
struct AppMark: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.07)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    RadarScope(sweeping: false,
                               blips: [RadarBlip(angle: 128, distance: 0.58, bright: true)],
                               color: Color(red: 0.30, green: 0.88, blue: 0.78))
                        .padding(size * 0.14)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
