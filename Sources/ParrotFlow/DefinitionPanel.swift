import AppKit
import SwiftUI

/// Asks what a term is, right after Yes on the pill created it.
///
/// A key panel and not the pill: the pill never takes focus, so it cannot hold
/// a field. Focus goes back to the app you were in when it closes.
final class DefinitionPanel {

    private var panel: KeyPanel?
    private let model = DefinitionModel()
    private var cameFrom: NSRunningApplication?

    /// (term, what it is).
    var onSave: ((String, String) -> Void)?
    var onLater: ((String) -> Void)?
    var primaryColor = ContextIdentity.defaultPrimary {
        didSet { model.primaryColor = primaryColor }
    }
    var theme: ContextAppearance = .system {
        didSet { model.theme = theme }
    }

    var isUp: Bool { panel?.isVisible == true }

    /// `surface` is where the pill was, so the question opens over the words.
    func show(term: String, at surface: NSRect?) {
        model.term = term
        model.text = ""
        model.onSave = { [weak self] in self?.close(saving: true) }
        model.onLater = { [weak self] in self?.close(saving: false) }
        if panel == nil { build() }
        place(at: surface)
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            cameFrom = front
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.riseIntoView(makeKey: true)
        // Key only lands on the next turn of the runloop. See CorrectionPanel.present.
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel else { return }
            if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
            self?.model.focusRequest += 1
        }
    }

    private func close(saving: Bool) {
        guard panel?.isVisible == true else { return }
        let term = model.term
        let text = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if saving, text.isEmpty { return }
        panel?.orderOut(nil)
        if let owner = cameFrom, !owner.isActive { owner.activate() }
        cameFrom = nil
        if saving { onSave?(term, text) } else { onLater?(term) }
    }

    private func build() {
        let hosting = NSHostingView(rootView: DefinitionView().environmentObject(model))
        hosting.wantsLayer = true
        hosting.layer?.isOpaque = false
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let size = DefinitionMetrics.size
        let panel = KeyPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onCancel = { [weak self] in self?.close(saving: false) }
        self.panel = panel
    }

    private func place(at surface: NSRect?) {
        guard let panel else { return }
        let size = DefinitionMetrics.size
        let bleed = DefinitionMetrics.bleed
        let anchor = surface.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var origin = surface.map { NSPoint(x: $0.minX - bleed, y: $0.maxY + bleed - size.height) }
            ?? NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

final class DefinitionModel: ObservableObject {
    @Published var term = ""
    @Published var text = ""
    @Published var theme: ContextAppearance = .system
    @Published var primaryColor = ContextIdentity.defaultPrimary
    @Published var focusRequest = 0
    var onSave: (() -> Void)?
    var onLater: (() -> Void)?

    var canSave: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum DefinitionMetrics {
    static let bleed = ContextIdentity.bleed
    static let surfaceWidth: CGFloat = 440
    static let surfaceHeight: CGFloat = 218
    static let size = NSSize(width: surfaceWidth + bleed * 2, height: surfaceHeight + bleed * 2)
}

struct DefinitionView: View {
    @EnvironmentObject private var model: DefinitionModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool

    private var theme: ContextTheme {
        ContextTheme(scheme: model.theme.resolved(against: colorScheme), primaryHex: model.primaryColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text("\(model.term) is learned.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("1 more step")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.muted)
            }
            .frame(height: 18)

            Text("What is \(model.term)?")
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 14)

            TextField("", text: $model.text, prompt: Text("e.g. tracing tool for LLM apps"))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit { model.onSave?() }
                .correctionField(theme: theme, focused: focused)
                .padding(.top, 10)
                .accessibilityLabel("What is \(model.term)?")

            Text("A few words. They tell the judge when \(model.term) is meant, "
                + "and when it is just a word that sounds like it.")
                .font(.system(size: 12))
                .foregroundStyle(theme.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Button { model.onLater?() } label: {
                    Text("Later").font(.system(size: 12)).underline().foregroundStyle(theme.muted)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 12)
                Button { model.onSave?() } label: {
                    HStack(spacing: 7) {
                        Text("Save").font(.system(size: 12, weight: .semibold, design: .rounded))
                        Text("↩")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(theme.onAccent.opacity(0.17), in: RoundedRectangle(cornerRadius: ContextRadius.key))
                    }
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: ContextRadius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.45)
            }
        }
        .padding(18)
        .frame(width: DefinitionMetrics.surfaceWidth, height: DefinitionMetrics.surfaceHeight, alignment: .topLeading)
        .foregroundStyle(theme.foreground)
        .contextSurface(.panel, theme: theme, glow: .arrive)
        .padding(DefinitionMetrics.bleed)
        .environment(\.colorScheme, model.theme.resolved(against: colorScheme))
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { _, _ in focused = true }
        .onExitCommand { model.onLater?() }
    }
}
