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

    /// A Claude app window, y up, and its web area's URL.
    struct Window { var host: pid_t; var rect: CGRect; var url: String? }

    /// The last segment of the URL's path: `local_<uuid>` or `session_01…` on a session's page.
    static func id(url: String) -> String? {
        URLComponents(string: url)?.path.split(separator: "/").last.map(String.init)
    }

    /// One place per window, for the session it shows when that session runs here. `entries`: the
    /// session files; a file whose process is gone names no live session.
    static func places(_ windows: [Window], entries: [ClaudeVoice.IdleSession], live: [pid_t: String]) -> [SessionPlace] {
        windows.compactMap { window in
            guard let shown = window.url.flatMap(id(url:)),
                  let session = entries.lazy.compactMap({ $0.app == shown ? live[$0.pid] : nil }).first
            else { return nil }
            return SessionPlace(session: session, host: window.host, rect: window.rect, window: window.rect)
        }
    }

    /// For the log: "Claude shows local_261f…: redcrawl at …", or why no pill.
    static func describe(_ windows: [Window], places: [SessionPlace], names: [String: String]) -> [String] {
        windows.map { window in
            guard let shown = window.url.flatMap(id(url:)) else { return "Claude shows no page" }
            guard let place = places.first(where: { $0.host == window.host && $0.rect == window.rect }) else {
                return "Claude shows \(shown), no session here"
            }
            return "Claude shows \(shown): \(names[place.session] ?? place.session) at \(SpeakingFrame.describe(place.rect))"
        }
    }
}

/// Reads each Claude app window's URL. Used on one queue only: it keeps each window's web area.
final class ClaudeAppWindows {
    private var kept: [(window: AXUIElement, web: AXUIElement)] = []
    private var asked: Set<pid_t> = []
    private var reads = 0

    func read(_ hosts: [pid_t], top: CGFloat) -> [ClaudeAppPage.Window] {
        var next: [(window: AXUIElement, web: AXUIElement)] = []
        var found: [ClaudeAppPage.Window] = []
        // Not seen yet: a kept web area that outlives a switch with a stale URL. Walked afresh every 10 s.
        reads += 1
        let fresh = reads % 10 == 0
        for host in hosts {
            let app = AXUIElementCreateApplication(host)
            // Set on activation too. The Claude window may sit behind other apps since launch.
            if !asked.contains(host),
               AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
                asked.insert(host)
            }
            for window in SpeakingFrame.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                guard let rect = SpeakingFrame.frame(of: window, top: top) else { continue }
                var web = fresh ? nil : kept.first { CFEqual($0.window, window) }?.web
                var url = web.flatMap(Self.url)
                if url == nil {
                    web = Self.webArea(in: window, deadline: Date() + 0.5)
                    url = web.flatMap(Self.url)
                }
                if let web { next.append((window, web)) }
                found.append(ClaudeAppPage.Window(host: host, rect: rect, url: url))
            }
        }
        kept = next
        return found
    }

    private static func url(of web: AXUIElement) -> String? {
        let value = SpeakingFrame.value(web, "AXURL")
        return (value as? URL)?.absoluteString ?? value as? String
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
