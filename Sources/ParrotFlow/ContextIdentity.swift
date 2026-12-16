import AppKit
import SwiftUI

/// Which appearance the floating Context surfaces use.
///
/// `system` follows the current macOS appearance. Explicit `dark` and `light`
/// are literal overrides.
enum ContextAppearance: String, Codable, CaseIterable {
    case dark, light, system

    func resolved(against system: ColorScheme) -> ColorScheme {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return system
        }
    }
}

/// The visual constants shared by the Context pill, launch panel, setup and
/// status mark. The configured colour is the light-appearance accent; dark
/// appearance lifts the same hue until it clears the graphite surface.
enum ContextIdentity {
    static let defaultPrimary = "#5F46CA"
    static let glowBlur: CGFloat = 6
    /// Room each window leaves around its surface for the offset, the ambient
    /// shadow and the glow. The glow has to fade out inside it, or its edge is
    /// cut square.
    static let bleed: CGFloat = 14
    /// Setup and the tour leave room on the right and bottom only, so a
    /// `.window` surface draws the offset and no ambient shadow.
    static let windowGutter: CGFloat = 3

    static let lightSurface = NSColor(srgbRed: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255, alpha: 1)
    static let darkSurface = NSColor(srgbRed: 0x20 / 255, green: 0x1F / 255, blue: 0x1D / 255, alpha: 1)

    /// A neutral drawn for the default purple, turned to the accent's hue.
    /// The default gives the neutral back unchanged; a greyer accent gives a
    /// greyer neutral.
    static func tinted(_ neutral: NSColor, _ hex: String) -> NSColor {
        guard let base = nsColor(defaultPrimary).usingColorSpace(.sRGB),
              let chosen = nsColor(hex).usingColorSpace(.sRGB),
              let color = neutral.usingColorSpace(.sRGB)
        else { return neutral }
        var hue = color.hueComponent + chosen.hueComponent - base.hueComponent
        hue -= hue.rounded(.down)
        let saturation = color.saturationComponent * min(1, chosen.saturationComponent / base.saturationComponent)
        return NSColor(hue: hue, saturation: saturation, brightness: color.brightnessComponent, alpha: 1)
            .usingColorSpace(.sRGB) ?? neutral
    }

    static func tinted(_ rgb: UInt32, _ hex: String) -> NSColor {
        tinted(rgbColor(rgb), hex)
    }

    static func rgbColor(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    static func surface(dark: Bool) -> NSColor {
        dark ? darkSurface : lightSurface
    }

    /// `#RRGGBB`, normalised for display and comparison.
    static func normalised(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#",
              trimmed.dropFirst().allSatisfy({ $0.isHexDigit })
        else { return nil }
        return trimmed.uppercased()
    }

    static func nsColor(_ hex: String) -> NSColor {
        let effective = normalised(hex) ?? defaultPrimary
        let digits = effective.dropFirst()
        guard let value = UInt32(digits, radix: 16) else {
            return nsColor(defaultPrimary)
        }
        return rgbColor(value)
    }

    /// Preserve the chosen hue while ensuring primary marks do not disappear
    /// into either Context surface. The configured value is left untouched
    /// whenever it already has 3:1 contrast; otherwise it moves toward the
    /// appearance's readable pole.
    static func accent(_ hex: String, dark: Bool) -> NSColor {
        let base = nsColor(hex).usingColorSpace(.sRGB) ?? nsColor(defaultPrimary)
        return readable(base, on: surface(dark: dark), ratio: 3, dark: dark)
    }

    /// `color` unchanged when it already has `ratio` against `ground`, else moved
    /// toward the appearance's readable pole until it does.
    static func readable(_ color: NSColor, on ground: NSColor, ratio: CGFloat, dark: Bool) -> NSColor {
        if contrast(color, ground) >= ratio { return color }
        let pole = dark ? NSColor.white : NSColor.black
        for step in 1 ... 20 {
            let amount = CGFloat(step) / 20
            if let candidate = color.blended(withFraction: amount, of: pole),
               contrast(candidate, ground) >= ratio {
                return candidate
            }
        }
        return pole
    }

    /// Whichever neutral has more contrast with a filled accent. The accent is
    /// configurable, so its label cannot safely assume white or graphite from
    /// the surrounding appearance alone.
    static func foreground(on color: NSColor) -> NSColor {
        contrast(.white, color) >= contrast(.black, color) ? .white : .black
    }

    private static func contrast(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
        let a = luminance(lhs)
        let b = luminance(rhs)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func luminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
            + 0.7152 * channel(rgb.greenComponent)
            + 0.0722 * channel(rgb.blueComponent)
    }
}

enum ContextRadius {
    static let panel: CGFloat = 3
    static let control: CGFloat = 3
    static let key: CGFloat = 2
    static let pill: CGFloat = 4
    static let window: CGFloat = 6
}

/// What a raised surface is, which fixes its corner and its fill.
enum ContextSurfaceKind {
    case panel, pill, window

    var radius: CGFloat {
        switch self {
        case .panel: ContextRadius.panel
        case .pill: ContextRadius.pill
        case .window: ContextRadius.window
        }
    }

    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

/// The state a surface's offset shows: a neutral line at rest, the accent while
/// something is live, amber for a warning.
enum ContextLight {
    case rest, live, caution
}

struct ContextTheme {
    let scheme: ColorScheme
    let primaryHex: String

    var dark: Bool { scheme == .dark }

    var surface: Color { Color(nsColor: ContextIdentity.surface(dark: dark)) }
    var window: Color { Self.color(dark ? 0x181816 : 0xF1EFE9) }
    var key: Color { Self.color(dark ? 0x34332F : 0xE7E4DC) }
    var line: Color { dark ? .white.opacity(0.10) : .black.opacity(0.12) }

    var foreground: Color { Self.color(dark ? 0xF2F0EA : 0x1C1B19) }
    /// 12-point text, so held at 4.5:1 against the surface.
    var muted: Color { readable(dark ? 0xA8A498 : 0x5F5B53) }
    /// Mono caps labels. 4.5:1 on the surface and the window; not on a key.
    var label: Color { readable(dark ? 0x8E8A80 : 0x6E6A62) }

    var accent: Color { Color(nsColor: ContextIdentity.accent(primaryHex, dark: dark)) }
    /// Text set directly on the configurable accent.
    var onAccent: Color {
        let fill = ContextIdentity.accent(primaryHex, dark: dark)
        return Color(nsColor: ContextIdentity.foreground(on: fill))
    }

    var controlFill: Color { dark ? .white.opacity(0.04) : .black.opacity(0.03) }
    var controlEdge: Color { dark ? .white.opacity(0.12) : .black.opacity(0.12) }
    /// The thick bottom edge of a key.
    var keyEdge: Color { dark ? Self.color(0x0A0A09) : .black.opacity(0.35) }

    /// The light platinum surface needs darker variants for 12-point text.
    var caution: Color { Self.color(dark ? 0xE8AA5A : 0x8A5A00) }
    var failure: Color { readable(dark ? 0xC25F59 : 0x9D3732) }

    func offset(_ light: ContextLight) -> Color {
        switch light {
        case .rest: return dark ? Self.color(0x050504) : Self.color(0x1C1B19).opacity(0.35)
        case .live: return accent
        case .caution: return caution
        }
    }

    var highlight: Color { .white.opacity(dark ? 0.05 : 0.7) }
    var ambient: Color { .black.opacity(dark ? 0.4 : 0.22) }

    private func readable(_ rgb: UInt32) -> Color {
        Color(nsColor: ContextIdentity.readable(ContextIdentity.rgbColor(rgb),
                                                on: ContextIdentity.surface(dark: dark),
                                                ratio: 4.5, dark: dark))
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(nsColor: ContextIdentity.rgbColor(rgb))
    }
}

/// How much light a Context surface gives off.
///
/// `arrive` is one comet round the edge when the surface opens, over a still
/// glow. `listen` breathes the glow and keeps the comet going: the mic is open.
/// `work` keeps the comet going faster over a still glow.
enum ContextGlowMode: Equatable {
    case none, arrive, listen, work

    var turn: TimeInterval { self == .work ? 9.6 : 14 }
}

/// Every raised Context surface: a 2-point offset with no blur over a soft
/// ambient shadow, a one-point line and a highlight along the top edge. Both
/// shadows stay inside `ContextIdentity.bleed`. A `.window` has no ambient.
struct ContextSurface: ViewModifier {
    let kind: ContextSurfaceKind
    let theme: ContextTheme
    var light: ContextLight = .rest
    var glow: ContextGlowMode = .none
    var border: Color?

    static let offset: CGFloat = 2
    static let ambientDrop: CGFloat = 2
    static let ambientBlur: CGFloat = 2.5

    func body(content: Content) -> some View {
        let shape = kind.shape
        content
            .background {
                if glow != .none {
                    ContextGlow(shape: shape, theme: theme, light: glow)
                }
                shape.fill(theme.offset(light))
                    .offset(x: Self.offset, y: Self.offset)
                shape.fill(kind == .window ? theme.window : theme.surface)
                    .shadow(color: kind == .window ? .clear : theme.ambient,
                            radius: Self.ambientBlur, y: Self.ambientDrop)
            }
            .overlay(alignment: .top) {
                theme.highlight
                    .frame(height: 1)
                    .padding(.top, 1)
                    .padding(.horizontal, kind.radius)
            }
            .overlay(shape.strokeBorder(border ?? theme.line, lineWidth: 1))
            .overlay {
                if glow != .none {
                    ContextComet(shape: shape, theme: theme, light: glow)
                }
            }
    }
}

/// The accent blurred under the offset. It stays still and only its
/// opacity moves, so the blur is drawn once.
private struct ContextGlow<S: InsettableShape>: View {
    let shape: S
    let theme: ContextTheme
    let light: ContextGlowMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breath = false

    private var breathes: Bool { light == .listen && !reduceMotion }

    var body: some View {
        shape
            .fill(theme.accent)
            .blur(radius: ContextIdentity.glowBlur)
            .opacity(breathes ? (breath ? 0.5 : 0.22) : (theme.dark ? 0.4 : 0.3))
            .animation(breathes ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default,
                       value: breath)
            .onChange(of: breathes, initial: true) { _, now in breath = now }
            .allowsHitTesting(false)
    }
}

/// A short bright arc that runs round the edge: accent, then white at its head.
private struct ContextComet<S: InsettableShape>: View {
    let shape: S
    let theme: ContextTheme
    let light: ContextGlowMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = -90
    @State private var shown = 1.0

    var body: some View {
        shape
            .strokeBorder(
                AngularGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: 0.8),
                        .init(color: theme.accent, location: 0.9),
                        .init(color: .white, location: 0.975),
                        .init(color: .clear, location: 1)
                    ],
                    center: .center, angle: .degrees(angle)
                ),
                lineWidth: 1
            )
            .opacity(reduceMotion ? 0 : shown * 0.5)
            .onChange(of: light, initial: true) { _, _ in run() }
            .onChange(of: reduceMotion) { _, _ in run() }
            .allowsHitTesting(false)
    }

    private func run() {
        guard !reduceMotion, light != .none else { return }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { angle = -90; shown = 1 }
        if light == .arrive {
            // The open offer folds after 6 s; the lap and its fade end before.
            withAnimation(.easeInOut(duration: 5.4)) { angle = 270 }
            withAnimation(.easeOut(duration: 0.6).delay(4.8)) { shown = 0 }
        } else {
            withAnimation(.linear(duration: light.turn).repeatForever(autoreverses: false)) { angle = 270 }
        }
    }
}

extension View {
    func contextSurface(
        _ kind: ContextSurfaceKind, theme: ContextTheme, light: ContextLight = .rest,
        glow: ContextGlowMode = .none, border: Color? = nil
    ) -> some View {
        modifier(ContextSurface(kind: kind, theme: theme, light: light, glow: glow, border: border))
    }
}

private struct ContextPrimaryColorKey: EnvironmentKey {
    static let defaultValue = ContextIdentity.defaultPrimary
}

extension EnvironmentValues {
    var contextPrimaryColor: String {
        get { self[ContextPrimaryColorKey.self] }
        set { self[ContextPrimaryColorKey.self] = newValue }
    }
}

/// The compact Context/voice mark. A rounded open frame locates three voice
/// bars without turning into another microphone glyph or a signal-strength
/// staircase.
struct ContextVoiceMark: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 18
            func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(x: x * scale, y: y * scale, width: width * scale, height: height * scale)
            }
            var frame = Path()
            frame.move(to: CGPoint(x: 8 * scale, y: 3 * scale))
            frame.addLine(to: CGPoint(x: 5 * scale, y: 3 * scale))
            frame.addQuadCurve(
                to: CGPoint(x: 3 * scale, y: 5 * scale),
                control: CGPoint(x: 3 * scale, y: 3 * scale)
            )
            frame.addLine(to: CGPoint(x: 3 * scale, y: 13 * scale))
            frame.addQuadCurve(
                to: CGPoint(x: 5 * scale, y: 15 * scale),
                control: CGPoint(x: 3 * scale, y: 15 * scale)
            )
            frame.addLine(to: CGPoint(x: 8 * scale, y: 15 * scale))
            context.stroke(
                frame, with: .color(color),
                style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round)
            )
            for bar in [rect(9, 6, 2, 6), rect(12, 4, 2, 10), rect(15, 7, 2, 4)] {
                context.fill(
                    Path(roundedRect: bar, cornerRadius: scale), with: .color(color)
                )
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

enum ContextStatusMark {
    enum State: Equatable {
        case idle, processing, recording, failure

        var accessibilityLabel: String {
            switch self {
            case .idle: return "\(AppVariant.displayName) idle"
            case .processing: return "\(AppVariant.displayName) processing"
            case .recording: return "\(AppVariant.displayName) recording"
            case .failure: return "\(AppVariant.displayName) needs attention"
            }
        }
    }

    /// Native 18-point status image. Idle release builds remain templates so
    /// macOS supplies the correct menu-bar colour in every appearance.
    static func image(
        state: State, primaryHex: String, dark: Bool, dev: Bool = AppVariant.isDev
    ) -> NSImage {
        let colour: NSColor
        let template: Bool
        switch state {
        case .idle:
            colour = dev ? ContextIdentity.accent(primaryHex, dark: dark) : .black
            template = !dev
        case .processing:
            colour = ContextIdentity.accent(primaryHex, dark: dark)
            template = false
        case .recording:
            colour = NSColor(srgbRed: 1, green: 0.56, blue: 0.05, alpha: 1)
            template = false
        case .failure:
            colour = NSColor(srgbRed: 0.90, green: 0.25, blue: 0.27, alpha: 1)
            template = false
        }

        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            let host = NSHostingView(rootView: ContextVoiceMark(color: Color(nsColor: colour)))
            host.frame = bounds
            guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
            host.cacheDisplay(in: bounds, to: rep)
            rep.draw(in: bounds)
            return true
        }
        image.isTemplate = template
        image.accessibilityDescription = state.accessibilityLabel
        return image
    }
}

/// The actual generated menu-bar images, shown together by `--panel-sheet` at
/// their native 18-point size in both appearances.
struct ContextStatusMarkPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    let primaryHex: String

    private let states: [ContextStatusMark.State] = [
        .idle, .processing, .recording, .failure,
    ]

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                VStack(spacing: 5) {
                    Image(nsImage: ContextStatusMark.image(
                        state: state, primaryHex: primaryHex,
                        dark: colorScheme == .dark, dev: false
                    ))
                    .frame(width: 18, height: 18)
                    Text(state.accessibilityLabel.replacingOccurrences(
                        of: "\(AppVariant.displayName) ", with: ""
                    ))
                    .font(.system(size: 9))
                }
            }
        }
        .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
        .padding(12)
        .background(colorScheme == .dark ? Color(hex: 0x242424) : Color.white)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
