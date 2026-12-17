import CoreML
import FluidAudio
import Foundation
import SwiftUI
import Yams

/// The terminal side of `ClaudeVoice`.
///
///   --speak-event               what the hooks run; stdin → the app's socket
///   --install-claude-hooks      into `voice.agents.claude`'s folders; `--agent codex`: Codex's
///   --uninstall-claude-hooks
///   --claude-voice-test <cases> score the text rules, no audio
///   --claude-spoken <file>      what the last turn of a transcript would say
///   --claude-catch-up <file>    what a session's missed answers would say after a pause
///   --claude-say "<text>"       say it through PocketTTS or the remote voice; --language picks the pack
enum ClaudeHooksCommand {

    static let marker = "--speak-event"

    // MARK: - The hook

    /// Always exits 0: a hook that exits 2 blocks the tool call it fired on.
    static func speakEvent() -> Int32 {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard !data.isEmpty else { return 0 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        // A stalled app must not hold up every tool call.
        var limit = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = ClaudeVoice.socketURL.path
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return 0 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // Not running: nothing to say, and nothing to report to Claude.
        guard connected == 0 else { return 0 }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let wrote = write(fd, base + sent, raw.count - sent)
                guard wrote > 0 else { break }
                sent += wrote
            }
        }
        return 0
    }

    // MARK: - Install

    /// `--install-claude-hooks` and `--uninstall-claude-hooks`.
    static func hooks(_ arguments: [String], config: Config?) -> Int32 {
        let named = arguments.firstIndex(of: "--agent").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : "" }
        let agent = named == nil ? .claude : named.flatMap(CodingAgent.init(rawValue:))
        guard let agent, !agent.hookEvents.isEmpty else {
            print("✗ --agent takes claude or codex")
            return 2
        }
        let folders = folders(arguments, agent: agent, config: config)
        return arguments.contains("--install-claude-hooks")
            ? run(true, folders: folders, agent: agent, flag: "--install-claude-hooks")
            : run(false, folders: folders, agent: agent, flag: "--uninstall-claude-hooks")
    }

    static func folders(_ arguments: [String], agent: CodingAgent, config: Config?) -> [URL] {
        var given: [String] = []
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--folder", arguments.indices.contains(index + 1) {
                given.append(arguments[index + 1])
                index += 1
            }
            index += 1
        }
        if !given.isEmpty {
            return given.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        }
        let settings = config?.voice ?? Config.Voice()
        return settings.folders(of: agent) ?? Config.Voice.urls(agent.defaultFolders)
    }

    /// Names our hook in `settings.json`, for uninstall. Hooks written by older
    /// builds carry `marker` instead.
    static let tag = "parrotflow-speak-event"

    /// One app variant's hook. The dev and release apps each listen on their
    /// own socket, and each owns only the entries that name it: both are often
    /// installed at once.
    struct Hook {
        var socket: String
        /// `/ParrotFlowDev.app/`: hooks from older builds ran that binary with `marker`.
        var app: String
        var agent = CodingAgent.claude

        /// `nc` to the app's socket, not the app binary. The binary in a hook
        /// blocked Claude once that build was uninstalled, and a build that does
        /// not know `--speak-event` starts a second menu bar app on every tool
        /// call. `nc` exits in about 10 ms either way, and `exit 0` keeps a missing
        /// app silent. `$PPID` is the agent's process, which `SpeakingFrame` walks
        /// up from to find the window to frame.
        var command: String {
            "[ -S '\(socket)' ] && { echo \"pid=$PPID\"; echo agent=\(agent.rawValue); cat; }"
                + " | /usr/bin/nc -U -w 1 '\(socket)' >/dev/null 2>&1;"
                + " exit 0 # \(tag)"
        }

        func owns(_ command: String) -> Bool {
            command.contains(tag) ? command.contains("'\(socket)'") : command.contains(marker) && command.contains(app)
        }

        /// Codex trusts a hook by a hash of this entry, so a change here asks
        /// every Codex user to approve it again.
        func entry(matcher: String?) -> [String: Any] {
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 2]]]
            entry["matcher"] = matcher
            return entry
        }

        /// nil for a `.build` binary: it has no bundle id, so its socket path
        /// would be the release app's.
        static var current: Hook? {
            guard let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
                  let bundle = path.range(of: ".app/Contents/MacOS/") else { return nil }
            let name = (String(path[..<bundle.lowerBound]) as NSString).lastPathComponent
            return Hook(socket: ClaudeVoice.socketURL.path, app: "/\(name).app/")
        }
    }

    enum Change: Equatable {
        case unchanged, written, failed(String)
    }

    static let codexTrust = "approve them once in Codex, under /hooks or Settings > Hooks"

    private static func run(_ on: Bool, folders: [URL], agent: CodingAgent, flag: String) -> Int32 {
        guard var hook = Hook.current else {
            print("✗ Run this from the installed app, not from .build:")
            print("  /Applications/\(AppVariant.isDev ? "ParrotFlowDev" : "ParrotFlow").app/Contents/MacOS/ParrotFlow \(flag)")
            return 1
        }
        hook.agent = agent
        var failed = false
        for (folder, change) in reconcile(enabled: on, folders: folders, hook: hook) {
            if case .failed(let why) = change {
                print("✗ \(why)")
                failed = true
            } else if !isFolder(folder) {
                print("· \(shown(folder)): no such folder, so nothing to do")
            } else {
                print("✓ \(shown(folder))/\(agent.hooksFile)")
            }
        }
        if on, !failed {
            print(agent == .codex
                ? "  Codex runs new hooks only once you \(codexTrust)."
                : "  Claude Code reads hooks at the start of a session, so restart open sessions.")
        }
        return failed ? 1 : 0
    }

    /// In every folder when on, out when off. A file that already matches is
    /// not written.
    static func reconcile(enabled: Bool, folders: [URL], hook: Hook) -> [(folder: URL, change: Change)] {
        folders.map { folder in
            (folder, edit(folder: folder, agent: hook.agent) { hooks in
                enabled ? installing(hooks, hook) : removing(hooks, hook)
            })
        }
    }

    /// Each agent's hooks, whether they belong in, and where. An agent that is
    /// off has them taken out of its default folders.
    static func targets(_ settings: Config.Voice, hook: Hook) -> [(hook: Hook, enabled: Bool, folders: [URL])] {
        CodingAgent.hooked.map { agent in
            var hook = hook
            hook.agent = agent
            let folders = settings.folders(of: agent)
            return (hook, settings.enabled && folders != nil,
                    folders ?? Config.Voice.urls(agent.defaultFolders))
        }
    }

    static func shown(_ folder: URL) -> String {
        (folder.path as NSString).abbreviatingWithTildeInPath
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// An event that already holds exactly our entry keeps its place. A new
    /// one goes last: Codex keys its trust by the entry's index.
    private static func installing(_ hooks: [String: Any], _ hook: Hook) -> [String: Any] {
        var hooks = hooks
        for (event, matcher) in hook.agent.hookEvents {
            let entries = hooks[event] as? [[String: Any]] ?? []
            let wanted = hook.entry(matcher: matcher)
            let others = entries.filter { !NSDictionary(dictionary: $0).isEqual(to: wanted) }
            let kept = withoutOurs(entries, hook)
            if entries.count - others.count == 1, NSArray(array: kept).isEqual(to: others) { continue }
            hooks[event] = kept + [wanted]
        }
        return hooks
    }

    private static func removing(_ hooks: [String: Any], _ hook: Hook) -> [String: Any] {
        var hooks = hooks
        for (event, _) in hook.agent.hookEvents {
            guard let entries = hooks[event] as? [[String: Any]] else { continue }
            let kept = withoutOurs(entries, hook)
            if NSArray(array: kept).isEqual(to: entries) { continue }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        return hooks
    }

    private static func withoutOurs(_ entries: [[String: Any]], _ hook: Hook) -> [[String: Any]] {
        entries.compactMap { entry in
            guard let all = entry["hooks"] as? [[String: Any]] else { return entry }
            let kept = all.filter { !hook.owns($0["command"] as? String ?? "") }
            if kept.count == all.count { return entry }
            if kept.isEmpty { return nil }
            var entry = entry
            entry["hooks"] = kept
            return entry
        }
    }

    /// Reads the agent's hooks file, changes `hooks`, writes it back when they
    /// changed. Keeps the first copy it ever changed as `<file>.parrotflow-backup`.
    private static func edit(folder: URL, agent: CodingAgent, _ change: ([String: Any]) -> [String: Any]) -> Change {
        let place = "\(shown(folder))/\(agent.hooksFile)"
        let file = folder.appendingPathComponent(agent.hooksFile)
        guard isFolder(folder) else {
            // Nothing to take out of a folder that is not there. No Codex folder means no Codex.
            return change([:]).isEmpty || agent == .codex ? .unchanged : .failed("\(shown(folder)): no such folder")
        }
        var original: Data?
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                original = try Data(contentsOf: file)
            } catch {
                return .failed("\(place): \(error.localizedDescription)")
            }
        }
        var settings: [String: Any] = [:]
        if let original, !original.isEmpty {
            guard let read = try? JSONSerialization.jsonObject(with: original) as? [String: Any] else {
                return .failed("\(place) is not a JSON object — left alone")
            }
            settings = read
        }
        let before = settings["hooks"] as? [String: Any] ?? [:]
        let after = change(before)
        guard !NSDictionary(dictionary: before).isEqual(to: after) else { return .unchanged }
        settings["hooks"] = after.isEmpty ? nil : after
        do {
            let data = try JSONSerialization.data(
                withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            try writeSettings(data + Data("\n".utf8), to: file, original: original)
        } catch {
            return .failed("\(place): \(error.localizedDescription)")
        }
        return .written
    }

    /// A settings file can hold keys: the new file and the backup keep its
    /// mode, 0600 when it is new. Through a symlink, so a linked file stays linked.
    private static func writeSettings(_ data: Data, to file: URL, original: Data?) throws {
        let target = file.resolvingSymlinksInPath()
        let mode = (try? FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]
            as? NSNumber)?.uint16Value ?? 0o600
        let backup = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent + ".parrotflow-backup")
        if let original, !original.isEmpty, !FileManager.default.fileExists(atPath: backup.path) {
            try ConfigMigration.create(backup, holding: original, mode: mode)
        }
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).parrotflow-\(getpid())")
        unlink(temporary.path)
        try ConfigMigration.create(temporary, holding: data, mode: mode)
        guard rename(temporary.path, target.path) == 0 else {
            let failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            unlink(temporary.path)
            throw failure
        }
    }

    // MARK: - Checks

    struct Cases: Decodable {
        struct Clean: Decodable { var name: String; var input: String; var want: String }
        struct Progress: Decodable {
            var name: String; var tool: String; var input: [String: String]?; var want: String?; var agent: String?
        }
        struct CodexTurn: Decodable {
            var name: String; var lines: [String]; var prompt: String?; var answer: String; var latest: String?
            var earlier: String?
        }
        struct Turn: Decodable {
            var name: String; var lines: [String]; var answer: String; var recap: String?
            var earlier: String?
        }
        struct Parse: Decodable {
            var name: String; var raw: String; var say: String; var tone: String?; var opener: String?; var task: String?
        }
        struct SessionName: Decodable {
            var name: String; var project: String; var label: String?; var prompt: String?; var want: String?
        }
        var clean: [Clean] = []
        var progress: [Progress] = []
        var turns: [Turn] = []
        var parse: [Parse] = []
        var capped: [Clean] = []
        var ceiling: [Clean] = []
        var tables: [Clean] = []
        var plain: [Clean] = []
        struct Cut: Decodable { var name: String; var input: String; var limit: Int; var want: String }
        var headAndTail: [Cut] = []
        var redacted: [Clean] = []
        struct Naming: Decodable {
            var name: String; var otherSpokeLast: Bool; var quietFor: Double; var inFront: Bool; var named: Bool
            enum CodingKeys: String, CodingKey {
                case name, named
                case otherSpokeLast = "other_spoke_last"
                case quietFor = "quiet_for"
                case inFront = "in_front"
            }
        }
        var naming: [Naming] = []
        struct Grounding: Decodable { var name: String; var said: String; var source: String; var kept: Bool }
        var grounded: [Grounding] = []
        var speakable: [Clean] = []
        /// `want`: the voice calls, joined by " | ".
        var voiceSentences: [Clean] = []
        var spoken: [Clean] = []
        struct Summary: Decodable { var name: String; var lines: [String]; var want: String?; var agent: String? }
        var summary: [Summary] = []
        var titles: [Summary] = []
        var waiting: [Progress] = []
        var codexTurns: [CodexTurn] = []
        var sessionNames: [SessionName] = []
        /// `audio_limit`: samples kept in all, for the cap cases.
        struct Queue: Decodable {
            var name: String; var steps: [QueueStep]; var want: String; var audioLimit: Int?
            enum CodingKeys: String, CodingKey { case name, steps, want, audioLimit = "audio_limit" }
        }
        /// `ago`: an add's age in seconds. `samples`: a finish made each sentence whole, this long.
        /// `answer`: an agent's answer, not a notification; `draft` too: kept raw. `catch_up` turns it on.
        /// `raise`: a release by Resume. `raised`: the step's window came to the front.
        /// `pause_session`, `resume_session`, `focus`, `end_focus`: one session's controls; `at` as for a hold.
        struct QueueStep: Decodable {
            enum Operation: String, Decodable {
                case add, next, hold, release, finish, skip, drop, progress, ask, fill, raised, focus
                case catchUp = "catch_up", catchUpOff = "catch_up_off", nextUpdate = "next_update"
                case endSteps = "end_steps", pauseSession = "pause_session", resumeSession = "resume_session"
                case endFocus = "end_focus"
            }
            var op: Operation; var session: String?; var text: String?; var hold: VoiceQueue.Hold?; var at: Int?
            var id: Int?; var ago: Double?; var samples: Int?; var answer: Bool?; var draft: Bool?; var raise: Bool?
        }
        var queue: [Queue] = []
        /// The Answers submenu after `steps`. `known`: the sessions with a window to go to.
        struct Answers: Decodable { var name: String; var steps: [QueueStep]; var known: [String]?; var want: String }
        var answers: [Answers] = []
        /// The pill after `steps`. The playing session's key is its name. `call`: an app on a call,
        /// `over` or `dismissed`.
        struct Pill: Decodable {
            var name: String; var steps: [QueueStep]; var outOfSight: Bool?; var call: String?; var want: String
            enum CodingKeys: String, CodingKey { case name, steps, call, want, outOfSight = "out_of_sight" }
        }
        var pill: [Pill] = []
        /// Each session's own pill after `steps`, as `SessionVoice.summary`: "a: paused · 2 waiting | b: idle".
        struct SessionPill: Decodable { var name: String; var steps: [QueueStep]; var sessions: [String]; var want: String }
        var sessionVoice: [SessionPill] = []
        /// A session pill's items after `steps`, as "summary: hover", joined by " | ".
        struct PillItems: Decodable { var name: String; var steps: [QueueStep]; var session: String; var want: String }
        var sessionPillItems: [PillItems] = []
        /// Which session's pill the pointer brings. `mouse` and `rect`s are [x, y(, width, height)], y up;
        /// window `bounds` are y down from `top`, front to back. `want`: a session, or "none".
        struct PillHit: Decodable {
            /// `window`: the window the place is in, y up. The place itself when left out.
            struct Place: Decodable { var session: String; var host: Int32; var rect: [Double]; var window: [Double]? }
            /// `click_through`: one of our own windows that lets clicks through, as the glow.
            struct Window: Decodable {
                var pid: Int32; var bounds: [Double]; var clickThrough: Bool?
                enum CodingKeys: String, CodingKey { case pid, bounds, clickThrough = "click_through" }
            }
            struct Shown: Decodable { var session: String; var frame: [Double] }
            var name: String; var mouse: [Double]; var places: [Place]; var windows: [Window]
            var pill: Shown?; var top: Double; var want: String
            /// Our pid, when `windows` holds our own.
            var own: Int32?
        }
        var sessionPillHit: [PillHit] = []
        /// Where a kept element's pill goes. Rects are [x, y, width, height]; `now` left out: the element is gone.
        /// `want`: "use <rect>", "look at <rect> else <rect or none>", or "none". With `looked` ("absent": every
        /// pane seen, none at the pin; "incomplete": the walk was cut short), the rect used after that look.
        struct PaneStep: Decodable {
            var name: String; var window: Bool?; var now: [Double]?; var pinned: [Double]?; var looked: String?
            var want: String
        }
        var paneStep: [PaneStep] = []
        /// Which session a focused pane's title names. `want`: a session, or "none".
        struct SessionTitle: Decodable { var name: String; var shown: String?; var titles: [String: String]; var want: String }
        var sessionTitle: [SessionTitle] = []
        /// A Claude Code `sessions/<pid>.json`. `want`: "<id> <pid> <transcript folder>", then "app <id>"
        /// when the Claude app shows it, or "none".
        struct SessionFile: Decodable { var name: String; var json: String; var want: String }
        var sessionFile: [SessionFile] = []
        /// The id a Claude app window's URL ends in. `want`: an id, or "none".
        struct AppURL: Decodable { var name: String; var url: String; var want: String }
        var claudeAppURL: [AppURL] = []
        /// The Claude app's windows, at pid 9, each with the id the app's record of its page names. `files`:
        /// session files. `live`: "<pid> <session>" for each session that runs. With `mouse`, the place
        /// whose pill shows among these and the terminal `places`, on `screen`, front to back. `want`:
        /// "<session> at <rect>; …", "none", or with `mouse` "none: <why>".
        struct AppPill: Decodable {
            struct Window: Decodable { var url: String?; var rect: [Double]; var record: String?; var pane: [Double]? }
            var name: String; var files: [String]; var live: [String]; var windows: [Window]
            var places: [PillHit.Place]?; var mouse: [Double]?; var screen: [PillHit.Window]?; var top: Double?
            /// The pill that stays shown, with no pointer, on `screen`.
            var stays: Bool?
            /// Our pid, when `screen` holds our own windows.
            var own: Int32?
            var want: String
        }
        var claudeAppPill: [AppPill] = []
        /// The app's record of a page. `want`: its `cliSessionId`, or "none".
        struct AppRecord: Decodable { var name: String; var json: String; var want: String }
        var claudeAppRecord: [AppRecord] = []
        /// The help panel's rows, "<symbols>: <words>", after its first line. `closable`: a terminal pill.
        struct PillHelp: Decodable { var name: String; var closable: Bool; var want: String }
        var sessionPillHelp: [PillHelp] = []
        /// Rects are [x, y, width, height], y up.
        struct HelpFrame: Decodable { var name: String; var pill: [Double]; var size: [Double]; var screen: [Double]; var want: String }
        var sessionPillHelpFrame: [HelpFrame] = []
        struct HelpZone: Decodable { var name: String; var pill: [Double]; var help: [Double]; var mouse: [Double]; var want: Bool }
        var sessionPillHelpZone: [HelpZone] = []
        /// `words`: each item's words and frame in the pill, y down. `point` too. Want the words or "none".
        struct PillHovered: Decodable { var name: String; var words: [String: [Double]]; var point: [Double]; var want: String }
        var sessionPillHovered: [PillHovered] = []
        /// Rects are [x, y, width, height], y up. `help` is the open help panel, if any.
        struct LabelFrame: Decodable {
            var name: String; var item: [Double]; var pill: [Double]; var size: [Double]
            var help: [Double]?; var screen: [Double]; var want: String
        }
        var sessionPillLabelFrame: [LabelFrame] = []
        /// The real pill view, laid out: each item's words at its x, left to right.
        struct DrawnWords: Decodable { var name: String; var state: String; var closable: Bool; var want: String }
        var sessionPillDrawnWords: [DrawnWords] = []
        /// The app's data folder from its arguments, home "/Users/me". `want`: the folder.
        struct AppFolder: Decodable { var name: String; var arguments: [String]; var want: String }
        /// `cached`: the folder kept for that pid, if any. Want "<folder>, kept|not kept".
        struct FolderCache: Decodable { var name: String; var arguments: [String]; var cached: String?; var want: String }
        var claudeAppFolderCache: [FolderCache] = []
        /// The arguments this binary reads for a real pid, joined by spaces, or "none".
        struct ProcessArguments: Decodable { var name: String; var pid: Int32; var want: String }
        var processArguments: [ProcessArguments] = []
        var claudeAppFolder: [AppFolder] = []
        /// Rects are [x, y, width, height] in screen points, y up. `want`: the capsule's origin, "x,y".
        struct Dock: Decodable { var name: String; var window: [Double]; var capsule: [Double]; var screen: [Double]; var want: String }
        var pillDock: [Dock] = []
        /// Times are "yyyy-MM-dd HH:mm" in `Pause.zone`. `paused` and `saved` take a time or "until resumed";
        /// left out, not paused.
        struct Pause: Decodable {
            static let zone = "America/Toronto"
            var name: String; var now: String; var choose: VoicePause.Choice?; var paused: String?; var saved: String?
            var waiting: Int?; var locale: String?; var call: String?; var want: String
        }
        var pauseUntil: [Pause] = []
        var pauseRestored: [Pause] = []
        var pauseMenu: [Pause] = []
        /// `at` is seconds from the first step; `mic` the processes with the mic open then. Our pid is 1.
        struct Call: Decodable {
            struct Look: Decodable { var at: Double; var mic: [Mic] }
            struct Mic: Decodable { var pid: pid_t?; var bundle: String?; var name: String? }
            var name: String; var steps: [Look]; var want: String
        }
        var calls: [Call] = []
        struct SpokenLanguage: Decodable {
            var name: String; var text: String; var writtenFor: String; var want: String
            enum CodingKeys: String, CodingKey { case name, text, want, writtenFor = "written_for" }
        }
        var spokenLanguage: [SpokenLanguage] = []
        /// `want`: "french_24l int8 gpu", or "none" for a language with no pack.
        struct VoicePackCase: Decodable { var name: String; var language: String; var placement: String; var want: String }
        var voicePacks: [VoicePackCase] = []
        struct LocalPool: Decodable { var name: String; var language: String; var voices: [String]; var want: [String] }
        var localPools: [LocalPool] = []
        /// `loaded`, `loading`: languages whose pack is. `want`: "remote", or "local <pack>" with the log's reason.
        struct LineRoute: Decodable {
            var name: String; var language: String; var remote: Bool; var progress: Bool; var progressLocal: Bool
            var loaded: [String]; var loading: [String]; var onDisk: [String]?; var want: String
            enum CodingKeys: String, CodingKey {
                case name, language, remote, progress, loaded, loading, want
                case progressLocal = "progress_local", onDisk = "on_disk"
            }
        }
        var lineRoutes: [LineRoute] = []
        /// `error`: a sample error, named in `refetchError`. `want`: "refetch", or "keep: <why>".
        struct PackRefetch: Decodable {
            var name: String; var language: String; var error: String; var damaged: Bool?; var freeGB: Double
            var before: Bool; var want: String
            enum CodingKeys: String, CodingKey { case name, language, error, damaged, before, want, freeGB = "free_gb" }
        }
        var packRefetch: [PackRefetch] = []

        enum CodingKeys: String, CodingKey {
            case clean, progress, turns, parse, capped, ceiling, tables, plain, redacted, naming, grounded, speakable
            case spoken, summary, waiting, titles
            case voiceSentences = "voice_sentences"
            case headAndTail = "head_and_tail"
            case queue, pill
            case pillDock = "pill_dock"
            case sessionVoice = "session_voice"
            case sessionPillItems = "session_pill", sessionPillHit = "session_pill_hit"
            case paneStep = "pane_step", sessionTitle = "session_title", sessionFile = "session_file"
            case claudeAppURL = "claude_app_url", claudeAppPill = "claude_app_pill"
            case claudeAppRecord = "claude_app_record", claudeAppFolder = "claude_app_folder"
            case claudeAppFolderCache = "claude_app_folder_cache", processArguments = "process_arguments"
            case sessionPillHelp = "session_pill_help", sessionPillHelpFrame = "session_pill_help_frame"
            case sessionPillHelpZone = "session_pill_help_zone"
            case sessionPillHovered = "session_pill_hovered", sessionPillLabelFrame = "session_pill_label_frame"
            case sessionPillDrawnWords = "session_pill_drawn_words"
            case answers = "answers_menu"
            case pauseUntil = "pause_until"
            case pauseRestored = "pause_restored"
            case pauseMenu = "pause_menu"
            case calls
            case codexTurns = "codex_turns"
            case sessionNames = "session_names"
            case spokenLanguage = "spoken_language"
            case voicePacks = "voice_packs"
            case localPools = "local_pools"
            case lineRoutes = "line_routes"
            case packRefetch = "pack_refetch"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            clean = try c.decodeIfPresent([Clean].self, forKey: .clean) ?? []
            progress = try c.decodeIfPresent([Progress].self, forKey: .progress) ?? []
            turns = try c.decodeIfPresent([Turn].self, forKey: .turns) ?? []
            parse = try c.decodeIfPresent([Parse].self, forKey: .parse) ?? []
            capped = try c.decodeIfPresent([Clean].self, forKey: .capped) ?? []
            ceiling = try c.decodeIfPresent([Clean].self, forKey: .ceiling) ?? []
            tables = try c.decodeIfPresent([Clean].self, forKey: .tables) ?? []
            plain = try c.decodeIfPresent([Clean].self, forKey: .plain) ?? []
            headAndTail = try c.decodeIfPresent([Cut].self, forKey: .headAndTail) ?? []
            redacted = try c.decodeIfPresent([Clean].self, forKey: .redacted) ?? []
            naming = try c.decodeIfPresent([Naming].self, forKey: .naming) ?? []
            grounded = try c.decodeIfPresent([Grounding].self, forKey: .grounded) ?? []
            speakable = try c.decodeIfPresent([Clean].self, forKey: .speakable) ?? []
            voiceSentences = try c.decodeIfPresent([Clean].self, forKey: .voiceSentences) ?? []
            spoken = try c.decodeIfPresent([Clean].self, forKey: .spoken) ?? []
            summary = try c.decodeIfPresent([Summary].self, forKey: .summary) ?? []
            titles = try c.decodeIfPresent([Summary].self, forKey: .titles) ?? []
            waiting = try c.decodeIfPresent([Progress].self, forKey: .waiting) ?? []
            codexTurns = try c.decodeIfPresent([CodexTurn].self, forKey: .codexTurns) ?? []
            sessionNames = try c.decodeIfPresent([SessionName].self, forKey: .sessionNames) ?? []
            queue = try c.decodeIfPresent([Queue].self, forKey: .queue) ?? []
            pill = try c.decodeIfPresent([Pill].self, forKey: .pill) ?? []
            sessionVoice = try c.decodeIfPresent([SessionPill].self, forKey: .sessionVoice) ?? []
            sessionPillItems = try c.decodeIfPresent([PillItems].self, forKey: .sessionPillItems) ?? []
            sessionPillHit = try c.decodeIfPresent([PillHit].self, forKey: .sessionPillHit) ?? []
            paneStep = try c.decodeIfPresent([PaneStep].self, forKey: .paneStep) ?? []
            sessionTitle = try c.decodeIfPresent([SessionTitle].self, forKey: .sessionTitle) ?? []
            sessionFile = try c.decodeIfPresent([SessionFile].self, forKey: .sessionFile) ?? []
            claudeAppURL = try c.decodeIfPresent([AppURL].self, forKey: .claudeAppURL) ?? []
            claudeAppPill = try c.decodeIfPresent([AppPill].self, forKey: .claudeAppPill) ?? []
            claudeAppRecord = try c.decodeIfPresent([AppRecord].self, forKey: .claudeAppRecord) ?? []
            claudeAppFolder = try c.decodeIfPresent([AppFolder].self, forKey: .claudeAppFolder) ?? []
            sessionPillHelp = try c.decodeIfPresent([PillHelp].self, forKey: .sessionPillHelp) ?? []
            claudeAppFolderCache = try c.decodeIfPresent([FolderCache].self, forKey: .claudeAppFolderCache) ?? []
            processArguments = try c.decodeIfPresent([ProcessArguments].self, forKey: .processArguments) ?? []
            sessionPillHelpFrame = try c.decodeIfPresent([HelpFrame].self, forKey: .sessionPillHelpFrame) ?? []
            sessionPillHelpZone = try c.decodeIfPresent([HelpZone].self, forKey: .sessionPillHelpZone) ?? []
            sessionPillHovered = try c.decodeIfPresent([PillHovered].self, forKey: .sessionPillHovered) ?? []
            sessionPillLabelFrame = try c.decodeIfPresent([LabelFrame].self, forKey: .sessionPillLabelFrame) ?? []
            sessionPillDrawnWords = try c.decodeIfPresent([DrawnWords].self, forKey: .sessionPillDrawnWords) ?? []
            pillDock = try c.decodeIfPresent([Dock].self, forKey: .pillDock) ?? []
            answers = try c.decodeIfPresent([Answers].self, forKey: .answers) ?? []
            pauseUntil = try c.decodeIfPresent([Pause].self, forKey: .pauseUntil) ?? []
            pauseRestored = try c.decodeIfPresent([Pause].self, forKey: .pauseRestored) ?? []
            pauseMenu = try c.decodeIfPresent([Pause].self, forKey: .pauseMenu) ?? []
            calls = try c.decodeIfPresent([Call].self, forKey: .calls) ?? []
            spokenLanguage = try c.decodeIfPresent([SpokenLanguage].self, forKey: .spokenLanguage) ?? []
            voicePacks = try c.decodeIfPresent([VoicePackCase].self, forKey: .voicePacks) ?? []
            localPools = try c.decodeIfPresent([LocalPool].self, forKey: .localPools) ?? []
            lineRoutes = try c.decodeIfPresent([LineRoute].self, forKey: .lineRoutes) ?? []
            packRefetch = try c.decodeIfPresent([PackRefetch].self, forKey: .packRefetch) ?? []
        }
    }

    /// `pause_until`: the deadline a choice sets. `pause_restored`: what a launch starts with.
    /// `pause_menu`: the Voice rows, a line in parentheses, the shortcut's row marked "[shortcut]".
    enum PauseCase { case until, restored, menu }

    static func pause(_ item: Cases.Pause, _ kind: PauseCase) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: Cases.Pause.zone) ?? .current
        let locale = Locale(identifier: item.locale ?? "en_GB")
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm"
        guard let now = format.date(from: item.now) else { return "bad now: \(item.now)" }
        func read(_ text: String?) -> Date? {
            text.map { $0 == "until resumed" ? .distantFuture : format.date(from: $0) ?? .distantPast }
        }
        switch kind {
        case .until:
            guard let choice = item.choose else { return "a pause_until case needs choose:" }
            return VoicePause(choice, now: now, calendar: calendar).deadline.map(format.string) ?? "until resumed"
        case .restored:
            let pause = VoicePause.restored(read(item.saved), now: now)
            return pause.map { "paused " + $0.phrase(now: now, calendar: calendar, locale: locale) } ?? "not paused"
        case .menu:
            let pause = read(item.paused).flatMap { VoicePause.restored($0, now: .distantPast) }
            return VoiceMenu.rows(pause, call: item.call, waiting: item.waiting ?? 0, now: now, calendar: calendar,
                                  locale: locale)
                .map { row in
                    (row.action == nil ? "(\(row.title))" : row.title) + (row.shortcut ? " [shortcut]" : "")
                }
                .joined(separator: " | ")
        }
    }

    static func refetch(_ item: Cases.PackRefetch) -> String {
        let errors: [String: Error] = [
            "cancelled": CancellationError(),
            "offline": URLError(.notConnectedToInternet),
            "download": PocketTTSError.downloadFailed("timed out"),
            "corrupted": PocketTTSError.corruptedModel("flowlm_stepv2"),
            "not-found": PocketTTSError.modelNotFound("mimi_decoder"),
            "processing": PocketTTSError.processingFailed("aborted"),
            "constants": PocketTtsConstantsLoader.LoadError.fileNotFound("tokenizer.model"),
            "coreml-io": NSError(domain: MLModelErrorDomain, code: MLModelError.io.rawValue),
            "coreml-generic": NSError(domain: MLModelErrorDomain, code: MLModelError.generic.rawValue),
            "no-such-file": NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError),
        ]
        guard let error = errors[item.error], let pack = VoicePack.pack(for: item.language) else {
            return "unknown error or language"
        }
        let why = VoicePack.refetch(pack, failure: VoicePack.failure(of: error),
                                    damaged: item.damaged == true ? "a short file" : nil, freeGB: item.freeGB,
                                    before: item.before)
        return why.map { "keep: \($0)" } ?? "refetch"
    }

    static func route(_ item: Cases.LineRoute) -> String {
        let loaded = Set(item.loaded.compactMap(VoicePack.pack(for:)))
        guard ClaudeVoice.speaksLocally(remote: item.remote, progress: item.progress, progressLocal: item.progressLocal,
                                        ready: Speaker.ready(item.language, loaded: loaded)) else { return "remote" }
        let (pack, why) = Speaker.localPack(for: item.language, loaded: loaded,
                                            loading: Set(item.loading.compactMap(VoicePack.pack(for:))),
                                            onDisk: Set((item.onDisk ?? []).compactMap(VoicePack.pack(for:))))
        let waits = why == nil && !loaded.contains(pack) && pack != .english
        return "local \(pack.rawValue)" + (why.map { " (\($0))" } ?? "") + (waits ? " (waits for it to load)" : "")
    }

    /// The events, "2s call started (Zoom) | 9s call over (Zoom)", or "nothing".
    static func calls(_ item: Cases.Call) -> String {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var state = CallState.idle
        var said: [String] = []
        for look in item.steps {
            let users = look.mic.map { MicUser(pid: $0.pid ?? 100, bundle: $0.bundle ?? "", name: $0.name) }
            let (next, event) = state.step(users, ourPid: 1, now: start + look.at)
            state = next
            let at = String(format: "%gs ", look.at)
            switch event {
            case .started(let app)?: said.append(at + "call started (\(app))")
            case .ended(let app)?: said.append(at + "call over (\(app))")
            case nil: break
            }
        }
        return said.isEmpty ? "nothing" : said.joined(separator: " | ")
    }

    /// The queue after `steps`, in one line: "playing a:Two. 1 of 2 | waiting b:One. | held user | heard c:One.".
    /// An entry shows its session and the sentence it starts from, then "asked" and "audio" when so. A
    /// `progress` step adds "progress said" or "progress dropped", for a progress line that came then.
    static func replay(_ steps: [Cases.QueueStep], audioLimit: Int? = nil) -> String {
        let (queue, progress, problem) = play(steps, audioLimit: audioLimit)
        if let problem { return problem }
        func entry(_ entry: VoiceQueue.Entry) -> String {
            entry.session + ":" + (entry.remaining.first ?? "") + (entry.asked ? " asked" : "")
                + (entry.audio == nil ? "" : " audio") + (entry.draft ? " draft" : "")
                + (entry.replies.count > 1 ? " ×\(entry.replies.count)" : "") + (entry.opened ? " opened" : "")
        }
        var parts: [String] = []
        if let playing = queue.playing, let place = queue.place {
            parts.append("playing \(entry(playing)) \(place.position) of \(place.count)")
        }
        if !queue.waiting.isEmpty { parts.append("waiting " + queue.waiting.map(entry).joined(separator: ", ")) }
        if !queue.holds.isEmpty { parts.append("held " + queue.holds.map(\.rawValue).sorted().joined(separator: ", ")) }
        if !queue.pausedSessions.isEmpty { parts.append("paused " + queue.pausedSessions.sorted().joined(separator: ", ")) }
        if let focus = queue.focus { parts.append("focus " + focus) }
        if let step = queue.step {
            let front = [VoiceQueue.Step.Front.owed: " · raise", .none: " · no raise", .raised: ""][step.front] ?? ""
            switch step.phase {
            case .playing:
                parts.append("step \(step.session) \(step.position) of \(step.position + queue.stepsLeft.count)" + front)
            case .waitingForNext:
                parts.append("step \(step.session) over, next " + queue.stepsLeft.joined(separator: ", "))
            case .caughtUp:
                parts.append("step \(step.session) all caught up")
            }
        }
        if !queue.heard.isEmpty { parts.append("heard " + queue.heard.map(entry).joined(separator: ", ")) }
        parts += progress
        return parts.isEmpty ? "empty" : parts.joined(separator: " | ")
    }

    /// What the pill says after `steps`, as `VoicePill.summary`, or "nothing".
    static func pill(_ item: Cases.Pill) -> String {
        let (queue, _, problem) = play(item.steps)
        if let problem { return problem }
        let call: VoiceCall? = item.call.map { ["over": .over, "dismissed": .dismissed][$0] ?? .on($0) }
        let pill = VoicePill.of(queue, name: { $0 }, goToSession: item.outOfSight ?? false, call: call, key: "⌃⌥S")
        return pill?.summary ?? "nothing"
    }

    static func dock(_ item: Cases.Dock) -> String {
        func rect(_ v: [Double]) -> NSRect { v.count == 4 ? NSRect(x: v[0], y: v[1], width: v[2], height: v[3]) : .zero }
        let size = rect([0, 0] + item.capsule).size
        let origin = PillMetrics.under(rect(item.window), capsule: size, on: rect(item.screen))
        return "\(Int(origin.x)),\(Int(origin.y))"
    }

    private static func rect(_ v: [Double]) -> CGRect {
        v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : .zero
    }

    private static func shown(_ windows: [Cases.PillHit.Window], own: Int32?) -> [SpeakingFrame.Shown] {
        SessionPill.blocking(
            windows.enumerated().map { SpeakingFrame.Shown(id: $0.offset, pid: $0.element.pid, bounds: rect($0.element.bounds)) },
            own: own ?? -1, clickThrough: Set(windows.indices.filter { windows[$0].clickThrough == true }))
    }

    private static func hit(_ mouse: [Double], places: [SessionPlace], pill: Cases.PillHit.Shown?,
                            windows: [Cases.PillHit.Window], own: Int32? = nil, top: Double) -> SessionPill.Hit {
        SessionPill.hit(
            CGPoint(x: mouse.first ?? 0, y: mouse.last ?? 0), places: places,
            pill: pill.map { ($0.session, rect($0.frame)) }, windows: shown(windows, own: own), top: top)
    }

    private static func places(_ places: [Cases.PillHit.Place]) -> [SessionPlace] {
        places.map { SessionPlace(session: $0.session, host: $0.host, rect: rect($0.rect), window: rect($0.window ?? $0.rect)) }
    }

    static func pillHit(_ item: Cases.PillHit) -> String {
        hit(item.mouse, places: places(item.places), pill: item.pill, windows: item.windows, own: item.own,
            top: item.top).place?.session
            ?? "none"
    }

    static func appPill(_ item: Cases.AppPill) -> String {
        let live = Dictionary(item.live.compactMap { line -> (pid_t, String)? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let pid = pid_t(parts[0]) else { return nil }
            return (pid, String(parts[1]))
        }) { $1 }
        let found = ClaudeAppPage.places(
            item.windows.map {
                ClaudeAppPage.Window(host: 9, rect: rect($0.rect), url: $0.url, record: $0.record, pane: $0.pane.map(rect))
            },
            entries: item.files.compactMap { ClaudeVoice.idleSession(Data($0.utf8)) }, live: live)
        func line(_ place: SessionPlace) -> String { place.session + " at " + SpeakingFrame.describe(place.rect) }
        if item.stays == true {
            return SessionPill.pinned(places(item.places ?? []) + found, windows: shown(item.screen ?? [], own: item.own),
                                      top: item.top ?? 1000)
                .map(line) ?? "none"
        }
        guard let mouse = item.mouse else { return found.isEmpty ? "none" : found.map(line).joined(separator: "; ") }
        let all = places(item.places ?? []) + found
        switch SessionPill.visible(hit(mouse, places: all, pill: nil, windows: item.screen ?? [], own: item.own,
                                       top: item.top ?? 1000),
                                   among: all, windows: shown(item.screen ?? [], own: item.own), top: item.top ?? 1000) {
        case .place(let place): return line(place)
        case .none(let why): return "none: " + why
        }
    }

    static func paneStep(_ item: Cases.PaneStep) -> String {
        func rect(_ v: [Double]?) -> CGRect? {
            v.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
        }
        switch SessionPlace.step(isWindow: item.window == true, now: rect(item.now), pinned: rect(item.pinned)) {
        case .none: return "none"
        case .use(let at): return "use " + SpeakingFrame.describe(at)
        case .look(let at, let orElse) where item.looked != nil:
            let looked: SessionPlace.Looked = item.looked == "absent" ? .absent : .incomplete
            return SessionPlace.after(looked, pinned: at, now: orElse).map { "use " + SpeakingFrame.describe($0) } ?? "none"
        case .look(let at, let orElse):
            return "look at \(SpeakingFrame.describe(at)) else \(orElse.map(SpeakingFrame.describe) ?? "none")"
        }
    }

    static func sessionFile(_ item: Cases.SessionFile) -> String {
        guard let idle = ClaudeVoice.idleSession(Data(item.json.utf8)) else { return "none" }
        return "\(idle.id) \(idle.pid) \(ClaudeVoice.projectFolder(idle.cwd))" + (idle.app.map { " app " + $0 } ?? "")
    }

    /// "Answers · 1 waiting > b · just now · Two. [Play now] | --- | a · 2 min ago · One. [Play again]".
    static func answers(_ item: Cases.Answers) -> String {
        let (queue, _, problem) = play(item.steps)
        if let problem { return problem }
        let rows = AnswersMenu.rows(queue, name: { $0 }, known: { item.known?.contains($0) == true }, now: stepsNow)
            .map { row in
                (row.separated ? "--- | " : "") + row.title + " · " + row.said
                    + " [" + row.actions.map(\.title).joined(separator: ", ") + "]"
            }
        return ([AnswersMenu.title(queue)] + (rows.isEmpty ? [] : [rows.joined(separator: " | ")]))
            .joined(separator: " > ")
    }

    private static let stepsNow = Date(timeIntervalSinceReferenceDate: 0)

    private static func play(_ steps: [Cases.QueueStep], audioLimit: Int? = nil) -> (VoiceQueue, [String], String?) {
        var queue = VoiceQueue()
        if let audioLimit { queue.audioLimit = audioLimit }
        var progress: [String] = []
        for step in steps {
            switch step.op {
            case .add:
                let text = step.text ?? ""
                let reply = step.answer == true || step.draft == true
                    ? VoiceQueue.Reply(reply: text, language: "en", written: text, plain: text) : nil
                queue.add(session: step.session ?? "", text: text, at: stepsNow - (step.ago ?? 0), reply: reply,
                          draft: step.draft == true)
            case .catchUp: queue.catchUp = true
            case .catchUpOff: queue.catchUp = false
            case .fill:
                guard let id = step.id else { return (queue, progress, "a fill step needs id:") }
                queue.fill(id, text: step.text, style: nil)
            case .next: _ = queue.startNext()
            case .hold, .release:
                guard let cause = step.hold else { return (queue, progress, "a \(step.op.rawValue) step needs hold:") }
                if step.op == .hold {
                    queue.hold(cause, stoppedAt: step.at)
                } else {
                    queue.release(cause, raise: step.raise == true)
                }
            case .raised: queue.raised()
            case .nextUpdate: queue.nextStep()
            case .endSteps: queue.endSteps()
            case .finish:
                let audio = step.samples.flatMap { count in
                    queue.playing.map { Array(repeating: [Float](repeating: 0, count: count), count: $0.sentences.count) }
                }
                if let id = step.id ?? queue.playing?.id { queue.finish(id, audio: audio) }
            case .ask:
                guard let id = step.id else { return (queue, progress, "an ask step needs id:") }
                queue.ask(id, stoppedAt: step.at)
            case .skip: queue.skip()
            case .drop: queue.drop(session: step.session ?? "")
            case .progress:
                progress.append(queue.takesProgress(from: step.session ?? "") ? "progress said" : "progress dropped")
            case .pauseSession: queue.pause(session: step.session ?? "")
            case .resumeSession: queue.resume(session: step.session ?? "")
            case .focus: queue.focus(on: step.session ?? "")
            case .endFocus: queue.endFocus()
            }
            if queue.playingIsHeld { queue.takeBack(stoppedAt: step.at) }
        }
        return (queue, progress, nil)
    }

    static func test(cases path: String) -> Int32 {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("✗ cannot read \(path)")
            return 2
        }
        let cases: Cases
        do { cases = try YAMLDecoder().decode(Cases.self, from: text) } catch {
            print("✗ \(path): \(error)")
            return 2
        }
        var passed = 0
        var total = 0
        func fail(_ name: String, _ why: String) {
            total += 1
            print("  ✗ \(name)\n      \(why)")
        }
        func check(_ name: String, got: String?, want: String?) {
            total += 1
            if got == want {
                passed += 1
                print("  ✓ \(name)")
            } else {
                print("  ✗ \(name)\n      got   \(got ?? "(silent)")\n      want  \(want ?? "(silent)")")
            }
        }
        for item in cases.clean {
            check(item.name, got: ClaudeSpeakable.clean(item.input), want: item.want)
        }
        func agent(_ name: String?) -> CodingAgent { name.flatMap(CodingAgent.init(rawValue:)) ?? .claude }
        for item in cases.progress {
            let line = agent(item.agent).progress(tool: item.tool, input: item.input ?? [:])
            check(item.name, got: line?.text, want: item.want)
        }
        for item in cases.waiting {
            check(item.name, got: CodexSpeakable.waiting(tool: item.tool, input: item.input ?? [:]), want: item.want)
        }
        for item in cases.codexTurns {
            let ended = CodexSpeakable.lastTurn(lines: item.lines)
            check(item.name, got: ended?.answer, want: item.answer)
            check(item.name + " (prompt)", got: ended?.prompt, want: item.prompt)
            check(item.name + " (latest)", got: ended?.latestText, want: item.latest)
            check(item.name + " (earlier)", got: ended?.earlier?.answer, want: item.earlier)
        }
        for item in cases.turns {
            let ended = ClaudeSpeakable.lastTurn(lines: item.lines)
            check(item.name, got: ended?.answer, want: item.answer)
            check(item.name + " (recap)", got: ended?.recap, want: item.recap)
            if let earlier = item.earlier {
                check(item.name + " (earlier)", got: ended?.earlier?.answer, want: earlier)
            }
        }
        for item in cases.parse {
            let parsed = ClaudeSpeakable.parseSpoken(item.raw)
            check(item.name, got: parsed.say, want: item.say)
            check(item.name + " (tone)", got: parsed.tone, want: item.tone)
            check(item.name + " (opener)", got: parsed.opener, want: item.opener)
            check(item.name + " (task)", got: parsed.task, want: item.task)
        }
        for item in cases.sessionNames {
            let task = item.label ?? ClaudeSpeakable.taskWords(item.prompt, skipping: item.project)
            check(item.name, got: ClaudeSpeakable.sessionName(project: item.project, task: task), want: item.want)
        }
        for item in cases.capped {
            check(item.name, got: ClaudeSpeakable.capped(item.input), want: item.want)
        }
        for item in cases.queue {
            check(item.name, got: replay(item.steps, audioLimit: item.audioLimit), want: item.want)
        }
        for item in cases.answers { check(item.name, got: answers(item), want: item.want) }
        for item in cases.pill {
            check(item.name, got: pill(item), want: item.want)
        }
        for item in cases.sessionVoice {
            let (queue, _, problem) = play(item.steps)
            check(item.name, got: problem ?? item.sessions.map {
                $0 + ": " + SessionVoice.of(queue, session: $0, name: { $0 }).summary
            }.joined(separator: " | "), want: item.want)
        }
        for item in cases.sessionPillItems {
            let (queue, _, problem) = play(item.steps)
            let items = SessionPill.items(SessionVoice.of(queue, session: item.session, name: { $0 }),
                                          holdsFocus: queue.focus == item.session)
            check(item.name, got: problem ?? items.map { "\($0.summary): \($0.hover)" }.joined(separator: " | "),
                  want: item.want)
        }
        for item in cases.sessionPillHit { check(item.name, got: pillHit(item), want: item.want) }
        for item in cases.paneStep { check(item.name, got: paneStep(item), want: item.want) }
        for item in cases.sessionTitle {
            check(item.name, got: ClaudeVoice.titled(item.shown, titles: item.titles) ?? "none", want: item.want)
        }
        for item in cases.sessionFile { check(item.name, got: sessionFile(item), want: item.want) }
        for item in cases.claudeAppURL {
            check(item.name, got: ClaudeAppPage.id(url: item.url) ?? "none", want: item.want)
        }
        for item in cases.claudeAppPill { check(item.name, got: appPill(item), want: item.want) }
        for item in cases.claudeAppRecord {
            check(item.name, got: ClaudeAppPage.record(Data(item.json.utf8)) ?? "none", want: item.want)
        }
        for item in cases.sessionPillHelp {
            check(item.name, got: SessionPill.guide(closable: item.closable)
                .map { ($0.symbols + ($0.filled ? ["filled"] : [])).joined(separator: " ") + ": " + $0.text }
                .joined(separator: " | "), want: item.want)
        }
        for item in cases.sessionPillHelpFrame {
            let size = rect([0, 0] + item.size).size
            check(item.name, got: SpeakingFrame.describe(SessionPill.helpFrame(
                pill: rect(item.pill), size: size, screen: rect(item.screen))), want: item.want)
        }
        for item in cases.sessionPillHovered {
            guard item.point.count == 2 else { fail(item.name, "point needs x and y"); continue }
            let point = CGPoint(x: item.point[0], y: item.point[1])
            check(item.name, got: SessionPill.hovered(point, in: item.words.mapValues { rect($0) }) ?? "none", want: item.want)
        }
        for item in cases.sessionPillLabelFrame {
            let frame = SessionPill.labelFrame(item: rect(item.item), pill: rect(item.pill), size: rect([0, 0] + item.size).size,
                                               help: item.help.map { rect($0) }, screen: rect(item.screen))
            check(item.name, got: SpeakingFrame.describe(frame), want: item.want)
        }
        for item in cases.sessionPillDrawnWords {
            let states: [String: SessionVoice] = ["idle": .idle, "speaking": .speaking(waiting: 2), "paused": .paused(waiting: 2),
                                                  "focus": .inFocus(heldElsewhere: 3, speaking: false)]
            let model = SessionPillModel()
            model.items = SessionPill.items(states[item.state] ?? .idle)
            model.closable = item.closable
            let view = NSHostingView(rootView: SessionPillView().environmentObject(model))
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            check(item.name, got: model.words.sorted { $0.value.minX < $1.value.minX }
                .map { "\($0.key) at \(Int($0.value.minX))" }.joined(separator: " | "), want: item.want)
        }
        for item in cases.sessionPillHelpZone {
            guard item.mouse.count == 2 else { fail(item.name, "mouse needs x and y"); continue }
            let mouse = CGPoint(x: item.mouse[0], y: item.mouse[1])
            check(item.name, got: SessionPill.inHelp(mouse, pill: rect(item.pill), help: rect(item.help)) ? "open" : "closed",
                  want: item.want ? "open" : "closed")
        }
        for item in cases.claudeAppFolderCache {
            let found = ClaudeAppPage.sessionsFolder(cached: item.cached.map { URL(fileURLWithPath: $0, isDirectory: true) },
                                                     arguments: item.arguments, home: "/Users/me")
            check(item.name, got: found.folder.path + (found.keep ? ", kept" : ", not kept"), want: item.want)
        }
        for item in cases.processArguments {
            let arguments = SpeakingFrame.arguments(of: item.pid)
            check(item.name, got: arguments.isEmpty ? "none" : arguments.joined(separator: " "), want: item.want)
        }
        for item in cases.claudeAppFolder {
            check(item.name, got: ClaudeAppPage.dataFolder(arguments: item.arguments, home: "/Users/me"), want: item.want)
        }
        for item in cases.pillDock { check(item.name, got: dock(item), want: item.want) }
        for item in cases.pauseUntil { check(item.name, got: pause(item, .until), want: item.want) }
        for item in cases.pauseRestored { check(item.name, got: pause(item, .restored), want: item.want) }
        for item in cases.pauseMenu { check(item.name, got: pause(item, .menu), want: item.want) }
        for item in cases.calls { check(item.name, got: calls(item), want: item.want) }
        for item in cases.spokenLanguage {
            check(item.name, got: ClaudeSpeakable.spokenLanguage(item.text, writtenFor: item.writtenFor), want: item.want)
        }
        for item in cases.voicePacks {
            let placement = PocketTtsModelPlacement(rawValue: item.placement) ?? .gpu
            check(item.name, got: VoicePack.pack(for: item.language).map { VoicePack.describe($0, configured: placement) }
                ?? "none", want: item.want)
        }
        for item in cases.localPools {
            check(item.name, got: VoicePack.pool(item.voices, language: item.language).joined(separator: ","),
                  want: item.want.joined(separator: ","))
        }
        for item in cases.lineRoutes { check(item.name, got: route(item), want: item.want) }
        for item in cases.packRefetch { check(item.name, got: refetch(item), want: item.want) }
        for item in cases.ceiling {
            check(item.name, got: ClaudeSpeakable.ceiling(item.input), want: item.want)
        }
        for item in cases.tables {
            check(item.name, got: ClaudeSpeakable.redacted(ClaudeSpeakable.clean(ClaudeSpeakable.tableRows(item.input))),
                  want: item.want)
        }
        for item in cases.plain {
            check(item.name, got: ClaudeSpeakable.spokenRedacted(ClaudeSpeakable.plainAnswer(ClaudeSpeakable.tableRows(item.input))),
                  want: item.want)
        }
        for item in cases.headAndTail {
            check(item.name, got: ClaudeSpeakable.headAndTail(item.input, limit: item.limit), want: item.want)
        }
        for item in cases.redacted {
            check(item.name, got: ClaudeSpeakable.redacted(item.input), want: item.want)
        }
        for item in cases.naming {
            let said = ClaudeVoice.names(
                otherSpokeLast: item.otherSpokeLast, quietFor: item.quietFor, inFront: item.inFront
            )
            check(item.name, got: said ? "named" : "not named", want: item.named ? "named" : "not named")
        }
        for item in cases.summary {
            let got = agent(item.agent) == .codex
                ? CodexSpeakable.latestSummary(lines: item.lines) : ClaudeSpeakable.latestSummary(lines: item.lines)
            check(item.name, got: got, want: item.want)
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("claude-voice-titles-\(getpid())")
        let session = home.appendingPathComponent(
            "sessions/2026/11/08/rollout-2026-11-08T10-00-00-0199a3b2-7c4d-7e8f-9a0b-1c2d3e4f5a6b.jsonl"
        )
        try? FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
        for item in cases.titles {
            let codex = agent(item.agent) == .codex
            let file = codex ? home.appendingPathComponent("session_index.jsonl") : session
            try? Data((item.lines.joined(separator: "\n") + "\n").utf8).write(to: file)
            check(item.name, got: agent(item.agent).title(transcript: session), want: item.want)
            try? FileManager.default.removeItem(at: file)
        }
        let early = [#"{"type":"ai-title","aiTitle":"Early title"}"#, String(repeating: "x", count: 600 * 1024), "{}"]
        try? Data(early.joined(separator: "\n").utf8).write(to: session)
        check("a title far from the end of the file is found", got: CodingAgent.claude.title(transcript: session),
              want: "Early title")
        let index = #"{"id":"0199a3b2-7c4d-7e8f-9a0b-1c2d3e4f5a6b","thread_name":"Reverted thread"}"#
        try? Data(index.utf8).write(to: home.appendingPathComponent("session_index.jsonl"))
        let reverted = session.deletingLastPathComponent().appendingPathComponent(
            "rollout-2026-11-08T10-00-00-0199a3b2-7c4d-7e8f-9a0b-1c2d3e4f5a6b_0199a3b2-9999-7e8f-9a0b-1c2d3e4f5a6b.jsonl"
        )
        check("a reverted Codex rollout is named by its thread id", got: CodingAgent.codex.title(transcript: reverted),
              want: "Reverted thread")
        try? FileManager.default.removeItem(at: home)
        check("the reminder gets the session's task alone, without its secrets",
              got: ClaudeSpeakable.reminderInput(request: "how big is it?", latest: "Measured what the gate adds.",
                                                 task: "Vocab gate with token=abc123"),
              want: "Language: English\nTask: Vocab gate with token=<redacted>")
        check("an empty task is no Task line",
              got: ClaudeSpeakable.reminderInput(request: "go on", latest: nil, task: ""),
              want: "Language: English\nRequest: go on.")
        for item in cases.spoken {
            check(item.name, got: ClaudeSpeakable.clean(item.input), want: item.want)
        }
        for item in cases.speakable {
            check(item.name, got: ClaudeSpeakable.speakable(item.input), want: item.want)
        }
        for item in cases.voiceSentences {
            check(item.name, got: ClaudeSpeakable.voiceSentences(item.input).joined(separator: " | "), want: item.want)
        }
        for item in cases.grounded {
            let keeps = ClaudeSpeakable.grounded(item.said, in: item.source) >= ClaudeSpeakable.groundedFloor
            check(item.name, got: keeps ? "kept" : "plain", want: item.kept ? "kept" : "plain")
        }
        let count = ClaudeVoice.introductions.count
        let repeats = (0..<count).flatMap { last in (0..<50).map { (last, $0) } }
            .filter { ClaudeVoice.introductionIndex(after: $0.0, seed: $0.1) == $0.0 }
        check("introductions never repeat back to back", got: "\(repeats.count)", want: "0")
        let language = ClaudeSpeakable.language(of:)
        check("a French request is French", got: language("Est-ce que tu peux relancer les tests sur cette branche ?"),
              want: "fr")
        check("an English request is English", got: language("Can you rerun the tests on that branch?"), want: "en")
        check("a short line has no language", got: language("ok go") ?? "none", want: "none")
        check("a path is not a language", got: language("codex report came back /Users/me/training/BOUNDARY_DATA_V2.md")
              ?? "none", want: "en")
        guard let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 6))
        else { return 2 }
        check("an English date", got: ClaudeSpeakable.spokenDates("on 2026-11-06", now: now), want: "on November 6")
        check("an English date, another year", got: ClaudeSpeakable.spokenDates("2025-03-01", now: now),
              want: "March 1, 2025")
        check("a French date", got: ClaudeSpeakable.spokenDates("le 2026-11-06", now: now, language: "fr"),
              want: "le 6 novembre")
        check("a French date, another year", got: ClaudeSpeakable.spokenDates("2025-03-01", now: now, language: "fr"),
              want: "1 mars 2025")
        check("French units", got: ClaudeSpeakable.clean("en 12 s, 40 %", language: "fr"),
              want: "en 12 secondes, 40 pour cent.")
        check("a French introduction", got: ClaudeVoice.introduction("parrotflow", 2, language: "fr"),
              want: "Ici parrotflow : ")
        check("a language with no introductions uses English", got: ClaudeVoice.introduction("parrotflow", 2, language: "de"),
              want: "parrotflow here: ")
        let introduce = { ClaudeVoice.introduction($0, 0) }
        check("a titled session is introduced by its title",
              got: ClaudeVoice.lead(title: "Voice highlight", reminder: "We're fixing the glow.", introduce: introduce),
              want: "Update from Voice highlight: ")
        check("a session with no title is told by what it is about",
              got: ClaudeVoice.lead(title: nil, reminder: "We're fixing the glow.", introduce: introduce),
              want: "We're fixing the glow. ")
        check("a session with no title and no reminder yet opens with nothing",
              got: ClaudeVoice.lead(title: "", reminder: "", introduce: introduce), want: "")
        check("a capital after a period", got: ClaudeSpeakable.capped("A new term. my examples were wrong."),
              want: "A new term. My examples were wrong.")
        check("the reply and recap lose their secrets",
              got: ClaudeSpeakable.rewriteInput(request: nil, reply: "Set API_KEY=sk-abc123", recap: "Bearer xyz789"),
              want: "Language: English\n\nReply: Set API_KEY=<redacted>\n\nRecap: Bearer <redacted>")
        check("the latest summary loses its secrets",
              got: ClaudeSpeakable.reminderInput(request: "go on", latest: "I used token=abc123 there"),
              want: "Language: English\nRequest: go on.\nLatest: I used token=<redacted> there.")
        check("what the assistant wrote loses its secrets",
              got: ClaudeSpeakable.explainInput(tool: "Bash", input: [:], context: "Use password: hunter2 now"),
              want: "Language: English\nTool: Bash\nWhat the assistant just wrote: Use password: <redacted> now.")
        check("the answer's opening",
              got: ClaudeSpeakable.rewriteInput(request: nil, reply: "Fixed it.", recap: nil, opening: 2),
              want: "Language: English\n\nOpening: 2\n\nReply: Fixed it.")
        check("the opening and the lines already said",
              got: ClaudeSpeakable.explainInput(tool: "Bash", input: [:], context: nil, opening: 3,
                                                said: ["Now the tests.", "Counting proposals."]),
              want: "Language: English\nTool: Bash\nOpening: 3\nAlready said:\n- Now the tests.\n- Counting proposals.")
        let missed = [
            VoiceQueue.Reply(reply: "The tests failed on the cache.", language: "en", written: "",
                             plain: "", at: now - 3_000),
            VoiceQueue.Reply(reply: "Fixed: token=abc123 was stale.", recap: "All 40 tests pass.", language: "en",
                             written: "", plain: "", at: now - 120),
        ]
        check("a catch-up gets the time away, the request, and each reply with its age",
              got: ClaudeSpeakable.catchUpInput(project: "parrotflow", away: 3_900, request: "fix the tests",
                                                replies: missed, now: now),
              want: "Language: English\n\nProject: parrotflow\n\nAway: about an hour\n\nRequest: fix the tests."
                + "\n\nReply 1, 50 min ago:\nThe tests failed on the cache.\n\nReply 2, 2 min ago:\n"
                + "Fixed: token=<redacted> was stale.\nRecap: All 40 tests pass.")
        check("a catch-up with no pause start says no time away",
              got: ClaudeSpeakable.catchUpInput(project: "p", away: nil, request: nil, replies: [missed[0]],
                                                language: "fr", now: now),
              want: "Language: French\n\nProject: p\n\nReply 1, 50 min ago:\nThe tests failed on the cache.")
        let longReply = VoiceQueue.Reply(reply: String(repeating: "Word word. ", count: 2_000), language: "en",
                                         written: "", plain: "", at: now)
        let three = ClaudeSpeakable.catchUpInput(project: "p", away: nil, request: nil,
                                                 replies: [longReply, longReply, longReply], now: now)
        check("the replies of a catch-up share one reply's budget",
              got: "\(three.components(separatedBy: "[...]").count - 1) cut, "
                + (three.count <= ClaudeSpeakable.replyBudget + 200 ? "within" : "over \(three.count)"),
              want: "3 cut, within")
        check("time away", got: [120, 1_500, 3_000, 5_000, 10_800, 172_800].map(ClaudeSpeakable.away)
                .joined(separator: " | "),
              want: "a few minutes | about 25 minutes | about an hour | about an hour | about 3 hours | about 2 days")
        check("a prompt's numbered openings",
              got: VoicePrompt.openings(in: "- a\n  1. Now\n  3. Next\n10. Ten\n3 no").map(String.init).joined(separator: ","),
              want: "1,3,10")
        check("an opening is never the last one twice", got: VoicePrompt.opening(from: [2, 5], after: 2).map(String.init),
              want: "5")
        check("one opening is used every time", got: VoicePrompt.opening(from: [4], after: 4).map(String.init), want: "4")
        check("no openings, no opening", got: VoicePrompt.opening(from: [], after: nil).map(String.init), want: nil)
        let rewrite = VoicePrompt.instructions(at: VoicePrompt.rewrite.builtIn) ?? ""
        check("the rewrite prompt has no openings and no lead-in",
              got: VoicePrompt.openings(in: rewrite).map(String.init).joined(separator: ",")
                + (rewrite.localizedCaseInsensitiveContains("quick update") ? ", quick update" : ""),
              want: "")
        let explain = VoicePrompt.instructions(at: VoicePrompt.explain.builtIn) ?? ""
        check("the status prompt has no openings, so every line has the same shape",
              got: VoicePrompt.openings(in: explain).map(String.init).joined(separator: ","), want: "")
        check("an answer does not open with \"Quick update\"",
              got: ClaudeSpeakable.withoutQuickUpdate("Quick update: the build passes."), want: "The build passes.")
        check("an opener of \"Quick update\" alone is dropped",
              got: ClaudeSpeakable.spokenOpener(ClaudeSpeakable.withoutQuickUpdate("Quick update")), want: "")
        check("\"Quick update on\" is a sentence, not an opener",
              got: ClaudeSpeakable.withoutQuickUpdate("Quick update on the library move."),
              want: "Quick update on the library move.")
        check("a reminder keeps its first sentence; a semicolon ends it",
              got: ClaudeSpeakable.spokenReminder("we're on the pricing page; all four PRs are ready. CI passes.", language: "en"),
              want: "We're on the pricing page.")
        check("a reminder with no topic is not said", got: ClaudeSpeakable.spokenReminder("SKIP", language: "en"), want: nil)
        check("a reminder over 20 words is not said, not cut",
              got: ClaudeSpeakable.spokenReminder(String(repeating: "word ", count: 21), language: "en"), want: nil)
        check("a reminder may start with \"Skipping\"",
              got: ClaudeSpeakable.spokenReminder("Skipping the cache for the product API.", language: "en"),
              want: "Skipping the cache for the product API.")
        let cut = ClaudeSpeakable.explainInput(
            tool: "Bash", input: [:], context: "Use token=hunter2 " + String(repeating: "ok ", count: 164)
        )
        let fallback = ClaudeSpeakable.plainAnswer(
            "Done. I set `OPENROUTER_API_KEY=sk-or-v1-abcdef1234567890` in your shell."
        )
        check("a key in a reply said plain is not said", got: ClaudeSpeakable.spokenRedacted(fallback),
              want: "Done. I set OPENROUTER_API_KEY=redacted in your shell.")
        check("a password after a colon is not said", got: ClaudeSpeakable.spokenRedacted("Use password: hunter2 now."),
              want: "Use password: redacted now.")
        check("a Bearer header is said, its value is not",
              got: ClaudeSpeakable.spokenRedacted("Add a Bearer token header with Bearer abc123xyz."),
              want: "Add a Bearer token header with Bearer redacted.")
        check("a Bearer value with a sign, a colon or 8 letters is not said",
              got: ClaudeSpeakable.spokenRedacted("Bearer abc%2Fdef:ghi, Bearer x-y and Bearer abcdefghij."),
              want: "Bearer redacted, Bearer redacted and Bearer redacted.")
        check("the bearer of bad news is said as it is",
              got: ClaudeSpeakable.spokenRedacted("He was the bearer of bad news, so Bearer tokens wait."),
              want: "He was the bearer of bad news, so Bearer tokens wait.")
        check("prose about a token is said as it is",
              got: ClaudeSpeakable.spokenRedacted("The token expired, so I refreshed the skyscrapers page."),
              want: "The token expired, so I refreshed the skyscrapers page.")
        let spoken: [(String, String, String)] = [
            ("a URL loses its query", "Open https://example.com/cb?token=abc123&key=xyz now.",
             "Open https://example.com/cb now."),
            ("a short password after a colon is not said", "Set password: x9 there.", "Set password: redacted there."),
            ("an api_key after = is not said", "Use api_key=abc123def.", "Use api_key=redacted."),
            ("an exported token is not said", "Run export FOO_TOKEN=ghp_abcdefgh12345678 first.",
             "Run export FOO_TOKEN=redacted first."),
            ("a password after a space is not said", "Type password hunter2 to log in.",
             "Type password redacted to log in."),
            ("a password reset is said as it is", "Your password reset link is on its way.",
             "Your password reset link is on its way."),
            ("a secret in prose is said as it is", "The secret is to test first.", "The secret is to test first."),
            ("an accented word after a token is said", "Le token était expiré.", "Le token était expiré."),
        ]
        for (name, input, want) in spoken {
            check(name, got: ClaudeSpeakable.spokenRedacted(input), want: want)
        }
        check("a secret is redacted before the cut", got: cut.contains("unter2") ? "leaks" : "redacted",
              want: "redacted")
        let tail = FileManager.default.temporaryDirectory.appendingPathComponent("claude-voice-tail-\(getpid()).jsonl")
        let transcript = "é\n" + #"{"type":"user","message":{"role":"user","content":"go"}}"# + "\n"
            + #"{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}"# + "\n"
        try? Data(transcript.utf8).write(to: tail)
        check("a tail that starts inside a character still reads",
              got: ClaudeSpeakable.lastTurn(transcript: tail, tailBytes: transcript.utf8.count - 1)?.answer,
              want: "Done.")
        try? FileManager.default.removeItem(at: tail)
        let rollout = tail.deletingPathExtension().appendingPathExtension("rollout.jsonl")
        let rolloutLines = [
            #"{"type":"event_msg","payload":{"type":"user_message","message":"an old prompt cut by the tail"}}"#,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"rename foo"}}"#,
            #"{"type":"event_msg","payload":{"type":"agent_message","message":"Renamed it.","phase":"final_answer"}}"#,
        ]
        let rolloutText = rolloutLines.joined(separator: "\n") + "\n"
        try? Data(rolloutText.utf8).write(to: rollout)
        let codexTurn = CodingAgent.codex.lastTurn(transcript: rollout,
                                                   tailBytes: rolloutText.utf8.count - rolloutLines[0].utf8.count + 5)
        check("a Codex rollout tail reads its last turn, the cut line is skipped",
              got: [codexTurn?.prompt, codexTurn?.answer, codexTurn?.earlier == nil ? "no earlier" : "earlier"]
                .map { $0 ?? "-" }.joined(separator: " | "),
              want: "rename foo | Renamed it. | no earlier")
        try? FileManager.default.removeItem(at: rollout)
        let noticed = ClaudeSpeakable.lastTurn(lines: [
            #"{"type":"user","message":{"role":"user","content":"watch CI"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Watching."}]}}"#,
            #"{"type":"user","message":{"role":"user","content":"<task-notification>done</task-notification>"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"CI passed."}]}}"#,
        ])
        check("a notice's turn has no prompt from the person, but still knows what was asked last",
              got: [noticed?.prompt, noticed?.earlier?.prompt, noticed?.request].map { $0 ?? "-" }
                .joined(separator: " | "),
              want: "- | watch CI | watch CI")
        let twoNotices = ClaudeSpeakable.lastTurn(lines: [
            #"{"type":"user","message":{"role":"user","content":"watch CI"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Watching."}]}}"#,
            #"{"type":"user","message":{"role":"user","content":"<task-notification>one</task-notification>"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Lint passed."}]}}"#,
            #"{"type":"user","message":{"role":"user","content":"<task-notification>two</task-notification>"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Tests passed."}]}}"#,
        ])
        check("the typed prompt is found past two notices",
              got: [twoNotices?.answer, twoNotices?.request].map { $0 ?? "-" }.joined(separator: " | "),
              want: "Tests passed. | watch CI")
        check("a compressed Codex rollout is not read",
              got: ClaudeVoice.transcript(["transcript_path": "/s/rollout-1.jsonl.zst"])?.path ?? "not read", want: "not read")
        check("a plain Codex rollout is read",
              got: ClaudeVoice.transcript(["transcript_path": "/s/rollout-1.jsonl"])?.path ?? "not read",
              want: "/s/rollout-1.jsonl")
        let pane = CGRect(x: 100, y: 200, width: 800, height: 600)
        check("a pane 3 points off is the same place",
              got: SpeakingFrame.close(pane, pane.offsetBy(dx: 3, dy: -3)) ? "same" : "other", want: "same")
        check("a pane 4 points wider is another place",
              got: SpeakingFrame.close(pane, pane.insetBy(dx: -2, dy: 0)) ? "same" : "other", want: "other")
        let terminal: pid_t = 10, other: pid_t = 20, glow = 99
        let ownWindow = SpeakingFrame.Shown(id: 5, pid: terminal, bounds: CGRect(x: 50, y: 150, width: 900, height: 700))
        let glowWindow = SpeakingFrame.Shown(id: glow, pid: 1, bounds: ownWindow.bounds.insetBy(dx: -48, dy: -48))
        func stack(_ windows: [SpeakingFrame.Shown], held: Int? = nil, rect: CGRect? = pane) -> String {
            switch SpeakingFrame.stacking(rect, host: terminal, glow: glow, held: held, windows: windows) {
            case .outOfSight: "hidden"
            case .inPlace(let id): "in place \(id)"
            case .above(let id): "above \(id)"
            }
        }
        let otherApp = SpeakingFrame.Shown(id: 7, pid: other, bounds: pane.insetBy(dx: 200, dy: 200))
        check("the glow goes just above its own window", got: stack([ownWindow]), want: "above 5")
        check("the glow just above its window stays", got: stack([otherApp, glowWindow, ownWindow]), want: "in place 5")
        check("the glow goes back above its window once raised", got: stack([ownWindow, glowWindow]), want: "above 5")
        check("another app in front covers the glow, the glow stays on", got: stack([otherApp, ownWindow]), want: "above 5")
        check("another window of the same terminal in front covers it too",
              got: stack([SpeakingFrame.Shown(id: 6, pid: terminal, bounds: otherApp.bounds), ownWindow]), want: "above 5")
        check("a pane's glow goes above the smallest window around it",
              got: stack([SpeakingFrame.Shown(id: 8, pid: terminal, bounds: CGRect(x: 0, y: 0, width: 1600, height: 1000)),
                           ownWindow]), want: "above 5")
        check("of two windows the same size, the glow goes above the front one",
              got: stack([SpeakingFrame.Shown(id: 6, pid: terminal, bounds: ownWindow.bounds), ownWindow]), want: "above 6")
        let paneCover = SpeakingFrame.Shown(id: 6, pid: terminal, bounds: pane.insetBy(dx: -10, dy: -10))
        check("a smaller window of the terminal moved over the pane does not take the glow",
              got: stack([paneCover, ownWindow], held: 5), want: "above 5")
        check("a window that no longer holds the pane gives up the glow",
              got: stack([otherApp, ownWindow], held: 6), want: "above 5")
        check("between reads, the held window keeps the glow as it moves",
              got: stack([SpeakingFrame.Shown(id: 5, pid: terminal, bounds: ownWindow.bounds.offsetBy(dx: 300, dy: 0))],
                         held: 5, rect: nil), want: "above 5")
        check("between reads, the held window gone, the glow hides",
              got: stack([SpeakingFrame.Shown(id: 6, pid: terminal, bounds: ownWindow.bounds)], held: 5, rect: nil),
              want: "hidden")
        check("the glow hides when its window is off screen",
              got: stack([SpeakingFrame.Shown(id: 7, pid: other, bounds: CGRect(x: 0, y: 0, width: 40, height: 40))]),
              want: "hidden")
        check("the glow hides when another app's window holds the place",
              got: stack([SpeakingFrame.Shown(id: 7, pid: other, bounds: ownWindow.bounds)]), want: "hidden")
        let pinnedAt = Date(timeIntervalSinceReferenceDate: 0)
        let saved = SavedPin(agent: 300, host: terminal, rect: pane, at: pinnedAt)
        let window = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        /// Each rect sits in its own window, unless `window` names one.
        func restore(_ places: [CGRect]?, window: [Int]? = nil, agent: pid_t? = 300, host: pid_t = terminal,
                     after: TimeInterval = 60) -> String {
            let placed = places.map { $0.enumerated().map { (rect: $0.element, window: window?[$0.offset] ?? $0.offset) } }
            switch SavedPin.check(saved, agent: agent, host: host, places: placed, now: pinnedAt + after) {
            case .restore(let index): return "restore \(index)"
            case .drop(let why): return "drop: " + why
            }
        }
        check("a saved pin comes back on the one pane at its place",
              got: restore([window, pane.offsetBy(dx: 2, dy: 1), pane.offsetBy(dx: 0, dy: 600)]), want: "restore 1")
        check("a saved pin with nothing at its place is dropped",
              got: restore([window, pane.offsetBy(dx: 40, dy: 0)]), want: "drop: nothing at 100,200 800x600")
        check("a saved pin with two windows at its place is dropped",
              got: restore([pane, window, pane]), want: "drop: 2 windows at 100,200 800x600")
        check("a window and its own pane at the saved place are one place",
              got: restore([window, pane, pane.offsetBy(dx: 1, dy: 0)], window: [0, 1, 1]), want: "restore 1")
        check("a saved pin is dropped when the windows could not all be read",
              got: restore(nil), want: "drop: too many windows to look through")
        check("a saved pin of another agent process is dropped",
              got: restore([pane], agent: 301), want: "drop: another agent process")
        check("a saved pin with no agent pid now is dropped", got: restore([pane], agent: nil),
              want: "drop: another agent process")
        check("a saved pin in another host app is dropped", got: restore([pane], host: other),
              want: "drop: another host app")
        check("a saved pin 7 hours old comes back", got: restore([pane], after: 7 * 3600), want: "restore 0")
        check("a saved pin 9 hours old is dropped", got: restore([pane], after: 9 * 3600), want: "drop: older than 8 h")
        let stored = (0..<25).reduce(into: [String: SavedPin]()) { pins, index in
            pins["s\(index)"] = SavedPin(agent: pid_t(index == 20 ? 999 : 300), host: terminal, rect: pane,
                                         at: pinnedAt + TimeInterval(index * 60))
        }
        let kept = SavedPin.kept(stored, now: pinnedAt + 8 * 3600 + 120, running: { $0 != 999 })
        check("saved pins keep the newest 20 whose agent runs, none older than 8 hours",
              got: kept.keys.compactMap { Int($0.dropFirst()) }.sorted().map { "s\($0)" }.joined(separator: " "),
              want: (Array(4...19) + Array(21...24)).map { "s\($0)" }.joined(separator: " "))
        typealias Ancestor = SpeakingFrame.Ancestor
        let shell = Ancestor(pid: 3, arguments: ["-zsh"])
        let iterm = Ancestor(pid: 9, bundle: "com.googlecode.iterm2", regular: true)
        let tui = Ancestor(pid: 5, arguments: ["/opt/homebrew/bin/codex", "--yolo"])
        let desktop = Ancestor(pid: 7, bundle: "com.openai.codex", regular: true)
        func host(_ chain: [Ancestor]) -> String {
            switch SpeakingFrame.codexHost(chain) {
            case .app(let pid): "app \(pid)"
            case .byTitle: "title"
            case .none: "none"
            }
        }
        let server = Ancestor(pid: 4, arguments: ["codex", "app-server", "--analytics-default-enabled"])
        let daemon = Ancestor(pid: 4, arguments: ["/usr/local/bin/codex", "app-server", "--managed-daemon"])
        check("codex in the desktop app: the app", got: host([server, Ancestor(pid: 6, arguments: ["ChatGPT Helper"]), desktop]),
              want: "app 7")
        check("codex in a terminal, no daemon: the terminal", got: host([tui, shell, iterm]), want: "app 9")
        check("codex behind the daemon a first session started: by title",
              got: host([daemon, tui, shell, iterm]), want: "title")
        check("codex behind an older daemon with no flag, under a session: by title",
              got: host([server, tui, shell, iterm]), want: "title")
        check("codex behind a daemon left to launchd: by title", got: host([daemon]), want: "title")
        check("codex behind an older daemon left to launchd: by title", got: host([server]), want: "title")
        check("codex behind the daemon the desktop app started: by title", got: host([daemon, desktop]), want: "title")
        check("codex in the VS Code extension: VS Code",
              got: host([server, Ancestor(pid: 6, arguments: ["Code Helper (Plugin)"]),
                         Ancestor(pid: 8, bundle: "com.microsoft.VSCode", regular: true)]), want: "app 8")
        check("the CLI bundled in ChatGPT.app is not a host",
              got: host([Ancestor(pid: 5, bundle: "com.openai.codex.cli", regular: true, arguments: ["codex"]), shell, iterm]),
              want: "app 9")
        check("codex under tmux: no host", got: host([tui, shell, Ancestor(pid: 2, arguments: ["tmux"])]), want: "none")
        var procargs: [UInt8] = [3, 0, 0, 0]
        for field in ["/x/codex", "", "", "codex", "app-server", "--managed-daemon", "HOME=/u"] {
            procargs += Array(field.utf8) + [0]
        }
        check("process arguments stop before the environment",
              got: SpeakingFrame.arguments(procargs: procargs).joined(separator: " "),
              want: "codex app-server --managed-daemon")
        check("this process's own arguments are read",
              got: SpeakingFrame.ancestors(of: getpid()).first?.arguments.dropFirst().first ?? "-",
              want: "--claude-voice-test")
        let long = "a-rather-long-project-folder"
        let titles: [(String?, String, Bool)] = [
            ("⠋ Working · fix the glow · parrotflow", "parrotflow", true),
            ("PARROTFLOW", "parrotflow", true),
            ("codex · parrotflow-scratch", "parrotflow", false),
            ("rapid notes", "api", false),
            ("codex · a-rather-long-project...", long, true),
            ("codex · \(long)", long, false),
            ("parrotflow", "", false),
            (nil, "parrotflow", false),
        ]
        for (title, project, want) in titles {
            check("\"\(title ?? "no title")\" names \"\(project)\": \(want)",
                  got: "\(SpeakingFrame.names(title, project: project))", want: "\(want)")
        }
        let left = CGRect(x: 0, y: 0, width: 800, height: 600), right = CGRect(x: 820, y: 0, width: 800, height: 600)
        func picked(_ windows: [(title: String?, rect: CGRect?)], taken: [CGRect] = []) -> String {
            SpeakingFrame.pick(windows, project: "parrotflow", taken: taken).map { "\($0)" } ?? "none"
        }
        check("one window names the project: that one",
              got: picked([("zsh", left), ("codex · parrotflow", right)]), want: "1")
        check("two windows name the project: none", got: picked([("parrotflow", left), ("parrotflow", right)]), want: "none")
        check("no window names the project: none", got: picked([("zsh", left), ("notes", right)]), want: "none")
        check("two name it, another session holds one: the other",
              got: picked([("parrotflow", left), ("parrotflow", right)], taken: [left]), want: "1")
        check("the only one is held by another session: none",
              got: picked([("parrotflow", left), ("zsh", right)], taken: [left]), want: "none")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("claude-hooks-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = folder.appendingPathComponent("settings.json")
        let backup = folder.appendingPathComponent("settings.json.parrotflow-backup")
        let release = Hook(socket: "/s/ParrotFlow/claude.sock", app: "/ParrotFlow.app/")
        let dev = Hook(socket: "/s/ParrotFlow Dev/claude.sock", app: "/ParrotFlowDev.app/")
        func hooks(_ on: Bool, _ hook: Hook, in place: URL? = nil) -> String {
            switch reconcile(enabled: on, folders: [place ?? folder], hook: hook).first?.change {
            case .written: "written"
            case .failed: "failed"
            default: "none"
            }
        }
        func contents(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        func fileMode(_ url: URL) -> String {
            ((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]) as? NSNumber)
                .map { String($0.intValue, radix: 8) } ?? "none"
        }
        func hookCount(_ hook: Hook, in file: URL? = nil) -> String {
            "\((contents(file ?? settings).components(separatedBy: "'\(hook.socket)'").count - 1) / 2)"
        }
        func seedSettings(_ json: String) {
            try? FileManager.default.removeItem(at: settings)
            try? FileManager.default.removeItem(at: backup)
            try? ConfigMigration.create(settings, holding: Data(json.utf8), mode: 0o600)
        }
        func parsed(_ text: String) -> NSDictionary? {
            (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? NSDictionary
        }
        check("hooks on: written into a new file", got: hooks(true, release), want: "written")
        check("hooks on: one per event", got: hookCount(release), want: "4")
        check("a new settings file is 0600", got: fileMode(settings), want: "600")
        check("hooks on again: no write", got: hooks(true, release), want: "none")
        check("the other variant installs beside it", got: hooks(true, dev), want: "written")
        check("both variants hold their own hooks", got: hookCount(release) + " " + hookCount(dev), want: "4 4")
        check("hooks off: removed", got: hooks(false, dev), want: "written")
        check("the other variant's hooks stay", got: hookCount(release) + " " + hookCount(dev), want: "4 0")
        check("hooks off again: no write", got: hooks(false, dev), want: "none")
        let foreign = #"{"env":{"API_KEY":"x"},"hooks":{"Stop":[{"hooks":[{"command":"say done","type":"command"}]},"#
            + #"{"matcher":"Bash","hooks":[]},{"matcher":"Edit"}]}}"#
        seedSettings(foreign)
        _ = hooks(true, release)
        check("a 0600 settings file stays 0600 after install", got: fileMode(settings), want: "600")
        check("its backup is the first copy, 0600 too",
              got: fileMode(backup) + " " + (contents(backup) == foreign ? "first" : "other"), want: "600 first")
        _ = hooks(false, release)
        check("a 0600 settings file stays 0600 after uninstall", got: fileMode(settings), want: "600")
        check("another tool's hooks and keys stay",
              got: parsed(contents(settings)) == parsed(foreign) ? "same" : contents(settings), want: "same")
        seedSettings(#"{"hooks":{"Stop":[{"hooks":["#
            + #"{"command":"/Applications/ParrotFlowDev.app/Contents/MacOS/ParrotFlow --speak-event","type":"command"},"#
            + #"{"command":"/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --speak-event","type":"command"}]}]}}"#)
        _ = hooks(false, dev)
        check("an older dev hook goes, the older release one stays",
              got: ["ParrotFlowDev.app", "ParrotFlow.app"].filter(contents(settings).contains).joined(separator: " "),
              want: "ParrotFlow.app")
        seedSettings("{")
        check("broken JSON is left alone", got: hooks(true, release) + " " + contents(settings), want: "failed {")
        seedSettings(#"{"hooks":{"Stop":[{"hooks":[{"command":"[ -S '/s/ParrotFlow/claude.sock' ] && "#
            + #"{ echo \"pid=$PPID\"; cat; } | /usr/bin/nc -U -w 1 '/s/ParrotFlow/claude.sock' >/dev/null 2>&1; "#
            + #"exit 0 # parrotflow-speak-event","timeout":2,"type":"command"}]}]}}"#)
        check("a hook without agent= is upgraded", got: hooks(true, release), want: "written")
        check("the upgraded hooks send agent=claude, one per event",
              got: hookCount(release) + " " + "\(contents(settings).components(separatedBy: "echo agent=claude;").count - 1)",
              want: "4 4")
        check("an upgraded hook is not written again", got: hooks(true, release), want: "none")
        let codexFolder = folder.appendingPathComponent("codex")
        let codexFile = codexFolder.appendingPathComponent("hooks.json")
        let codexBackup = codexFolder.appendingPathComponent("hooks.json.parrotflow-backup")
        try? FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: true)
        let codexRelease = Hook(socket: release.socket, app: release.app, agent: .codex)
        let codexDev = Hook(socket: dev.socket, app: dev.app, agent: .codex)
        func codexHooks() -> [String: [[String: Any]]] {
            (parsed(contents(codexFile))?["hooks"] as? [String: [[String: Any]]]) ?? [:]
        }
        func shape() -> String {
            codexHooks().sorted { $0.key < $1.key }.map { event, entries in
                event + " " + entries.map { entry in
                    let command = (entry["hooks"] as? [[String: Any]])?.first?["command"] as? String ?? ""
                    return (entry["matcher"] as? String ?? "-") + (command.contains("echo agent=codex;") ? " codex" : " other")
                }.joined(separator: ", ")
            }.joined(separator: "; ")
        }
        check("codex hooks on: written into a new hooks.json", got: hooks(true, codexRelease, in: codexFolder),
              want: "written")
        check("codex hooks: four events, a matcher on tools and permissions, agent=codex", got: shape(),
              want: "PermissionRequest * codex; PreToolUse * codex; Stop - codex; UserPromptSubmit - codex")
        check("a new hooks.json is 0600", got: fileMode(codexFile), want: "600")
        check("codex hooks on again: no write", got: hooks(true, codexRelease, in: codexFolder), want: "none")
        _ = hooks(true, codexDev, in: codexFolder)
        _ = hooks(false, codexDev, in: codexFolder)
        check("the other variant's codex hooks come and go, these stay",
              got: hookCount(codexRelease, in: codexFile) + " " + hookCount(codexDev, in: codexFile), want: "4 0")
        let foreignCodex = #"{"description":"mine","hooks":{"PreToolUse":[{"matcher":"Bash","#
            + #""hooks":[{"command":"./guard.sh","type":"command"}]}]}}"#
        try? FileManager.default.removeItem(at: codexFile)
        try? FileManager.default.removeItem(at: codexBackup)
        try? ConfigMigration.create(codexFile, holding: Data(foreignCodex.utf8), mode: 0o644)
        _ = hooks(true, codexRelease, in: codexFolder)
        check("a codex hook goes after the user's own, so their trust index stays",
              got: codexHooks()["PreToolUse"]?.map { $0["matcher"] as? String ?? "-" }.joined(separator: " "),
              want: "Bash *")
        check("a 0644 hooks.json stays 0644, its backup is the first copy",
              got: fileMode(codexFile) + " " + (contents(codexBackup) == foreignCodex ? "first" : "other"),
              want: "644 first")
        _ = hooks(false, codexRelease, in: codexFolder)
        check("codex hooks off: the user's hooks.json is back, mode kept",
              got: (parsed(contents(codexFile)) == parsed(foreignCodex) ? "same " : contents(codexFile)) + fileMode(codexFile),
              want: "same 644")
        let noCodex = folder.appendingPathComponent("no-codex")
        check("no Codex folder: nothing written, no error, no folder made",
              got: hooks(true, codexRelease, in: noCodex) + " "
                + (FileManager.default.fileExists(atPath: noCodex.path) ? "made" : "absent"),
              want: "none absent")
        check("a missing Claude folder is still an error", got: hooks(true, release, in: noCodex), want: "failed")
        /// The voice is off unless written on.
        func on(_ yaml: String) -> String { yaml.contains("enabled:") ? yaml : "enabled: true\n" + yaml }
        check("no enabled: the voice is off", got: (try? YAMLDecoder().decode(Config.Voice.self, from: "agents: {claude: }"))
                .map { $0.enabled ? "on" : "off" }, want: "off")
        func voices(_ yaml: String, model: String = "") -> String {
            guard let v = try? YAMLDecoder().decode(Config.Voice.self, from: on(yaml)) else { return "unreadable" }
            return v.localVoices.joined(separator: ",") + " | " + v.remoteVoices(model: model).joined(separator: ",")
        }
        check("six local voices by default", got: voices("progress: true"),
              want: "alba,george,jane,michael,eve,paul | ")
        check("a local_voice goes first", got: voices("local_voice: eve"),
              want: "eve,alba,george,jane,michael,paul | ")
        check("an empty local_voices: local_voice for all", got: voices("local_voice: eve\nlocal_voices: []"),
              want: " | ")
        check("a Gemini model gets Gemini's voices", got: voices("progress: true", model: "google/gemini-3.8-flash-lite-tts"),
              want: "alba,george,jane,michael,eve,paul | Achird,Sulafat,Zubenelgenubi,Callirrhoe,Umbriel,Aoede")
        check("another model gets no voice name", got: voices("progress: true", model: "openai/gpt-4o-mini-tts"),
              want: "alba,george,jane,michael,eve,paul | ")
        check("written speech_voices win", got: voices("speech_voices: [alloy, nova]", model: "openai/gpt-4o-mini-tts"),
              want: "alba,george,jane,michael,eve,paul | alloy,nova")
        for (name, prompt, want) in [
            ("a typed prompt pins the focused pane", "fix the glow", "typed"),
            ("a background task's notice does not pin", "<task-notification>\n<task-id>a1</task-id>", "not typed"),
            ("another session's message does not pin", "Another Claude session sent a message:\n<agent-message from=\"x\">", "not typed"),
            ("a bare message envelope does not pin", "<cross-session-message from=\"x\">", "not typed"),
        ] {
            check(name, got: ClaudeSpeakable.typed(prompt) ? "typed" : "not typed", want: want)
        }
        func sync(_ yaml: String) -> String {
            let decoded = try? YAMLDecoder().decode(Config.Voice.self, from: on(yaml).replacingOccurrences(of: "CODEX", with: codexFolder.path))
            guard let settings = decoded,
                  let target = targets(settings, hook: release).first(where: { $0.hook.agent == .codex }) else { return "-" }
            return reconcile(enabled: target.enabled, folders: target.folders, hook: target.hook).first?.change == .written
                ? "written " + hookCount(codexRelease, in: codexFile) : "none"
        }
        try? FileManager.default.removeItem(at: codexFile)
        // An agent that is off is taken out of its default folder: here, not ~/.codex.
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"]
        setenv("CODEX_HOME", codexFolder.path, 1)
        check("codex on with voice off installs nothing", got: sync("enabled: false\nagents: {codex: CODEX}"), want: "none")
        check("codex on with voice on installs", got: sync("agents: {claude: , codex: CODEX}"), want: "written 4")
        check("removing the codex key uninstalls", got: sync("agents: {claude: }"), want: "written 0")
        if let codexHome { setenv("CODEX_HOME", codexHome, 1) } else { unsetenv("CODEX_HOME") }
        func agents(_ yaml: String) -> String {
            guard let settings = try? YAMLDecoder().decode(Config.Voice.self, from: on(yaml)) else { return "unreadable" }
            let on = targets(settings, hook: release).filter(\.enabled)
            return on.map { "\($0.hook.agent.rawValue) " + $0.folders.map(shown).joined(separator: ",") }
                .joined(separator: "; ") + (settings.unknownAgents.isEmpty ? "" : " ?" + settings.unknownAgents.joined(separator: ","))
                + (settings.refusedAgents == nil ? "" : " !")
        }
        check("no agents key: claude in ~/.claude", got: agents("enabled: true"), want: "claude ~/.claude")
        check("agents commented out: claude in ~/.claude", got: agents("agents:"), want: "claude ~/.claude")
        check("agents: {} is no agent", got: agents("agents: {}"), want: "")
        check("a folder, a list, an empty list",
              got: agents("agents: {claude: [~/a, ~/b], codex: ~/c}") + " | " + agents("agents: {claude: []}"),
              want: "claude ~/a,~/b; codex ~/c | claude ~/.claude")
        check("an unknown agent is set aside, and mini hooks nothing",
              got: agents("agents: {claude: , zork: ~/z, mini: }"), want: "claude ~/.claude ?zork")
        func spokenFor(_ yaml: String) -> String {
            guard let settings = try? YAMLDecoder().decode(Config.Voice.self, from: on(yaml)) else { return "unreadable" }
            return CodingAgent.allCases.filter { settings.folders(of: $0) != nil }.map(\.rawValue).joined(separator: ",")
                + (settings.folderless.isEmpty ? "" : " ?" + settings.folderless.joined(separator: ","))
        }
        check("mini is spoken for only with its key",
              got: spokenFor("agents: {claude: }") + " | " + spokenFor("agents: {mini: }") + " | " + spokenFor("enabled: true"),
              want: "claude | mini | claude")
        check("a folder after mini is said and set aside, and mini stays on",
              got: spokenFor("agents: {mini: ~/m}") + " | " + spokenFor("agents: {mini: [~/a]}") + " | " + spokenFor("agents: {mini: []}"),
              want: "mini ?mini | mini ?mini | mini")
        check("a value that is not a folder: the default folder, said, and the rest still loads",
              got: agents("agents: {claude: {x: 1}}\nprogress: false") + " | " + agents("agents: [claude, codex]"),
              want: "claude ~/.claude ! | claude ~/.claude !")
        var withFolder = Config()
        withFolder.voice.agents[.codex] = ["~/codex-elsewhere"]
        check("--agent codex installs into voice.agents.codex",
              got: folders(["--install-claude-hooks", "--agent", "codex"], agent: .codex, config: withFolder).first?.path,
              want: NSHomeDirectory() + "/codex-elsewhere")
        try? FileManager.default.removeItem(at: folder)
        let event = #"{"hook_event_name":"Stop","session_id":"s"}"#
        func received(_ payload: String) -> String {
            let (pid, agent, body) = ClaudeVoice.split(Data(payload.utf8))
            return [pid.map { "\($0)" } ?? "-", ClaudeVoice.speaksFor(agent)?.rawValue ?? "ignored",
                    String(bytes: body, encoding: .utf8) == event ? "event" : "broken"].joined(separator: " ")
        }
        check("an event with no agent= line is Claude's", got: received("pid=42\n" + event), want: "42 claude event")
        check("agent=claude is Claude's", got: received("pid=42\nagent=claude\n" + event), want: "42 claude event")
        check("agent=codex is Codex's", got: received("pid=42\nagent=codex\n" + event), want: "42 codex event")
        check("agent=mini is mini's", got: received("pid=42\nagent=mini\n" + event), want: "42 mini event")
        check("an unknown agent is not spoken", got: received("pid=42\nagent=zork\n" + event), want: "42 ignored event")
        check("a mini command is said like a Codex one",
              got: CodingAgent.mini.progress(tool: "Bash", input: ["command": "cd app && python -m pytest -x"])?.text,
              want: "Running the tests")
        func thread(_ json: String) -> String {
            let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
            return ClaudeVoice.isSubagent(parsed) ? "subagent" : "main"
        }
        check("a Codex event with a null agent_id is the main thread", got: thread(#"{"agent_id":null}"#), want: "main")
        check("a Codex event with an agent_id is a subagent's", got: thread(#"{"agent_id":"a1"}"#), want: "subagent")
        check("an event with no header is Claude's", got: received(event), want: "- claude event")
        check("one session id under two agents is two sessions",
              got: "\(Set([ClaudeVoice.key(.claude, "s"), ClaudeVoice.key(.codex, "s"), ClaudeVoice.key(.claude, "s")]).count)",
              want: "2")
        func marks(_ build: (inout VoiceQueue) -> Void, speaking: String? = nil) -> String {
            var queue = VoiceQueue()
            build(&queue)
            return SidebarMark.marks(queue, speaking: speaking).sorted { $0.key < $1.key }.map { key, mark in
                switch mark {
                case .speaking: return key + " speaking"
                case .waiting(let count): return key + " waiting \(count)"
                }
            }.joined(separator: ", ").nilIfEmpty ?? "none"
        }
        let done = VoiceQueue.Reply(reply: "Done.", language: "en", written: "Done.", plain: "Done.")
        check("an answer waiting with no hold marks no row",
              got: marks { $0.add(session: "a", text: "Done.", reply: done) }, want: "none")
        check("a paused session's answers mark its row",
              got: marks {
                  $0.add(session: "a", text: "Done.", reply: done)
                  $0.add(session: "a", text: "Fixed.", reply: done)
                  $0.pause(session: "a")
              }, want: "a waiting 2")
        check("a pause marks every session with answers",
              got: marks {
                  $0.add(session: "a", text: "Done.", reply: done)
                  $0.add(session: "b", text: "Fixed.", reply: done)
                  $0.hold(.user)
              }, want: "a waiting 1, b waiting 1")
        check("a dictation marks nothing", got: marks {
            $0.add(session: "a", text: "Done.", reply: done)
            $0.hold(.dictation)
        }, want: "none")
        check("a paused session's notification is not counted: it still plays",
              got: marks {
                  $0.add(session: "a", text: "Claude needs your permission.")
                  $0.pause(session: "a")
              }, want: "none")
        check("speaking wins over waiting", got: marks({
            $0.add(session: "a", text: "Done.", reply: done)
            $0.pause(session: "a")
        }, speaking: "a"), want: "a speaking")
        func rows(_ titles: [String: String], sidebar: [String]) -> String {
            let entries = [
                ClaudeVoice.IdleSession(id: "1", pid: 11, cwd: "/p", app: "local_1"),
                ClaudeVoice.IdleSession(id: "2", pid: 12, cwd: "/p", app: "local_2"),
            ]
            let window = ClaudeAppPage.Window(
                host: 9, rect: CGRect(x: 0, y: 0, width: 800, height: 600), url: nil,
                sidebar: sidebar.enumerated().map { index, title in
                    ClaudeAppPage.Row(title: title, rect: CGRect(x: 0, y: 500 - 34 * CGFloat(index), width: 380, height: 32),
                                      icons: 340)
                })
            let found = ClaudeAppPage.rows([window], entries: entries, live: [11: "claude:1", 12: "claude:2"],
                                           titles: titles)
            return found.map { "\($0.session) at \(Int($0.rect.minY))" }.joined(separator: ", ").nilIfEmpty ?? "none"
        }
        check("a sidebar row is its session's by title",
              got: rows(["local_1": "Fix the glow", "local_2": "Docs"], sidebar: ["Other", "Docs", "Fix the glow"]),
              want: "claude:2 at 466, claude:1 at 432")
        check("a title two sessions share marks neither row",
              got: rows(["local_1": "Same", "local_2": "Same"], sidebar: ["Same", "Same"]), want: "none")
        check("a session listed twice is marked on its first row",
              got: rows(["local_1": "Fix the glow"], sidebar: ["Fix the glow", "Fix the glow"]), want: "claude:1 at 500")
        let paneInsets = SpeakingFrame.insets(of: CGRect(x: 380, y: 0, width: 420, height: 572),
                                              in: CGRect(x: 0, y: 0, width: 800, height: 600))
        check("the chat pane's glow is inset from the window by the sidebar and the title bar",
              got: "\(Int(paneInsets.left)) \(Int(paneInsets.top)) \(Int(paneInsets.right)) \(Int(paneInsets.bottom))",
              want: "380 28 0 0")
        print("\n\(passed)/\(total)")
        return passed == total ? 0 : 1
    }

    static func spoken(transcript path: String, config: Config) -> Int32 {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let ended = ClaudeSpeakable.lastTurn(transcript: url) else {
            print("✗ no assistant turn in \(path)")
            return 1
        }
        var said: ClaudeVoice.Spoken?
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let reply = ClaudeVoice.prepared(turn: ended, written: nil) {
                said = await ClaudeVoice.spoken(
                    reply, settings: config.voice, config: config,
                    toned: ClaudeVoice.remote(config.voice, config) != nil,
                    opening: VoicePrompt.opening(
                        from: VoicePrompt.openings(in: VoicePrompt.rewrite.current?.text ?? ""), after: nil)
                )
            }
            done.signal()
        }
        done.wait()
        let redacted = ClaudeSpeakable.spokenRedacted
        print("recap:   \(ended.recap.map(redacted) ?? "(none)")")
        print("cleaned: \(redacted(ClaudeSpeakable.clean(ended.answer)))")
        print("spoken:  \(said.map { redacted($0.text) } ?? "(nothing)")")
        print("tone:    \(said?.tone.map(redacted) ?? "(none)")")
        return 0
    }

    /// A session's missed answers through the catch-up prompt, as the app would say them. The file:
    /// `{"project", "away": seconds, "request", "replies": [{"reply", "recap", "ago": seconds}]}`.
    static func catchUp(_ path: String, config: Config) -> Int32 {
        struct Missed: Decodable {
            struct Reply: Decodable { var reply: String; var recap: String?; var ago: Double }
            var project: String; var away: Double?; var request: String?; var replies: [Reply]
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let data = try? Data(contentsOf: url), let missed = try? JSONDecoder().decode(Missed.self, from: data)
        else {
            print("✗ \(path) is not a catch-up case")
            return 2
        }
        let now = Date()
        let replies = missed.replies.compactMap { item in
            ClaudeVoice.prepared(turn: ClaudeSpeakable.TurnEnd(answer: item.reply, recap: item.recap), written: nil,
                                 request: missed.request).map { reply -> VoiceQueue.Reply in
                var reply = reply
                reply.at = now - item.ago
                return reply
            }
        }
        var said: ClaudeVoice.Spoken?
        let started = Date()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            said = await ClaudeVoice.caughtUp(replies, project: missed.project, away: missed.away,
                                              request: missed.request, settings: config.voice, config: config,
                                              toned: false)
            done.signal()
        }
        done.wait()
        print("plain:   \(ClaudeSpeakable.spokenRedacted(replies.map(\.plain).joined(separator: " ")))")
        print(String(format: "spoken:  %@  (%.1fs)", said.map { ClaudeSpeakable.spokenRedacted($0.text) } ?? "(failed)",
                     Date().timeIntervalSince(started)))
        return said == nil ? 1 : 0
    }

    /// Each case through the reminder prompt, as the app would make it, `runs` times. A reminder fails when
    /// it is spoken for a `want: none` case, silent for another, or matches a `never` pattern, the file's or
    /// the case's. The model's own text is shown too, with its words and sentences, since the cut hides it.
    static func remind(cases path: String, runs: Int, config: Config) -> Int32 {
        struct Cases: Decodable {
            struct Case: Decodable {
                var name: String; var task: String?; var request: String; var latest: String?
                var language: String?; var never: [String]?; var want: String?
            }
            var never: [String]?
            var cases: [Case]
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8),
              let file = try? YAMLDecoder().decode(Cases.self, from: text) else {
            print("✗ \(path) is not a reminder case file")
            return 2
        }
        guard let prompt = VoicePrompt.reminder.current else {
            print("✗ \(VoicePrompt.reminder.builtIn.path) is missing")
            return 1
        }
        var rules: [String: NSRegularExpression] = [:]
        for pattern in (file.never ?? []) + file.cases.flatMap({ $0.never ?? [] }) {
            guard let rule = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
                print("✗ \(path): /\(pattern)/ is not a regular expression")
                return 2
            }
            rules[pattern] = rule
        }
        let never = (file.never ?? []).compactMap { rules[$0] }
        var failed = 0
        var total = 0
        var longest = 0
        for item in file.cases {
            for _ in 0..<max(runs, 1) {
                var raw: String?
                let done = DispatchSemaphore(value: 0)
                Task.detached {
                    raw = await ClaudeVoice.reminder(
                        prompt: prompt.text, request: item.request, latest: item.latest, title: item.task,
                        language: item.language ?? "en", settings: config.voice, config: config
                    )
                    done.signal()
                }
                done.wait()
                let model = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let said = raw.flatMap { ClaudeSpeakable.spokenReminder($0, language: item.language ?? "en") }
                let words = ClaudeSpeakable.spokenWords(model)
                let sentences = model.matches(of: #/[.!?;](?=\s|$)/#).count
                longest = max(longest, words)
                var problems: [String] = []
                if raw == nil { problems.append("the model failed") }
                if item.want == "none", let said { problems.append("spoke \"\(said)\"") }
                if item.want != "none", raw != nil, said == nil { problems.append("silent") }
                let line = said ?? ""
                let range = NSRange(line.startIndex..., in: line)
                for rule in never + (item.never ?? []).compactMap({ rules[$0] }) where rule.firstMatch(in: line, range: range) != nil {
                    problems.append("says /\(rule.pattern)/")
                }
                total += 1
                if !problems.isEmpty { failed += 1 }
                print("\(problems.isEmpty ? "✓" : "✗") \(item.name)  (model: \(words) words, \(sentences) sentences)"
                    + (problems.isEmpty ? "" : "  " + problems.joined(separator: "; ")))
                print("    model: \(model.isEmpty ? "(nothing)" : model)")
                if said != model { print("    said:  \(said ?? "(nothing)")") }
            }
        }
        print("\(total - failed)/\(total) pass; the model's longest: \(longest) words")
        return failed == 0 ? 0 : 1
    }

    /// Spoken answers and status lines on a case set, through the rewrite and explain prompts as the app
    /// calls them, each checked against its `want` and `never` patterns. See tests/claude-line-cases.yaml.
    static func lines(cases path: String, runs: Int, only: String?, config: Config) -> Int32 {
        struct Checks: Decodable {
            var never: [String]?
            /// By language: what every line must match, such as its first words.
            var must: [String: String]?
            var maxWords: Int?
            enum CodingKeys: String, CodingKey { case never, must, maxWords = "max_words" }
        }
        struct Answer: Decodable {
            var name: String; var request: String; var reply: String; var recap: String?; var ask: String?
            var want: [String]?; var never: [String]?
        }
        struct Status: Decodable {
            var name: String; var tool: String; var input: [String: String]; var context: String?; var task: String?
            var language: String?; var said: [String]?; var want: [String]?; var never: [String]?
        }
        struct Section<Case: Decodable>: Decodable { var checks: Checks?; var cases: [Case] }
        struct File: Decodable { var answers: Section<Answer>?; var statuses: Section<Status>? }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8),
              let file = try? YAMLDecoder().decode(File.self, from: text) else {
            print("✗ \(path) is not a line case file")
            return 2
        }
        let answers = only == "statuses" ? [] : file.answers?.cases ?? []
        let statuses = only == "answers" ? [] : file.statuses?.cases ?? []
        guard !answers.isEmpty || !statuses.isEmpty else {
            print("✗ \(path) has no cases to run")
            return 2
        }
        var rules: [String] = []
        for checks in [file.answers?.checks, file.statuses?.checks].compactMap({ $0 }) {
            rules += (checks.never ?? []) + (checks.must ?? [:]).values
        }
        for item in answers { rules += (item.want ?? []) + (item.never ?? []) }
        for item in statuses { rules += (item.want ?? []) + (item.never ?? []) }
        let broken = rules.filter { (try? NSRegularExpression(pattern: $0)) == nil }
        guard broken.isEmpty else {
            broken.forEach { print("✗ /\($0)/ is not a regular expression") }
            return 2
        }
        guard let rewrite = VoicePrompt.rewrite.current, let explain = VoicePrompt.explain.current else {
            print("✗ a voice prompt is missing")
            return 1
        }
        func pattern(_ text: String) -> NSRegularExpression? {
            let rule = try? NSRegularExpression(pattern: text, options: .caseInsensitive)
            if rule == nil { print("✗ /\(text)/ is not a regular expression") }
            return rule
        }
        func matches(_ rule: String, in line: String) -> Bool {
            pattern(rule)?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        /// Five words in a row from the request: the line says back what the developer said.
        func echo(_ line: String, of request: String) -> String? {
            func words(_ text: String) -> [String] {
                text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "\'" }.map(String.init)
            }
            let asked = words(request)
            guard asked.count >= 5, request.count < 400 else { return nil }
            let grams = Set((0...(asked.count - 5)).map { asked[$0..<$0 + 5].joined(separator: " ") })
            let said = words(line)
            guard said.count >= 5 else { return nil }
            return (0...(said.count - 5)).lazy.map { said[$0..<$0 + 5].joined(separator: " ") }.first(where: grams.contains)
        }
        func problems(_ line: String, language: String, checks: Checks?, want: [String]?, never: [String]?) -> [String] {
            var found: [String] = []
            if line.isEmpty { return ["silent"] }
            let words = ClaudeSpeakable.spokenWords(line)
            if let limit = checks?.maxWords, words > limit { found.append("\(words) words") }
            if let must = checks?.must?[language] ?? checks?.must?["*"], !matches(must, in: line) {
                found.append("not /\(must)/")
            }
            for rule in (checks?.never ?? []) + (never ?? []) where matches(rule, in: line) { found.append("says /\(rule)/") }
            for rule in want ?? [] where !matches(rule, in: line) { found.append("lacks /\(rule)/") }
            return found
        }
        func run<T>(_ work: @escaping () async -> T?) -> T? {
            var result: T?
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                result = await work()
                done.signal()
            }
            done.wait()
            return result
        }
        let named = config.voice.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        var failed = 0
        var total = 0
        func report(_ name: String, _ line: String, _ found: [String], words: Int) {
            total += 1
            if !found.isEmpty { failed += 1 }
            print("\(found.isEmpty ? "✓" : "✗") \(name)  (\(words) words)" + (found.isEmpty ? "" : "  " + found.joined(separator: "; ")))
            print("    " + (line.isEmpty ? "(nothing)" : line))
        }
        if only != "statuses", let section = file.answers {
            print("== answers")
            for item in section.cases {
                for _ in 0..<max(runs, 1) {
                    let turn = ClaudeSpeakable.TurnEnd(answer: item.reply, recap: item.recap, ask: item.ask, prompt: item.request)
                    guard let reply = ClaudeVoice.prepared(turn: turn, written: nil) else {
                        report(item.name, "", ["nothing to say"], words: 0)
                        continue
                    }
                    let spoken: ClaudeVoice.Spoken? = run {
                        await ClaudeVoice.spoken(
                            reply, settings: config.voice, config: config, toned: false,
                            opening: VoicePrompt.opening(from: VoicePrompt.openings(in: rewrite.text), after: nil))
                    }
                    let line = ClaudeSpeakable.spokenRedacted(spoken?.text ?? "")
                    var found = problems(line, language: reply.language, checks: section.checks, want: item.want,
                                         never: item.never)
                    if let echoed = echo(line, of: item.request) { found.append("echoes \"\(echoed)\"") }
                    if spoken?.rewritten != true { found = ["the model did not answer, so this is the reply said plain"] }
                    report(item.name, line, found, words: ClaudeSpeakable.spokenWords(line))
                }
            }
        }
        if only != "answers", let section = file.statuses {
            print("== statuses")
            for item in section.cases {
                let language = item.language ?? "en"
                var openings: Int?
                for _ in 0..<max(runs, 1) {
                    let opening = VoicePrompt.opening(from: VoicePrompt.openings(in: explain.text), after: openings)
                    openings = opening
                    let raw: String? = run {
                        try? await LLM.complete(
                            system: explain.text,
                            user: ClaudeSpeakable.explainInput(
                                tool: item.tool, input: item.input, context: item.context, task: item.task,
                                language: language, opening: opening, said: item.said ?? []),
                            json: false, maxTokens: 60, config: model)
                    }
                    let line = raw.map { ClaudeSpeakable.spokenRedacted(ClaudeSpeakable.clean(LLM.stripThinking($0), language: language)) } ?? ""
                    let found = raw == nil ? ["the model did not answer"]
                        : problems(line, language: language, checks: section.checks, want: item.want, never: item.never)
                    report(item.name, line, found, words: ClaudeSpeakable.spokenWords(line))
                }
            }
        }
        print("\(total - failed)/\(total) pass")
        return failed == 0 ? 0 : 1
    }

    /// One `PreToolUse` payload through the explain prompt, as the app would say it.
    static func explain(event json: String, context: String?, config: Config) -> Int32 {
        guard let data = json.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tool = event["tool_name"] as? String else {
            print("✗ not a hook payload")
            return 2
        }
        guard let prompt = VoicePrompt.explain.current else {
            print("✗ \(VoicePrompt.explain.builtIn.path) is missing")
            return 1
        }
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let named = config.voice.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        var said = ""
        let opening = VoicePrompt.opening(from: VoicePrompt.openings(in: prompt.text), after: nil)
        let started = Date()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let raw = try? await LLM.complete(
                system: prompt.text,
                user: ClaudeSpeakable.explainInput(tool: tool, input: input, context: context, opening: opening),
                json: false, maxTokens: 60, config: model
            )
            said = raw.map { ClaudeSpeakable.spokenRedacted(ClaudeSpeakable.clean(LLM.stripThinking($0))) } ?? ""
            done.signal()
        }
        done.wait()
        let plain = ClaudeSpeakable.progress(tool: tool, input: input)?.text
        print("plain:     \(plain.map(ClaudeSpeakable.spokenRedacted) ?? "(silent)")")
        print(String(format: "explained: %@  (%.1fs)", said.isEmpty ? "(failed)" : said, Date().timeIntervalSince(started)))
        return 0
    }

    /// `tone` replaces the whole instructions, so they can be tried as written. The local voice speaks
    /// in the text's language, or `language`, and waits for that pack to load.
    static func say(
        _ text: String, config: Config, tone: String? = nil, voice: String? = nil, output: String? = nil,
        language forced: String? = nil, cache: String? = nil
    ) -> Never {
        let text = ClaudeSpeakable.spokenRedacted(text)
        let remote = ClaudeVoice.remote(config.voice, config)
        if let output, let remote {
            save(text, to: output, remote: remote, tone: tone,
                 voice: voice ?? config.voice.remoteVoices(model: remote.model).first ?? "")
        }
        let language = forced ?? ClaudeSpeakable.spokenLanguage(text, writtenFor: "en")
        Task { @MainActor in
            let speaker = Speaker()
            speaker.localVoice = config.voice.localVoice
            speaker.localPlacement = PocketTtsModelPlacement(rawValue: config.voice.localPlacement) ?? .gpu
            speaker.speed = config.voice.speed
            speaker.cache = cache.map { URL(fileURLWithPath: $0) }
            speaker.remote = remote
            let started = Date()
            let style = (voice ?? remote.flatMap { config.voice.remoteVoices(model: $0.model).first }).map {
                Speaker.Style(voice: $0, tone: tone ?? ClaudeSpeakable.instructions(base: config.voice.speechTone, shift: nil))
            }
            print("tone:  \(style?.tone ?? "(PocketTTS has none)")")
            if let remote {
                print("voice: \(remote.name) (\(remote.model)), \(style?.voice ?? "-")")
            } else {
                guard await speaker.warm() else {
                    print("✗ the English voice did not load")
                    exit(1)
                }
                print(String(format: "English loaded in %.1fs, footprint %.0f MB",
                             Date().timeIntervalSince(started), ParserCommand.memory().footprint))
                if let pack = VoicePack.pack(for: language), pack != .english {
                    let loading = Date()
                    guard await speaker.warm(language) else {
                        print("✗ \(VoicePack.describe(pack, configured: speaker.localPlacement)) did not load")
                        exit(1)
                    }
                    print(String(format: "%@ loaded in %.1fs, footprint %.0f MB",
                                 VoicePack.describe(pack, configured: speaker.localPlacement),
                                 Date().timeIntervalSince(loading), ParserCommand.memory().footprint))
                }
            }
            let local = style == nil ? VoicePack.pool(config.voice.localVoices, language: language).first : nil
            print("language: \(language)" + (local.map { ", voice \($0)" } ?? ""))
            var samples: [Float] = []
            var firstSound: Date?
            if output != nil {
                speaker.sink = { piece in
                    if firstSound == nil { firstSound = Date() }
                    samples += piece
                }
            }
            let begun = Date()
            speaker.say(text, style: style, localVoice: local, language: language)
            await speaker.waitUntilIdle()
            let took = Date().timeIntervalSince(begun)
            if let output {
                guard speaker.unmade == 0, !samples.isEmpty else {
                    print("✗ \(speaker.unmade) sentence(s) not made, nothing saved")
                    exit(1)
                }
                let seconds = Double(samples.count) / 24_000
                do {
                    try wav(samples, rate: 24_000).write(to: URL(fileURLWithPath: output))
                } catch {
                    print("✗ \(error.localizedDescription)")
                    exit(1)
                }
                let memory = ParserCommand.memory()
                print(String(format: "saved %@: %.1fs of audio, first sound %.2fs, made in %.2fs, RTF %.2f, "
                             + "footprint %.0f MB, peak %.0f MB",
                             output, seconds, firstSound.map { $0.timeIntervalSince(begun) } ?? 0, took,
                             seconds > 0 ? took / seconds : 0, memory.footprint, memory.peak))
                if style == nil, let pack = VoicePack.pack(for: language), pack != .english {
                    speaker.release(pack, why: "the line is made")
                    print(String(format: "%@ unloaded, footprint %.0f MB", pack.rawValue,
                                 ParserCommand.memory().footprint))
                }
            } else {
                print(String(format: "done in %.1fs", Date().timeIntervalSince(started)))
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }

    /// The remote voice into a 24 kHz WAV instead of the speakers: a clip to
    /// clone a PocketTTS voice from.
    private static func save(_ text: String, to path: String, remote: ModelSpec, tone: String?, voice: String) -> Never {
        Task { @MainActor in
            var samples: [Float] = []
            do {
                let timing = try await RemoteSpeech.stream(
                    ClaudeSpeakable.speakable(text), voice: voice, tone: tone, speed: 1, config: remote
                ) { piece in
                    samples += piece
                    return true
                }
                // A WAV's sizes are 32-bit: about 12 hours of 24 kHz audio.
                guard samples.count < Int(UInt32.max / 2) - 64 else { throw CocoaError(.fileWriteFileExists) }
                try wav(samples, rate: RemoteSpeech.sampleRate).write(to: URL(fileURLWithPath: path))
                print(String(format: "saved %@: %.1fs of audio, %@ at %d Hz, first sound %.2fs",
                             path, Double(samples.count) / Double(RemoteSpeech.sampleRate),
                             timing.contentType, timing.rate, timing.firstAudio))
                exit(0)
            } catch {
                print("✗ \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func wav(_ samples: [Float], rate: Int) -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(bytes))
        for sample in samples { put(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}

extension VoiceQueue.Hold: Decodable {}
