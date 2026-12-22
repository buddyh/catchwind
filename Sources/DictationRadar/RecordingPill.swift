import AppKit
import SwiftUI
import DictationCore

/// A small floating capsule near the bottom of the screen. It never takes
/// focus and ignores the mouse, so the app you are dictating into stays active.
@MainActor
final class RecordingPill {
    enum Mode {
        /// `onDefaultMicrophone`: the chosen microphone isn't available.
        case listening(onDefaultMicrophone: Bool), transcribing
        /// Recording with no key held. `stopKey` is the shortcut that stops it.
        case handsFree(stopKey: String, onDefaultMicrophone: Bool = false)
    }

    fileprivate static let cornerRadius: CGFloat = 18

    private let panel: NSPanel
    private let background = NSView()
    private let hosting: NSHostingView<PillView>
    private var hideTask: Task<Void, Never>?
    private let levels: VoiceLevels

    init(levels: VoiceLevels) {
        self.levels = levels
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 150, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        background.wantsLayer = true
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]

        hosting = NSHostingView(rootView: PillView(content: nil, levels: levels))
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background
    }

    /// Feed the loudness of the latest block of audio to the level bars.
    /// Readings that arrive after listening ended are dropped.
    func setLevel(rms: Float) {
        guard isListening else { return }
        levels.push(rms: rms)
    }

    private var isListening = false

    func show(_ mode: Mode) {
        hideTask?.cancel()
        switch mode {
        case let .listening(onDefaultMicrophone):
            levels.reset()
            present(.listening(onDefaultMicrophone: onDefaultMicrophone))
        case .transcribing: present(.transcribing)
        case let .handsFree(stopKey, onDefaultMicrophone):
            present(.handsFree(stopKey: stopKey, onDefaultMicrophone: onDefaultMicrophone))
        }
    }

    /// Show a short message, then hide.
    func flash(_ message: String, seconds: Double = 2.5) {
        present(.message(message))
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
        isListening = false
        // Drop the content so the animations stop while the pill is hidden.
        hosting.rootView = PillView(content: nil, levels: levels)
    }

    private func present(_ content: PillView.Content) {
        switch content {
        case .listening, .handsFree: isListening = true
        case .transcribing, .message: isListening = false
        }
        hosting.rootView = PillView(content: content, levels: levels)
        let size = hosting.fittingSize
        panel.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        background.layer?.cornerRadius = Self.cornerRadius
        background.layer?.cornerCurve = .continuous
        position()
        guard !panel.isVisible else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    private func position() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24))
    }
}

struct PillView: View {
    enum Content: Equatable {
        case listening(onDefaultMicrophone: Bool = false), transcribing
        case handsFree(stopKey: String, onDefaultMicrophone: Bool = false)
        case message(String)
    }

    /// What the pill shows. Nil while hidden.
    let content: Content?
    /// Live microphone levels for the lines.
    var levels: VoiceLevels? = nil

    /// The same for every state with lines, so the pill doesn't jump between them.
    private static let width: CGFloat = 320

    var body: some View {
        Group {
            switch content {
            case let .listening(onDefaultMicrophone):
                lines(.voice) {
                    Text(onDefaultMicrophone ? "Listening with the default microphone" : "Listening")
                }
            case let .handsFree(stopKey, onDefaultMicrophone):
                lines(.voice) {
                    HStack(spacing: 5) {
                        Text(onDefaultMicrophone ? "Hands-free with the default microphone" : "Hands-free")
                            .foregroundStyle(.primary)
                            .padding(.trailing, 6)
                        Keycap(label: stopKey, fontSize: 11)
                        Text("stops")
                        Keycap(label: "esc", fontSize: 11)
                            .padding(.leading, 6)
                        Text("cancels")
                    }
                }
            case .transcribing:
                lines(.settling) { Text("Transcribing") }
            case let .message(text):
                WrappingWidth(maximum: 360) {
                    Text(text)
                        .font(.system(size: 13, weight: .medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            case nil:
                EmptyView()
            }
        }
        .foregroundStyle(.primary)
        .background(Color.paper)
        .overlay {
            RoundedRectangle(cornerRadius: RecordingPill.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
    }

    private func lines(_ mode: WindlineView.Mode, @ViewBuilder label: () -> some View) -> some View {
        VStack(spacing: 2) {
            WindlineView(mode: mode, levels: levels)
                .frame(height: 42)
            label()
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: 21)
                .padding(.horizontal, 16)
        }
        .padding(.top, 2)
        .padding(.bottom, 9)
        .frame(minWidth: Self.width)
        .fixedSize()
    }
}

/// Lets a text wrap at a width and reports the height of all its lines, which
/// a plain `frame(maxWidth:)` doesn't when the pill asks for its fitting size.
private struct WrappingWidth: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(.init(width: maximum, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: maximum, height: nil))
    }
}
