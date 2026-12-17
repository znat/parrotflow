import AppKit

/// `--claude-rows [seconds]`: the Claude app's sidebar rows, and the running session each one is.
/// With seconds, the first matched row shows the speaking mark and the second a waiting mark, and the
/// first window's chat pane glows.
/// `anyRows`: the first two rows of each window instead, to see the marks on any window.
enum ClaudeRowsCommand {
    static func run(seconds: Double?, anyRows: Bool, config: Config) -> Int32 {
        guard AXIsProcessTrusted() else {
            print("no Accessibility access in this process")
            return 2
        }
        guard let bundle = CodingAgent.claude.desktopApp,
              let top = NSScreen.screens.first?.frame.maxY else { return 2 }
        let hosts = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map(\.processIdentifier)
        guard !hosts.isEmpty else {
            print("the Claude app is not running")
            return 1
        }
        let folders = config.voice.folders(of: .claude) ?? Config.Voice.urls(CodingAgent.claude.defaultFolders)
        let entries = ClaudeVoice.sessionFiles(in: folders).map(\.entry).filter { $0.app != nil }
        let live = Dictionary(entries.map { ($0.pid, ClaudeVoice.key(.claude, $0.id)) }) { first, _ in first }
        let reader = ClaudeAppWindows()
        let started = Date()
        let windows = reader.read(hosts, top: top)
        let took = Date().timeIntervalSince(started)
        let titles = hosts.reduce(into: [String: String]()) { found, host in
            found.merge(reader.titles(of: entries.compactMap(\.app), host: host)) { first, _ in first }
        }
        let matched = ClaudeAppPage.rows(windows, entries: entries, live: live, titles: titles)
        let rows = anyRows ? windows.enumerated().flatMap { index, window in
            window.sidebar.prefix(2).enumerated().map { place, row in
                SidebarRow(session: "row \(index).\(place)", host: window.host, rect: row.rect, icons: row.icons)
            }
        } : matched
        print(String(format: "read %d window(s) in %.0f ms", windows.count, took * 1000))
        for window in windows {
            print("window \(SpeakingFrame.describe(window.rect)): \(window.sidebar.count) row(s) on screen")
            for row in window.sidebar {
                let session = matched.first { $0.rect == row.rect }?.session
                print(String(format: "  %@ at %@, icons from x %.0f%@", String(row.title.prefix(40)),
                             SpeakingFrame.describe(row.rect), row.icons, session.map { " -> " + $0 } ?? ""))
            }
        }
        print("\(entries.count) running app session(s), \(matched.count) matched to a row")
        guard let seconds, !rows.isEmpty else { return rows.isEmpty ? 1 : 0 }
        let marks = SidebarMarks()
        marks.primaryColor = config.feedback.primaryColor
        let shown = Dictionary(rows.enumerated().map { index, row in
            (row.session, index % 2 == 0 ? SidebarMark.speaking : .waiting(2))
        }) { first, _ in first }
        marks.show(shown, rows: rows)
        let glow = SpeakingFrame()
        glow.color = ContextIdentity.nsColor(config.feedback.primaryColor)
        if let window = windows.first(where: { $0.pane != nil }), let pane = window.pane,
           let element = SpeakingFrame.window(at: window.rect, host: window.host) {
            glow.show(window: element, host: window.host, rect: window.rect,
                      insets: SpeakingFrame.insets(of: pane, in: window.rect))
            print("glow on the pane at \(SpeakingFrame.describe(pane))")
        }
        let end = Date() + seconds
        var phase = 0.0
        while Date() < end {
            phase += 0.05
            let level = Float(0.02 + 0.03 * abs(sin(phase * 3)))
            marks.level(level)
            glow.level(level)
            RunLoop.main.run(until: Date() + 0.05)
        }
        marks.hideAll()
        glow.hide(now: true)
        RunLoop.main.run(until: Date() + 0.4)
        return 0
    }
}
