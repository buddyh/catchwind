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
                                appearance: appearance, to: url) {
                    written.append(url.path)
                }
            }
            for (panelName, variant) in [("panel", Variant.standard), ("panel-new", .quiet), ("panel-ready", .ready)] {
                let url = dir.appendingPathComponent("\(panelName)-\(name).png")
                let panel = MenuPanelView(model: sampleModel(variant), close: {}).padding(24)
                if renderView(panel, appearance: appearance, to: url) {
                    written.append(url.path)
                }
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

    /// A real comparison for design review. Only an explicitly supplied fixture directory
    /// is read, never the recordings in Application Support.
    static func comparison(arguments: [String]) async -> Int32 {
        guard arguments.count == 4, let catalog = ModelLocator.loadCatalog(),
              let active = catalog.model(id: arguments[0]), let other = catalog.model(id: arguments[1]) else {
            print("usage: --render-comparison <active id> <candidate id> <models folder> <output folder>")
            return 2
        }
        let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let destination = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let a = directory.appendingPathComponent(active.file), b = directory.appendingPathComponent(other.file)
        let fixtures = ProcessInfo.processInfo.environment["DICTATION_RADAR_VOICE_DIR"]
            .map { VoiceSampleStore(directory: URL(fileURLWithPath: $0, isDirectory: true)) }
        do {
            try ModelStore.verify(a, against: active)
            try ModelStore.verify(b, against: other)
            let result = try await ABTester.run(activePath: a.path, candidatePath: b.path, voice: fixtures)
            let comparison = ModelComparison(active: active, candidate: other, result: result)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            _ = NSApplication.shared
            for scheme in [ColorScheme.light, .dark] {
                let sheet = ModelComparisonView(comparison: comparison, keep: {}, use: {}, recordingsLabel: "Test recordings")
                let renderer = ImageRenderer(content: sheet.environment(\.colorScheme, scheme))
                renderer.scale = 3
                guard let image = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return 1 }
                let name = scheme == .light ? "comparison-light.png" : "comparison-dark.png"
                try png.write(to: destination.appendingPathComponent(name))
            }
            print("Median ms, short/long: \(result.active.shortMedian)/\(result.active.longMedian) vs \(result.candidate.shortMedian)/\(result.candidate.longMedian)")
            return 0
        } catch {
            print("Comparison failed: \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: Shots

    enum Variant { case standard, ready, quiet, offline, firstRun, custom, recordingShortcut, oldData, sizeLimited, unscored, updates, upgraded }

    private struct Shot {
        let name: String
        let pane: SettingsPane
        let variant: Variant
        /// Taller than the window's 600 points to show a whole scrolling pane.
        var height: CGFloat = 600
    }

    private static let shots: [Shot] = [
        Shot(name: "today", pane: .today, variant: .standard),
        Shot(name: "first-run", pane: .today, variant: .firstRun),
        Shot(name: "first-model", pane: .models, variant: .firstRun),
        Shot(name: "today-ready", pane: .today, variant: .ready),
        Shot(name: "radar-ready", pane: .radar, variant: .ready, height: 770),
        Shot(name: "vocabulary-ready", pane: .vocabulary, variant: .ready),
        Shot(name: "today-new", pane: .today, variant: .quiet),
        Shot(name: "general", pane: .general, variant: .standard),
        Shot(name: "general-toggle", pane: .general, variant: .quiet),
        Shot(name: "general-custom", pane: .general, variant: .custom),
        Shot(name: "general-recording", pane: .general, variant: .recordingShortcut),
        Shot(name: "vocabulary", pane: .vocabulary, variant: .standard, height: 860),
        Shot(name: "vocabulary-empty", pane: .vocabulary, variant: .quiet),
        Shot(name: "models", pane: .models, variant: .standard),
        Shot(name: "models-busy", pane: .models, variant: .quiet, height: 1000),
        Shot(name: "history", pane: .history, variant: .standard),
        Shot(name: "history-empty", pane: .history, variant: .firstRun),
        Shot(name: "leaderboard-first-run", pane: .radar, variant: .firstRun),
        Shot(name: "leaderboard-offline", pane: .radar, variant: .offline),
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
        model.radarDataAge = .init(verifiedAt: Date() - 10800, now: Date())
        model.microphone = .granted
        model.microphones = [.init(id: "built-in", name: "MacBook Pro Microphone"), .init(id: "usb", name: "Studio Microphone")]
        model.languages = ["en", "fr", "de"]
        model.accessibility = .denied
        model.leaderboardUpdated = "15 December 2026"
        model.history = sampleHistory

        switch variant {
        case .firstRun:
            model.microphone = .notAsked
            model.history = []
            model.previousModelName = nil
            model.lastTiming = nil
            model.models = model.models.map { row in
                .init(id: row.id, displayName: row.displayName, detail: row.detail, sizeText: row.sizeText,
                      status: .notInstalled, isDefault: row.isDefault, averageWER: row.averageWER)
            }
        case .ready:
            // A working setup and synthetic transcripts. Never consult the person's history here.
            model.accessibility = .granted
            model.models = model.models.map { row in
                .init(id: row.id, displayName: row.displayName, detail: row.detail, sizeText: row.sizeText,
                      status: row.id == "parakeet-tdt-0.6b-v3" ? .active : .notInstalled,
                      isDefault: row.isDefault, averageWER: row.averageWER)
            }
            model.previousModelName = nil
            model.lastTiming = nil
            model.history = [
                .init(id: UUID(), date: Date(), text: "I wonder if there's a better dictation model out yet.",
                      audioSeconds: 3.6, modelName: "Parakeet TDT 0.6B v3", milliseconds: 76),
                .init(id: UUID(), date: Date().addingTimeInterval(-360),
                      text: "Can you make the microphone follow my mouse over to the Linux box too?",
                      audioSeconds: 4.1, modelName: "Parakeet TDT 0.6B v3", milliseconds: 82)
            ]
            model.radarLastChecked = Date().addingTimeInterval(-720)
            model.radarLastCheckOK = true
            model.leaderboardVersion = "1.21.0"
            model.leaderboardUpdated = "23 December 2026"
            model.radarDataAge = .init(verifiedAt: Date() - 3600, now: Date())
            model.waitingOnRuntimeCount = 21
            model.suggestion = .init(modelID: "cohere-transcribe-2.0-nano", displayName: "Cohere Transcribe 2 Nano",
                                     kind: "More accurate",
                                     figures: [.init(value: "1.27", unit: "points", caption: "lower word error rate"),
                                               .init(value: "9 of 9", unit: nil, caption: "test sets won")],
                                     summary: "fewer word errors on 9 of 9 benchmarks.",
                                     sizeText: "528 MB")
            model.vocabulary = Vocabulary(parsing: "Catchwind: catch wind\nHyprland: hyper land\nQuickTime: quick time, quicktyme\nOmarchy: oh marchy")
        case .standard:
            settings.radarSizeLimit = .threeGB // the suggestion below is 2.35 GB
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.suggestion = .init(modelID: "cohere-transcribe-2.0", displayName: "Cohere Transcribe 2",
                                     kind: "More accurate",
                                     figures: [.init(value: "0.80", unit: "points", caption: "lower word error rate"),
                                               .init(value: "9 of 9", unit: nil, caption: "test sets won")],
                                     summary: "fewer word errors on 9 of 9 benchmarks.",
                                     sizeText: "2.35 GB")
            model.waitingOnRuntimeCount = 2
            model.vocabulary = Vocabulary(parsing: "Catchwind: catch wind\nQuickTime: quick time, quicktyme\nKubernetes\nPriya: pria, preeya\nPreeya: preeya")
            model.dismissed = [.init(id: "parakeet-ultra@a1539be", displayName: "Parakeet Ultra")]
            model.voiceRecorded = [0, 1, 2]
            model.voiceHasFiles = true
        case .offline:
            model.radarLastChecked = Date() - 60
            model.radarLastSynced = Date() - 6 * 3600
            model.radarLastCheckOK = false
        case .oldData:
            // The app's own check worked, but the daily job stopped weeks ago.
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.radarDataAge = .init(verifiedAt: Date() - 23 * 86400, now: Date())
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
            model.checkForUpdates = {}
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
            model.leaderboardVersion = nil
            model.leaderboard = []
            model.leaderboardUpdated = nil
            model.history = []
            let first = model.models[0]
            model.models[0] = .init(id: first.id, displayName: first.displayName, detail: first.detail,
                                    sizeText: first.sizeText, status: .activeNotLoaded,
                                    isDefault: first.isDefault, averageWER: first.averageWER)
        }
        // SwiftPM runs from the project root without the app bundle's resources.
        let scoresURL = Bundle.main.url(forResource: "radar-v1", withExtension: "json")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("radar/v1.json")
        if model.leaderboardVersion != nil, let catalog = ModelLocator.loadCatalog(),
           let data = try? Data(contentsOf: scoresURL), let scores = try? RadarManifest.decode(data) {
            let active = model.models.first { $0.status == .active || $0.status == .activeNotLoaded }
                .flatMap { catalog.model(id: $0.id) }
            let installed = model.models.filter { $0.status.onDiskForLeaderboard }
            model.leaderboard = AppModelBinder.leaderboardRows(entries: scores.models, active: active,
                catalog: catalog, installedIDs: Set(installed.map(\.id)),
                datasets: scores.datasets)
            if variant == .ready { model.radarDataAge = RadarDataAge(manifest: scores, now: Date()) }
            model.leaderboardUpdated = variant == .oldData ? "1 December 2026" : scores.source.lastUpdated
            model.leaderboardVersion = scores.source.leaderboardVersion
        }
        return model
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
    private static func renderWindow(_ view: SettingsView, height: CGFloat,
                                     appearance: NSAppearance.Name, to url: URL) -> Bool {
        let window = SnapshotWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 760, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: appearance)
        let controller = NSHostingController(rootView: AnyView(view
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
        // Draw SwiftUI directly. Caching a hidden window can enlarge 1x text on non-Retina displays.
        let renderer = ImageRenderer(content: view
            .environment(\.colorScheme, appearance == .aqua ? .light : .dark)
            .environment(\.controlActiveState, .key))
        renderer.scale = 3
        guard let pixels = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
        else { return false }
        return (try? png.write(to: url)) != nil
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

/// Match the native window's clip and shadow on the sample desktop.
private struct PillSnapshot: View {
    let content: PillView.Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PillView(content: content)
            .clipShape(RoundedRectangle(cornerRadius: RecordingPill.cornerRadius, style: .continuous))
            .compositingGroup()
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .padding(36)
            .background(
                LinearGradient(colors: scheme == .dark
                               ? [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.20, green: 0.14, blue: 0.24)]
                               : [Color(red: 0.74, green: 0.83, blue: 0.93), Color(red: 0.93, green: 0.84, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
