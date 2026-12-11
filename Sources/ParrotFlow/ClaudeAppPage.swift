import AppKit

/// Each Claude app window shows the session selected in its sidebar. Only that session's pill goes there.
enum ClaudeAppPage {
    /// What the main thread knows: the app's processes, Claude Code's folders, and each running Claude
    /// session by its agent's pid, with its name for the log.
    struct Known {
        var hosts: [pid_t]
        var folders: [URL]
        var live: [pid_t: String]
        var names: [String: String]
    }

    /// A Claude app window, y up, its web area's URL, and the Claude Code session id the app's own record
    /// of that page names. `pane`: the session's pane right of the sidebar, where the pill goes.
    struct Window { var host: pid_t; var rect: CGRect; var url: String?; var record: String? = nil; var pane: CGRect? = nil }

    /// The last segment of the URL's path: `local_<uuid>` or `session_01…` on a session's page.
    static func id(url: String) -> String? {
        URLComponents(string: url)?.path.split(separator: "/").last.map(String.init)
    }

    /// One place per window, for the session it shows. `entries`: the session files; a file whose process
    /// is gone names no live session.
    static func places(_ windows: [Window], entries: [ClaudeVoice.IdleSession], live: [pid_t: String]) -> [SessionPlace] {
        windows.compactMap { place($0, entries: entries, live: live) }
    }

    /// A running process wins, by its pid. Else the app's record: the app stops its sessions' processes when
    /// it relaunches, and starts one again on the next prompt, under the record's id.
    private static func place(_ window: Window, entries: [ClaudeVoice.IdleSession], live: [pid_t: String]) -> SessionPlace? {
        guard let shown = window.url.flatMap(id(url:)),
              let session = entries.lazy.compactMap({ $0.app == shown ? live[$0.pid] : nil }).first
                ?? window.record.map({ ClaudeVoice.key(.claude, $0) })
        else { return nil }
        return SessionPlace(session: session, host: window.host, rect: window.pane ?? window.rect, window: window.rect,
                            always: true)
    }

    /// The `cliSessionId` in the app's record of a page, `claude-code-sessions/*/*/local_<uuid>.json`.
    static func record(_ data: Data) -> String? {
        guard let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = entry["cliSessionId"] as? String, UUID(uuidString: id) != nil else { return nil }
        return id
    }

    /// The app's data folder: `--user-data-dir`, else its default one.
    /// Where the app keeps its session records. `keep`: a fresh read worth keeping. A read that failed gives
    /// no arguments, not even the executable, so the default folder is used once and the read tried again.
    static func sessionsFolder(cached: URL?, arguments: [String], home: String) -> (folder: URL, keep: Bool) {
        if let cached { return (cached, false) }
        let folder = URL(fileURLWithPath: dataFolder(arguments: arguments, home: home), isDirectory: true)
            .appendingPathComponent("claude-code-sessions")
        return (folder, !arguments.isEmpty)
    }

    static func dataFolder(arguments: [String], home: String) -> String {
        let flag = "--user-data-dir"
        if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count { return arguments[index + 1] }
        if let joined = arguments.first(where: { $0.hasPrefix(flag + "=") }) { return String(joined.dropFirst(flag.count + 1)) }
        return home + "/Library/Application Support/Claude"
    }

    /// For the log: "Claude shows local_261f…: redcrawl at …", or why no pill.
    static func describe(_ windows: [Window], entries: [ClaudeVoice.IdleSession], live: [pid_t: String],
                         names: [String: String]) -> [String] {
        windows.map { window in
            guard let shown = window.url.flatMap(id(url:)) else { return "Claude shows no page" }
            guard let place = place(window, entries: entries, live: live) else {
                return "Claude shows \(shown), no session here"
            }
            let name = names[place.session] ?? "\(place.session), no process"
            return "Claude shows \(shown): \(name) at \(SpeakingFrame.describe(place.rect))"
                + (window.pane == nil ? ", the whole window" : ", its pane")
        }
    }
}

/// Reads each Claude app window's URL. Used on one queue only: it keeps each window's web area, and the
/// app's record of the page it shows, read again when the page changes.
final class ClaudeAppWindows {
    private struct Kept {
        var window: AXUIElement; var web: AXUIElement?; var id: String?; var record: String?; var pane: AXUIElement?
    }
    private var kept: [Kept] = []
    private var asked: Set<pid_t> = []
    private var folders: [pid_t: URL] = [:]
    private var reads = 0

    func read(_ hosts: [pid_t], top: CGFloat) -> [ClaudeAppPage.Window] {
        var next: [Kept] = []
        var found: [ClaudeAppPage.Window] = []
        // A kept web area followed 8 sidebar switches live. A reload was not tried: walked afresh every 10 s.
        reads += 1
        let fresh = reads % 10 == 0
        for host in hosts {
            let app = AXUIElementCreateApplication(host)
            AXUIElementSetMessagingTimeout(app, 0.5)
            // Set on activation too. The Claude window may sit behind other apps since launch.
            if !asked.contains(host),
               AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
                asked.insert(host)
            }
            for window in SpeakingFrame.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                // A minimized window keeps its frame and would share the place of the one shown.
                guard SpeakingFrame.value(window, kAXMinimizedAttribute) as? Bool != true,
                      let rect = SpeakingFrame.frame(of: window, top: top) else { continue }
                let before = kept.first { CFEqual($0.window, window) }
                var web = fresh ? nil : before?.web
                var url = web.flatMap(Self.url)
                if url == nil {
                    web = Self.webArea(in: window, deadline: Date() + 0.5)
                    url = web.flatMap(Self.url)
                }
                let id = url.flatMap(ClaudeAppPage.id(url:))
                // A record not found yet is looked for again every 10 s, a found one only when the page changes.
                let keep = id == before?.id && (before?.record != nil || !fresh)
                let record = keep ? before?.record : id.flatMap { record(of: $0, host: host) }
                var pane = fresh || web == nil ? nil : before?.pane
                var paneRect = pane.flatMap { SpeakingFrame.frame(of: $0, top: top) }
                if paneRect == nil, let web {
                    pane = Self.pane(in: web, deadline: Date() + 0.3)
                    paneRect = pane.flatMap { SpeakingFrame.frame(of: $0, top: top) }
                }
                next.append(Kept(window: window, web: web, id: id, record: record, pane: pane))
                found.append(ClaudeAppPage.Window(host: host, rect: rect, url: url, record: record,
                                                  pane: paneRect.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }))
            }
        }
        kept = next
        return found
    }

    private func record(of id: String, host: pid_t) -> String? {
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return nil }
        let arguments = folders[host] == nil ? SpeakingFrame.arguments(of: host) : []
        let (folder, keep) = ClaudeAppPage.sessionsFolder(cached: folders[host], arguments: arguments, home: NSHomeDirectory())
        if keep { folders[host] = folder }
        let files = FileManager.default
        for account in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for group in (try? files.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                let file = group.appendingPathComponent(id + ".json")
                if let data = try? Data(contentsOf: file) { return ClaudeAppPage.record(data) }
            }
        }
        return nil
    }

    private static func url(of web: AXUIElement) -> String? {
        let value = SpeakingFrame.value(web, "AXURL")
        return (value as? URL)?.absoluteString ?? value as? String
    }

    /// The session's pane: the "Primary pane" region, 8 levels under the web area, right of the sidebar.
    /// The main landmark spans the whole window, sidebar included. Breadth first: 40 elements, 9 ms.
    private static func pane(in web: AXUIElement, deadline: Date) -> AXUIElement? {
        var queue = [(element: web, depth: 0)]
        var budget = 200
        while !queue.isEmpty, budget > 0, Date() < deadline {
            let next = queue.removeFirst()
            budget -= 1
            if SpeakingFrame.value(next.element, kAXSubroleAttribute) as? String == "AXLandmarkRegion",
               (SpeakingFrame.value(next.element, "AXDOMClassList") as? [String])?.contains("dframe-pane-primary") == true
                || SpeakingFrame.value(next.element, kAXTitleAttribute) as? String == "Primary pane" {
                return next.element
            }
            guard next.depth < 10,
                  let children = SpeakingFrame.value(next.element, kAXChildrenAttribute) as? [AXUIElement]
            else { continue }
            queue += children.map { ($0, next.depth + 1) }
        }
        return nil
    }

    /// Depth first: the web area sits about 11 levels down, under one group per level.
    private static func webArea(in window: AXUIElement, deadline: Date) -> AXUIElement? {
        var stack = [(element: window, depth: 0)]
        var budget = 300
        while let next = stack.popLast(), budget > 0, Date() < deadline {
            budget -= 1
            if SpeakingFrame.value(next.element, kAXRoleAttribute) as? String == "AXWebArea" { return next.element }
            guard next.depth < 16,
                  let children = SpeakingFrame.value(next.element, kAXChildrenAttribute) as? [AXUIElement]
            else { continue }
            stack += children.reversed().map { ($0, next.depth + 1) }
        }
        return nil
    }
}
