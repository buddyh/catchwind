import AppKit
import SwiftUI

/// Colors and small building blocks shared by the Settings panes.
extension Color {
    /// The app's one accent, for the moving lines, links and what is in use.
    static let wind = dynamic("Wind", light: (0.043, 0.424, 0.486), dark: (0.498, 0.827, 0.863))
    /// The accent behind white text and in switches. Darker in dark mode, so both stay readable.
    static let windFill = dynamic("WindFill", light: (0.043, 0.424, 0.486), dark: (0.129, 0.529, 0.592))
    /// The background of the window, the menu bar panel and the pill.
    static let paper = dynamic("Paper", light: (0.984, 0.988, 0.988), dark: (0.059, 0.110, 0.129))

    private static func dynamic(_ name: String, light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: name) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

extension Font {
    /// What the user said is always set in the system's serif, New York.
    static func words(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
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

extension NSColor {
    /// A keycap: white in light mode, a raised gray in dark mode.
    static let keycapFill = NSColor(name: "KeycapFill") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.36, alpha: 1)
            : NSColor.white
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
