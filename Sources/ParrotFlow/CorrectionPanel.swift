import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Teach me the words I got wrong.
///
/// A table: what was heard and what it should be. The rows are proposed by the
/// spell check rather than typed from nothing — see
/// `VocabularySuggest` for what it finds and what it cannot.
///
/// Visually a sibling of the pill: the same opaque Context surface, theme and
/// configurable accent, while remaining a key panel so its fields can edit.
final class CorrectionPanel {

    private var panel: KeyPanel?
    private let model = CorrectionModel()
    private var tabMonitor: Any?
    private var changes: AnyCancellable?

    var createsTerm: (String, String) -> Bool = { _, _ in true } {
        didSet { model.createsTerm = createsTerm }
    }

    /// (rules to save, the full corrected text to put back).
    var onSave: (([TaughtRule], String) -> Void)?
    var onCancel: (() -> Void)?
    var primaryColor = ContextIdentity.defaultPrimary {
        didSet { model.primaryColor = primaryColor }
    }
    var theme: ContextAppearance = .system {
        didSet { model.theme = theme }
    }

    func show(selection: String, language: String? = nil) {
        model.load(sentence: selection, language: language)
        present()
    }

    /// Opens with the rules already filled in — the model proposed them, you
    /// confirm them.
    func show(rules: [(heard: String, corrected: String)], over sentence: String = "") {
        model.load(rules: rules, over: sentence)
        present()
    }

    /// Is a panel on screen right now? `show` replaces what is in the one
    /// panel, so a caller that was not asked for has to look first.
    var isUp: Bool { panel?.isVisible == true }

    /// The application that was in front when the panel opened, so the focus
    /// can go back to it. Nil while no panel is up.
    private var cameFrom: NSRunningApplication?

    private func present() {
        model.onSubmit = { [weak self] in self?.commit() }
        model.onCancel = { [weak self] in self?.dismiss(cancelled: true) }

        if panel == nil { build() }
        resize()
        reposition()
        watchForTab()
        // Whoever was in front, recorded before we take the focus off them.
        // Read now and not on the way out: by then it is this app.
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            cameFrom = front
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.riseIntoView(makeKey: true)

        // Focus again on the next turn of the runloop, and not before. Two
        // things have to be true before a field can show a caret, and neither
        // is true on this turn: there has to be a window to be first responder
        // in, and that window has to be key — a field made first responder in a
        // window that is not key draws no insertion point. `NSApp.activate`
        // only lands on the next turn, so the key status is asked for again
        // there rather than trusted here.
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel else { return }
            if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
        }
    }

    private func commit() {
        // Twice is possible: Return reaches the confirm button and the field's
        // own newline handler. Once the panel is down there is nothing left to
        // save.
        guard panel?.isVisible == true else { return }
        let rules = model.rules()
        let corrected = model.correctedText()
        dismiss(cancelled: false)
        onSave?(rules, corrected)
    }

    /// Escape reaches here twice — once through the button that advertises it,
    /// once through the panel's own `cancelOperation` for when nothing inside
    /// holds focus. Whichever arrives first closes the panel; the other finds
    /// it already gone.
    private func dismiss(cancelled: Bool) {
        guard panel?.isVisible == true else { return }
        stopWatchingForTab()
        panel?.orderOut(nil)
        // Back to what you were typing in. The panel took the focus to draw a
        // caret in its own field, and `orderOut` alone leaves this app frontmost
        // — so saving a rule mid-sentence left you typing into nothing.
        //
        // The application, not the field. Steering focus back to one element
        // means setting `kAXFocused` and trusting the app to honour it; every
        // other place here that returns focus activates the application and
        // lets it restore its own.
        if let owner = cameFrom, !owner.isActive { owner.activate() }
        cameFrom = nil
        if cancelled { onCancel?() }
    }

    /// Tab walks all three columns, not the two fields.
    ///
    /// A monitor and not `onKeyPress`: a focused text field consumes Tab in its
    /// field editor to move to the next key view, and SwiftUI never hears it. A
    /// local monitor sees the key before the responder chain does, so this is
    /// the only place the ring can be decided. Shift-Tab goes back.
    private func watchForTab() {
        guard tabMonitor == nil else { return }
        tabMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard let self, self.panel?.isKeyWindow == true,
                  event.keyCode == UInt16(kVK_Tab) else { return event }
            self.model.moveFocus(by: event.modifierFlags.contains(.shift) ? -1 : 1)
            return nil
        }
    }

    private func stopWatchingForTab() {
        if let tabMonitor { NSEvent.removeMonitor(tabMonitor) }
        tabMonitor = nil
    }

    private func build() {
        let hosting = NSHostingView(rootView: CorrectionView().environmentObject(model))
        // The glow's blur can composite the whole window as an opaque box. See PillHUD.
        hosting.wantsLayer = true
        hosting.layer?.isOpaque = false
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: CorrectionMetrics.width, height: 200),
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
        panel.onCancel = { [weak self] in self?.dismiss(cancelled: true) }
        self.panel = panel
        changes = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resize() }
        }
    }

    /// Grows with the number of rows, up to a scrolling cap, and with each new
    /// term's field. The top edge stays where it is.
    private func resize() {
        guard let panel else { return }
        let height = CorrectionMetrics.height(
            forRows: model.rows.count,
            showsContext: model.proposed && !model.sentence.isEmpty,
            newTerms: model.newTerms().count
        )
        guard panel.frame.height != height else { return }
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - height,
                              width: CorrectionMetrics.width, height: height), display: true)
        panel.contentView?.frame = NSRect(
            x: 0, y: 0, width: CorrectionMetrics.width, height: height
        )
    }

    private func reposition() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2
        ))
    }
}

enum CorrectionMetrics {
    static let bleed = ContextIdentity.bleed
    static let surfaceWidth: CGFloat = 526
    static let contentPadding: CGFloat = 18
    static let heardWidth: CGFloat = 190
    static let arrowWidth: CGFloat = 14
    static let correctedWidth: CGFloat = 218
    /// The two columns, the arrow, the ✕, and the gaps between them.
    static let width: CGFloat = surfaceWidth + bleed * 2
    static let rowHeight: CGFloat = 44
    static let maxRows = 7
    /// Opaque surface padding, title, labels, add row and action footer.
    private static let chrome: CGFloat = 178
    /// Heading plus up to three readable context lines.
    private static let context: CGFloat = 66

    /// The scrolling area. Exactly the rows it shows, so a row is never drawn
    /// half over the edge of it.
    static func rowsHeight(_ rows: Int) -> CGFloat {
        rowHeight * CGFloat(max(1, min(rows, maxRows)))
    }

    /// One new term: its question and its field.
    static let definitionHeight: CGFloat = 66
    /// The line under the new terms' fields.
    static let definitionHint: CGFloat = 36

    static func height(forRows rows: Int, showsContext: Bool = false, newTerms: Int = 0) -> CGFloat {
        bleed * 2 + chrome + rowsHeight(rows) + (showsContext ? context : 0)
            + (newTerms > 0 ? definitionHeight * CGFloat(newTerms) + definitionHint : 0)
    }
}

/// Borderless panels refuse key status, which would leave every field unable
/// to take a keystroke.
final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// SwiftUI's `onExitCommand` only fires when something inside holds focus.
    /// Handling it on the panel means Escape always closes, even if the view
    /// somehow renders with nothing focusable.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
