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
                let url = dir.appendingPathComponent("settings-\(shot.name)-\(name).png")
                if renderWindow(SettingsView(model: model, pane: shot.pane), appearance: appearance, to: url) {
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

    // MARK: Shots

    enum Variant { case standard, quiet }

    private static let shots: [(name: String, pane: SettingsPane, variant: Variant)] = [
        ("general", .general, .standard),
        ("general-toggle", .general, .quiet),
        ("models", .models, .standard),
        ("models-busy", .models, .quiet),
        ("radar", .radar, .standard),
        ("radar-quiet", .radar, .quiet),
        ("permissions", .permissions, .standard),
        ("permissions-quiet", .permissions, .quiet),
        ("about", .about, .standard),
    ]

    private static let pills: [(String, PillView.Content)] = [
        ("listening", .listening),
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
        model.microphone = .granted
        model.accessibility = .denied

        switch variant {
        case .standard:
            model.radarLastChecked = Date().addingTimeInterval(-2 * 3600)
            model.radarLastCheckOK = true
            model.suggestion = .init(modelID: "cohere-transcribe-2.0", displayName: "Cohere Transcribe 2",
                                     gain: 0.80, setWins: 7, setCount: 9, sizeText: "2.35 GB")
            model.waitingOnRuntimeCount = 2
            model.dismissed = [.init(id: "parakeet-ultra@a1539be", displayName: "Parakeet Ultra")]
        case .quiet:
            settings.hotkey = .fn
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
            let first = model.models[0]
            model.models[0] = .init(id: first.id, displayName: first.displayName, detail: first.detail,
                                    sizeText: first.sizeText, status: .activeNotLoaded,
                                    isDefault: first.isDefault, averageWER: first.averageWER)
        }
        return model
    }

    // MARK: Rendering

    /// Renders the view in a window built like the real one, title bar included.
    private static func renderWindow(_ view: SettingsView, appearance: NSAppearance.Name, to url: URL) -> Bool {
        let window = SnapshotWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let toolbar = NSToolbar(identifier: "SnapshotToolbar")
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: appearance)
        let controller = NSHostingController(rootView: AnyView(view.environment(\.isSnapshot, true).environment(\.controlActiveState, .key)))
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 720, height: 600))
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
