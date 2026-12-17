import AppKit
import SwiftUI

/// Colors and small building blocks shared by the Settings panes.
extension Color {
    /// The radar's signature color. A calm teal, a little brighter in dark mode.
    static let radar = Color(nsColor: NSColor(name: "RadarTeal") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.27, green: 0.84, blue: 0.75, alpha: 1)
            : NSColor(srgbRed: 0.03, green: 0.58, blue: 0.53, alpha: 1)
    })
}

/// A rounded tile with a white SF Symbol, like the icons in System Settings.
struct SymbolTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(color.gradient)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.56, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.black.opacity(0.08), lineWidth: 0.5)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A key on a keyboard, drawn small enough to sit in a line of text.
struct Keycap: View {
    let label: String
    var fontSize: CGFloat = 11

    var body: some View {
        Text(label)
            .font(.system(size: fontSize, weight: .medium, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, fontSize * 0.5)
            .frame(minWidth: fontSize * 2, minHeight: fontSize * 1.9)
            .background {
                RoundedRectangle(cornerRadius: fontSize * 0.42, style: .continuous)
                    .fill(Color(nsColor: .keycapFill))
                    .shadow(color: .black.opacity(0.22), radius: 0, x: 0, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: fontSize * 0.42, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
            }
    }
}

/// A small tinted capsule that states a status, such as "In use".
struct StatusBadge: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
            Text(text)
        }
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.13), in: Capsule())
            .fixedSize()
    }
}

/// Behind-window vibrancy for the sidebar.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

extension NSColor {
    /// A keycap: white in light mode, a raised gray in dark mode.
    static let keycapFill = NSColor(name: "KeycapFill") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.36, alpha: 1)
            : NSColor.white
    }

    /// What the sidebar looks like over a plain desktop. Used only by snapshot
    /// renders, which can't capture behind-window vibrancy.
    static let snapshotSidebar = NSColor(name: "SnapshotSidebar") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.175, alpha: 1)
            : NSColor(srgbRed: 0.905, green: 0.905, blue: 0.915, alpha: 1)
    }
}

/// Snapshot renders can't capture behind-window vibrancy, so they use a flat
/// color close to what the sidebar shows over a plain desktop.
private struct SnapshotModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSnapshot: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}

/// "3 hours ago", kept current while the window is open.
struct RelativeTimeText: View {
    let date: Date
    var prefix = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(prefix + Self.format(date, relativeTo: context.date))
        }
    }

    static func format(_ date: Date, relativeTo now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// Section footer text, aligned with the section's content.
struct FormFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The grouped form every pane uses, drawn on the window background so
    /// the pane title and the form read as one surface.
    func settingsForm() -> some View {
        formStyle(.grouped).scrollContentBackground(.hidden)
    }
}
