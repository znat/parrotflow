import AppKit
import CoreText
import SwiftUI

/// Geist and Geist Mono, bundled under `Resources/Fonts`. Each font falls back
/// to the system face when the files did not register.
enum ContextFont {
    enum Weight: String, CaseIterable {
        case regular = "Regular", medium = "Medium", semibold = "SemiBold"

        var system: Font.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            }
        }
    }

    static func text(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        available ? .custom("Geist-\(weight.rawValue)", fixedSize: size) : .system(size: size, weight: weight.system)
    }

    static func mono(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        available
            ? .custom("GeistMono-\(weight.rawValue)", fixedSize: size)
            : .system(size: size, weight: weight.system, design: .monospaced)
    }

    static let labelSize: CGFloat = 10.5

    static let available: Bool = {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "ttf" {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(file as CFURL, .process, &error) {
                let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
                Log.write("fonts: \(file.lastPathComponent) did not register: \(reason)")
            }
        }
        return ["Geist", "GeistMono"].allSatisfy { family in
            Weight.allCases.allSatisfy { NSFont(name: "\(family)-\($0.rawValue)", size: 12) != nil }
        }
    }()

    private static var directory: URL {
        if !Permissions.isRunningFromBuildDirectory,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
    }
}

extension View {
    /// A mono caps label: Geist Mono 10.5, uppercase, 12% tracking.
    func contextLabel(_ color: Color) -> some View {
        font(ContextFont.mono(ContextFont.labelSize, .medium))
            .tracking(ContextFont.labelSize * 0.12)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }
}

/// A key-style secondary button, or the accent primary. Pressed, it sinks a point.
struct ContextButtonStyle: ButtonStyle {
    enum Role { case key, primary }

    var role = Role.key
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.contextPrimaryColor) private var primaryColor
    @Environment(\.isEnabled) private var isEnabled

    static let edge: CGFloat = 2

    func makeBody(configuration: Configuration) -> some View {
        let theme = ContextTheme(scheme: colorScheme, primaryHex: primaryColor)
        let shape = RoundedRectangle(cornerRadius: ContextRadius.control, style: .continuous)
        let sunk: CGFloat = configuration.isPressed ? 1 : 0
        configuration.label
            .font(ContextFont.text(12, role == .primary ? .semibold : .medium))
            .foregroundStyle(role == .primary ? theme.onAccent : theme.foreground)
            .padding(.horizontal, 11)
            .frame(minHeight: 22)
            .background(shape.fill(role == .primary ? theme.accent : theme.key))
            .padding(.bottom, Self.edge - sunk)
            .background(shape.fill(theme.keyEdge))
            .overlay(shape.strokeBorder(role == .primary ? .white.opacity(0.18) : theme.line, lineWidth: 1))
            .padding(.top, sunk)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A key on the keyboard, as text: the hotkey, a chip's shortcut.
struct ContextKeycap: View {
    let text: String
    var size: CGFloat = 10
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.contextPrimaryColor) private var primaryColor

    var body: some View {
        let theme = ContextTheme(scheme: colorScheme, primaryHex: primaryColor)
        let shape = RoundedRectangle(cornerRadius: ContextRadius.key, style: .continuous)
        Text(text)
            .font(ContextFont.mono(size, .medium))
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, size / 2)
            .frame(minWidth: size * 1.8, minHeight: size * 1.6)
            .background(shape.fill(theme.key))
            .padding(.bottom, ContextButtonStyle.edge)
            .background(shape.fill(theme.keyEdge))
            .overlay(shape.strokeBorder(theme.line, lineWidth: 1))
            .fixedSize()
    }
}

/// A 6-point light with a soft glow.
struct ContextStatusLight: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .shadow(color: color, radius: 3)
            .accessibilityHidden(true)
    }
}

/// The strip across the top of a panel: a mono caps title on the left, and an
/// optional label with a status light on the right.
struct ContextLabelStrip: View {
    let title: String
    var trailing: String?
    var status: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.contextPrimaryColor) private var primaryColor

    var body: some View {
        let theme = ContextTheme(scheme: colorScheme, primaryHex: primaryColor)
        HStack(spacing: 6) {
            Text(title).contextLabel(theme.muted)
            Spacer(minLength: 8)
            if let status { ContextStatusLight(color: status) }
            if let trailing { Text(trailing).contextLabel(theme.label) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
    }
}

/// Every building block at rest, live and in caution, for `--panel-sheet`.
struct ContextSpecimen: View {
    @Environment(\.colorScheme) private var colorScheme

    static let size = NSSize(width: 600, height: 300)

    var body: some View {
        let theme = ContextTheme(scheme: colorScheme, primaryHex: ContextIdentity.defaultPrimary)
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    ContextLabelStrip(title: "Vocabulary", trailing: "Learn?")
                    Text("I wanna work on disfluency.")
                        .font(ContextFont.text(14.5))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    HStack(spacing: 6) {
                        Button {} label: { HStack(spacing: 7) { ContextKeycap(text: "Y"); Text("Yes") } }
                            .buttonStyle(ContextButtonStyle(role: .primary))
                        Button {} label: { HStack(spacing: 7) { ContextKeycap(text: "N"); Text("No") } }
                            .buttonStyle(ContextButtonStyle())
                        Button("Disabled") {}
                            .buttonStyle(ContextButtonStyle())
                            .disabled(true)
                    }
                    .padding([.horizontal, .bottom], 14)
                }
                .contextSurface(.panel, theme: theme)

                HStack(spacing: 18) {
                    Text("Listening").font(ContextFont.text(12.5, .medium))
                        .padding(.horizontal, 12).frame(height: 30)
                        .contextSurface(.pill, theme: theme, light: .live)
                    Text("Thinking…").font(ContextFont.text(12.5, .medium))
                        .padding(.horizontal, 12).frame(height: 30)
                        .contextSurface(.pill, theme: theme)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ContextLabelStrip(title: "Microphone", trailing: "Check", status: theme.caution)
                VStack(alignment: .leading, spacing: 6) {
                    Text("AirPods will cost you words").font(ContextFont.text(13.5, .semibold))
                    Text("Switch to the built-in mic.").font(ContextFont.text(12)).foregroundStyle(theme.muted)
                    HStack(spacing: 6) {
                        Text("Hold").font(ContextFont.text(12)).foregroundStyle(theme.muted)
                        ContextKeycap(text: "Right ⌥", size: 13)
                    }
                    Text("npx skills add znat/parrotflow").font(ContextFont.mono(11))
                }
                .padding(14)
            }
            .frame(width: 230)
            .contextSurface(.panel, theme: theme, light: .caution, border: theme.caution.opacity(0.4))
        }
        .foregroundStyle(theme.foreground)
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}
