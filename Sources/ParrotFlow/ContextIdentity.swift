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

/// The visual constants shared by the Context pill, launch panel and status
/// mark. The configured colour is the light-appearance accent; dark appearance
/// lifts the same hue until it clears the charcoal surface.
enum ContextIdentity {
    static let defaultPrimary = "#5F46CA"
    static let radius: CGFloat = 6
    static let shadowOffset: CGFloat = 3
    static let glowBlur: CGFloat = 6
    /// Window margin round a lit surface. The glow has to fade out inside it,
    /// or its edge is cut square.
    static let bleed: CGFloat = 14

    static let lightSurface = NSColor(
        srgbRed: 0xF4 / 255, green: 0xF2 / 255, blue: 0xFD / 255, alpha: 1
    )
    static let darkSurface = NSColor(
        srgbRed: 0x28 / 255, green: 0x26 / 255, blue: 0x36 / 255, alpha: 1
    )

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
        tinted(NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                       blue: CGFloat(rgb & 0xFF) / 255, alpha: 1), hex)
    }

    static func surface(_ hex: String, dark: Bool) -> NSColor {
        tinted(dark ? darkSurface : lightSurface, hex)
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
        return NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Preserve the chosen hue while ensuring primary marks do not disappear
    /// into either Context surface. The configured value is left untouched
    /// whenever it already has 3:1 contrast; otherwise it moves toward the
    /// appearance's readable pole.
    static func accent(_ hex: String, dark: Bool) -> NSColor {
        let base = nsColor(hex).usingColorSpace(.sRGB) ?? nsColor(defaultPrimary)
        return readable(base, on: surface(hex, dark: dark), ratio: 3, dark: dark)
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
    /// configurable, so its label cannot safely assume white or charcoal from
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

struct ContextTheme {
    let scheme: ColorScheme
    let primaryHex: String

    var dark: Bool { scheme == .dark }
    var foreground: Color { Color(nsColor: ContextIdentity.tinted(dark ? 0xEEEDFA : 0x2D2848, primaryHex)) }
    /// 12-point text, so held at 4.5:1 against the tinted surface whatever the accent.
    var muted: Color {
        Color(nsColor: ContextIdentity.readable(ContextIdentity.tinted(dark ? 0xB3AEC9 : 0x6B6481, primaryHex),
                                                on: ContextIdentity.surface(primaryHex, dark: dark),
                                                ratio: 4.5, dark: dark))
    }
    var surface: Color { Color(nsColor: ContextIdentity.surface(primaryHex, dark: dark)) }
    var accent: Color { Color(nsColor: ContextIdentity.accent(primaryHex, dark: dark)) }
    /// Revision 09: a light graphic offset on charcoal, the original black
    /// offset on platinum. Both are opaque shapes with no blur.
    var hardShadow: Color {
        dark ? Color(nsColor: ContextIdentity.tinted(0x8F8AA6, primaryHex)) : .black.opacity(0.8)
    }
    var edge: Color { foreground.opacity(0.65) }
    var controlFill: Color { foreground.opacity(dark ? 0.045 : 0.025) }
    var controlEdge: Color { muted.opacity(0.22) }
    /// Semantic warning colours stay amber/scarlet, but the platinum surface
    /// needs darker variants for 12-point text. These clear 4.5:1 there; dark
    /// appearance keeps the established Parrot colours.
    var caution: Color { dark ? Parrot.amber : Color(hex: 0x8A5A00) }
    var failure: Color { dark ? Parrot.scarlet : Color(hex: 0x9D3732) }
    /// Text set directly on the configurable accent.
    var onAccent: Color {
        let fill = ContextIdentity.accent(primaryHex, dark: dark)
        return Color(nsColor: ContextIdentity.foreground(on: fill))
    }
}

/// How much light a Context surface gives off.
///
/// `arrive` is one comet round the edge when the surface opens, over a still
/// glow. `listen` breathes the glow and keeps the comet going: the mic is open.
/// `work` keeps the comet going faster over a still glow.
enum ContextLight: Equatable {
    case none, arrive, listen, work

    var turn: TimeInterval { self == .work ? 9.6 : 14 }
}

struct ContextSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let border: Color
    let theme: ContextTheme
    var light: ContextLight = .none
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        content
            .background {
                if light != .none {
                    ContextGlow(shape: shape, theme: theme, light: light)
                }
                shape.fill(theme.hardShadow)
                    .offset(x: ContextIdentity.shadowOffset, y: ContextIdentity.shadowOffset)
                shape.fill(theme.surface)
            }
            .overlay(shape.strokeBorder(border, lineWidth: 1 / scale))
            .overlay {
                if light != .none {
                    ContextComet(shape: shape, theme: theme, light: light)
                }
            }
    }
}

/// The accent blurred under the hard shadow. It stays still and only its
/// opacity moves, so the blur is drawn once.
private struct ContextGlow<S: InsettableShape>: View {
    let shape: S
    let theme: ContextTheme
    let light: ContextLight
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
    let light: ContextLight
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
    func contextSurface<S: InsettableShape>(
        _ shape: S, border: Color, theme: ContextTheme, light: ContextLight = .none
    ) -> some View {
        modifier(ContextSurface(shape: shape, border: border, theme: theme, light: light))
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
