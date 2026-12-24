import AppKit
import SwiftUI
import DictationCore

/// `--render-settings <outDir>`: renders every Settings pane and the pill
/// states with sample data, in light and dark, to PNG files. For design review.
@MainActor
enum SettingsSnapshot {
    static func run(arguments: [String]) -> Int32 {
        guard let outDir = arguments.first else {
            FileHandle.standardError.write(Data("usage: --render-settings <outDir>\n".utf8))
            return 2
        }
        let dir = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared

        var written: [String] = []
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for shot in shots {
                let model = sampleModel(shot.variant)
                model.pane = shot.pane
                let url = dir.appendingPathComponent("settings-\(shot.name)-\(name).png")
                if renderWindow(SettingsView(model: model), height: shot.height,
                                preset: shot.preset, appearance: appearance, to: url) {
                    written.append(url.path)
                }
            }
            for (panelName, variant) in [("panel", Variant.standard), ("panel-new", .quiet)] {
                let url = dir.appendingPathComponent("\(panelName)-\(name).png")
                let panel = MenuPanelView(model: sampleModel(variant), close: {}).padding(24)
                if renderView(panel, appearance: appearance, to: url) { written.append(url.path) }
            }
            for (pillName, content) in pills {
                let url = dir.appendingPathComponent("pill-\(pillName)-\(name).png")
                if renderView(PillSnapshot(content: content), appearance: appearance, to: url) {
                    written.append(url.path)
                }
            }
        }
        written.forEach { print($0) }
        return written.isEmpty ? 1 : 0
    }

    // MARK: Shots

    enum Variant { case standard, quiet, custom, recordingShortcut, oldData, sizeLimited, unscored, updates, upgraded }

    private struct Shot {
        let name: String
        let pane: SettingsPane
        let variant: Variant
        /// Taller than the window's 600 points to show a whole scrolling pane.
        var height: CGFloat = 600
        var preset = LeaderboardPreset()
    }

    private static let shots: [Shot] = [
        Shot(name: "today", pane: .today, variant: .standard),
        Shot(name: "today-new", pane: .today, variant: .quiet),
        Shot(name: "general", pane: .general, variant: .standard),
        Shot(name: "general-toggle", pane: .general, variant: .quiet),
        Shot(name: "general-custom", pane: .general, variant: .custom),
        Shot(name: "general-recording", pane: .general, variant: .recordingShortcut),
        Shot(name: "vocabulary", pane: .vocabulary, variant: .standard, height: 860),
        Shot(name: "vocabulary-empty", pane: .vocabulary, variant: .quiet),
        Shot(name: "models", pane: .models, variant: .standard),
        Shot(name: "models-busy", pane: .models, variant: .quiet, height: 1000),
        Shot(name: "models-leaderboard", pane: .models, variant: .standard, height: 1640),
        Shot(name: "models-leaderboard-all", pane: .models, variant: .standard, height: 1640,
             preset: LeaderboardPreset(filter: .all)),
        Shot(name: "models-leaderboard-runs-here", pane: .models, variant: .standard, height: 1000,
             preset: LeaderboardPreset(filter: .runsHere)),
        Shot(name: "history", pane: .history, variant: .standard),
        Shot(name: "radar", pane: .radar, variant: .standard, height: 1000),
        Shot(name: "radar-quiet", pane: .radar, variant: .quiet),
        Shot(name: "radar-old-data", pane: .radar, variant: .oldData),
        Shot(name: "radar-size-limited", pane: .radar, variant: .sizeLimited, height: 800),
        Shot(name: "radar-unscored", pane: .radar, variant: .unscored),
        Shot(name: "permissions", pane: .permissions, variant: .standard),
        Shot(name: "permissions-quiet", pane: .permissions, variant: .quiet),
        Shot(name: "permissions-upgraded", pane: .permissions, variant: .upgraded),
        Shot(name: "about", pane: .about, variant: .standard),
        Shot(name: "about-updates", pane: .about, variant: .updates),
    ]

    private static let pills: [(String, PillView.Content)] = [
        ("listening", .listening()),
        ("hands-free", .handsFree(stopKey: "Right Option")),
        ("hands-free-custom", .handsFree(stopKey: "⌃⌥ Space")),
        ("transcribing", .transcribing),
        ("flash", .message("Copied to the clipboard. Paste with Command-V.")),
        ("flash-long", .message("Couldn't paste into this app, so the text is on the clipboard. Paste it with Command-V.")),
    ]

    // MARK: Sample data

    static func sampleModel(_ variant: Variant) -> AppModel {
        let suite = "DictationRadar.Snapshot"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsStore(defaults: defaults)
        let model = AppModel(settings: settings)

        model.models = [
            .init(id: "cohere-transcribe-2.0-nano", displayName: "Cohere Transcribe 2 Nano",
                  detail: "Q8_0 · Apache-2.0 · 14 languages", sizeText: "528 MB",
                  status: .active, isDefault: true, averageWER: 5.77),
            .init(id: "parakeet-ultra", displayName: "Parakeet Ultra",
                  detail: "Q8_0 · CC-BY-4.0 · English", sizeText: "740 MB",
                  status: .downloading(0.42), isDefault: false, averageWER: 6.56),
            .init(id: "parakeet-tdt-0.6b-v3", displayName: "Parakeet TDT 0.6B v3",
                  detail: "Q8_0 · CC-BY-4.0 · English", sizeText: "740 MB",
                  status: .installed, isDefault: false, averageWER: 7.04),
            .init(id: "cohere-transcribe-2.0", displayName: "Cohere Transcribe 2",
                  detail: "Q8_0 · Apache-2.0 · 14 languages", sizeText: "2.35 GB",
                  status: .notInstalled, isDefault: false, averageWER: 4.97),
        ]
        model.previousModelName = "Parakeet TDT 0.6B v3"
        model.lastTiming = "3.2 s of audio in 41 ms"
        model.leaderboardVersion = "1.19.1"
        model.radarDataAge = .current(days: 3)
        model.microphone = .granted
        model.microphones = [.init(id: "built-in", name: "MacBook Pro Microphone"), .init(id: "usb", name: "Studio Microphone")]
        model.languages = ["en", "fr", "de"]
        model.accessibility = .denied
        model.leaderboard = sampleLeaderboard
        model.leaderboardUpdated = "15 December 2026"
        model.history = sampleHistory

        switch variant {
        case .standard:
            settings.radarSizeLimit = .threeGB // the suggestion below is 2.35 GB
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.suggestion = .init(modelID: "cohere-transcribe-2.0", displayName: "Cohere Transcribe 2",
                                     kind: "More accurate",
                                     figures: [.init(value: "0.80", unit: "points", caption: "lower average WER"),
                                               .init(value: "9 of 9", unit: nil, caption: "test sets won")],
                                     summary: "0.80 points lower average WER than Cohere Transcribe 2 Nano (9 of 9 test sets better).",
                                     sizeText: "2.35 GB")
            model.waitingOnRuntimeCount = 2
            model.vocabulary = Vocabulary(parsing: "Catchwind: catch wind\nLiveTab: live tab, lifetab\nKubernetes\nPriya: pria, preeya\nPreeya: preeya")
            model.dismissed = [.init(id: "parakeet-ultra@a1539be", displayName: "Parakeet Ultra")]
            model.voiceRecorded = [0, 1, 2]
            model.voiceHasFiles = true
        case .oldData:
            // The app's own check worked, but the daily job stopped weeks ago.
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.radarDataAge = .old(days: 23)
            model.waitingOnRuntimeCount = 1
        case .sizeLimited:
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.waitingOnRuntimeCount = 3
            model.overSizeLimit = [.init(displayName: "Cohere Transcribe 2", sizeText: "2.35 GB")]
        case .unscored:
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.activeModelUnscored = true
        case .custom:
            settings.hotkeyPreference.select(.custom(.init(keyCode: 49, modifiers: [.control, .option])))
        case .updates:
            model.updatesSupported = true
            model.automaticUpdateChecks = true
        case .upgraded:
            model.cameFromLegacyApp = true
        case .recordingShortcut:
            model.shortcutRecording.showSample(held: [.control, .option], problem: .needsMoreModifiers)
        case .quiet:
            settings.hotkeyPreference.select(.preset(.fn))
            settings.hotkeyMode = .toggle
            settings.restoreClipboard = false
            model.launchAtLogin = true
            model.launchAtLoginNeedsApproval = true
            model.radarLastChecked = Date().addingTimeInterval(-26 * 3600)
            model.radarLastCheckOK = false
            model.radarChecking = true
            model.waitingOnRuntimeCount = 1
            model.microphone = .notAsked
            model.accessibility = .granted
            model.canChangeModel = false
            model.previousModelName = nil
            model.lastTiming = nil
            model.leaderboard = []
            model.leaderboardUpdated = nil
            model.history = []
            let first = model.models[0]
            model.models[0] = .init(id: first.id, displayName: first.displayName, detail: first.detail,
                                    sizeText: first.sizeText, status: .activeNotLoaded,
                                    isDefault: first.isDefault, averageWER: first.averageWER)
        }
        return model
    }

    /// A slice of the real leaderboard: cloud services, open models, the
    /// ones this app runs, and rows from an older manifest with no metadata.
    private static var sampleLeaderboard: [AppModel.LeaderboardRow] {
        func daysAgo(_ days: Double) -> Date { Date().addingTimeInterval(-days * 24 * 3600) }
        func day(_ text: String) -> Date? { AppModelBinder.releaseDate(from: text) }
        typealias Row = (id: String, wer: Double, rtfx: Double?, released: Date?, license: String?,
                         parameters: Int64?, availability: AppModel.LeaderboardRow.Availability)
        let rows: [Row] = [
            ("https://yoob.com/speech-to-text/", 4.47, nil, nil, nil, nil, .cloudOnly),
            ("https://oruk.ai/docs#models", 4.86, nil, nil, nil, nil, .cloudOnly),
            ("https://www.zoom.ai", 4.87, nil, nil, nil, nil, .cloudOnly),
            ("https://spero.patientdesk.ai/docs/transcriptions", 4.96, nil, nil, nil, nil, .cloudOnly),
            ("CohereLabs/cohere-transcribe-2.0", 4.97, 8717.57, daysAgo(13), "apache-2.0", 2_147_302_279,
             .runsHere(modelID: "cohere-transcribe-2.0")),
            ("ishiki-labs/ishiki-asr-1.0", 5.02, 281.09, daysAgo(25), "cc-by-4.0", 13_310_602_189, .openWeights),
            ("https://eesi.ai/", 5.07, nil, nil, nil, nil, .cloudOnly),
            ("https://otter.ai/", 5.21, nil, nil, nil, nil, .cloudOnly),
            ("AISpeech/aispeech-ASR-1206-hf", 5.30, 296.53, daysAgo(10), "apache-2.0", 2_038_052_480, .openWeights),
            ("https://www.assemblyai.com/docs/getting-started/models#assemblyai-stt-3-7", 5.41, nil, nil, nil, nil, .cloudOnly),
            ("Banafo/KrokoMusci", 5.49, 1717.06, daysAgo(20), "other", nil, .openWeights),
            ("oruk/oruk-fourier-2b", 5.52, 254.07, daysAgo(27), "cc-by-nc-4.0", 2_038_052_480, .openWeights),
            ("SperoAI/odesa-1-mini", 5.53, 928.94, daysAgo(18), "apache-2.0", 2_038_052_480, .openWeights),
            ("TheStageAI/thewhisper-large-v3-turbo", 5.65, 1210.76, day("2025-10-27"), "cc-by-4.0", 808_878_080, .openWeights),
            ("https://platform.labs.opus.pro/models/opusclip/steno-v1-preview", 5.67, nil, nil, nil, nil, .cloudOnly),
            ("Musci-research/Musci-ASR-qwen-1019-hf", 5.70, 774.69, daysAgo(51), "apache-2.0", 2_038_052_480, .openWeights),
            ("https://docs.mistral.ai/models/voxtral-small-transcribe-3-0", 5.89, nil, nil, nil, nil, .cloudOnly),
            ("OpenWhispr/ribbon-1", 5.92, 3979.48, daysAgo(10), "agpl-3.0", nil, .openWeights),
            ("https://elevenlabs.io/speech-to-text", 5.93, nil, nil, nil, nil, .cloudOnly),
            ("HojoAI/Hojo-ASR-V1.5", 5.97, 643.26, nil, nil, nil, .openWeights),
            ("FluidVoice-Labs/fluid-speech-pro", 6.06, 3690.47, daysAgo(48), "cc-by-4.0", 627_057_286, .openWeights),
            ("Qwen/Qwen3-ASR-1.7B-hf", 6.15, 835.62, day("2026-06-26"), "apache-2.0", 2_038_052_480, .needsAppUpdate),
            ("CohereLabs/cohere-transcribe-2.0-nano", 5.77, 20471.62, daysAgo(13), "apache-2.0", 456_018_823, .inUse),
            ("moondream/parakeet-ultra", 6.56, 1198.43, day("2026-09-22"), "cc-by-4.0", 627_270_663,
             .runsHere(modelID: "parakeet-ultra")),
            ("https://ai.google.dev/gemini-api/docs/transcribe", 6.59, nil, nil, nil, nil, .cloudOnly),
            ("https://platform.openai.com/docs/guides/speech-to-text", 6.80, nil, nil, nil, nil, .cloudOnly),
            ("nvidia/parakeet-tdt-0.6b-v2", 6.93, 6148.32, day("2025-04-15"), "cc-by-4.0", nil, .openWeights),
            ("nvidia/parakeet-tdt-0.6b-v3", 7.04, 6321.90, day("2025-08-04"), "cc-by-4.0", 627_057_286,
             .runsHere(modelID: "parakeet-tdt-0.6b-v3")),
            ("mistralai/Voxtral-Mini-3B-2507", 8.32, 179.78, day("2025-07-15"), "apache-2.0", 4_676_271_104, .needsAppUpdate),
            ("openai/whisper-large-v3", 8.24, 470.74, day("2023-11-07"), "apache-2.0", 1_543_490_560, .openWeights),
            ("nvidia/canary-1b-v2", 8.43, 1853.68, nil, nil, nil, .openWeights),
            ("openai/whisper-large-v3-turbo", 8.75, 808.92, day("2024-10-01"), "mit", 808_878_080, .openWeights),
            ("google/gemma-4-E4B-it", 13.20, 160.69, nil, nil, nil, .openWeights),
        ]
        let sampleDownloads: [String: Int64] = [
            "CohereLabs/cohere-transcribe-2.0": 2_352_361_856,
            "CohereLabs/cohere-transcribe-2.0-nano": 527_797_280,
            "moondream/parakeet-ultra": 740_363_168,
            "nvidia/parakeet-tdt-0.6b-v3": 739_508_576,
        ]
        return rows.sorted { $0.wer < $1.wer }.enumerated().map { index, r in
            let (name, maker) = AppModelBinder.nameAndMaker(for: r.id)
            return AppModel.LeaderboardRow(
                id: r.id, name: name, maker: maker, rank: index + 1, averageWER: r.wer, rtfx: r.rtfx,
                released: r.released, license: r.license, parameters: r.parameters,
                downloadBytes: sampleDownloads[r.id],
                publishedBytes: sampleDownloads[r.id] == nil ? r.parameters.map { $0 * 2 } : nil,
                link: AppModelBinder.leaderboardLink(for: r.id), availability: r.availability)
        }
    }

    private static var sampleHistory: [AppModel.HistoryItem] {
        let items: [(minutesAgo: Double, text: String, seconds: Double, model: String?, ms: Double)] = [
            (4, "Can we move the design review to Thursday afternoon? I'd like another day with the new onboarding flow.", 6.8, "Cohere Transcribe 2 Nano", 74),
            (38, "Remember to renew the domain before the end of the month.", 3.1, "Cohere Transcribe 2 Nano", 39),
            (3 * 60, "The test suite passes locally but times out in CI. I think the fixture server starts too slowly on the shared runners, so let's add a readiness check before the first request.", 12.4, "Parakeet TDT 0.6B v3", 118),
            (26 * 60, "Thanks, that works for me.", 1.4, nil, 22),
            (3 * 24 * 60, "Chapter four needs a stronger opening. Start with the storm, then cut back to the morning before.", 5.9, "Parakeet TDT 0.6B v3", 61),
        ]
        return items.map {
            AppModel.HistoryItem(id: UUID(), date: Date().addingTimeInterval(-$0.minutesAgo * 60), text: $0.text,
                                 audioSeconds: $0.seconds, modelName: $0.model, milliseconds: $0.ms)
        }
    }

    // MARK: Rendering

    /// Renders the view in a window built like the real one, title bar included.
    private static func renderWindow(_ view: SettingsView, height: CGFloat, preset: LeaderboardPreset,
                                     appearance: NSAppearance.Name, to url: URL) -> Bool {
        let window = SnapshotWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 760, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: appearance)
        let controller = NSHostingController(rootView: AnyView(view
            .environment(\.leaderboardPreset, preset)
            .environment(\.controlActiveState, .key)))
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 760, height: height))
        window.orderFrontRegardless()
        settle()
        guard let frameView = window.contentView?.superview else { return false }
        let ok = write(frameView, to: url)
        window.orderOut(nil)
        return ok
    }

    private static func renderView(_ view: some View, appearance: NSAppearance.Name, to url: URL) -> Bool {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: hosting.frame.width, height: hosting.frame.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.orderFrontRegardless()
        settle()
        let ok = write(hosting, to: url)
        window.orderOut(nil)
        return ok
    }

    private static func settle() {
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Writes the view at 2x, as a Retina screen shows it.
    private static func write(_ view: NSView, to url: URL) -> Bool {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}

/// Draws as the key window, so controls show the accent color as they do
/// when the real window is in front.
private final class SnapshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// The pill on a sample desktop. Behind-window blur can't be captured, so the
/// capsule uses a flat stand-in for the HUD material.
private struct PillSnapshot: View {
    let content: PillView.Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PillView(content: content)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(scheme == .dark ? Color(white: 0.16).opacity(0.94) : Color(white: 0.97).opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            }
            .padding(36)
            .background(
                LinearGradient(colors: scheme == .dark
                               ? [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.20, green: 0.14, blue: 0.24)]
                               : [Color(red: 0.74, green: 0.83, blue: 0.93), Color(red: 0.93, green: 0.84, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
