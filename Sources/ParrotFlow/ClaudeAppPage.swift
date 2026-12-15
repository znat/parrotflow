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
    struct Window {
        var host: pid_t; var rect: CGRect; var url: String?; var record: String? = nil; var pane: CGRect? = nil
        var sidebar: [Row] = []
    }

    /// A sidebar row on screen, y up: its first text, the session's title, and where its status and
    /// icons start on the right.
    struct Row: Equatable { var title: String; var rect: CGRect; var icons: CGFloat }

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

    /// The rows of the running sessions the app started, found by title. Rows carry no link to their
    /// page, so a title two sessions share marks neither. `titles`: by the page's id.
    static func rows(_ windows: [Window], entries: [ClaudeVoice.IdleSession], live: [pid_t: String],
                     titles: [String: String]) -> [SidebarRow] {
        var owners: [String: Set<String>] = [:]
        for entry in entries {
            guard let app = entry.app, let session = live[entry.pid], let title = titles[app] else { continue }
            owners[title, default: []].insert(session)
        }
        var found: [SidebarRow] = []
        for window in windows {
            for row in window.sidebar {
                guard let sessions = owners[row.title], sessions.count == 1, let session = sessions.first,
                      !found.contains(where: { $0.session == session }) else { continue }
                found.append(SidebarRow(session: session, host: window.host, rect: row.rect, icons: row.icons))
            }
        }
        return found
    }

    /// The `title` in the app's record of a page.
    static func title(_ data: Data) -> String? {
        guard let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (entry["title"] as? String)?.nilIfEmpty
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
        var rows: [KeptRow] = []
    }
    /// `inset`: from the row's right edge to where its icons start.
    private struct KeptRow { var link: AXUIElement; var title: String; var inset: CGFloat }
    private var kept: [Kept] = []
    private var asked: Set<pid_t> = []
    private var folders: [pid_t: URL] = [:]
    private var reads = 0
    /// Each record's title, by the page's id, kept while its file is unchanged.
    private var titles: [String: (changed: Date, title: String?)] = [:]
    private var slowRows = false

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
                let started = Date()
                // A walk of three sidebars took 210 ms; reading the kept rows' frames is a few ms.
                let due = reads % 3 == 0 || before == nil
                var kept = due ? [] : before?.rows ?? []
                var rows = kept.compactMap { row in
                    SpeakingFrame.frame(of: row.link, top: top).flatMap { rect in
                        rect.height > 4 ? ClaudeAppPage.Row(title: row.title, rect: rect, icons: rect.maxX - row.inset) : nil
                    }
                }
                if due || rows.count < kept.count, let web {
                    let walked = Self.rows(in: web, top: top, deadline: started + 0.3)
                    kept = walked.map { KeptRow(link: $0.link, title: $0.row.title, inset: $0.row.rect.maxX - $0.row.icons) }
                    rows = walked.map(\.row)
                }
                next.append(Kept(window: window, web: web, id: id, record: record, pane: pane, rows: kept))
                let took = Date().timeIntervalSince(started)
                if (took > 0.15) != slowRows {
                    slowRows = took > 0.15
                    Log.write(String(format: "claude voice: reading the Claude sidebar took %.0f ms", took * 1000))
                }
                found.append(ClaudeAppPage.Window(host: host, rect: rect, url: url, record: record,
                                                  pane: paneRect.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil },
                                                  sidebar: rows))
            }
        }
        kept = next
        return found
    }

    /// The titles of these pages, from the app's records. A file is read again only when it changes.
    func titles(of ids: [String], host: pid_t) -> [String: String] {
        let folder = folder(of: host)
        let files = FileManager.default
        var found: [String: String] = [:]
        for account in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for group in (try? files.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                for id in ids where found[id] == nil && Self.safe(id) {
                    let file = group.appendingPathComponent(id + ".json")
                    guard let changed = (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
                    else { continue }
                    // A read that failed is not kept, so it is tried again.
                    if titles[id]?.changed != changed, let data = try? Data(contentsOf: file) {
                        titles[id] = (changed, ClaudeAppPage.title(data))
                    }
                    found[id] = titles[id]?.title
                }
            }
        }
        return found
    }

    private func folder(of host: pid_t) -> URL {
        let arguments = folders[host] == nil ? SpeakingFrame.arguments(of: host) : []
        let (folder, keep) = ClaudeAppPage.sessionsFolder(cached: folders[host], arguments: arguments, home: NSHomeDirectory())
        if keep { folders[host] = folder }
        return folder
    }

    private static func safe(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    /// The session rows of the sidebar: links whose first text is the title. A row scrolled away or in a
    /// closed group has no height.
    private static func rows(in web: AXUIElement, top: CGFloat, deadline: Date)
        -> [(link: AXUIElement, row: ClaudeAppPage.Row)] {
        guard let sidebar = find(in: web, deadline: deadline, depth: 12, where: { element in
            SpeakingFrame.value(element, kAXSubroleAttribute) as? String == "AXLandmarkComplementary"
                && (SpeakingFrame.value(element, "AXDOMClassList") as? [String])?.contains("dframe-sidebar") == true
        }) else { return [] }
        var rows: [(link: AXUIElement, row: ClaudeAppPage.Row)] = []
        var stack = [(element: sidebar, depth: 0)]
        var budget = 3000
        while let next = stack.popLast(), budget > 0, Date() < deadline {
            budget -= 1
            if SpeakingFrame.value(next.element, kAXRoleAttribute) as? String == "AXLink" {
                if let row = row(next.element, top: top) { rows.append((next.element, row)) }
                continue
            }
            guard next.depth < 30,
                  let children = SpeakingFrame.value(next.element, kAXChildrenAttribute) as? [AXUIElement]
            else { continue }
            stack += children.reversed().map { ($0, next.depth + 1) }
        }
        return rows
    }

    /// The title's group narrows to leave room for the row's icons, so its right edge is where they start.
    /// The status texts ("Running", "Open · 2 pull requests") sit hidden right after the title instead.
    private static func row(_ link: AXUIElement, top: CGFloat) -> ClaudeAppPage.Row? {
        guard let rect = SpeakingFrame.frame(of: link, top: top), rect.height > 4, rect.width > 0 else { return nil }
        var stack: [(element: AXUIElement, parent: AXUIElement?, depth: Int)] = [(link, nil, 0)]
        while let next = stack.popLast() {
            if SpeakingFrame.value(next.element, kAXRoleAttribute) as? String == "AXStaticText",
               let title = (SpeakingFrame.value(next.element, kAXValueAttribute) as? String)?
                .trimmingCharacters(in: .whitespaces), !title.isEmpty {
                let label = next.parent.flatMap { SpeakingFrame.frame(of: $0, top: top) }
                let icons = label.map { min($0.maxX, rect.maxX - 28) } ?? rect.maxX - 28
                return ClaudeAppPage.Row(title: title, rect: rect, icons: icons)
            }
            guard next.depth < 6,
                  let children = SpeakingFrame.value(next.element, kAXChildrenAttribute) as? [AXUIElement]
            else { continue }
            stack += children.reversed().map { ($0, next.element, next.depth + 1) }
        }
        return nil
    }

    private static func find(in root: AXUIElement, deadline: Date, depth limit: Int,
                             where match: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [(element: root, depth: 0)]
        var budget = 400
        while !queue.isEmpty, budget > 0, Date() < deadline {
            let next = queue.removeFirst()
            budget -= 1
            if match(next.element) { return next.element }
            guard next.depth < limit,
                  let children = SpeakingFrame.value(next.element, kAXChildrenAttribute) as? [AXUIElement]
            else { continue }
            queue += children.map { ($0, next.depth + 1) }
        }
        return nil
    }

    private func record(of id: String, host: pid_t) -> String? {
        guard Self.safe(id) else { return nil }
        let folder = folder(of: host)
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
