import AppKit
import Combine
import SwiftUI

/// The settings window. Every control writes `config.yaml` through
/// `ConfigEdit`, the file watcher reloads the app, and the app hands the new
/// config back here. The file stays the one source of truth.
final class SettingsModel: ObservableObject {
    @Published private(set) var config: Config
    @Published private(set) var problems: [String] = []
    /// The file as it is now, and the lines that differ from when the window opened.
    @Published private(set) var text = ""
    @Published private(set) var changed: Set<Int> = []
    @Published private(set) var changedCount = 0
    @Published var loadError: String?
    @Published var writeError: String?
    /// The shortcut field is listening, so the hotkey must not start a dictation.
    @Published var capturing = false
    /// Bumped by Revert, so a field drops a draft it has not written yet.
    @Published private(set) var revision = 0
    /// Revert's write is read back by the file watcher; fields reset again once it lands.
    private var revertPending = false
    private var baseline = ""
    /// False when the file could not be read at open: Revert would write an empty file.
    @Published private(set) var canRevert = false
    /// `vocabulary.yaml` as it is now, decoded alone, without the packs.
    @Published var vocabularyText = ""
    @Published var ownVocabulary: Config.Vocabulary?
    @Published var uses: [String: [TermUses.Use]] = [:]
    @Published var usesUnreadable = false
    var packNames: [String: Set<String>] = [:]
    var openFile: () -> Void = {}
    var openFolder: () -> Void = {}
    var openRecordings: () -> Void = {}
    var askForKeys: () -> Void = {}

    init(config: Config) {
        self.config = config
        problems = config.problems()
        canRevert = refreshText()
        baseline = text
        diff()
        refreshVocabulary()
    }

    func update(_ config: Config) {
        self.config = config
        problems = config.problems()
        loadError = nil
        refreshText()
        refreshVocabulary()
        if revertPending {
            revertPending = false
            revision += 1
        }
    }

    /// What counts as a change starts again each time the window opens.
    func opened() {
        refreshVocabulary()
        canRevert = refreshText()
        baseline = text
        diff()
    }

    /// Nil when written, otherwise why not.
    @discardableResult
    func write(_ changes: [ConfigEdit.Change]) -> String? {
        do {
            try ConfigEdit.apply(changes)
            writeError = nil
        } catch {
            writeError = error.localizedDescription
        }
        refreshText()
        return writeError
    }

    /// `tryWrite` for a control with no field of its own to show the reason
    /// in: a refusal goes to the warning at the top of the window.
    @discardableResult
    func checkedWrite(_ changes: [ConfigEdit.Change]) -> Bool {
        guard let refusal = tryWrite(changes) else { return true }
        writeError = refusal
        return false
    }

    /// Writes the changes only if the file they make loads with no new
    /// problem. Returns what is wrong otherwise, and leaves the file alone.
    /// Steps are named by position, so the changes apply to the text the
    /// window shows, and only while the file still holds that text.
    func tryWrite(_ changes: [ConfigEdit.Change]) -> String? {
        if !FileManager.default.fileExists(atPath: ConfigStore.fileURL.path) {
            try? ConfigStore.createIfMissing()
            refreshText()
        }
        let shown = text
        guard (try? String(contentsOf: ConfigStore.fileURL, encoding: .utf8)) == shown else {
            refreshText()
            return "config.yaml changed while the window was open. Nothing was written. Look again, then retry."
        }
        let next = ConfigEdit.applying(changes, to: shown)
        if let refusal = ConfigEdit.refusal(of: next, from: shown) { return refusal }
        do {
            try next.write(to: ConfigStore.fileURL, atomically: true, encoding: .utf8)
            writeError = nil
        } catch {
            writeError = error.localizedDescription
        }
        refreshText()
        return writeError
    }

    /// The file changed but did not load: show its lines, keep the last good config.
    func reread() {
        refreshText()
    }

    func set(_ path: String, _ value: String) {
        write([.set(path.split(separator: ".").map(String.init), value)])
    }

    func revert() {
        guard canRevert else { return }
        revision += 1
        do {
            try baseline.write(to: ConfigStore.fileURL, atomically: true, encoding: .utf8)
            revertPending = true
            writeError = nil
        } catch {
            writeError = error.localizedDescription
        }
        refreshText()
    }

    var warnings: [String] {
        var out: [String] = []
        if let loadError { out.append("config.yaml can’t be read: \(loadError). The app keeps the last settings.") }
        if let writeError { out.append("Could not save: \(writeError)") }
        return out + problems
    }

    var lines: [String] { text.components(separatedBy: "\n") }

    @discardableResult
    private func refreshText() -> Bool {
        let read = try? String(contentsOf: ConfigStore.fileURL, encoding: .utf8)
        text = read ?? ""
        diff()
        return read != nil
    }

    private func diff() {
        let now = text.components(separatedBy: "\n")
        let difference = now.difference(from: baseline.components(separatedBy: "\n"))
        var inserted: Set<Int> = []
        var removed = 0
        for change in difference {
            switch change {
            case .insert(let offset, _, _): inserted.insert(offset)
            case .remove: removed += 1
            }
        }
        changed = inserted
        changedCount = max(inserted.count, removed)
    }
}

final class SettingsWindowController {
    let model: SettingsModel
    private var window: NSWindow?
    private var themeWatch: AnyCancellable?

    init(config: Config, openFile: @escaping () -> Void, openFolder: @escaping () -> Void,
         openRecordings: @escaping () -> Void, askForKeys: @escaping () -> Void) {
        model = SettingsModel(config: config)
        model.openFile = openFile
        model.openFolder = openFolder
        model.openRecordings = openRecordings
        model.askForKeys = askForKeys
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(model))
            let window = NSWindow(contentViewController: hosting)
            window.title = "\(AppVariant.displayName) Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1140, height: 800))
            window.contentMinSize = NSSize(width: 760, height: 520)
            window.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                   queue: .main) { [weak self] _ in
                self?.window?.makeFirstResponder(nil)
                self?.model.capturing = false
            }
            self.window = window
            themeWatch = model.$config.map(\.feedback.theme).removeDuplicates().sink { [weak window] theme in
                switch theme {
                case .system: window?.appearance = nil
                case .light: window?.appearance = NSAppearance(named: .aqua)
                case .dark: window?.appearance = NSAppearance(named: .darkAqua)
                }
            }
        }
        if window?.isVisible != true { model.opened() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - The shell

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General", transcription = "Transcription", vocabulary = "Vocabulary", models = "Models"
    var id: String { rawValue }
}

struct SettingsView: View {
    @EnvironmentObject var model: SettingsModel
    @State private var page = SettingsPage.general
    @State private var transform = ""
    @State private var term = ""

    var body: some View {
        VStack(spacing: 0) {
            SettingsHeader()
            WarningBanner(lines: model.warnings)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsPage.allCases) { item in
                        Button { page = item } label: {
                            Text(item.rawValue)
                                .font(.system(size: 14, weight: page == item ? .semibold : .regular))
                                .foregroundStyle(page == item ? Ink.accentText : Ink.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 12)
                                .background(RoundedRectangle(cornerRadius: 8).fill(page == item ? Ink.accentSoft : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 12)
                .frame(width: 210)
                .overlay(alignment: .trailing) { Rectangle().fill(Ink.line).frame(width: 1) }

                ScrollView {
                    Group {
                        switch page {
                        case .general: GeneralPage()
                        case .transcription: TranscriptionPage(selected: $transform)
                        case .vocabulary: VocabularyPage(selected: $term)
                        case .models: ModelsPage()
                        }
                    }
                    .padding(EdgeInsets(top: 24, leading: 32, bottom: 48, trailing: 32))
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Ink.surface)
                .frame(minWidth: 480)

                if page == .transcription || page == .vocabulary {
                    Group {
                        if page == .transcription { TransformAside(id: transform) } else { TermAside(name: $term) }
                    }
                    .frame(width: 380)
                    .background(Ink.aside)
                    .overlay(alignment: .leading) { Rectangle().fill(Ink.line).frame(width: 1) }
                }
            }
        }
        .background(Ink.window)
        .foregroundStyle(Ink.text)
        .font(.system(size: 14))
        .environment(\.contextPrimaryColor, model.config.feedback.primaryColor)
    }
}

private struct SettingsHeader: View {
    @EnvironmentObject var model: SettingsModel
    @State private var pathHover = false
    @State private var confirmRevert = false

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.accent)
                Text("ParrotFlow Settings").font(.system(size: 15, weight: .semibold))
            }
            Button { model.openFile() } label: {
                HStack(spacing: 6) {
                    Text(ConfigStore.fileURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.system(size: 12.5, design: .monospaced))
                        .underline(pathHover)
                    Image(systemName: "arrow.up.right.square").font(.system(size: 12))
                }
                .foregroundStyle(pathHover ? Ink.accent : Ink.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.well))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { pathHover = $0 }
            .help("Open config.yaml in VS Code, or your default editor")
            .accessibilityLabel("Open config.yaml in your editor")
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(model.loadError == nil ? Ink.ok : Ink.danger).frame(width: 8, height: 8)
                Text(model.loadError != nil ? "Not reloaded" : model.changedCount > 0 ? "Saved · app reloaded" : "Saved · in sync")
                    .font(.system(size: 13))
                    .foregroundStyle(model.loadError == nil ? Ink.ok : Ink.danger)
            }
            if model.changedCount > 0, model.canRevert {
                Button("Revert \(model.changedCount) line\(model.changedCount == 1 ? "" : "s")") { confirmRevert = true }
                    .buttonStyle(PFButton(kind: .normal, height: 34))
                    .help("Puts config.yaml back as it was when this window opened.")
                    .confirmationDialog("Put config.yaml back as it was when this window opened?",
                                        isPresented: $confirmRevert) {
                        Button("Revert", role: .destructive) { model.revert() }
                    } message: {
                        Text("Edits made since then are lost, in this window and in any other editor.")
                    }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Ink.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// Shown only when the file has a problem.
private struct WarningBanner: View {
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.bannerIcon).padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(lines.count == 1
                         ? "config.yaml has 1 problem. The rest of the file still applies."
                         : "config.yaml has \(lines.count) problems. The rest of the file still applies.")
                        .fontWeight(.semibold)
                    ForEach(lines, id: \.self) { Text(.init($0)).textSelection(.enabled) }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .foregroundStyle(Ink.bannerText)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(Ink.bannerSoft)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.bannerLine).frame(height: 1) }
        }
    }
}

// MARK: - Colors

/// The design's palette. Each color is picked when drawn, from the window's
/// appearance and `feedback.primary_color`, so both follow the config.
enum Ink {
    static let window = InkStyle(0xF6F6F7, 0x1C1C1F)
    static let surface = InkStyle(0xFFFFFF, 0x232327)
    static let aside = InkStyle(0xFBFBFC, 0x202024)
    static let panel = InkStyle(0xF6F6F7, 0x2A2A2F)
    static let line = InkStyle(0xE3E3E6, 0x3A3A40)
    static let text = InkStyle(0x16161A, 0xF2F2F4)
    static let secondary = InkStyle(0x55555E, 0xB4B4BD)
    static let tertiary = InkStyle(0x6B6B75, 0x8E8E99)
    static let lineNumber = InkStyle(0x8A8A94, 0x6B6B75)
    static let accent = InkStyle(0x5F46CA, 0x8B78E6, role: .accent)
    static let accentText = InkStyle(0x4A35A8, 0xC3B8F7, role: .tinted)
    static let accentSoft = InkStyle(0xF1EEFB, 0x2E2753, role: .tinted)
    static let accentBorder = InkStyle(0xD9D2F5, 0x4A3F86, role: .tinted)
    static let well = InkStyle(0xF2F2F4, 0x2F2F34)
    static let wellOn = InkStyle(0xFFFFFF, 0x4A4A52)
    static let field = InkStyle(0xCFCFD4, 0x4A4A52)
    static let off = InkStyle(0xCFCFD4, 0x55555E)
    static let ok = InkStyle(0x0A7F5F, 0x4CC59E)
    static let okText = InkStyle(0x0A6B50, 0x7FDCBC)
    static let okSoft = InkStyle(0xEAF6F1, 0x1D3A31)
    static let warnText = InkStyle(0x9A3412, 0xF5B48A)
    static let warnSoft = InkStyle(0xFFF4ED, 0x3A2418)
    static let danger = InkStyle(0xB42318, 0xF2877B)
    static let dangerText = InkStyle(0x7A271A, 0xF5B0A6)
    static let dangerSoft = InkStyle(0xFEF3F2, 0x3D1F1C)
    static let dangerLine = InkStyle(0xF3C7B4, 0x6B3227)
    static let bannerSoft = InkStyle(0xFDF6E7, 0x3A3018)
    static let bannerLine = InkStyle(0xF0D9A8, 0x5C4A22)
    static let bannerText = InkStyle(0x6B4A00, 0xF0D28F)
    static let bannerIcon = InkStyle(0xA86B00, 0xE0A93A)
    static let ink = InkStyle(0x16161A, 0xF2F2F4)
    static let inkText = InkStyle(0xFFFFFF, 0x16161A)
    static let white = InkStyle(0xFFFFFF, 0xFFFFFF)
}

struct InkStyle: ShapeStyle {
    /// `accent` is the configured color itself; `tinted` is drawn for the
    /// default purple and turned to the configured hue.
    enum Role { case fixed, accent, tinted }

    var light: UInt32
    var dark: UInt32
    var role = Role.fixed
    var alpha = 1.0

    init(_ light: UInt32, _ dark: UInt32, role: Role = .fixed, alpha: Double = 1) {
        self.light = light
        self.dark = dark
        self.role = role
        self.alpha = alpha
    }

    static let clear = InkStyle(0, 0, alpha: 0)

    func resolve(in environment: EnvironmentValues) -> Color {
        let isDark = environment.colorScheme == .dark
        let hex = environment.contextPrimaryColor
        let value = isDark ? dark : light
        let color: NSColor
        switch role {
        case .fixed: color = NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                                     blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        case .accent: color = ContextIdentity.accent(hex, dark: isDark)
        case .tinted: color = ContextIdentity.tinted(value, hex)
        }
        return Color(nsColor: color).opacity(alpha)
    }

    func opacity(_ value: Double) -> InkStyle {
        var copy = self
        copy.alpha *= value
        return copy
    }
}

extension Color {
    init?(hexString: String) {
        let digits = hexString.replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    var hexString: String? {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int((rgb.redComponent * 255).rounded()), g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

// MARK: - Controls

struct PageTitle: View {
    let title: String
    var subtitle = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold))
            if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(Ink.secondary) }
        }
    }
}

/// A titled block with a rule above it, as the design separates sections.
struct SettingsSection<Content: View>: View {
    let title: String
    var tip = ""
    var rule = true
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if !tip.isEmpty { Tip(text: tip) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, rule ? 20 : 0)
        .overlay(alignment: .top) { if rule { Rectangle().fill(Ink.line).frame(height: 1) } }
    }
}

/// The small "?" that explains a setting and names its key.
struct Tip: View {
    let text: String
    @State private var hover = false

    var body: some View {
        Text("?")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(hover ? Ink.accent : Ink.secondary)
            .frame(width: 18, height: 18)
            .background(Circle().fill(Ink.surface))
            .overlay(Circle().strokeBorder(hover ? Ink.accent : Ink.field))
            .padding(.leading, 6)
            .onHover { hover = $0 }
            .popover(isPresented: $hover, arrowEdge: .top) {
                Text(.init(text))
                    .font(.system(size: 12.5))
                    .lineSpacing(2)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
            }
            .accessibilityLabel(Text(.init(text)))
    }
}

struct FieldLabel: View {
    let title: String
    var tip = ""

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
            if !tip.isEmpty { Tip(text: tip) }
        }
        .font(.system(size: 13))
        .foregroundStyle(Ink.secondary)
    }
}

/// A label and help line on the left, a switch on the right.
struct SwitchRow: View {
    let title: String
    var help = ""
    var tip = ""
    let on: Bool
    var disabled = false
    let flip: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    if !tip.isEmpty { Tip(text: tip) }
                }
                if !help.isEmpty { Text(help).font(.system(size: 13)).foregroundStyle(Ink.secondary) }
            }
            Spacer()
            PFSwitch(on: on, label: title, flip: flip).disabled(disabled)
        }
        .padding(.vertical, 6)
    }
}

struct PFSwitch: View {
    let on: Bool
    let label: String
    var small = false
    let flip: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let width: CGFloat = small ? 40 : 44, height: CGFloat = small ? 24 : 26
        Button(action: flip) {
            Capsule()
                .fill(on ? Ink.accent : Ink.off)
                .frame(width: width, height: height)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: height - 6, height: height - 6)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                        .padding(3)
                }
                .animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The design's segmented control: a grey well, the chosen option raised.
struct Segmented<Value: Hashable>: View {
    let options: [(String, Value)]
    let selection: Value
    var wrap = false
    let pick: (Value) -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Group {
            if wrap {
                FlowLayout(spacing: 3) { buttons }
            } else {
                HStack(spacing: 3) { buttons }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.well))
        .opacity(enabled ? 1 : 0.45)
    }

    private var buttons: some View {
        ForEach(options.indices, id: \.self) { index in
            let option = options[index]
            let on = option.1 == selection
            Button { pick(option.1) } label: {
                Text(option.0)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.text)
                    .lineLimit(1)
                    .padding(.horizontal, wrap ? 10 : 4)
                    .frame(maxWidth: wrap ? nil : .infinity, minHeight: 30)
                    .frame(minWidth: wrap ? 64 : nil)
                    .background(RoundedRectangle(cornerRadius: 6).fill(on ? Ink.wellOn : .clear)
                        .shadow(color: .black.opacity(on ? 0.15 : 0), radius: 1, y: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

struct PFButton: ButtonStyle {
    enum Kind { case normal, soft, danger, dangerFill, outlineAccent }
    let kind: Kind
    var height: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, height: height)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: [.soft, .dangerFill, .outlineAccent].contains(kind) ? .semibold : .regular))
                .foregroundStyle(foreground)
                .padding(.horizontal, 12)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 8).fill(background))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border))
                .contentShape(Rectangle())
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
        }

        private var foreground: InkStyle {
            switch kind {
            case .normal: return Ink.text
            case .soft, .outlineAccent: return Ink.accentText
            case .danger: return Ink.danger
            case .dangerFill: return Ink.white
            }
        }

        private var background: InkStyle {
            switch kind {
            case .normal, .danger, .outlineAccent: return Ink.surface
            case .soft: return Ink.accentSoft
            case .dangerFill: return Ink.danger
            }
        }

        private var border: InkStyle {
            switch kind {
            case .normal: return Ink.field
            case .soft, .outlineAccent: return Ink.accentBorder
            case .danger: return Ink.dangerLine
            case .dangerFill: return .clear
            }
        }
    }
}

/// A text input that writes when you press Return or leave it.
struct InputField: View {
    let value: String
    var prompt = ""
    var mono = false
    var invalid = false
    let commit: (String) -> Void
    @EnvironmentObject private var settings: SettingsModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt))
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 14))
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(invalid ? Ink.danger : focused ? Ink.accent : Ink.field, lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .onSubmit(send)
            .onChange(of: focused) { _, now in if !now { send() } }
            .onAppear { text = value }
            .onChange(of: value) { _, now in if !focused { text = now } }
            .onChange(of: settings.revision) { _, _ in text = value }
    }

    private func send() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed != value { commit(trimmed) }
    }
}

struct Keycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(minWidth: 26, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.field))
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.field).frame(height: 1).padding(.horizontal, 3) }
    }
}

/// A note on a tinted background, as the design marks a consequence.
struct Note: View {
    enum Tone { case warn, ok }
    let text: String
    var tone = Tone.warn

    var body: some View {
        Text(.init(text))
            .font(.system(size: 13))
            .foregroundStyle(tone == .warn ? Ink.warnText : Ink.okText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(tone == .warn ? Ink.warnSoft : Ink.okSoft))
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
