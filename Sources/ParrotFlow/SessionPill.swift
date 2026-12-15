import AppKit
import SwiftUI

/// A session's pane or window, where its pill goes, and the window it is in. In AppKit points, y up.
struct SessionPlace: Equatable {
    var session: String
    var host: pid_t
    var rect: CGRect
    var window: CGRect
    /// The Claude app's: its pill stays shown, not only on hover.
    var always = false

    /// A session's pane or window before its Accessibility reads. `pinned`: where it was last seen.
    struct Candidate {
        var session: String
        var host: pid_t
        var element: AXUIElement
        var pinned: CGRect?
        var name = ""
    }

    /// What to do with a kept element: use a rect, or look for the pane still at the pin first.
    enum Step: Equatable { case use(CGRect), look(at: CGRect, orElse: CGRect?), none }

    /// A window is where it is now. A kept pane element can report the focused pane instead, or none
    /// once Ghostty rebuilt it, so a pane stays where it was pinned while a pane is still there. Else it
    /// moved, with its window or a split: where it is now, as the glow does.
    static func step(isWindow: Bool, now: CGRect?, pinned: CGRect?) -> Step {
        guard !isWindow, let pinned else { return now.map(Step.use) ?? .none }
        if let now, SpeakingFrame.close(now, pinned) { return .use(pinned) }
        return .look(at: pinned, orElse: now)
    }

    /// Off the main thread: these reads can wait 0.5 s each on a busy host.
    static func resolve(_ candidate: Candidate, top: CGFloat) -> SessionPlace? {
        func place(_ element: AXUIElement, _ rect: CGRect) -> SessionPlace? {
            SpeakingFrame.window(of: element).flatMap { SpeakingFrame.frame(of: $0, top: top) }.map {
                SessionPlace(session: candidate.session, host: candidate.host, rect: rect, window: $0)
            }
        }
        let now = SpeakingFrame.frame(of: candidate.element, top: top)
        switch step(isWindow: SpeakingFrame.isWindow(candidate.element), now: now, pinned: candidate.pinned) {
        case .none: return nil
        case .use(let rect): return place(candidate.element, rect)
        case .look(let pinned, let now):
            switch SpeakingFrame.lookup(at: pinned, host: candidate.host, top: top, deadline: Date() + 0.5) {
            case .found(let still): return place(still, pinned)
            case .absent: return after(.absent, pinned: pinned, now: now).flatMap { place(candidate.element, $0) }
            case .incomplete: return after(.incomplete, pinned: pinned, now: now).flatMap { place(candidate.element, $0) }
            }
        }
    }

    enum Looked { case absent, incomplete }

    /// After a look at the pin found no pane there. Only a walk that saw every pane says it moved: one cut
    /// short keeps the pin, never the frame the element reports, which may be the focused pane's.
    static func after(_ looked: Looked, pinned: CGRect, now: CGRect?) -> CGRect? {
        looked == .absent ? now : pinned
    }
}

/// The small pill in the bottom-left corner of a session's pane or window, shown while the pointer is there.
enum SessionPill {
    enum Action: Equatable { case pause, resume, skip, focus, endFocus }

    /// The windows that can hide a corner. Our own click-through ones, as the glow, do not; a setup or update
    /// window does.
    static func blocking(_ windows: [SpeakingFrame.Shown], own: pid_t, clickThrough: Set<Int>) -> [SpeakingFrame.Shown] {
        windows.filter { $0.pid != own || !clickThrough.contains($0.id) }
    }

    /// What the pill shows, left to right, before ✕.
    enum Item: Equatable {
        case speaking(waiting: Int)
        case paused(waiting: Int)
        case held(by: String, waiting: Int)
        /// `held`: nil while the focused session is itself paused.
        case endFocus(held: Int?)
        case pause, resume, focus, focusHere
        case skip(enabled: Bool)

        var hover: String {
            switch self {
            case .speaking(let waiting): return "Speaking · \(waiting) waiting"
            case .paused(let waiting): return "Paused · \(waiting) \(waiting == 1 ? "answer" : "answers") waiting"
            case .held(let name, _): return "Held: \(name) is in focus"
            case .endFocus(let held?): return "In focus · \(held) held elsewhere. Click to end."
            case .endFocus(nil): return "In focus. Click to end."
            case .pause: return "Pause this session"
            case .resume: return "Resume this session"
            case .focus: return "Only this session speaks"
            case .focusHere: return "Move the focus here"
            case .skip: return "Skip this answer"
            }
        }

        var action: Action? {
            switch self {
            case .speaking, .paused, .held: return nil
            case .endFocus: return .endFocus
            case .pause: return .pause
            case .resume: return .resume
            case .focus, .focusHere: return .focus
            case .skip(let enabled): return enabled ? .skip : nil
            }
        }

        var symbol: String {
            switch self {
            case .speaking: return "waveform"
            case .paused, .held: return "number"
            case .endFocus, .focus, .focusHere: return "smallcircle.filled.circle"
            case .pause: return "pause"
            case .resume: return "play"
            case .skip: return "forward.end"
            }
        }

        /// For the test cases: "wave", "count 2", "end focus 3", "skip off".
        var summary: String {
            switch self {
            case .speaking: return "wave"
            case .paused(let waiting), .held(_, let waiting): return "count \(waiting)"
            case .endFocus(let held): return "end focus" + (held.map { " \($0)" } ?? "")
            case .pause: return "pause"
            case .resume: return "resume"
            case .focus: return "focus"
            case .focusHere: return "focus here"
            case .skip(let enabled): return enabled ? "skip" : "skip off"
            }
        }
    }

    /// `holdsFocus`: a focused session that is paused shows as paused, and still ends the focus.
    static func items(_ state: SessionVoice, holdsFocus: Bool = false) -> [Item] {
        switch state {
        case .idle: return [.pause, .skip(enabled: false), .focus]
        case .speaking(let waiting): return [.speaking(waiting: waiting), .pause, .skip(enabled: true), .focus]
        case .paused(let waiting): return [.paused(waiting: waiting), .resume, holdsFocus ? .endFocus(held: nil) : .focus]
        case .inFocus(let held, let speaking): return [.endFocus(held: held), .pause, .skip(enabled: speaking)]
        case .held(let name, let waiting): return [.held(by: name, waiting: waiting), .focusHere]
        }
    }

    /// How far from a place's bottom-left corner the pointer brings its pill.
    static let corner = CGSize(width: 260, height: 90)

    /// The place whose pill shows, or why none does, for the log.
    enum Hit: Equatable {
        case place(SessionPlace)
        case none(String)

        var place: SessionPlace? { if case .place(let place) = self { place } else { nil } }
    }

    /// The help panel: what the pill is, then one line per icon.
    static let about = "ParrotFlow voice controls for this session. Pause, skip or focus what ParrotFlow reads aloud from it."
    static let close = "Hide until next hover"

    struct Legend: Equatable { var symbols: [String]; var filled = false; var text: String }

    /// Above the pill, or below it when the screen has no room above, and inside the screen.
    static func helpFrame(pill: CGRect, size: CGSize, screen: CGRect) -> CGRect {
        var y = pill.maxY + 4
        if y + size.height > screen.maxY { y = pill.minY - 4 - size.height }
        let x = max(screen.minX, min(pill.minX, screen.maxX - size.width))
        return CGRect(x: x, y: max(screen.minY, y), width: size.width, height: size.height)
    }

    /// SwiftUI's `.help` never shows in this panel: ParrotFlow is not the active app.
    static let restBeforeLabel: TimeInterval = 0.5

    /// The words of the item under `point`, in the pill's own space, y down.
    static func hovered(_ point: CGPoint, in words: [String: CGRect]) -> String? {
        words.first { $0.value.contains(point) }?.key
    }

    /// Above the item, or beside the pill while its help is open, and inside the screen.
    static func labelFrame(item: CGRect, pill: CGRect, size: CGSize, help: CGRect?, screen: CGRect) -> CGRect {
        if help != nil {
            var x = pill.maxX + 4
            if x + size.width > screen.maxX { x = pill.minX - 4 - size.width }
            return CGRect(x: x, y: pill.midY - size.height / 2, width: size.width, height: size.height)
        }
        var y = pill.maxY + 4
        if y + size.height > screen.maxY { y = pill.minY - 4 - size.height }
        let x = max(screen.minX, min(item.minX, screen.maxX - size.width))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// On the pill, on its help, or in the gap between them above the pill.
    static func inHelp(_ point: CGPoint, pill: CGRect, help: CGRect?) -> Bool {
        guard let help else { return pill.contains(point) }
        let low = min(pill.minY, help.minY), high = max(pill.maxY, help.maxY)
        return help.contains(point) || CGRect(x: pill.minX, y: low, width: pill.width, height: high - low).contains(point)
    }

    static func guide(closable: Bool) -> [Legend] {
        let focus = Item.focus.symbol
        return [
            Legend(symbols: [Item.pause.symbol, Item.resume.symbol],
                   text: "Pause: this session stops speaking. Its answers wait, and Resume plays them."),
            Legend(symbols: [Item.skip(enabled: true).symbol], text: "Skip: stops the answer it is reading now."),
            Legend(symbols: [focus], text: "Focus: only this session speaks, and the others wait. "
                + "If another session has the focus, it moves here."),
            Legend(symbols: [focus], filled: true,
                   text: "End focus, the same icon filled: the others catch up, one session at a time."),
        ] + (closable ? [Legend(symbols: ["xmark"], text: "Hide: hides the pill until you hover again.")] : [])
    }

    /// The widest pill, in points.
    static let footprint = CGSize(width: 180, height: SessionPillView.height)

    /// The place whose pill stays shown: the first that is always on, while its own window is the one in
    /// front at each corner of the pill, and no other session shares the place.
    static func pinned(_ places: [SessionPlace], windows: [SpeakingFrame.Shown], top: CGFloat) -> SessionPlace? {
        places.first { $0.always && exposed($0, among: places, windows: windows, top: top) }
    }

    /// A hit on the Claude window's pill counts only while no window covers any corner of it.
    static func visible(_ hit: Hit, among places: [SessionPlace], windows: [SpeakingFrame.Shown], top: CGFloat) -> Hit {
        guard case .place(let place) = hit, place.always,
              !exposed(place, among: places, windows: windows, top: top) else { return hit }
        return .none(place.session + ": its pill is partly covered")
    }

    /// No window covers any corner of the pill at `place`.
    static func exposed(_ place: SessionPlace, among places: [SessionPlace], windows: [SpeakingFrame.Shown],
                        top: CGFloat) -> Bool {
        let pill = CGRect(origin: place.rect.origin, size: footprint).intersection(place.rect).insetBy(dx: 2, dy: 2)
        let corners = [(pill.minX, pill.minY), (pill.maxX, pill.minY), (pill.minX, pill.maxY), (pill.maxX, pill.maxY)]
        return !pill.isEmpty && corners.allSatisfy { x, y in
            hit(CGPoint(x: x, y: y), places: places, pill: nil, windows: windows, top: top).place == place
        }
    }

    /// The session whose corner holds the pointer, on a window nothing covers there. `mouse` and the
    /// places are y up; `windows` are on screen, front to back, y down from `top`, with ParrotFlow's own
    /// left out. `pill`: the pill shown now, whose own frame also keeps it. None when two sessions share
    /// the place, as tabs in one window do. A session can have two places: its terminal pane and the
    /// Claude app window that shows it.
    static func hit(_ mouse: CGPoint, places: [SessionPlace], pill: (session: String, frame: CGRect)?,
                    windows: [SpeakingFrame.Shown], top: CGFloat) -> Hit {
        let pointer = CGPoint(x: mouse.x, y: top - mouse.y)
        guard let front = windows.first(where: { $0.bounds.contains(pointer) }) else { return .none("no window under the pointer") }
        let inFront = places.filter { place in
            place.host == front.pid && SpeakingFrame.close(front.bounds, CGRect(
                x: place.window.minX, y: top - place.window.maxY, width: place.window.width, height: place.window.height))
        }
        if let pill, pill.frame.contains(mouse), let place = inFront.first(where: { $0.session == pill.session }),
           !inFront.contains(where: { $0.session != pill.session && SpeakingFrame.close($0.rect, place.rect) }) {
            return .place(place)
        }
        guard !inFront.isEmpty else {
            return .none("the window of pid \(front.pid) at \(SpeakingFrame.describe(front.bounds)) is in front, no session's")
        }
        let found = inFront.filter { CGRect(origin: $0.rect.origin, size: corner).intersection($0.rect).contains(mouse) }
        switch found.count {
        case 1: return .place(found[0])
        case 0: return .none("not in a session's corner")
        default: return .none(found.map(\.session).joined(separator: " and ") + " share the place")
        }
    }
}

final class SessionPillModel: ObservableObject {
    @Published var items: [SessionPill.Item] = []
    @Published var primaryColor = ContextIdentity.defaultPrimary
    @Published var theme: ContextAppearance = .system
    /// The Claude app's pill stays on, with no ✕.
    @Published var closable = true
    @Published var helpOpen = false
    @Published var label = ""
    /// Each item's hover words and frame, in the pill's own space.
    var words: [String: CGRect] = [:]
    var onAction: (SessionPill.Action) -> Void = { _ in }
    var onClose: () -> Void = {}
}

/// Board 6 of the Voice Controls Bar canvas: flush in the corner, 28 high, a border on top and right.
struct SessionPillView: View {
    @EnvironmentObject private var model: SessionPillModel
    @Environment(\.colorScheme) private var colorScheme

    static let height: CGFloat = 28
    private var theme: ContextTheme {
        ContextTheme(scheme: model.theme.resolved(against: colorScheme), primaryHex: model.primaryColor)
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 10, topTrailingRadius: 8)
        HStack(spacing: 0) {
            ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                view(item)
                if index == 0, leadsWithGlyph { rule.padding(.leading, 4) }
            }
            rule
            Button { model.helpOpen.toggle() } label: {
                Image(systemName: "questionmark.circle").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(model.helpOpen ? theme.accent : theme.foreground)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("What these buttons do")
            if model.closable {
                Button(action: model.onClose) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.muted)
                        .frame(width: 22, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverWords(SessionPill.close)
            }
        }
        .padding(.leading, leadsWithGlyph ? 6 : 2)
        .padding(.trailing, 2)
        .frame(height: Self.height)
        .foregroundStyle(theme.foreground)
        .background(shape.fill(theme.surface))
        .overlay(TopAndRight().stroke(theme.foreground.opacity(0.40), lineWidth: 1))
        .clipShape(shape)
        .fixedSize()
        .coordinateSpace(name: SessionPillWords.space)
        .onPreferenceChange(SessionPillWords.self) { model.words = $0 }
    }

    private var leadsWithGlyph: Bool {
        switch model.items.first {
        case .speaking?, .paused?, .held?: return true
        default: return false
        }
    }

    private var rule: some View {
        Rectangle().fill(theme.foreground.opacity(0.12)).frame(width: 1, height: 14).padding(.horizontal, 2)
    }

    @ViewBuilder private func view(_ item: SessionPill.Item) -> some View {
        switch item {
        case .speaking:
            Image(systemName: "waveform").font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.accent)
                .hoverWords(item.hover)
        case .paused(let waiting):
            count(waiting, color: theme.accent, help: item.hover)
        case .held(_, let waiting):
            count(waiting, color: theme.muted, help: item.hover)
        case .endFocus(let held):
            Button { model.onAction(.endFocus) } label: {
                HStack(spacing: 4) {
                    Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold))
                    if let held, held > 0 { Text("\(held)").font(.system(size: 10, weight: .bold)) }
                }
                .foregroundStyle(theme.onAccent)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: ContextRadius.control).fill(theme.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
            .hoverWords(item.hover)
        case .resume:
            Button { model.onAction(.resume) } label: {
                Image(systemName: item.symbol).font(.system(size: 10, weight: .bold))
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: ContextRadius.control).fill(theme.accent.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: ContextRadius.control).strokeBorder(theme.accent, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverWords(item.hover)
        case .pause, .focus, .focusHere, .skip: icon(item)
        }
    }

    private func icon(_ item: SessionPill.Item) -> some View {
        let action = item.action
        return Button { action.map(model.onAction) } label: {
            Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(action == nil ? theme.muted.opacity(0.45) : theme.foreground)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .hoverWords(item.hover)
    }

    private func count(_ number: Int, color: Color, help: String) -> some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(color.opacity(0.14)))
            .hoverWords(help)
    }
}

struct SessionPillWords: PreferenceKey {
    static let space = "session pill"
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// The pill draws these words itself after a rest; see `SessionPill.restBeforeLabel`.
    func hoverWords(_ words: String) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: SessionPillWords.self,
                                   value: [words: geometry.frame(in: .named(SessionPillWords.space))])
        })
        .accessibilityLabel(words)
    }
}

/// The hover words of the item under the pointer.
struct SessionPillLabelView: View {
    @EnvironmentObject private var model: SessionPillModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = ContextTheme(scheme: model.theme.resolved(against: colorScheme), primaryHex: model.primaryColor)
        Text(model.label)
            .font(.system(size: 11))
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: ContextRadius.panel).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: ContextRadius.panel).strokeBorder(theme.foreground.opacity(0.40), lineWidth: 1))
            .fixedSize()
    }
}

/// Opened with the pill's ? button, above the pill.
struct SessionPillHelpView: View {
    @EnvironmentObject private var model: SessionPillModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ContextTheme {
        ContextTheme(scheme: model.theme.resolved(against: colorScheme), primaryHex: model.primaryColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SessionPill.about)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 2)
            ForEach(SessionPill.guide(closable: model.closable), id: \.text) { row in
                HStack(alignment: .top, spacing: 8) {
                    HStack(spacing: 2) {
                        ForEach(row.symbols, id: \.self) { symbol in
                            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(row.filled ? theme.onAccent : theme.foreground)
                                .frame(width: 18, height: 16)
                                .background(RoundedRectangle(cornerRadius: ContextRadius.control).fill(row.filled ? theme.accent : .clear))
                        }
                    }
                    .frame(width: 38, alignment: .leading)
                    Text(row.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(theme.foreground)
        .padding(10)
        .frame(width: 290, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ContextRadius.panel).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: ContextRadius.panel).strokeBorder(theme.foreground.opacity(0.40), lineWidth: 1))
        .fixedSize()
    }
}

/// The pill's only edges: the window's own run along the left and the bottom.
private struct TopAndRight: Shape {
    func path(in rect: CGRect) -> Path {
        let edge = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: edge.minY))
        path.addArc(tangent1End: CGPoint(x: edge.maxX, y: edge.minY),
                    tangent2End: CGPoint(x: edge.maxX, y: rect.maxY), radius: 7.5)
        path.addLine(to: CGPoint(x: edge.maxX, y: rect.maxY))
        return path
    }
}

/// One panel: the pointer is near one corner at a time.
final class SessionPills {
    /// Set by the app.
    var candidates: () -> [SessionPlace.Candidate] = { [] }
    var claudeApp: () -> ClaudeAppPage.Known? = { nil }
    /// Also the Claude app's sidebar rows, for the speaking session's mark.
    var placed: ([SessionPlace], [SidebarRow]) -> Void = { _, _ in }
    /// The session's state, and whether it holds the focus.
    var state: (String) -> (SessionVoice, holdsFocus: Bool) = { _ in (.idle, false) }
    var act: (String, SessionPill.Action) -> Void = { _, _ in }
    let model = SessionPillModel()

    private var known: [SessionPlace] = []
    private var shown: SessionPlace?
    /// Closed with ✕: kept away until the pointer leaves its corner.
    private var dismissed: String?
    private var ticks = 0
    private var resolving = false
    private var lastNote: String?
    private var lastHover: String?
    /// Each session's name, for the log.
    private var names: [String: String] = [:]
    private let reads = DispatchQueue(label: "session pill places", qos: .userInitiated)
    /// Used on `reads` only.
    private let appWindows = ClaudeAppWindows()
    private var timer: Timer?
    private var panel: NSPanel?
    private var helpPanel: NSPanel?
    private var labelPanel: NSPanel?
    private var resting: (words: String, since: Date)?
    private var labelSize = NSSize.zero
    private var size = NSSize.zero

    func start() {
        guard timer == nil else { return }
        model.onAction = { [weak self] action in
            guard let self, let place = self.shown else { return }
            self.act(place.session, action)
        }
        model.onClose = { [weak self] in
            guard let self else { return }
            self.dismissed = self.shown?.session
            self.show(nil)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// A session's state may have changed.
    func refresh() {
        if let shown { show(shown) }
    }

    private func tick() {
        if ticks % 10 == 0 { resolvePlaces() }
        ticks += 1
        let mouse = NSEvent.mouseLocation
        let help = model.helpOpen ? helpPanel.map(\.frame) : nil
        let pill = shown.flatMap { place in panel.map { (place.session, $0.frame) } }
        let inHelp = model.helpOpen && pill.map { SessionPill.inHelp(mouse, pill: $0.1, help: help) } == true
        let near = inHelp || known.contains { place in
            CGRect(origin: place.rect.origin, size: SessionPill.corner).contains(mouse)
                || (pill?.0 == place.session && pill?.1.contains(mouse) == true)
        }
        let own = ProcessInfo.processInfo.processIdentifier
        let top = NSScreen.screens.first?.frame.maxY
        let windows = near || known.contains(where: \.always) ? SpeakingFrame.shown().map { shown in
            SessionPill.blocking(shown, own: own,
                                 clickThrough: Set(NSApp.windows.filter(\.ignoresMouseEvents).map(\.windowNumber)))
        } : nil
        var result = SessionPill.Hit.none("away from every corner")
        if inHelp, let shown,
           let current = known.first(where: { $0.session == shown.session && $0.host == shown.host }),
           windows.flatMap({ windows in top.map { SessionPill.exposed(current, among: known, windows: windows, top: $0) } })
               ?? true {
            // The help panel may stand past the host window, over another app.
            result = .place(current)
        } else if near, let windows, let top {
            result = SessionPill.hit(mouse, places: known, pill: pill, windows: windows, top: top)
        }
        if let windows, let top { result = SessionPill.visible(result, among: known, windows: windows, top: top) }
        let hit = result.place
        if hit?.session != dismissed { dismissed = nil }
        let pinned = windows.flatMap { windows in top.flatMap { SessionPill.pinned(known, windows: windows, top: $0) } }
        noteHover(result, dismissed: hit != nil && hit?.session == dismissed, pinned: pinned)
        show((hit?.session == dismissed ? nil : hit) ?? pinned)
        if model.helpOpen, !inHelp { model.helpOpen = false }
        showHelp()
        showLabel(mouse)
    }

    private func showLabel(_ mouse: CGPoint) {
        guard let pill = panel, pill.isVisible, let place = shown,
              let words = SessionPill.hovered(CGPoint(x: mouse.x - pill.frame.minX, y: pill.frame.maxY - mouse.y),
                                              in: model.words),
              let item = model.words[words] else {
            resting = nil
            labelPanel?.orderOut(nil)
            return
        }
        guard let resting, resting.words == words else {
            self.resting = (words, Date())
            labelPanel?.orderOut(nil)
            return
        }
        guard Date().timeIntervalSince(resting.since) >= SessionPill.restBeforeLabel else { return }
        let label = labelPanel ?? makePanel(SessionPillLabelView())
        label.ignoresMouseEvents = true
        labelPanel = label
        if model.label != words || !label.isVisible {
            model.label = words
            labelSize = NSHostingView(rootView: SessionPillLabelView().environmentObject(model)).fittingSize
            Log.write("session pill label: \"\(words)\" on \(names[place.session] ?? place.session)")
        }
        let size = labelSize
        let onScreen = CGRect(x: pill.frame.minX + item.minX, y: pill.frame.maxY - item.maxY,
                              width: item.width, height: item.height)
        let help = model.helpOpen ? helpPanel?.frame : nil
        let screen = (pill.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        let frame = SessionPill.labelFrame(item: onScreen, pill: pill.frame, size: size, help: help, screen: screen)
        if label.frame != frame { label.setFrame(frame, display: true) }
        if !label.isVisible { label.orderFrontRegardless() }
    }

    /// Opened and closed by the ? button; closed too when the pointer leaves the pill and the panel.
    private func showHelp() {
        guard model.helpOpen, let pill = panel, pill.isVisible else {
            if model.helpOpen, panel?.isVisible != true { model.helpOpen = false }
            helpPanel?.orderOut(nil)
            return
        }
        let help = helpPanel ?? makePanel(SessionPillHelpView())
        helpPanel = help
        let size = help.contentView?.fittingSize ?? .zero
        let screen = (pill.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        let frame = SessionPill.helpFrame(pill: pill.frame, size: size, screen: screen)
        if help.frame != frame { help.setFrame(frame, display: true) }
        if !help.isVisible { help.orderFrontRegardless() }
    }

    private func noteHover(_ result: SessionPill.Hit, dismissed: Bool, pinned: SessionPlace?) {
        let line: String
        switch result {
        case .place(let place):
            let app = NSRunningApplication(processIdentifier: place.host)?.localizedName ?? "pid \(place.host)"
            line = "\(app) \(SpeakingFrame.describe(place.rect)) -> \(names[place.session] ?? place.session)"
                + (dismissed ? ", closed with ✕" : "")
        case .none(let why): line = why
        }
        let full = line + (pinned.map { "; stays on: " + (names[$0.session] ?? $0.session) } ?? "")
        guard full != lastHover else { return }
        let first = lastHover == nil
        lastHover = full
        if !first || pinned != nil { Log.write("session pill hover: " + full) }
    }

    /// Once a second, one at a time.
    private func resolvePlaces() {
        guard !resolving, let top = NSScreen.screens.first?.frame.maxY else { return }
        let candidates = self.candidates()
        let app = claudeApp()
        guard !candidates.isEmpty || app != nil else {
            note([], of: [])
            known = []
            placed([], [])
            return
        }
        resolving = true
        let appWindows = self.appWindows
        reads.async { [weak self] in
            var found = candidates.compactMap { SessionPlace.resolve($0, top: top) }
            var shows: [String] = []
            var rows: [SidebarRow] = []
            if let app {
                let entries = ClaudeVoice.sessionFiles(in: app.folders).map(\.entry)
                    .filter { $0.app != nil && app.live[$0.pid] != nil }
                let windows = appWindows.read(app.hosts, top: top)
                found += ClaudeAppPage.places(windows, entries: entries, live: app.live)
                let pages = entries.compactMap(\.app)
                let titles = app.hosts.reduce(into: [String: String]()) { found, host in
                    found.merge(appWindows.titles(of: pages, host: host)) { first, _ in first }
                }
                rows = ClaudeAppPage.rows(windows, entries: entries, live: app.live, titles: titles)
                shows = ClaudeAppPage.describe(windows, entries: entries, live: app.live, names: app.names)
            }
            DispatchQueue.main.async {
                self?.names = Dictionary(candidates.map { ($0.session, $0.name) }) { first, _ in first }
                    .merging(app?.names ?? [:]) { first, _ in first }
                self?.note(found, of: candidates, shows: shows)
                self?.known = found
                self?.placed(found, rows)
                self?.resolving = false
            }
        }
    }

    /// `shows`: what each Claude app window shows.
    private func note(_ found: [SessionPlace], of candidates: [SessionPlace.Candidate], shows: [String] = []) {
        let line = (candidates.map { candidate in
            let place = found.first { $0.session == candidate.session && $0.host == candidate.host }
            return candidate.name + (place.map { " at " + SpeakingFrame.describe($0.rect) } ?? " not found")
        } + shows).joined(separator: "; ")
        guard line != lastNote else { return }
        lastNote = line
        Log.write("session pills: " + (line.isEmpty ? "no session has a place" : line))
    }

    private func show(_ place: SessionPlace?) {
        guard let place else {
            shown = nil
            panel?.orderOut(nil)
            return
        }
        shown = place
        let (voice, holdsFocus) = state(place.session)
        let items = SessionPill.items(voice, holdsFocus: holdsFocus)
        let panel = self.panel ?? makePanel(SessionPillView())
        self.panel = panel
        if items != model.items || model.closable == place.always || size == .zero {
            model.items = items
            model.closable = !place.always
            // The panel's own view may not have taken the new items yet.
            size = NSHostingView(rootView: SessionPillView().environmentObject(model)).fittingSize
        }
        let frame = NSRect(origin: place.rect.origin, size: size)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel(_ view: some View) -> NSPanel {
        let hosting = NSHostingView(rootView: view.environmentObject(model))
        hosting.wantsLayer = true
        hosting.layer?.isOpaque = false
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isFloatingPanel = true
        // Shown only while its window is the one under the pointer, so it may float.
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }
}
