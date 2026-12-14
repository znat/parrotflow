import AppKit
import Carbon.HIToolbox
import SwiftUI

struct GeneralPage: View {
    @EnvironmentObject var model: SettingsModel
    @State private var tail = 0.3
    @State private var delay = 0.18
    @State private var volume = 0.3
    @State private var advanced = false
    @State private var message = ""
    @State private var refused = false

    private var hotkey: Config.Hotkey { model.config.hotkey }
    private var isBare: Bool { hotkey.modifiers.isEmpty && ModifierKey(name: hotkey.key) != nil }
    private var feedback: Config.Feedback { model.config.feedback }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            hotkeySection
            audioSection
            appearanceSection
            loggingSection
            filesSection
        }
        .onAppear(perform: sync)
        .onChange(of: model.config.hotkey) { _, _ in sync() }
        .onChange(of: model.config.feedback.soundVolume) { _, _ in sync() }
    }

    // MARK: Hotkey

    private var hotkeySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("General").font(.system(size: 22, weight: .semibold))
            Text("Hotkey").font(.system(size: 15, weight: .semibold)).padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel(title: "Shortcut", tip: "Click the field and press the keys. A modifier pressed and let go on its own, such as right ⌘, "
                    + "becomes a bare modifier. Any other key needs ⌘, ⌃, ⌥ or ⇧ with it. Written to `hotkey.key` and `hotkey.modifiers`. Default "
                        + "`right_command`.")
                FlowLayout(spacing: 10) {
                    ShortcutField(key: hotkey.key, modifiers: hotkey.modifiers, capturing: $model.capturing) { key, mods in
                        model.write([.set(["hotkey", "key"], ConfigEdit.scalar(key)),
                                     .set(["hotkey", "modifiers"], ConfigEdit.flowList(mods))])
                        message = mods.isEmpty
                            ? "Saved. Hold it alone to dictate; with another key it stays a shortcut."
                            : "Saved. The menu bar says so if another app already has it."
                        refused = false
                    } refuse: { reason in
                        message = reason
                        refused = !reason.isEmpty
                    }
                    Text("or").font(.system(size: 12.5)).foregroundStyle(Ink.tertiary).frame(height: 40)
                    ForEach(Shortcut.quickPicks, id: \.self) { name in
                        let on = hotkey.key == name && hotkey.modifiers.isEmpty
                        Button(ModifierKey(name: name)?.displayName ?? name) {
                            model.write([.set(["hotkey", "key"], name), .set(["hotkey", "modifiers"], "[]")])
                            message = ""
                        }
                        .buttonStyle(QuickPick(on: on))
                        .frame(height: 40)
                    }
                }
                if !message.isEmpty {
                    Text(message).font(.system(size: 12.5)).foregroundStyle(refused ? Ink.danger : Ink.okText)
                }
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Mode", tip: "Push to talk records while you hold the key. Toggle starts on one press and stops on the next. A "
                        + "bare modifier needs push to talk. Written to `hotkey.mode`. Default `push_to_talk`.")
                    Segmented(options: [("Push to talk", Config.Hotkey.Mode.pushToTalk), ("Toggle", .toggle)],
                              selection: hotkey.mode) { model.set("hotkey.mode", $0.rawValue) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
            Button { withAnimation(.easeOut(duration: 0.15)) { advanced.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(advanced ? 90 : 0))
                    Text("Advanced").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Ink.accentText)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(advanced ? "Expanded" : "Collapsed")
            if advanced {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(title: "Keep recording after release · \(String(format: "%.2f", tail)) s",
                                   tip: "Keeps the mic open after you let go, so the last syllable is not cut. 0 stops at release. Push to talk only. "
                                       + "Written to `hotkey.release_tail_seconds`. Default `0.3`.")
                        Slider(value: $tail, in: 0...1, step: 0.05) { editing in
                            if !editing { model.set("hotkey.release_tail_seconds", ConfigEdit.number(tail)) }
                        }
                        .tint(Ink.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(title: "Hold before it counts · \(String(format: "%.2f", delay)) s",
                                   tip: "How long a bare modifier must be held alone before it starts. Stops ⌘S and other shortcuts from opening the "
                                       + "mic. Written to `hotkey.press_delay_seconds`. Default `0.18`.")
                        Slider(value: $delay, in: 0...0.5, step: 0.01) { editing in
                            if !editing { model.set("hotkey.press_delay_seconds", ConfigEdit.number(delay)) }
                        }
                        .tint(Ink.accent)
                        .disabled(!isBare)
                        if !isBare {
                            Text("Only used with a bare modifier.").font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Ink.panel))
            }
            if hotkey.mode == .toggle && isBare {
                Note(text: "A bare modifier needs push to talk. Pick a character key with modifiers to use toggle.")
            }
        }
    }

    // MARK: Audio

    private var audioSection: some View {
        SettingsSection(title: "Audio") {
            HStack(spacing: 0) {
                Text("Microphones, best first. The first one plugged in wins.")
                Tip(text: "Only ParrotFlow moves: System Settings and other apps keep their microphone. An empty list follows the system. The menu bar "
                    + "writes the same list, to `audio.microphones`.")
            }
            .font(.system(size: 13))
            .foregroundStyle(Ink.secondary)
            MicrophoneList(names: model.config.audio.microphones)
            SwitchRow(title: "Chime", help: "Plays when the mic is sending and when text lands.",
                      tip: "The start chime means the mic is sending. Wait for it and your first word is recorded. Written to `feedback.sound`. "
                          + "Default `true`.",
                      on: feedback.sound) { model.set("feedback.sound", feedback.sound ? "false" : "true") }
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Chime volume · \(Int((volume * 100).rounded()))%",
                               tip: "How loud the chimes play, on top of system volume. 1.0 is the alert level. Written to `feedback.sound_volume`. "
                                   + "Default `0.3`.")
                    Slider(value: $volume, in: 0...1, step: 0.05) { editing in
                        if !editing { model.set("feedback.sound_volume", ConfigEdit.number(volume)) }
                    }
                    .tint(Ink.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(!feedback.sound)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        SettingsSection(title: "Appearance") {
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Theme", tip: "System follows macOS. Light and dark force one look on the pill and panels. Written to "
                        + "`feedback.theme`. Default `system`.")
                    Segmented(options: [("System", ContextAppearance.system), ("Light", .light), ("Dark", .dark)],
                              selection: feedback.theme) { model.set("feedback.theme", $0.rawValue) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
            AccentPicker(hex: feedback.primaryColor) { model.set("feedback.primary_color", "\"\($0)\"") }
        }
    }

    // MARK: Logging

    private var loggingSection: some View {
        SettingsSection(title: "Logging") {
            let logging = model.config.logging
            SwitchRow(title: "Text log", help: Self.tilde(Log.fileURL),
                      tip: "Writes the app log to ~/Library/Logs/ParrotFlow.log. Written to `logging.text`. Default `true`.",
                      on: logging.text) { model.set("logging.text", logging.text ? "false" : "true") }
            SwitchRow(title: "Keep recordings", help: "Saves each dictation’s audio, for calibration and --transcribe.",
                      tip: "Saves each dictation’s audio in the recordings folder, for calibration and --transcribe. Written to `logging.audio`. "
                          + "Default `false`.",
                      on: logging.audio) { model.set("logging.audio", logging.audio ? "false" : "true") }
            SwitchRow(title: "Timelines", help: "One per dictation in spans.jsonl. Rotates at 64 MB.",
                      tip: "Every step of each dictation and what it cost. --trace-view draws one; --bug-report sends a copy without your words. "
                          + "Written to `logging.spans`. Default `true`.",
                      on: logging.spans) { model.set("logging.spans", logging.spans ? "false" : "true") }
        }
    }

    // MARK: Files

    private var filesSection: some View {
        SettingsSection(title: "Files") {
            Text("What ParrotFlow keeps on this Mac.").font(.system(size: 13)).foregroundStyle(Ink.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], alignment: .leading, spacing: 10) {
                FolderTile(symbol: "folder", title: "Config folder", detail: "config.yaml, vocabulary, transforms",
                           path: Self.tilde(ConfigStore.directory)) { model.openFolder() }
                FolderTile(symbol: "waveform", title: "Recordings", detail: "Audio, timelines and traces",
                           path: Self.tilde(model.config.resolvedOutputDir)) { model.openRecordings() }
                FolderTile(symbol: "doc.text", title: "Log file", detail: "Shown in Finder",
                           path: Self.tilde(Log.fileURL)) {
                    if FileManager.default.fileExists(atPath: Log.fileURL.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL])
                    } else {
                        NSWorkspace.shared.open(Log.fileURL.deletingLastPathComponent())
                    }
                }
            }
        }
    }

    static func tilde(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func sync() {
        tail = hotkey.releaseTailSeconds
        delay = hotkey.pressDelaySeconds
        volume = Double(feedback.soundVolume)
    }
}

/// A place on disk, opened with one click.
private struct FolderTile: View {
    let symbol: String
    let title: String
    let detail: String
    let path: String
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.accent)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Ink.accentSoft))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                    Text(path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hover ? Ink.accent : Ink.tertiary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(hover ? Ink.accentSoft.opacity(0.5) : Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hover ? Ink.accentBorder : Ink.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open \(path)")
        .accessibilityLabel("Open \(title)")
    }
}

private struct QuickPick: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(on ? Ink.accentText : Ink.text)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Ink.accentSoft : Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Ink.accent : Ink.field))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct MicrophoneList: View {
    @EnvironmentObject var model: SettingsModel
    let names: [String]

    var body: some View {
        if names.isEmpty {
            Text("None listed: the system default records. Pick one from the menu bar.")
                .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
        } else {
            VStack(spacing: 6) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    HStack(spacing: 10) {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(Ink.tertiary).frame(width: 20, alignment: .leading)
                        Text(name).frame(maxWidth: .infinity, alignment: .leading)
                        arrow("chevron.up", "Move up") { move(index, by: -1) }.disabled(index == 0)
                        arrow("chevron.down", "Move down") { move(index, by: 1) }.disabled(index == names.count - 1)
                    }
                    .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line))
                }
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(DimWhenDisabled())
        .accessibilityLabel(label)
    }

    private func move(_ index: Int, by step: Int) {
        var list = names
        list.swapAt(index, index + step)
        do {
            try ConfigWriter.setMicrophones(list)
            model.writeError = nil
        } catch {
            model.writeError = error.localizedDescription
        }
    }
}

struct DimWhenDisabled: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View { configuration.label.opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45) }
    }
}

private struct AccentPicker: View {
    static let swatches: [(String, String)] = [
        ("Indigo", "#5F46CA"), ("Violet", "#7C3AED"), ("Magenta", "#A21CAF"), ("Pink", "#DB2777"),
        ("Red", "#DC2626"), ("Orange", "#C2410C"), ("Amber", "#B45309"), ("Green", "#15803D"),
        ("Teal", "#0A7F5F"), ("Cyan", "#0E7490"), ("Blue", "#2563EB"), ("Graphite", "#475569"),
    ]

    let hex: String
    let pick: (String) -> Void
    @State private var custom = Color.accentColor
    @State private var pending: Task<Void, Never>?
    @State private var text = ""
    @State private var bad = false

    private var current: String { hex.uppercased() }
    private var isSwatch: Bool { Self.swatches.contains { $0.1 == current } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldLabel(title: "Accent color", tip: "Colors the pill and its choices, the startup screen, the correction panel and the glow while "
                + "Claude speaks. Dark mode lifts it a little so it stays readable. Written to `feedback.primary_color`. Default `\"#5F46CA\"`.")
            FlowLayout(spacing: 10) {
                ForEach(Self.swatches, id: \.1) { name, value in
                    Button { pick(value) } label: { ring(Color(hexString: value) ?? .gray, on: current == value) }
                        .buttonStyle(.plain)
                        .help(name)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(current == value ? .isSelected : [])
                }
            }
            .frame(maxWidth: 420, alignment: .leading)
            HStack(spacing: 10) {
                ZStack {
                    ColorPicker("Custom", selection: $custom, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 28, height: 28)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Ink.field).allowsHitTesting(false))
                }
                .padding(isSwatch ? 0 : 4)
                .overlay(Circle().strokeBorder(isSwatch ? .clear : (Color(hexString: hex) ?? .clear), lineWidth: 2))
                Text("Custom").font(.system(size: 14)).foregroundStyle(Ink.text)
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 8)
                    .frame(width: 96, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(bad ? Ink.danger : Ink.field))
                    .onSubmit(submitHex)
                    .accessibilityLabel("Hex color")
                if bad { Text("Use #RRGGBB, like #5F46CA.").font(.system(size: 12.5)).foregroundStyle(Ink.danger) }
            }
        }
        .onAppear(perform: sync)
        .onChange(of: hex) { _, _ in sync() }
        .onChange(of: custom) { _, now in
            guard let value = now.hexString, value != current else { return }
            // The color panel sends a change many times a second while you drag.
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { pick(value) }
            }
        }
    }

    private func ring(_ color: Color, on: Bool) -> some View {
        Circle().fill(color).frame(width: 28, height: 28)
            .padding(on ? 2 : 0)
            .overlay(Circle().strokeBorder(on ? color : .clear, lineWidth: 2))
            .frame(width: 36, height: 36)
    }

    private func submitHex() {
        let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard digits.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { bad = true; return }
        bad = false
        pick("#" + digits.uppercased())
    }

    private func sync() {
        text = current
        bad = false
        if let color = Color(hexString: hex), color.hexString != custom.hexString { custom = color }
    }
}

// MARK: - The shortcut field

private struct ShortcutField: View {
    let key: String
    let modifiers: [String]
    @Binding var capturing: Bool
    let save: (String, [String]) -> Void
    let refuse: (String) -> Void
    @State private var live: [String] = []

    private var caps: [String] {
        if modifiers.isEmpty, let bare = ModifierKey(name: key) { return [bare.displayName] }
        return modifiers.compactMap { Shortcut.sign[$0.lowercased()] } + [KeyCodes.displayString(key: key, modifiers: [])]
    }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(capturing ? Ink.accentSoft : Ink.surface)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(capturing ? Ink.accent : Ink.field, lineWidth: capturing ? 2 : 1))
            HStack(spacing: 6) {
                if capturing {
                    Text(live.isEmpty ? "Press the keys · Esc cancels" : live.compactMap { Shortcut.sign[$0] }.joined(separator: " "))
                        .font(.system(size: 13.5)).foregroundStyle(Ink.accentText)
                } else {
                    ForEach(caps, id: \.self) { Keycap(label: $0) }
                    Spacer(minLength: 8)
                    Text("Click to change").font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
                }
            }
            .padding(.horizontal, 12)
            ShortcutCapture(capturing: $capturing, live: $live, save: save, refuse: refuse)
        }
        .frame(width: 260, height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shortcut")
        .accessibilityValue(caps.joined(separator: " "))
    }
}

enum Shortcut {
    static let sign = ["control": "⌃", "option": "⌥", "shift": "⇧", "command": "⌘"]
    static let quickPicks = ["right_command", "right_option", "right_control", "fn"]

    static let bareByCode: [UInt16: String] = [
        54: "right_command", 55: "left_command", 61: "right_option", 58: "left_option",
        62: "right_control", 59: "left_control", 60: "right_shift", 56: "left_shift", 63: "fn",
    ]

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> [String] {
        var out: [String] = []
        if flags.contains(.control) { out.append("control") }
        if flags.contains(.option) { out.append("option") }
        if flags.contains(.shift) { out.append("shift") }
        if flags.contains(.command) { out.append("command") }
        return out
    }

    static func display(key: String, modifiers: [String]) -> String {
        if modifiers.isEmpty, let bare = ModifierKey(name: key) { return bare.displayName }
        return KeyCodes.displayString(key: key, modifiers: modifiers)
    }
}

private struct ShortcutCapture: NSViewRepresentable {
    @Binding var capturing: Bool
    @Binding var live: [String]
    let save: (String, [String]) -> Void
    let refuse: (String) -> Void

    func makeNSView(context: NSViewRepresentableContext<ShortcutCapture>) -> CaptureView { CaptureView() }

    func updateNSView(_ view: CaptureView, context: NSViewRepresentableContext<ShortcutCapture>) {
        view.onState = { now in DispatchQueue.main.async { capturing = now } }
        view.onLive = { mods in DispatchQueue.main.async { live = mods } }
        view.onSave = save
        view.onRefuse = refuse
    }

    final class CaptureView: NSView {
        var onState: (Bool) -> Void = { _ in }
        var onLive: ([String]) -> Void = { _ in }
        var onSave: (String, [String]) -> Void = { _, _ in }
        var onRefuse: (String) -> Void = { _ in }
        private var recording = false {
            didSet { if recording != oldValue { onState(recording) } }
        }
        private var lone: String?
        private var mixed = false

        override var acceptsFirstResponder: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            lone = nil
            mixed = false
            recording = true
        }

        override func resignFirstResponder() -> Bool {
            stop()
            return true
        }

        private var windowWatch: [NSObjectProtocol] = []

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { stop() }
            windowWatch.forEach(NotificationCenter.default.removeObserver)
            windowWatch = newWindow == nil ? [] : [NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: newWindow, queue: .main) { [weak self] _ in
                    self?.stop()
                }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func flagsChanged(with event: NSEvent) {
            guard recording else { return super.flagsChanged(with: event) }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
            let held = Shortcut.modifiers(flags)
            let fn = flags.contains(.function)
            onLive(held)
            guard let name = Shortcut.bareByCode[event.keyCode] else { return }
            if Self.isDown(name, flags) {
                let alone = name == "fn" ? held.isEmpty : held.count == 1 && !fn
                if lone == nil, alone { lone = name } else { mixed = true }
            } else if lone == name, !mixed, held.isEmpty, !fn {
                onSave(name, [])
                stop()
            } else if held.isEmpty, !fn {
                lone = nil
                mixed = false
            }
        }

        override func keyDown(with event: NSEvent) {
            guard recording else { return super.keyDown(with: event) }
            mixed = true
            let mods = Shortcut.modifiers(event.modifierFlags)
            if event.keyCode == UInt16(kVK_Escape), mods.isEmpty {
                onRefuse("")
                stop()
                return
            }
            guard let name = KeyCodes.name(forCode: Int(event.keyCode)) else {
                onRefuse("That key can’t start a dictation. Try another.")
                return
            }
            guard !mods.isEmpty else {
                onRefuse("\(KeyCodes.displayString(key: name, modifiers: [])) on its own needs ⌘, ⌃, ⌥ or ⇧ with it.")
                return
            }
            onSave(name, mods)
            stop()
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }

        private func stop() {
            recording = false
            lone = nil
            mixed = false
            onLive([])
        }

        private static func isDown(_ name: String, _ flags: NSEvent.ModifierFlags) -> Bool {
            if name == "fn" { return flags.contains(.function) }
            if name.hasSuffix("command") { return flags.contains(.command) }
            if name.hasSuffix("option") { return flags.contains(.option) }
            if name.hasSuffix("control") { return flags.contains(.control) }
            return flags.contains(.shift)
        }
    }
}
