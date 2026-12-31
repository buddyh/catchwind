import DictationCore
import SwiftUI

struct AboutPane: View {
    let model: AppModel

    @Environment(\.displayScale) private var displayScale
    private static let iconSize: CGFloat = 128

    // Draw from the original artwork at the display's actual pixel size. A
    // cached Dock icon can have an extra rim, and scaling the thin lines in
    // the compositor causes broken strokes on non-Retina displays.
    private static let artwork: [Int: Image] = {
        guard let url = Bundle.main.url(forResource: "Catchwind", withExtension: "icns"),
              let icon = NSImage(contentsOf: url),
              let original = icon.representations.compactMap({ $0 as? NSBitmapImageRep })
                .max(by: { $0.pixelsWide < $1.pixelsWide })?.cgImage else { return [:] }
        var images: [Int: Image] = [:]
        for scale in [1, 2, 3, 4] {
            let pixels = Int(iconSize) * scale
            guard let context = CGContext(data: nil, width: pixels, height: pixels,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.interpolationQuality = .high
            context.draw(original, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            if let image = context.makeImage() {
                images[scale] = Image(decorative: image, scale: CGFloat(scale))
            }
        }
        return images
    }()

    var body: some View {
        ViewThatFits(in: .vertical) {
            details
            ScrollView { details }
        }
    }

    private var details: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            (Self.artwork[Int(displayScale.rounded())] ?? Image(nsImage: NSApplication.shared.applicationIconImage))
                .resizable().interpolation(.high)
                .frame(width: Self.iconSize, height: Self.iconSize)
                .accessibilityHidden(true)
            Text("Catchwind")
                .font(.words(28))
            link("Made by Buddy Hadry", "https://github.com/buddyh")
                .font(.callout)
                .padding(.top, 4)
            Text(Self.versionLabel(version: model.appVersion,
                                   build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String))
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 2)
            Text("Catchwind transcribes speech on your Mac and watches the Open ASR Leaderboard for better models you can use.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            if model.updatesSupported {
                Toggle("Check for app updates automatically",
                       isOn: Binding(get: { model.automaticUpdateChecks }, set: { model.setAutomaticUpdateChecks($0) }))
                    .padding(.top, 18)
                if let check = model.checkForUpdates {
                    Button("Check for App Updates…", action: check)
                        .padding(.top, 8)
                }
            } else {
                Text("Local build · App updates are manual")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 18)
            }

            VStack(spacing: 8) {
                GitHubStarLink(prompt: model.settings.starPrompt)
                HStack(spacing: 10) {
                    link("transcribe.cpp", "https://github.com/handy-computer/transcribe.cpp")
                    if #available(macOS 15, *) {
                        link("Phonon Core ML", "https://huggingface.co/FermionResearch/Phonon-2.5-English-CoreML")
                    }
                    link("sherpa-onnx", "https://github.com/k2-fsa/sherpa-onnx")
                    if SpeechBackend.mlxHelper != nil {
                        link("MLX", "https://github.com/ml-explore/mlx-swift")
                    }
                }
                link("Scores: Open ASR Leaderboard", "https://huggingface.co/spaces/hf-audio/open_asr_leaderboard")
                HStack(spacing: 12) {
                    link("Source code", "https://github.com/buddyh/catchwind/tree/\(Self.sourceRef(version: model.appVersion))")
                    link("Licenses and notices", "https://github.com/buddyh/catchwind/blob/\(Self.sourceRef(version: model.appVersion))/THIRD_PARTY_NOTICES.md")
                }
            }
            .font(.callout)
            .padding(.top, 22)

            Spacer(minLength: 18)
            Text("MPL 2.0 · Models have their own licenses.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
    }

    static func sourceRef(version: String) -> String {
        version == "dev" ? "main" : "v" + version
    }

    static func versionLabel(version: String, build: String?) -> String {
        guard let build, !build.isEmpty else { return "Version \(version)" }
        return "Version \(version) (build \(build))"
    }

    private func link(_ title: String, _ url: String) -> some View {
        Link(title, destination: URL(string: url)!)
    }
}
