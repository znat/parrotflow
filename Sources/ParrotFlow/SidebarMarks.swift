import AppKit
import SwiftUI

/// A session's row in the Claude app's sidebar, y up.
struct SidebarRow: Equatable {
    var session: String
    var host: pid_t
    var rect: CGRect
    /// Where the row's own icons start on the right, in screen points.
    var icons: CGFloat
}

/// What a sidebar row shows beside its icons.
enum SidebarMark: Equatable {
    case speaking
    /// Answers kept by a pause or a focus.
    case waiting(Int)

    /// Speaking wins over waiting. A session with nothing to say has no mark.
    static func marks(_ queue: VoiceQueue, speaking: String?) -> [String: SidebarMark] {
        let away = !queue.holds.isDisjoint(with: [.user, .call])
        var counts: [String: Int] = [:]
        // A session hold keeps answers only: its notifications and questions still play.
        for entry in queue.waiting where away || queue.isHeld(entry) {
            counts[entry.session, default: 0] += max(entry.replies.count, 1)
        }
        var marks = counts.mapValues { SidebarMark.waiting($0) }
        if let speaking { marks[speaking] = .speaking }
        return marks
    }
}

final class SidebarMarkModel: ObservableObject {
    @Published var mark = SidebarMark.speaking
    @Published var level: Double = 0
    @Published var primaryColor = ContextIdentity.defaultPrimary
    /// Room right of the mark: the row's own icons.
    @Published var icons: CGFloat = 0
}

/// The row's outline while it speaks, and the mark left of the row's icons.
struct SidebarMarkView: View {
    @ObservedObject var model: SidebarMarkModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ContextTheme { ContextTheme(scheme: colorScheme, primaryHex: model.primaryColor) }

    var body: some View {
        ZStack(alignment: .trailing) {
            if model.mark == .speaking {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.85), lineWidth: 1.5)
            }
            mark.padding(.trailing, model.icons + 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .environment(\.contextPrimaryColor, model.primaryColor)
    }

    @ViewBuilder private var mark: some View {
        switch model.mark {
        case .speaking:
            ContextMeter(level: model.level)
        case .waiting(let count):
            HStack(spacing: 3) {
                Image(systemName: "pause.fill").font(.system(size: 7, weight: .bold))
                Text("\(count)").font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .foregroundStyle(theme.onAccent)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Capsule().fill(theme.accent))
        }
    }
}

/// The marks on the Claude app's sidebar rows, one panel per marked row. Each panel sits just above
/// the app's window, so a window in front covers it.
final class SidebarMarks {
    var primaryColor = ContextIdentity.defaultPrimary {
        didSet { panels.values.forEach { $0.model.primaryColor = primaryColor } }
    }
    private var panels: [String: (panel: NSPanel, model: SidebarMarkModel)] = [:]
    private var level: Double = 0

    /// The sessions marked now, with a row found.
    var marked: Set<String> { Set(panels.keys) }

    func show(_ marks: [String: SidebarMark], rows: [SidebarRow]) {
        let windows = SpeakingFrame.shown()
        let top = NSScreen.screens.first?.frame.maxY
        var kept: Set<String> = []
        for (session, mark) in marks {
            guard let row = rows.first(where: { $0.session == session }), let windows, let top else { continue }
            let flipped = CGRect(x: row.rect.minX, y: top - row.rect.maxY, width: row.rect.width, height: row.rect.height)
            let entry = panels[session] ?? make()
            let stacking = SpeakingFrame.stacking(flipped, host: row.host, glow: entry.panel.windowNumber, held: nil,
                                                  windows: windows)
            guard stacking != .outOfSight else {
                entry.panel.orderOut(nil)
                panels[session] = entry
                kept.insert(session)
                continue
            }
            if entry.model.mark != mark { entry.model.mark = mark }
            if mark != .speaking { entry.model.level = 0 }
            let icons = max(0, row.rect.maxX - row.icons)
            if entry.model.icons != icons { entry.model.icons = icons }
            if entry.panel.frame != row.rect { entry.panel.setFrame(row.rect, display: true) }
            if case .above(let id) = stacking { entry.panel.order(.above, relativeTo: id) }
            panels[session] = entry
            kept.insert(session)
        }
        for (session, entry) in panels where !kept.contains(session) {
            entry.panel.orderOut(nil)
            panels[session] = nil
        }
    }

    /// The voice's loudness, as the glow takes it: rises at once, falls over about a quarter of a second.
    func level(_ rms: Float) {
        level = max(Double(min(1, rms * 8)), level * 0.82)
        for entry in panels.values where entry.model.mark == .speaking { entry.model.level = level }
    }

    func hideAll() { show([:], rows: []) }

    private func make() -> (panel: NSPanel, model: SidebarMarkModel) {
        let model = SidebarMarkModel()
        model.primaryColor = primaryColor
        let hosting = NSHostingView(rootView: SidebarMarkView(model: model))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .normal
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return (panel, model)
    }
}
