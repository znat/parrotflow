import AppKit
import FluidAudio
import ApplicationServices

/// The coding agent a hook event comes from: Claude Code, Codex, or mini-swe-agent
/// through the plugin in `integrations/mini-swe-agent`.
enum CodingAgent: String, CaseIterable {
    case claude, codex, mini

    func progress(tool: String, input: [String: Any]) -> ClaudeSpeakable.Line? {
        switch self {
        case .claude: ClaudeSpeakable.progress(tool: tool, input: input)
        case .codex, .mini: CodexSpeakable.progress(tool: tool, input: input)
        }
    }

    /// The turn that just ended, read from this agent's own transcript format.
    func lastTurn(transcript: URL, tailBytes: Int = 512 * 1024) -> ClaudeSpeakable.TurnEnd? {
        switch self {
        case .claude: ClaudeSpeakable.lastTurn(transcript: transcript, tailBytes: tailBytes)
        case .codex: CodexSpeakable.lastTurn(transcript: transcript, tailBytes: tailBytes)
        case .mini: nil
        }
    }

    func title(transcript: URL) -> String? {
        switch self {
        case .claude: ClaudeSpeakable.title(transcript: transcript)
        case .codex: CodexSpeakable.title(rollout: transcript)
        case .mini: nil
        }
    }

    func latestSummary(transcript: URL) -> String? {
        switch self {
        case .claude: ClaudeSpeakable.latestSummary(transcript: transcript)
        case .codex: CodexSpeakable.latestSummary(transcript: transcript)
        case .mini: nil
        }
    }

    /// The file in each config folder that holds this agent's hooks.
    var hooksFile: String { self == .codex ? "hooks.json" : "settings.json" }

    /// The events the app hooks, with the matcher an event takes. Empty: no hooks to install.
    var hookEvents: [(name: String, matcher: String?)] {
        switch self {
        case .claude: [("PreToolUse", "*"), ("Stop", nil), ("Notification", nil), ("UserPromptSubmit", nil)]
        case .codex: [("UserPromptSubmit", nil), ("PreToolUse", "*"), ("PermissionRequest", "*"), ("Stop", nil)]
        case .mini: []
        }
    }

    /// The agent's own app, which shows its sessions in one window.
    var desktopApp: String? {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .codex: "com.openai.codex"
        case .mini: nil
        }
    }

    /// The agents whose hooks the app installs. mini speaks through a plugin instead.
    static var hooked: [CodingAgent] { allCases.filter { !$0.hookEvents.isEmpty } }

    /// Where the hooks go when `voice.agents` names no folder. An app opened
    /// from the Finder does not see a `CODEX_HOME` set in a shell profile.
    var defaultFolders: [String] {
        switch self {
        case .claude: ["~/.claude"]
        case .codex: [ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""]
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "~/.codex" : $0 }
        case .mini: []
        }
    }
}

/// Speaks the coding agents' progress and answers.
///
/// Claude Code runs `ParrotFlow --speak-event` from a hook. That process
/// passes the hook's JSON to this socket and exits, so the hook never waits.
/// See `ClaudeHooksCommand`.
final class ClaudeVoice {

    static var socketURL: URL { AppVariant.supportDirectory.appendingPathComponent("claude.sock") }

    /// Set by the app: the voice is held from hotkey down until this is false.
    var isRecording: () -> Bool = { false }
    /// Set by the app: recording, transcribing, pasting or offering. No window is raised meanwhile.
    var isDictating: () -> Bool = { false }
    /// Set by the app: what the pill says about the voice, or nil to take it away, and the window it
    /// docks under, in screen points, or nil to float. Sent on every change, and each second while
    /// there is something to say.
    var onVoicePill: (VoicePill?, CGRect?) -> Void = { _, _ in }
    /// Set by the app: a session's `state(of:)` may have changed.
    var onSessionVoice: () -> Void = {}

    private let speaker = Speaker()
    /// Answers, notifications and questions. Progress lines are said or dropped, never queued.
    private var queue = VoiceQueue() {
        didSet {
            pillSoon()
            if queue.step != oldValue.step { stepChanged(from: oldValue.step) }
        }
    }
    /// Your pause. Set and cleared together with the `.user` hold.
    private(set) var paused: VoicePause?
    private var pauseEnd: Timer?
    private var wakeWatch: NSObjectProtocol?
    static let pausedKey = "voice.pausedUntil"
    /// When the pause or the call began, kept across a relaunch for the catch-up's time away.
    static let pausedSinceKey = "voice.pausedSince"
    private var heldSince: Date?
    /// The sessions you paused, kept across a relaunch.
    static let pausedSessionsKey = "voice.pausedSessions"
    /// For the catch-up's time away. Not kept across a relaunch.
    private var sessionPausedAt: [String: Date] = [:]
    /// Paused before a relaunch with no saved pin: restored when the session is heard again.
    private var pausesToRestore: Set<String> = []
    private var focusSince: Date?
    /// The focused session whose window breathes.
    private var breathing: String?
    private var lastUnplaced: String?
    /// What each Claude app window shows, read with the session pills.
    private var appPages: [SessionPlace] = []
    private var breathMisses: (session: String, count: Int)?
    private var lookedForIdle = Date.distantPast
    private var readingTitles = false
    /// Per terminal: the focused title and the sessions to place, when the transcripts were last read.
    private var titlesSeen: [pid_t: (key: String, at: Date)] = [:]
    private let titleReads = DispatchQueue(label: "parrotflow.session-titles", qos: .utility)
    /// The last pause or call, as long as it lasted. Nil when its start is not known.
    private var away: TimeInterval?
    /// Drafts being written.
    private var writing: Set<Int> = []
    /// The last time a dictation was seen under way. Its paste can land a moment after it ends.
    private var dictatedAt = Date.distantPast
    private var caughtUpEnd: DispatchWorkItem?
    /// The pill's window, logged when it changes.
    private var dockedUnder: String?
    /// While `voice.pause_during_calls` is on.
    private var callWatch: CallWatch?
    private var call: VoiceCall? { didSet { pillSoon() } }
    /// The app holding the voice, for the menu.
    var callApp: String? { if case .on(let app)? = call { app } else { nil } }
    var waitingCount: Int { queue.waiting.count }
    /// For the menu bar icon: answers kept by a pause or a call.
    var heldCount: Int { queue.holds.isDisjoint(with: [.user, .call]) ? 0 : queue.waiting.count }
    /// The Speaker line saying `queue.playing`.
    private var answerLine: Int?
    /// Its sentences as they are made, when it is said from the start with no audio kept.
    private var take: [[Float]?]?
    private var dictationWatch: Timer?
    private let frame = SpeakingFrame()
    /// In the Claude app, the speaking session's sidebar row is marked, and the glow goes on its chat pane.
    private let marks = SidebarMarks()
    private var sidebarRows: [SidebarRow] = []
    /// The Claude app page whose chat pane glows now.
    private var glowingPage: SessionPlace?
    /// The panes a glow could not be placed on, tried again only once they move.
    private var missedPanes: (session: String, rects: [CGRect])?
    private var settings = Config.Voice()
    private var config = Config()
    private var listener: SocketListener?
    private var warmedVoice = ""
    /// Each hook problem is logged once, not on every reload.
    private var hookProblems: Set<String> = []
    /// Agents, events and transcripts this build skips, each logged once.
    private var skipped: Set<String> = []
    private var lastProgressAt = Date.distantPast
    private var lastKind: ClaudeSpeakable.Kind?
    /// By `key(_:_:)`, so two agents' session ids never meet.
    private var sessions: [String: Session] = [:]
    /// Pins from this launch and earlier ones. A session not by title, with a pid, keeps one here.
    private lazy var savedPins = SavedPin.load()
    /// Per session, bumped by a new prompt, so that session's answer still
    /// being rewritten is dropped. Other sessions' answers are kept.
    private var turns: [String: Int] = [:]
    /// The turn whose answer was already said from its recap, per session.
    private var recapTurns: [String: Int] = [:]
    private var voices: [String: String] = [:]
    /// The same, for the local voice's own list, per language: each pack has its own voices.
    private var localVoices: [String: [String: String]] = [:]
    private var lastSpokenSession: String?
    private var lastSpokenAt: Date?
    private var lastIntroduction: Int?
    /// The session the pill names.
    private var pillSession: String?
    /// Gone to: no "Go to session" for it until it stops speaking.
    private var pillDismissed: String?
    private var pill: VoicePill?
    private var pillQueued = false
    private var pillCheck: Timer?
    private var pillLinger: DispatchWorkItem?
    /// The opening the last answer used, across sessions: answers are heard in a row.
    private var lastAnswerOpening: Int?
    /// Bumped per progress line, so a slow explanation of an older call is dropped.
    private var progressSeq = 0
    /// Past this, the call being explained is likely over.
    private let explainLimit: TimeInterval = 5

    private struct Session {
        let agent: CodingAgent
        var project: String
        var account: String?
        var seen: Date
        /// The agent's process, from the hook's `$PPID`.
        var pid: pid_t?
        var transcript: URL?
        /// The latest request, and the reminder made from it: empty when the model had none to say,
        /// so the transcript is not asked again on every line.
        var task: String?
        var reminder: String?
        var reminding = false
        /// The last explained progress lines, oldest first, and the opening the last one used.
        var progress: [String] = []
        var opening: Int?
        var heard: Date?
        var hostPid: pid_t?
        /// The pane, or else the window, this session lives in, kept once known.
        var window: AXUIElement?
        /// Where that pane or window was, to find it again when Ghostty rebuilds it.
        var rect: CGRect?
        /// The language of the latest request that was long enough to tell.
        var language: String?
        /// Found in Claude Code's session files, no hook seen since launch.
        var idle = false
        /// A few words about the task, from the latest rewrite.
        var label: String?
        /// The transcript's title, as the Claude app's sidebar shows it, and when it was last read.
        var title: String?
        var titleRead: Date?
        /// Behind Codex's shared app server, the window is found by its title.
        var byTitle = false
        /// No single window had that title; tried again after the next prompt.
        var titleMissed = false
    }

    struct Spoken: Equatable {
        var text: String
        var tone: String?
        var language = "en"
        var task: String?
        /// False when the rewrite model was off or failed, and this is the reply said plain.
        var rewritten = false
    }

    private let progressInterval: TimeInterval = 6
    private let readingInterval: TimeInterval = 30
    private let activeWindow: TimeInterval = 600

    func apply(_ config: Config) {
        self.config = config
        let framed = settings.frame
        settings = config.voice
        speaker.speed = settings.speed
        speaker.remote = Self.remote(settings, config)
        speaker.localVoice = settings.localVoice
        speaker.localPlacement = PocketTtsModelPlacement(rawValue: settings.localPlacement) ?? .gpu
        frame.color = ContextIdentity.nsColor(config.feedback.primaryColor)
        marks.primaryColor = config.feedback.primaryColor
        if !settings.frame { frame.hide(now: true) }
        updateMarks()
        if settings.frame, !framed {
            breathing = nil
            breatheIfSilent()
        }
        speaker.onSpeakingSession = { [weak self] id in
            self?.frameSession(id)
            self?.updateMarks()
        }
        // A buffer queued before a stop, or the idle engine's silence, would end the breathing.
        speaker.onLevel = { [weak self] rms in
            guard let self, self.speaker.speakingSession != nil else { return }
            self.frame.level(rms)
            self.marks.level(rms)
        }
        speaker.onLineDone = { [weak self] line in self?.lineDone(line) }
        speaker.onSentence = { [weak self] line, sentence, samples in
            guard let self, line == self.answerLine, self.take?.indices.contains(sentence) == true else { return }
            self.take?[sentence] = samples
        }
        if settings.enabled, listener == nil {
            listener = SocketListener(path: Self.socketURL.path) { [weak self] data in
                Task { @MainActor in self?.receive(data) }
            }
            let stored = UserDefaults.standard.object(forKey: Self.pausedKey) as? Date
            if let restored = VoicePause.restored(stored, now: Date()) {
                heldSince = UserDefaults.standard.object(forKey: Self.pausedSinceKey) as? Date
                pause(restored, by: "restored")
            } else if stored != nil {
                UserDefaults.standard.removeObject(forKey: Self.pausedKey)
                UserDefaults.standard.removeObject(forKey: Self.pausedSinceKey)
            }
            restoreSessionPauses()
        } else if !settings.enabled, listener != nil {
            listener = nil
            // The saved pauses stay: turning the voice back on restores them.
            paused = nil
            pauseEnd?.invalidate()
            pauseEnd = nil
            queue = VoiceQueue()
            heldSince = nil
            sessionPausedAt = [:]
            pausesToRestore = []
            focusSince = nil
            call = nil
            answerLine = nil
            dictationWatch?.invalidate()
            dictationWatch = nil
            speaker.stop()
        }
        queue.catchUp = settings.catchUp
        watchCalls()
        warmIfNeeded()
        syncHooks()
    }

    private func watchCalls() {
        let wanted = settings.enabled && settings.pauseDuringCalls
        if wanted, callWatch == nil {
            let watch = CallWatch()
            watch.onEvent = { [weak self] event in self?.callEvent(event) }
            callWatch = watch
        } else if !wanted, let watch = callWatch {
            watch.stop()
            callWatch = nil
            if callApp != nil {
                call = nil
                release(.call)
            }
        }
    }

    /// A call holds the voice. Over, it leaves the voice paused while answers wait.
    /// Resumed during the call, it is not held again until the next call.
    private func callEvent(_ event: CallState.Event) {
        switch event {
        case .started(let app):
            Log.write("claude voice: call started (\(app)), held" + (paused == nil ? "" : ", already paused"))
            call = .on(app)
            if heldSince == nil { heldSince = Date() }
            hold(.call)
        case .ended(let app):
            guard callApp != nil else { return Log.write("claude voice: call over (\(app)), not held") }
            Log.write("claude voice: call over (\(app)), \(queue.waiting.count) waiting")
            call = nil
            if paused == nil, !queue.unheld.isEmpty {
                pause(.untilResumed, by: "call over")
                call = .over
            }
            release(.call)
        }
    }

    /// The call-over pill's Not now: the voice stays paused, the pill goes.
    func notNow() {
        guard call == .over else { return }
        call = .dismissed
        Log.write("claude voice: call over, not now, \(queue.waiting.count) waiting")
    }

    /// The hooks follow `voice.enabled` and `voice.agents`, so nobody runs `--install-claude-hooks`.
    private func syncHooks() {
        guard let current = ClaudeHooksCommand.Hook.current else { return }
        for (hook, enabled, folders) in ClaudeHooksCommand.targets(settings, hook: current) {
            let name = hook.agent.rawValue + " hooks"
            for (folder, change) in ClaudeHooksCommand.reconcile(enabled: enabled, folders: folders, hook: hook) {
                switch change {
                case .unchanged: break
                case .written:
                    let trust = enabled && hook.agent == .codex ? "; \(ClaudeHooksCommand.codexTrust)" : ""
                    Log.write("\(name): \(enabled ? "installed in" : "removed from") \(ClaudeHooksCommand.shown(folder))\(trust)")
                case .failed(let why):
                    if hookProblems.insert(why).inserted { Log.write("\(name): \(why)") }
                }
            }
        }
    }

    /// The local voice is warmed when it will speak first: no remote voice,
    /// or progress lines kept local. Only once a hook was heard, so a Mac
    /// without Claude Code hooks never loads it.
    private func warmIfNeeded() {
        let warm = settings.localPlacement + ":" + settings.localVoice
        guard settings.enabled, !sessions.isEmpty, speaker.remote == nil || settings.progressLocal,
              warmedVoice != warm else { return }
        warmedVoice = warm
        Task { @MainActor in await speaker.warm() }
    }

    /// The model `voice.speech` names, when it can speak `/audio/speech`.
    static func remote(_ settings: Config.Voice, _ config: Config) -> ModelSpec? {
        let name = settings.speech.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let spec = config.model(named: name), spec.api == .openai else { return nil }
        return spec
    }

    /// The hotkey went down: the voice stops now and picks up where it
    /// stopped once the dictation is over.
    func silence() {
        guard settings.enabled else { return }
        hold(.dictation)
        guard dictationWatch == nil else { return }
        // Called before the microphone opens, so the first look is half a second on.
        let watch = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            guard !self.isRecording() else { return }
            timer.invalidate()
            self.dictationWatch = nil
            self.release(.dictation)
        }
        // Common modes: an open menu would stall a default-mode timer until it closes.
        RunLoop.main.add(watch, forMode: .common)
        dictationWatch = watch
    }

    /// Every session waits until `resume` or the deadline. Pausing again replaces the deadline.
    func pause(_ pause: VoicePause = .untilResumed, by cause: String = "pill") {
        guard settings.enabled else { return }
        paused = pause
        if callApp == nil { call = nil }
        UserDefaults.standard.set(pause.stored, forKey: Self.pausedKey)
        if !queue.holds.contains(.user) || queue.playing != nil { hold(.user) }
        if heldSince == nil { heldSince = Date() }
        UserDefaults.standard.set(heldSince, forKey: Self.pausedSinceKey)
        armPauseEnd()
        Log.write("claude voice: paused \(pause.phrase(now: Date())) (\(cause)), \(queue.waiting.count) waiting")
    }

    /// Also lets a call's hold go: the voice plays during the call.
    func resume(by cause: String = "pill") {
        guard paused != nil || callApp != nil else { return }
        Log.write("claude voice: resumed (\(cause)), \(queue.waiting.count) waiting")
        let held = callApp != nil
        call = nil
        if held { release(.call, raise: true) }
        if paused != nil { endPause(raise: true) }
    }

    private func endPause(raise: Bool = false) {
        paused = nil
        if callApp == nil { call = nil }
        pauseEnd?.invalidate()
        pauseEnd = nil
        UserDefaults.standard.removeObject(forKey: Self.pausedKey)
        release(.user, raise: raise)
    }

    /// One timer to the deadline, and a look on wake: a timer does not count the time asleep.
    private func armPauseEnd() {
        pauseEnd?.invalidate()
        pauseEnd = nil
        guard let deadline = paused?.deadline else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in self?.checkPauseEnd() }
        RunLoop.main.add(timer, forMode: .common)
        pauseEnd = timer
        guard wakeWatch == nil else { return }
        wakeWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.checkPauseEnd() }
    }

    private func checkPauseEnd() {
        guard let deadline = paused?.deadline else { return }
        guard deadline <= Date() else { return armPauseEnd() }
        Log.write("claude voice: pause ended at \(VoicePause.time(deadline)), \(queue.waiting.count) waiting")
        endPause()
    }

    private func hold(_ cause: VoiceQueue.Hold) {
        let stopped = speaker.pause()
        let playing = queue.playing
        queue.hold(cause, stoppedAt: stopped?.line == answerLine ? stopped?.sentence : nil)
        answerLine = nil
        take = nil
        if let playing, let held = queue.waiting.first {
            Log.write("claude voice: held (\(cause.rawValue)), \(project(of: playing.session)) back in front "
                + "at sentence \(held.resume + 1) of \(held.sentences.count)")
        } else if !queue.waiting.isEmpty {
            Log.write("claude voice: held (\(cause.rawValue)), \(queue.waiting.count) waiting")
        }
    }

    /// `raise`: you resumed, so the catch-up's first session comes to the front.
    private func release(_ cause: VoiceQueue.Hold, raise: Bool = false) {
        guard queue.holds.contains(cause) else { return }
        if cause == .dictation { dictatedAt = Date() }
        queue.release(cause, raise: raise)
        if cause != .dictation, queue.holds.isDisjoint(with: [.user, .call]) {
            away = heldSince.map { Date().timeIntervalSince($0) }
            heldSince = nil
            UserDefaults.standard.removeObject(forKey: Self.pausedSinceKey)
        }
        if !queue.waiting.isEmpty {
            let still = queue.holds.map(\.rawValue).sorted().joined(separator: ", ")
            Log.write("claude voice: released (\(cause.rawValue)), \(queue.waiting.count) waiting"
                + (still.isEmpty ? "" : ", still held (\(still))"))
        }
        playNext()
    }

    /// `reply`: an agent's answer, not a notification or a question. `draft`: said once a model writes it.
    private func enqueue(
        _ text: String, session: String, progress: Bool = false, tone: String? = nil, writtenFor: String,
        reply: VoiceQueue.Reply? = nil, draft: Bool = false
    ) {
        let said = ClaudeSpeakable.spokenRedacted(text)
        let language = ClaudeSpeakable.spokenLanguage(said, writtenFor: writtenFor)
        let voice = voicing(for: session, language: language, writtenFor: writtenFor, progress: progress, tone: tone)
        queue.add(session: session, text: said, style: voice.style, localVoice: voice.local, language: language,
                  reply: reply, draft: draft)
        playNext()
    }

    /// Says the next answer when none plays and nothing holds the voice. The
    /// session's name goes on a line of its own, so it never shifts the
    /// sentence a held answer resumes from. An answer asked for from the menu has none,
    /// and a catch-up names its session itself. Drafts are written once no pause holds them.
    private func playNext() {
        let free = queue.holds.isDisjoint(with: [.user, .call])
        for entry in queue.waiting where entry.draft && (free && !queue.isHeld(entry) || entry.id == queue.due?.id) {
            write(entry)
        }
        raiseStep()
        guard let entry = queue.startNext() else { return }
        // Progress lines give way; another session's answer keeps its place.
        speaker.dropProgress()
        let intro = entry.asked ? "" : opening(for: entry.session)
        let lead = entry.opened ? "" : intro
        if entry.resume > 0 {
            Log.write("claude voice: resumed \(project(of: entry.session)) at sentence \(entry.resume + 1) "
                + "of \(entry.sentences.count)")
        }
        // Whole, so scripts/tone-play.sh can replay it.
        Log.write("claude voice: said: \((lead + entry.remaining.joined(separator: " ")).prefix(800))")
        let leadLanguage = ClaudeSpeakable.spokenLanguage(lead, writtenFor: introductionLanguage(entry.session))
        speaker.say(lead, style: entry.style, session: entry.session,
                    localVoice: leadLanguage == entry.language ? entry.localVoice
                        : localVoice(for: entry.session, language: leadLanguage),
                    language: leadLanguage)
        take = entry.audio == nil && entry.resume == 0 ? Array(repeating: nil, count: entry.sentences.count) : nil
        answerLine = speaker.say(sentences: entry.remaining, style: entry.style, session: entry.session,
                                 localVoice: entry.localVoice, language: entry.language,
                                 audio: entry.audio.map { Array($0[entry.resume...]) })
    }

    private func lineDone(_ line: Int) {
        guard line == answerLine else { return }
        answerLine = nil
        let audio = wholeTake
        take = nil
        if let finished = queue.playing { queue.finish(finished.id, audio: audio) }
        playNext()
    }

    /// Every sentence of the answer playing, once all are made.
    private var wholeTake: [[Float]]? { take?.allSatisfy { $0 != nil } == true ? take?.compactMap { $0 } : nil }

    /// The answer playing stops and goes to the heard ones; the next one waiting plays. During the
    /// steps it ends the step's update, and once that is over it is Next update.
    func skip(by cause: String = "pill") {
        guard settings.enabled else { return }
        if queue.playing == nil, queue.step?.phase == .waitingForNext { return nextUpdate(by: cause) }
        let stepping = queue.step.flatMap { $0.phase == .playing ? $0.session : nil }
        guard let session = queue.playing?.session ?? stepping else { return }
        let audio = wholeTake
        if queue.playing != nil { speaker.stop() }
        answerLine = nil
        take = nil
        queue.skip(audio: audio)
        Log.write("claude voice: skipped \(project(of: session)) (\(cause)), \(queue.waiting.count) waiting")
        playNext()
    }

    /// From a session's own pill: only that session's answer.
    func skip(session: String) {
        guard queue.playing?.session == session else { return }
        skip(by: "session pill")
    }

    /// The next session's update: its window comes to the front, then it plays.
    func nextUpdate(by cause: String = "pill") {
        guard settings.enabled, queue.nextStep() else { return }
        Log.write("claude voice: next update (\(cause))")
        playNext()
    }

    /// ✕ on the pill: the rest wait, paused.
    func stopSteps(by cause: String = "pill") {
        guard queue.step != nil else { return }
        pause(.untilResumed, by: "catch-up stopped, \(cause)")
    }

    // MARK: - One session

    /// Its answers wait; the other sessions keep talking. Its notifications and questions still play.
    func pause(session: String, by cause: String = "session pill") {
        guard settings.enabled, !queue.pausedSessions.contains(session) else { return }
        sessionPausedAt[session] = Date()
        queue.pause(session: session)
        stopHeldAnswer()
        savePausedSessions()
        Log.write("claude voice: paused \(project(of: session)) (\(cause)), \(answers(of: session)) waiting")
        playNext()
    }

    /// Its answers play where you are: one as is, two or more as one catch-up.
    func resume(session: String, by cause: String = "session pill") {
        guard settings.enabled, queue.pausedSessions.contains(session) else { return }
        away = sessionPausedAt.removeValue(forKey: session).map { Date().timeIntervalSince($0) }
        Log.write("claude voice: resumed \(project(of: session)) (\(cause)), \(answers(of: session)) waiting")
        queue.resume(session: session)
        savePausedSessions()
        playNext()
    }

    /// Only this session speaks; the others' answers wait for the end of the focus. Moves a focus held elsewhere.
    func focus(on session: String, by cause: String = "session pill") {
        guard settings.enabled, queue.focus != session else { return }
        let since = queue.focus == nil ? sessionPausedAt[session] : focusSince
        away = since.map { Date().timeIntervalSince($0) }
        if queue.focus == nil { focusSince = Date() }
        sessionPausedAt[session] = nil
        queue.focus(on: session)
        stopHeldAnswer()
        savePausedSessions()
        let held = queue.waiting.filter { $0.session != session }.reduce(0) { $0 + $1.replies.count }
        Log.write("claude voice: focus on \(project(of: session)) (\(cause)), \(held) held elsewhere")
        playNext()
    }

    /// The sessions it held catch up one at a time, as after a pause.
    func endFocus(by cause: String = "session pill") {
        guard settings.enabled, let focused = queue.focus else { return }
        away = focusSince.map { Date().timeIntervalSince($0) }
        focusSince = nil
        queue.endFocus()
        Log.write("claude voice: focus on \(project(of: focused)) ended (\(cause)), \(queue.waiting.count) waiting")
        playNext()
    }

    func state(of session: String) -> SessionVoice {
        SessionVoice.of(queue, session: session, name: project(of:))
    }

    /// Terminal sessions whose agent still runs, with a pane or window known: pinned by a prompt or by
    /// its title, restored after a relaunch, or found for the glow. Never guessed here: a kept guess
    /// changes `watching`. The Claude app's windows are read apart, by what each one shows.
    func sessionPlaces() -> [SessionPlace.Candidate] {
        guard settings.enabled else { return [] }
        findIdleSessions()
        var unplaced: [String] = []
        let found: [SessionPlace.Candidate] = sessions.keys.sorted().compactMap { id in
            guard let pid = sessions[id]?.pid, SavedPin.running(pid), let host = host(of: id),
                  let bundle = NSRunningApplication(processIdentifier: host)?.bundleIdentifier,
                  Self.terminalHosts.contains(bundle) else { return nil }
            guard let element = sessions[id]?.window ?? restorePin(id, host: host) else {
                unplaced.append(id)
                return nil
            }
            return SessionPlace.Candidate(session: id, host: host, element: element, pinned: sessions[id]?.rect,
                                          name: project(of: id))
        }
        let line = unplaced.map(project(of:)).joined(separator: ", ")
        if line != lastUnplaced {
            lastUnplaced = line
            if !line.isEmpty { Log.write("claude voice: no pane or window known yet for \(line), no session pill") }
        }
        pinByTitle(unplaced)
        retryBreath()
        return found
    }

    /// Claude Code keeps `sessions/<pid>.json` in its folder while a session runs. A session idle since
    /// launch sent no hook, so it is found there. Its `seen` stays in the past: it is not active.
    private func findIdleSessions() {
        guard Date().timeIntervalSince(lookedForIdle) >= 5, let folders = settings.folders(of: .claude) else { return }
        lookedForIdle = Date()
        let known = Set(sessions.values.compactMap(\.pid))
        for (folder, idle) in Self.sessionFiles(in: folders, skip: known) {
            let id = Self.key(.claude, idle.id)
            guard sessions[id] == nil else { continue }
            let name = folder.lastPathComponent
            var session = Session(agent: .claude, project: (idle.cwd as NSString).lastPathComponent,
                                  account: name.hasPrefix(".claude-") ? String(name.dropFirst(".claude-".count)) : nil,
                                  seen: .distantPast)
            session.pid = idle.pid
            let transcript = folder.appendingPathComponent("projects")
                .appendingPathComponent(Self.projectFolder(idle.cwd))
                .appendingPathComponent(idle.id + ".jsonl")
            // Kept even before the file exists: no hook will name it.
            session.transcript = transcript
            session.idle = true
            sessions[id] = session
            Log.write("claude voice: found \(session.project) (claude pid \(idle.pid)), idle since launch")
            if pausesToRestore.remove(id) != nil {
                queue.pause(session: id)
                Log.write("claude voice: restored the pause of \(session.project)")
            }
        }
    }

    /// The session files of running Claude Code processes, but those in `skip`. Any thread.
    static func sessionFiles(in folders: [URL], skip: Set<pid_t> = []) -> [(folder: URL, entry: IdleSession)] {
        folders.flatMap { folder in
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder.appendingPathComponent("sessions"), includingPropertiesForKeys: nil)) ?? []
            return files.compactMap { file -> (URL, IdleSession)? in
                guard file.pathExtension == "json", let pid = pid_t(file.deletingPathExtension().lastPathComponent),
                      !skip.contains(pid), SavedPin.running(pid), let data = try? Data(contentsOf: file),
                      let entry = idleSession(data), entry.pid == pid else { return nil }
                return (folder, entry)
            }
        }
    }

    /// `app`: the session's id in the Claude app's URL. `hostSessionId` when the app started it,
    /// `bridgeSessionId` for a terminal session under remote control.
    struct IdleSession: Equatable { var id: String; var pid: pid_t; var cwd: String; var app: String? }

    static func idleSession(_ data: Data) -> IdleSession? {
        guard let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              entry["kind"] as? String == "interactive",
              let id = entry["sessionId"] as? String, UUID(uuidString: id) != nil,
              let pid = (entry["pid"] as? NSNumber)?.int32Value, pid > 0,
              let cwd = (entry["cwd"] as? String)?.nilIfEmpty else { return nil }
        let app = (entry["hostSessionId"] as? String)?.nilIfEmpty ?? (entry["bridgeSessionId"] as? String)?.nilIfEmpty
        return IdleSession(id: id, pid: pid, cwd: cwd, app: app)
    }

    /// For the pills on the Claude app's windows: its processes, and each running Claude session by its
    /// agent's pid. The URL's id leads to a session file, and its pid to the session: a file can still
    /// name the id its process had before a /clear. Nil while the app does not run.
    func claudeApp() -> ClaudeAppPage.Known? {
        guard settings.enabled, let folders = settings.folders(of: .claude), let bundle = CodingAgent.claude.desktopApp
        else { return nil }
        let hosts = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map(\.processIdentifier)
        var live: [pid_t: (session: String, seen: Date)] = [:]
        for (id, session) in sessions where session.agent == .claude {
            guard let pid = session.pid, SavedPin.running(pid), (live[pid]?.seen ?? .distantPast) <= session.seen
            else { continue }
            live[pid] = (id, session.seen)
        }
        guard !hosts.isEmpty else { return nil }
        return ClaudeAppPage.Known(hosts: hosts, folders: folders, live: live.mapValues(\.session),
                                   names: Dictionary(uniqueKeysWithValues: live.values.map { ($0.session, project(of: $0.session)) }))
    }

    /// Claude Code's folder for a project's transcripts: the path with each other character as "-".
    static func projectFolder(_ cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// The session whose title the focused pane or window shows, when exactly one has it. Claude Code
    /// titles its terminal "✳ <title>", with a spinner in place of ✳ while it works.
    static func titled(_ shown: String?, titles: [String: String]) -> String? {
        func bare(_ title: String) -> String {
            String(title.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespaces)
        }
        guard let shown = shown.map(bare), !shown.isEmpty else { return nil }
        let owners = titles.filter { bare($0.value) == shown }.map(\.key)
        return owners.count == 1 ? owners[0] : nil
    }

    /// No prompt pinned these: the focused pane or window of their terminal is theirs when its title is
    /// their transcript's title. Not saved, and never a place another session holds. Transcripts are read
    /// again only when a focused title or the sessions to place change.
    private func pinByTitle(_ unplaced: [String]) {
        let hosts = Set(unplaced.compactMap { id in sessions[id]?.byTitle == false ? sessions[id]?.hostPid : nil })
        guard !readingTitles, !hosts.isEmpty, let top = NSScreen.screens.first?.frame.maxY else { return }
        let transcripts = sessions.compactMap { id, session in session.transcript.map { (id, session.agent, $0) } }
        let unplacedKey = unplaced.sorted().joined(separator: ",")
        let seen = titlesSeen
        readingTitles = true
        titleReads.async { [weak self] in
            func focused(_ host: pid_t) -> (title: String, element: AXUIElement, rect: CGRect)? {
                guard let window = SpeakingFrame.focusedWindow(host: host),
                      let title = SpeakingFrame.title(of: window) else { return nil }
                let target = SpeakingFrame.focusedPane(host: host) ?? window
                return SpeakingFrame.frame(of: target, top: top).map { (title, target, $0) }
            }
            var fresh: [pid_t: (key: String, title: String, element: AXUIElement, rect: CGRect)] = [:]
            for host in hosts {
                guard let shown = focused(host) else { continue }
                let key = shown.title + "\n" + unplacedKey
                // A transcript may not have been readable: read again after 30 s.
                if let last = seen[host], last.key == key, Date().timeIntervalSince(last.at) < 30 { continue }
                fresh[host] = (key, shown.title, shown.element, shown.rect)
            }
            var titles: [String: String] = [:]
            if !fresh.isEmpty {
                for (id, agent, url) in transcripts { titles[id] = agent.title(transcript: url) }
            }
            var settled: [pid_t: String] = [:]
            var found: [(id: String, host: pid_t, element: AXUIElement, rect: CGRect)] = []
            for (host, shown) in fresh {
                guard let id = Self.titled(shown.title, titles: titles) else {
                    settled[host] = shown.key
                    continue
                }
                // Focus may have moved while the transcripts were read: tried again next time.
                guard let again = focused(host), again.title == shown.title,
                      SpeakingFrame.close(again.rect, shown.rect) else { continue }
                settled[host] = shown.key
                found.append((id, host, shown.element, shown.rect))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.readingTitles = false
                for (host, key) in settled { self.titlesSeen[host] = (key, Date()) }
                for pin in found {
                    let held = self.sessions.values.contains { other in
                        other.hostPid == pin.host && other.pid.map(SavedPin.running) == true
                            && other.rect.map { SpeakingFrame.close($0, pin.rect) } == true
                    }
                    guard let session = self.sessions[pin.id], session.window == nil, session.hostPid == pin.host,
                          !held else { continue }
                    self.sessions[pin.id]?.window = pin.element
                    self.sessions[pin.id]?.rect = pin.rect
                    let app = NSRunningApplication(processIdentifier: pin.host)?.localizedName ?? "?"
                    Log.write("claude voice: pinned \(session.project) to \(app) at \(SpeakingFrame.describe(pin.rect)) by its title")
                    if self.breathMisses?.session == pin.id {
                        self.breathMisses = nil
                        self.breatheIfSilent()
                    }
                }
            }
        }
    }

    var focusedSession: String? { queue.focus }

    /// Each second, from the session pills' reads. A session with a pill and a saved pause gets its
    /// pause back now, not at its next hook: the app may keep its process stopped.
    func placed(_ places: [SessionPlace], rows: [SidebarRow]) {
        appPages = places.filter(\.always)
        let found = Set(rows.map(\.session))
        if found != Set(sidebarRows.map(\.session)) {
            let named = found.map(project(of:)).sorted().joined(separator: ", ")
            Log.write("claude voice: Claude sidebar rows for " + (named.isEmpty ? "no session" : named))
        }
        // The silent focused session breathes on its window only while it has no row.
        let tracked = speaker.speakingSession ?? queue.focus
        let changed = tracked.map { found.contains($0) != sidebarRows.contains { $0.session == tracked } } ?? false
        sidebarRows = rows
        // A row that shows or goes changes where the voice is marked: the row or the window's glow.
        if changed {
            frameSession(speaker.speakingSession)
        } else if let speaking = speaker.speakingSession, sidebarRows.contains(where: { $0.session == speaking }) {
            followPane(of: speaking)
        }
        updateMarks()
        for id in places.map(\.session) where pausesToRestore.remove(id) != nil {
            queue.pause(session: id)
            Log.write("claude voice: restored the pause of \(project(of: id)), its pill is shown")
        }
    }

    private func answers(of session: String) -> Int {
        queue.waiting.filter { $0.session == session }.reduce(0) { $0 + $1.replies.count }
    }

    /// A session hold that now keeps the answer playing stops it at its sentence, as `hold` does.
    private func stopHeldAnswer() {
        guard queue.playingIsHeld else { return }
        let stopped = speaker.pause()
        queue.takeBack(stoppedAt: stopped?.line == answerLine ? stopped?.sentence : nil)
        answerLine = nil
        take = nil
    }

    private func savePausedSessions() {
        let paused = queue.pausedSessions.union(pausesToRestore).sorted()
        if paused.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.pausedSessionsKey)
        } else {
            UserDefaults.standard.set(paused, forKey: Self.pausedSessionsKey)
        }
    }

    /// A session with a saved pin whose agent still runs is known now. The others, as many as pins are kept,
    /// wait for their next hook event.
    private func restoreSessionPauses() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.pausedSessionsKey) ?? []
        guard !stored.isEmpty else { return }
        let known = stored.filter { savedPins[$0] != nil || sessions[$0] != nil }
        known.forEach { queue.pause(session: $0) }
        pausesToRestore = Set(stored.filter { !known.contains($0) }.prefix(SavedPin.limit))
        savePausedSessions()
        Log.write("claude voice: restored the pause of \(known.count) session(s)"
            + (pausesToRestore.isEmpty ? "" : ", \(pausesToRestore.count) restored when heard again"))
    }

    /// Owed after Resume or Next update. Waits a second past any dictation: its paste goes to the front app.
    private func raiseStep() {
        // After a focus ends, the focused session's answer plays out first.
        guard let step = queue.step, step.front == .owed, step.phase == .playing, queue.holds.isEmpty,
              queue.playing == nil else { return }
        if isDictating() { dictatedAt = Date() }
        guard Date().timeIntervalSince(dictatedAt) >= 1 else { return }
        queue.raised()
        findByTitle(step.session, prompted: false)
        goTo(step.session)
    }

    private func stepChanged(from old: VoiceQueue.Step?) {
        guard let step = queue.step else {
            caughtUpEnd?.cancel()
            caughtUpEnd = nil
            if let old, old.phase != .caughtUp { Log.write("claude voice: catch-up stopped, \(queue.waiting.count) waiting") }
            return
        }
        let name = project(of: step.session)
        switch step.phase {
        case .playing where old?.position != step.position || old?.session != step.session:
            let total = step.position + queue.stepsLeft.count
            Log.write("claude voice: update \(step.position) of \(total), \(name)"
                + (step.front == .none ? ", its window not raised: nobody resumed" : ""))
        case .waitingForNext where old?.phase != .waitingForNext:
            let left = queue.stepsLeft
            Log.write("claude voice: \(name) is over, waiting for Next update: "
                + left.map(project(of:)).joined(separator: ", "))
        case .caughtUp where old?.phase != .caughtUp:
            Log.write("claude voice: all caught up, staying on \(name)")
            let work = DispatchWorkItem { [weak self] in
                self?.caughtUpEnd = nil
                self?.queue.endSteps()
            }
            caughtUpEnd = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
        default:
            break
        }
    }

    /// The menu's Play again and Play now: says `id` at once, then what was playing goes on.
    func play(_ id: Int) {
        guard settings.enabled, let entry = queue.entry(id) else { return }
        let heard = queue.heard.contains { $0.id == id }
        let stopped = speaker.pause()
        queue.ask(id, stoppedAt: stopped?.line == answerLine ? stopped?.sentence : nil)
        answerLine = nil
        take = nil
        Log.write("claude voice: " + (heard ? "replay \(project(of: entry.session)) "
            + (entry.audio == nil ? "(made again)" : "(cached)") : "play now \(project(of: entry.session))"))
        playNext()
    }

    /// Go to session only where a window is known.
    func answersMenu(now: Date = Date()) -> (title: String, rows: [AnswersMenu.Row]) {
        (AnswersMenu.title(queue),
         AnswersMenu.rows(queue, name: { self.pillName($0) ?? self.project(of: $0) },
                          known: { self.host(of: $0) != nil }, now: now))
    }

    private func project(of session: String) -> String {
        sessions[session]?.project ?? session
    }

    // MARK: - Events

    /// Hooks send `pid=<the agent's pid>` and `agent=<name>` lines, then the
    /// event. Hooks from older builds send no `agent=` line: that is Claude Code.
    static func split(_ data: Data) -> (pid: pid_t?, agent: String, body: Data) {
        var pid: pid_t?
        var agent = CodingAgent.claude.rawValue
        var rest = data
        let pidField = Data("pid=".utf8), agentField = Data("agent=".utf8)
        while rest.starts(with: pidField) || rest.starts(with: agentField), let newline = rest.firstIndex(of: 10) {
            let line = String(bytes: rest[rest.startIndex..<newline], encoding: .utf8) ?? ""
            if rest.starts(with: pidField) {
                pid = pid_t(line.dropFirst(pidField.count))
            } else {
                agent = String(line.dropFirst(agentField.count))
            }
            rest = rest[rest.index(after: newline)...]
        }
        return (pid, agent, Data(rest))
    }

    /// The agent whose events this build speaks. Another agent's events and
    /// transcripts differ, so the Claude rules would say wrong lines.
    static func speaksFor(_ name: String) -> CodingAgent? {
        CodingAgent(rawValue: name)
    }

    static func key(_ agent: CodingAgent, _ session: String) -> String {
        agent.rawValue + ":" + session
    }

    private func receive(_ data: Data) {
        let (pid, named, body) = Self.split(data)
        guard settings.enabled,
              let event = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let name = event["hook_event_name"] as? String else { return }
        guard let agent = Self.speaksFor(named) else {
            return skip("agent " + named, "events from agent \"\(named.prefix(40))\" are not spoken by this build")
        }
        // mini has no hooks to take out, so its events still come when its key is gone.
        guard settings.folders(of: agent) != nil else {
            return skip("agent off " + named, "\(named) events are not spoken: voice.agents has no \(named) key")
        }
        if agent == .codex, Self.isSubagent(event) {
            return skip("codex subagent", "Codex subagent events are not spoken")
        }
        let id = Self.key(agent, event["session_id"] as? String ?? "")
        note(session: id, agent: agent, event: event, pid: pid)
        if pausesToRestore.remove(id) != nil {
            queue.pause(session: id)
            Log.write("claude voice: restored the pause of \(project(of: id))")
        }
        warmIfNeeded()
        let transcript = Self.transcript(event)

        switch name {
        case "UserPromptSubmit":
            let prompt = event["prompt"] as? String ?? ""
            // Not typed: the focused pane may be another session's.
            if ClaudeSpeakable.typed(prompt) {
                findByTitle(id, prompted: true)
                pinWindow(id)
                if let language = ClaudeSpeakable.language(of: prompt) {
                    sessions[id]?.language = language
                    if speaker.remote == nil || settings.progressLocal { speaker.prepare(language, download: false) }
                }
                if !prompt.isEmpty {
                    sessions[id]?.task = prompt
                    Task.detached {
                        let latest = transcript.flatMap { agent.latestSummary(transcript: $0) }
                        let title = transcript.flatMap { agent.title(transcript: $0) }
                        await MainActor.run { [weak self] in self?.remind(id, request: prompt, latest: latest, title: title) }
                    }
                }
            }
            turns[id, default: 0] += 1
            if speaker.speakingSession == id { Log.write("claude voice: stopped by a new prompt") }
            let dropped = queue.drop(session: id)
            if dropped > 0 { Log.write("claude voice: a new prompt dropped \(dropped) of \(project(of: id))'s lines") }
            if call == .over, queue.unheld.isEmpty { resume(by: "call over, nothing left") }
            speaker.stop(session: id)
            playNext()
        case "PreToolUse":
            let tool = event["tool_name"] as? String ?? ""
            let input = event["tool_input"] as? [String: Any] ?? [:]
            // The desktop app's recap comes before the closing message is
            // written, so saying it here is seconds ahead of `Stop`.
            if tool.hasSuffix("wrap_up"), let recap = (input["recap"] as? String), !recap.isEmpty {
                recapTurns[id] = turns[id, default: 0]
                let ended = ClaudeSpeakable.TurnEnd(answer: "", recap: recap, ask: input["ask"] as? String)
                answer(ended, written: nil, session: id, settle: 0)
                return
            }
            guard settings.progress, let line = agent.progress(tool: tool, input: input) else { return }
            progress(line, session: id, tool: tool, input: input, transcript: transcript)
        case "Notification":
            guard let message = event["message"] as? String,
                  let said = ClaudeSpeakable.notification(message) else { return }
            enqueue(said, session: id, writtenFor: "en")
        case "PermissionRequest":
            let said = CodexSpeakable.waiting(tool: event["tool_name"] as? String ?? "",
                                              input: event["tool_input"] as? [String: Any] ?? [:])
            enqueue(said, session: id, writtenFor: "en")
        case "Stop":
            guard event["stop_hook_active"] as? Bool != true else { return }
            if recapTurns[id] == turns[id, default: 0] {
                recapTurns[id] = nil
                return
            }
            answer(nil, transcript: transcript, written: event["last_assistant_message"] as? String,
                   session: id, settle: 0.4)
        default:
            skip(agent.rawValue + " " + name, "\(agent.rawValue) event \(name.prefix(40)) is not spoken")
        }
    }

    /// A Codex subagent's thread would speak as a session of its own. Codex
    /// writes absent optional fields as null.
    static func isSubagent(_ event: [String: Any]) -> Bool {
        (event["agent_id"] as? String)?.isEmpty == false
    }

    private func skip(_ key: String, _ why: String) {
        if skipped.insert(key).inserted { Log.write("claude voice: " + why) }
    }

    /// The event's transcript, nil when it has none or it is a Codex rollout
    /// compressed to `.jsonl.zst`: macOS has no zstd decoder.
    static func transcript(_ event: [String: Any]) -> URL? {
        guard let path = (event["transcript_path"] as? String)?.nilIfEmpty, !path.hasSuffix(".zst") else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func progress(
        _ line: ClaudeSpeakable.Line, session: String,
        tool: String = "", input: [String: Any] = [:], transcript: URL? = nil
    ) {
        let now = Date()
        if !line.urgent {
            // Progress is for the session you focus on. Without a focus, only answers and asks are said.
            if queue.focus != session { return }
            if !queue.takesProgress(from: session) || speaker.isSpeaking { return }
            if now.timeIntervalSince(lastProgressAt) < progressInterval { return }
            if line.kind == .read, lastKind == .read,
               now.timeIntervalSince(lastProgressAt) < readingInterval { return }
        }
        lastProgressAt = now
        lastKind = line.kind
        progressSeq += 1
        guard settings.explain, config.llmEnabled, !line.urgent, !tool.isEmpty,
              let prompt = VoicePrompt.explain.current else {
            // A question is worth hearing after a dictation, so it waits its turn.
            if line.urgent { return enqueue(line.text, session: session, progress: true, writtenFor: "en") }
            return sayProgress(line.text, session: session, writtenFor: "en")
        }
        let mine = progressSeq
        let named = settings.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        let limit = explainLimit
        let task = sessions[session]?.task
        let language = sessions[session]?.language ?? "en"
        let agent = sessions[session]?.agent
        let opening = VoicePrompt.opening(from: VoicePrompt.openings(in: prompt.text),
                                          after: sessions[session]?.opening)
        let saidBefore = sessions[session]?.progress ?? []
        Task.detached {
            let context = transcript.flatMap { agent?.lastTurn(transcript: $0, tailBytes: 128 * 1024) }?
                .latestText
            let started = Date()
            let raw = try? await LLM.complete(
                system: prompt.text,
                user: ClaudeSpeakable.explainInput(tool: tool, input: input, context: context, task: task,
                                                  language: language, opening: opening, said: saidBefore),
                json: false, maxTokens: 60, config: model
            )
            let elapsed = Date().timeIntervalSince(started)
            let said = raw.map { ClaudeSpeakable.clean(LLM.stripThinking($0), language: language) } ?? ""
            await MainActor.run { [weak self] in
                guard let self, mine == self.progressSeq, self.queue.takesProgress(from: session),
                      !self.speaker.isSpeaking
                else { return }
                guard elapsed < limit else {
                    Log.write(String(format: "claude voice: explanation took %.1fs, dropped", elapsed))
                    return
                }
                if !said.isEmpty {
                    Log.write(String(format: "claude voice: %@ explained %@ in %.1fs", model.name, tool, elapsed))
                    self.sessions[session]?.progress = Array((saidBefore + [said]).suffix(3))
                    self.sessions[session]?.opening = opening
                }
                self.sayProgress(said.isEmpty ? line.text : said, session: session,
                                 writtenFor: said.isEmpty ? "en" : language)
            }
        }
    }

    /// `settle`: the hook can arrive before the last line of the transcript is written.
    /// During a pause or a call, the answer is kept raw for the catch-up, not rewritten.
    private func answer(
        _ ended: ClaudeSpeakable.TurnEnd?, transcript: URL? = nil, written: String?,
        session: String, settle: TimeInterval
    ) {
        let asked = turns[session, default: 0]
        let settings = settings
        let config = config
        let toned = speaker.remote != nil
        let request = sessions[session]?.task
        let language = sessions[session]?.language
        let agent = sessions[session]?.agent
        let opening = VoicePrompt.opening(from: VoicePrompt.openings(in: VoicePrompt.rewrite.current?.text ?? ""),
                                          after: lastAnswerOpening)
        Task.detached {
            if settle > 0 { try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000)) }
            let turn = ended ?? transcript.flatMap { agent?.lastTurn(transcript: $0) }
            guard let reply = Self.prepared(turn: turn, written: written, request: request, language: language)
            else { return }
            // Read after the settle: a pause can come in between.
            let held = await MainActor.run { [weak self] in self?.keepsRaw(session) ?? false }
            let spoken = held ? nil : await Self.spoken(reply, settings: settings, config: config, toned: toned,
                                                         opening: opening)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard asked == self.turns[session, default: 0] else {
                    Log.write("claude voice: dropped an answer — a new prompt came first in that session")
                    return
                }
                self.lastKind = nil
                if self.sessions[session]?.language == nil { self.sessions[session]?.language = reply.language }
                guard let spoken else {
                    return self.enqueue(reply.plain, session: session, writtenFor: reply.language, reply: reply,
                                        draft: true)
                }
                self.lastAnswerOpening = opening
                if let task = spoken.task { self.sessions[session]?.label = task }
                self.enqueue(spoken.text, session: session, tone: spoken.tone, writtenFor: spoken.language,
                             reply: reply)
            }
        }
    }

    /// A pause, a call or a session hold keeps an answer raw for the catch-up.
    private func keepsRaw(_ session: String) -> Bool {
        settings.catchUp && (!queue.holds.isDisjoint(with: [.user, .call]) || queue.sessionHold(session) != nil)
    }

    /// A draft's words: the rewrite of its one answer, or one catch-up for several. A catch-up
    /// that fails leaves the plain answers it covers.
    private func write(_ entry: VoiceQueue.Entry) {
        guard writing.insert(entry.id).inserted else { return }
        let (id, session, replies) = (entry.id, entry.session, entry.replies)
        let (settings, config, toned) = (settings, config, speaker.remote != nil)
        let name = project(of: session)
        // A catch-up merged again after a second pause covers answers from before it too.
        let away = away.map { max($0, Date().timeIntervalSince(replies[0].at)) }
        let request = sessions[session]?.task ?? replies.last?.request
        let opening = VoicePrompt.opening(from: VoicePrompt.openings(in: VoicePrompt.rewrite.current?.text ?? ""),
                                          after: lastAnswerOpening)
        if replies.count > 1 {
            Log.write("claude voice: catch-up \(name), \(replies.count) answers over "
                + (away.map(ClaudeSpeakable.away) ?? "an unknown time"))
        }
        Task.detached {
            let spoken: Spoken? = replies.count == 1
                ? await Self.spoken(replies[0], settings: settings, config: config, toned: toned, opening: opening)
                : await Self.caughtUp(replies, project: name, away: away, request: request, settings: settings,
                                      config: config, toned: toned)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.writing.remove(id)
                // The voice was turned off and on: the id may now be another entry's.
                guard self.queue.entry(id)?.replies == replies else { return self.playNext() }
                if replies.count == 1 { self.lastAnswerOpening = opening }
                if let task = spoken?.task { self.sessions[session]?.label = task }
                let text = spoken.map { ClaudeSpeakable.spokenRedacted($0.text) }
                let writtenFor = spoken?.language ?? replies.last?.language ?? "en"
                let language = text.map { ClaudeSpeakable.spokenLanguage($0, writtenFor: writtenFor) }
                    ?? self.queue.entry(id)?.language ?? writtenFor
                let voice = self.voicing(for: session, language: language, writtenFor: writtenFor, progress: false,
                                         tone: spoken?.tone)
                self.queue.fill(id, text: text, style: voice.style, localVoice: voice.local, language: language)
                self.playNext()
            }
        }
    }

    /// A turn's answer as the rewrite and the catch-up read it. Nil when it has nothing to say.
    static func prepared(
        turn: ClaudeSpeakable.TurnEnd?, written: String?, request: String? = nil, language: String? = nil
    ) -> VoiceQueue.Reply? {
        let asked = request ?? turn?.request
        let written = turn.flatMap { $0.answer.isEmpty ? nil : $0.answer } ?? written ?? ""
        let language = language ?? asked.flatMap(ClaudeSpeakable.language(of:))
            ?? ClaudeSpeakable.language(of: written) ?? "en"
        let rows = ClaudeSpeakable.tableRows(written)
        let recap = turn?.recap.map {
            ClaudeSpeakable.clean([$0, turn?.ask].compactMap { $0 }.joined(separator: "\n"), language: language)
        }
        let plain = ClaudeSpeakable.withoutQuickUpdate(recap ?? ClaudeSpeakable.plainAnswer(rows, language: language))
        guard !plain.isEmpty else { return nil }
        return VoiceQueue.Reply(request: asked, reply: ClaudeSpeakable.clean(rows, language: language), recap: recap,
                                earlier: turn?.earlier, language: language, written: written, plain: plain)
    }

    /// What the end of a turn is worth saying, and how. Fails open: no
    /// model, or a model that fails, still says the recap or `plainAnswer`.
    /// `toned` asks the model for a tone even when the words need no rewrite.
    static func spoken(
        _ reply: VoiceQueue.Reply, settings: Config.Voice, config: Config, toned: Bool, opening: Int? = nil
    ) async -> Spoken {
        let base = toned ? settings.speechTone : nil
        let fallback = Spoken(text: reply.plain, tone: base.map { ClaudeSpeakable.instructions(base: $0, shift: nil) },
                              language: reply.language)
        guard config.llmEnabled else { return fallback }
        guard let prompt = VoicePrompt.rewrite.current else {
            Log.write("claude voice: \(VoicePrompt.rewrite.builtIn.path) is missing, saying it plain")
            return fallback
        }
        let named = settings.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        let started = Date()
        do {
            let raw = try await LLM.complete(
                system: prompt.text,
                user: ClaudeSpeakable.rewriteInput(request: reply.request, reply: reply.reply, recap: reply.recap,
                                                   earlier: reply.earlier, language: reply.language,
                                                   opening: opening),
                json: true, maxTokens: 800, config: model
            )
            let said = said(raw, from: [reply], prompt: (VoicePrompt.rewrite, prompt.source), model: model.name,
                            base: base)
            guard let spoken = said.spoken else {
                var plain = fallback
                plain.task = said.task
                return plain
            }
            Log.write(String(format: "claude voice: %@ answered in %.1fs, %d chars of reply to %d, shift \"%@\"",
                             model.name, Date().timeIntervalSince(started),
                             reply.reply.count + (reply.recap?.count ?? 0), spoken.text.count, said.shift ?? "none"))
            var rewritten = spoken
            rewritten.rewritten = true
            return rewritten
        } catch {
            Log.write("claude voice: rewrite failed, saying it plain — \(error.localizedDescription)")
            return fallback
        }
    }

    /// One line for a session's missed answers, or nil: the caller says each one plain.
    static func caughtUp(
        _ replies: [VoiceQueue.Reply], project: String, away: TimeInterval?, request: String?,
        settings: Config.Voice, config: Config, toned: Bool
    ) async -> Spoken? {
        let plain = "claude voice: catch-up \(project), saying \(replies.count) answers plain"
        guard config.llmEnabled else {
            Log.write(plain + " — no model")
            return nil
        }
        guard let prompt = VoicePrompt.catchUp.current else {
            Log.write(plain + " — \(VoicePrompt.catchUp.builtIn.path) is missing")
            return nil
        }
        let named = settings.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        let language = replies.last?.language ?? "en"
        let started = Date()
        do {
            let raw = try await LLM.complete(
                system: prompt.text,
                user: ClaudeSpeakable.catchUpInput(project: project, away: away, request: request, replies: replies,
                                                   language: language),
                json: true, maxTokens: 800, config: model
            )
            let said = said(raw, from: replies, prompt: (VoicePrompt.catchUp, prompt.source), model: model.name,
                            base: toned ? settings.speechTone : nil)
            guard let spoken = said.spoken else {
                Log.write(plain + " — the reply could not be said")
                return nil
            }
            Log.write(String(format: "claude voice: %@ caught up on %@ in %.1fs, %d answers to %d chars",
                             model.name, project, Date().timeIntervalSince(started), replies.count, spoken.text.count))
            return spoken
        } catch {
            Log.write(plain + " — \(error.localizedDescription)")
            return nil
        }
    }

    /// The model's JSON as a line, or nil when it is empty or has words the answers do not.
    private static func said(
        _ raw: String, from replies: [VoiceQueue.Reply], prompt: (VoicePrompt, VoicePrompt.Source), model: String,
        base: String?
    ) -> (spoken: Spoken?, task: String?, shift: String?) {
        let language = replies.last?.language ?? "en"
        let parsed = ClaudeSpeakable.parseSpoken(LLM.stripThinking(raw))
        if !parsed.json {
            Log.write("claude voice: \(prompt.0.rawValue) reply is not JSON (prompt: \(prompt.1.shown)), "
                + (parsed.say.isEmpty ? "saying it plain" : "saying it as written"))
            if parsed.say.isEmpty { return (nil, nil, nil) }
        }
        let said = ClaudeSpeakable.withoutQuickUpdate(ClaudeSpeakable.ceiling(ClaudeSpeakable.clean(parsed.say, language: language)))
        let sources = replies.flatMap { [$0.reply, $0.recap ?? "", $0.request ?? ""] }.joined(separator: " ")
        let ground = ClaudeSpeakable.grounded(said, in: sources)
        // Translated, the words cannot overlap, so the check would always say no.
        let source = replies.lazy.compactMap { ClaudeSpeakable.language(of: $0.written) }.first { $0 != language }
        if let source { Log.write("claude voice: answer translated from \(source) to \(language), not checked") }
        guard !said.isEmpty, source != nil || ground >= ClaudeSpeakable.groundedFloor else {
            Log.write(String(format: "claude voice: %@ wrote words the reply does not have (%.2f), saying it plain",
                             model, ground))
            return (nil, parsed.task, nil)
        }
        let opener = ClaudeSpeakable.spokenOpener(parsed.opener.map(ClaudeSpeakable.withoutQuickUpdate))
        return (Spoken(text: opener.isEmpty ? said : opener + " " + said,
                       tone: base.map { ClaudeSpeakable.instructions(base: $0, shift: parsed.tone) },
                       language: language, task: parsed.task), parsed.task, parsed.tone)
    }

    // MARK: - Which session is talking

    /// The app this session's Claude runs in is in front, on this session's window or pane. In the
    /// desktop app, the window in front shows this session. Without a pid: the window title.
    private func watching(_ id: String) -> Bool {
        guard let session = sessions[id] else { return false }
        guard let host = host(of: id) else { return Self.inFront(project: session.project, agent: session.agent) }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == host else { return false }
        if isClaudeApp(host) { return showsInFront(id, host: host) }
        // With two windows in one app, only the session's own counts.
        guard let pinned = session.rect ?? session.window.flatMap(SpeakingFrame.frame(of:)) else { return true }
        // By place, not by reference: Ghostty rebuilds its elements as focus moves.
        // A pane is watched only while it has focus; a window, while it is in front.
        if let pane = SpeakingFrame.focusedPane(host: host).flatMap(SpeakingFrame.frame(of:)),
           SpeakingFrame.close(pane, pinned) {
            return true
        }
        guard let focused = SpeakingFrame.focusedWindow(host: host).flatMap(SpeakingFrame.frame(of:)) else { return true }
        return SpeakingFrame.close(focused, pinned)
    }

    private func isClaudeApp(_ host: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: host)?.bundleIdentifier == CodingAgent.claude.desktopApp
    }

    /// The focused Claude app window shows this session. Any window that shows it counts when focus cannot be read.
    private func showsInFront(_ id: String, host: pid_t) -> Bool {
        let shown = appPages.filter { $0.session == id && $0.host == host }
        guard !shown.isEmpty else { return false }
        // The focused window may show no session at all, such as a new session's page.
        guard let focused = SpeakingFrame.focusedWindow(host: host).flatMap(SpeakingFrame.frame(of:)) else { return true }
        return shown.contains { SpeakingFrame.close($0.window, focused) }
    }

    private func host(of id: String) -> pid_t? {
        guard let session = sessions[id], session.hostPid == nil, !session.byTitle, let pid = session.pid
        else { return sessions[id]?.hostPid }
        guard session.agent == .codex else {
            sessions[id]?.hostPid = SpeakingFrame.hostApp(of: pid)?.processIdentifier
            return sessions[id]?.hostPid
        }
        switch SpeakingFrame.codexHost(SpeakingFrame.ancestors(of: pid)) {
        case .app(let app): sessions[id]?.hostPid = app
        case .byTitle: sessions[id]?.byTitle = true
        case .none: break
        }
        return sessions[id]?.hostPid
    }

    /// Codex's shared app server hides which terminal a session runs in. Just
    /// after a prompt, a terminal in front whose window names the project is
    /// the one. Else the only terminal window that names it and that no other
    /// such session holds.
    private func findByTitle(_ id: String, prompted: Bool) {
        _ = host(of: id)
        guard let session = sessions[id], session.byTitle else { return }
        if prompted {
            // The session may have moved since: found afresh on each prompt.
            sessions[id]?.hostPid = nil
            sessions[id]?.window = nil
            sessions[id]?.rect = nil
            sessions[id]?.titleMissed = false
        } else if session.hostPid != nil || session.titleMissed {
            return
        }
        if prompted, let front = NSWorkspace.shared.frontmostApplication,
           Self.terminalHosts.contains(front.bundleIdentifier ?? ""),
           SpeakingFrame.focusedWindow(host: front.processIdentifier, naming: session.project) != nil {
            // `pinWindow` pins its focused pane or window next.
            sessions[id]?.hostPid = front.processIdentifier
            return
        }
        let taken = activeSessions.compactMap { $0.key != id && $0.value.byTitle ? $0.value.rect : nil }
        guard let (host, window) = SpeakingFrame.titledWindow(project: session.project, hosts: Self.terminalHosts,
                                                              taken: taken) else {
            sessions[id]?.titleMissed = true
            Log.write("claude voice: no single terminal window names \(session.project), no glow")
            return
        }
        sessions[id]?.hostPid = host
        sessions[id]?.window = window
        sessions[id]?.rect = SpeakingFrame.frame(of: window)
        let app = NSRunningApplication(processIdentifier: host)?.localizedName ?? "pid \(host)"
        Log.write("claude voice: found \(session.project) in \(app) by its window title")
    }

    /// A prompt was just sent from this session, so the focused window of its
    /// host is the session's own.
    private func pinWindow(_ id: String) {
        guard let host = host(of: id), let session = sessions[id],
              NSWorkspace.shared.frontmostApplication?.processIdentifier == host,
              // Found by title: the focused window is the session's only when it names the project too.
              !session.byTitle || SpeakingFrame.focusedWindow(host: host, naming: session.project) != nil,
              let target = SpeakingFrame.focusedPane(host: host) ?? SpeakingFrame.focusedWindow(host: host)
        else { return }
        sessions[id]?.window = target
        sessions[id]?.rect = SpeakingFrame.frame(of: target)
        if let rect = sessions[id]?.rect { keepPin(id, rect: rect) }
        let at = sessions[id]?.rect.map(SpeakingFrame.describe) ?? "-"
        Log.write("claude voice: pinned \(sessions[id]?.project ?? id) to \(NSRunningApplication(processIdentifier: host)?.localizedName ?? "?") at \(at)")
    }

    private func frameSession(_ id: String?) {
        // A glow still fading out must not write over a window pinned since.
        frame.onRetarget = nil
        glowingPage = nil
        breathing = id == nil ? queue.focus : nil
        let breathe = breathing
        guard let id = id ?? queue.focus else { return frame.hide() }
        findByTitle(id, prompted: false)
        // Another session speaks now: the old window's glow goes at once.
        guard settings.frame, let session = sessions[id], let host = host(of: id) else {
            return frame.hide(now: true)
        }
        if sidebarRows.contains(where: { $0.session == id }) {
            if breathe == nil, let page = shownPage(id, host: host), let window = SpeakingFrame.window(at: page.window, host: host),
               frame.show(window: window, host: host, rect: page.window,
                          insets: SpeakingFrame.insets(of: page.rect, in: page.window)) {
                glowingPage = page
                Log.write("claude voice: \(session.project) marked on its Claude sidebar row, glow on its pane at "
                    + SpeakingFrame.describe(page.rect))
                return
            }
            if breathe == nil { Log.write("claude voice: \(session.project) marked on its Claude sidebar row, no glow") }
            return frame.hide(now: true)
        }
        frame.onRetarget = { [weak self] element, rect in
            self?.sessions[id]?.window = element
            self?.sessions[id]?.rect = rect
            // A guess is not kept. Ghostty re-ties at the same place often: written only on a move.
            guard let self, let saved = self.savedPins[id], !SpeakingFrame.close(saved.rect, rect) else { return }
            // A kept pane element can report the focused pane instead, so a pane's move is not trusted.
            if SpeakingFrame.isWindow(element) { return self.keepPin(id, rect: rect) }
            self.savedPins[id] = nil
            self.savedPins = SavedPin.save(self.savedPins)
        }
        let app = NSRunningApplication(processIdentifier: host)?.localizedName ?? "pid \(host)"
        func note(_ how: String, _ rect: CGRect?) {
            let at = rect.map(SpeakingFrame.describe) ?? "-"
            Log.write("claude voice: glow for \(session.project) (\(session.agent.rawValue) pid \(session.pid ?? 0)) on \(app), \(how) at \(at)")
        }
        guard let place = place(of: id, host: host) else {
            note("no pin and no safe guess, hidden", nil)
            breathMissed(breathe)
            return frame.hide(now: true)
        }
        note((place.guessed ? "guessed" : "pinned") + (breathing == nil ? "" : ", breathing"), sessions[id]?.rect)
        if frame.show(window: place.element, host: host, rect: sessions[id]?.rect, breathing: breathe != nil) {
            if breathe != nil { breathMisses = nil }
        } else {
            breathMissed(breathe)
        }
    }

    /// The Claude app page that shows this session, in the focused window first. None without a chat pane.
    private func shownPage(_ id: String, host: pid_t) -> SessionPlace? {
        let shown = appPages.filter { $0.session == id && $0.host == host && $0.rect != $0.window }
        guard shown.count > 1,
              let focused = SpeakingFrame.focusedWindow(host: host).flatMap(SpeakingFrame.frame(of:)) else { return shown.first }
        return shown.first { SpeakingFrame.close($0.window, focused) } ?? shown.first
    }

    /// The speaking session's page was opened or left, or its pane moved in its window.
    private func followPane(of id: String) {
        let pages = appPages.filter { $0.session == id && $0.rect != $0.window }
        guard let glowing = glowingPage else {
            let rects = pages.map(\.rect)
            guard !pages.isEmpty, missedPanes.map({ $0.session != id || $0.rects != rects }) ?? true else { return }
            frameSession(id)
            missedPanes = glowingPage == nil ? (id, rects) : nil
            return
        }
        guard let page = pages.first(where: { $0.host == glowing.host && $0.window.size == glowing.window.size })
        else { return frameSession(id) }
        glowingPage = page
        frame.reinset(SpeakingFrame.insets(of: page.rect, in: page.window))
    }

    private func updateMarks() {
        guard settings.enabled, settings.frame else { return marks.hideAll() }
        marks.show(SidebarMark.marks(queue, speaking: speaker.speakingSession), rows: sidebarRows)
    }

    /// The focused session's glow could not be placed: tried again each second, 10 times at most.
    private func breathMissed(_ session: String?) {
        guard let session, breathing == session else { return }
        breathing = nil
        let count = breathMisses?.session == session ? (breathMisses?.count ?? 0) + 1 : 1
        breathMisses = (session, count)
    }

    private func retryBreath() {
        guard let missed = breathMisses, missed.session == queue.focus, missed.count < 10, breathing == nil else { return }
        breatheIfSilent()
    }

    /// A focus that starts, moves or ends while nothing speaks.
    private func breatheIfSilent() {
        guard speaker.speakingSession == nil, breathing != queue.focus else { return }
        frameSession(nil)
    }

    /// The session's pane or window: pinned, restored from a saved pin, or a safe guess, which is kept.
    private func place(of id: String, host: pid_t) -> (element: AXUIElement, guessed: Bool)? {
        guard let session = sessions[id] else { return nil }
        if let window = session.window ?? restorePin(id, host: host) { return (window, false) }
        guard let guess = SpeakingFrame.guessWindow(host: host, project: session.project) else { return nil }
        sessions[id]?.window = guess
        sessions[id]?.rect = SpeakingFrame.frame(of: guess)
        return (guess, true)
    }

    private func keepPin(_ id: String, rect: CGRect) {
        guard let session = sessions[id], !session.byTitle, let agent = session.pid, let host = session.hostPid
        else { return }
        savedPins[id] = SavedPin(agent: agent, host: host, rect: rect, at: Date())
        savedPins = SavedPin.save(savedPins)
    }

    /// The pin an earlier launch saved, when exactly one of the host's windows or panes is still there.
    /// Tried once per launch: a pin that fails is dropped.
    private func restorePin(_ id: String, host: pid_t) -> AXUIElement? {
        guard let session = sessions[id], !session.byTitle, let pin = savedPins[id] else { return nil }
        let places = SpeakingFrame.places(host: host)
        switch SavedPin.check(pin, agent: session.pid, host: host, places: places?.map { ($0.rect, $0.window) }, now: Date()) {
        case .drop(let why):
            savedPins[id] = nil
            savedPins = SavedPin.save(savedPins)
            Log.write("claude voice: dropped \(session.project)'s saved pin, \(why)")
            return nil
        case .restore(let index):
            guard let place = places?[index] else { return nil }
            sessions[id]?.window = place.element
            sessions[id]?.rect = place.rect
            keepPin(id, rect: place.rect)
            Log.write("claude voice: restored \(session.project)'s pin at \(SpeakingFrame.describe(place.rect))")
            return place.element
        }
    }

    /// Once the queue settles: finishing one answer and starting the next is one change.
    private func pillSoon() {
        guard !pillQueued else { return }
        pillQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.pillQueued = false
            self?.updatePill()
            self?.breatheIfSilent()
            self?.updateMarks()
            self?.onSessionVoice()
        }
    }

    /// Also each second, so "Go to session" follows the window, and the pill comes back
    /// after a dictation took it.
    private func updatePill() {
        if queue.step?.front == .owed { playNext() }
        let id = queue.playing?.session
        if id == nil || id != pillSession { pillDismissed = nil }
        if let id { pillSession = id }
        let stepping = queue.step != nil
        let state = VoicePill.of(
            queue, name: { stepping ? self.sessions[$0]?.title.map(Self.short) ?? self.project(of: $0) : self.pillName($0) },
            goToSession: id.map { $0 != pillDismissed && host(of: $0) != nil && !watching($0) } ?? false,
            call: call, key: settings.skipKey?.display
        )
        if state == nil, case .speaking = pill {
            // Between two answers it stays.
            guard pillLinger == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.pillLinger = nil
                self?.showPill(nil)
            }
            pillLinger = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
            return
        }
        pillLinger?.cancel()
        pillLinger = nil
        showPill(state, under: state == nil ? nil : dock())
    }

    /// Under the step's window once it was raised, while nothing from another session plays.
    private func dock() -> CGRect? {
        guard let step = queue.step, step.front == .raised,
              queue.playing.map({ $0.session == step.session }) ?? true else {
            dockedUnder = nil
            return nil
        }
        var rect: CGRect?
        // Found when it was raised.
        if host(of: step.session) != nil, let element = sessions[step.session]?.window {
            rect = SpeakingFrame.window(of: element).flatMap(SpeakingFrame.frame(of:)) ?? sessions[step.session]?.rect
        }
        let under = project(of: step.session) + (rect.map { " at " + SpeakingFrame.describe($0) } ?? "")
        if under != dockedUnder {
            dockedUnder = under
            Log.write(rect == nil ? "claude voice: no window for \(project(of: step.session)), the pill floats"
                                  : "claude voice: pill docked under \(under)")
        }
        return rect
    }

    private func pillName(_ id: String) -> String? {
        guard let session = sessions[id] else { return nil }
        if let title = session.title { return Self.short(title) }
        return ClaudeSpeakable.sessionName(
            project: session.project,
            task: session.label ?? ClaudeSpeakable.taskWords(session.task, skipping: session.project))
    }

    static func short(_ title: String) -> String {
        title.count > 40 ? String(title.prefix(39)) + "…" : title
    }

    private func showPill(_ state: VoicePill?, under window: CGRect? = nil) {
        if state != pill { Log.write("claude voice: pill \(state?.summary ?? "gone")") }
        pill = state
        onVoicePill(state, window)
        if state == nil {
            pillCheck?.invalidate()
            pillCheck = nil
        } else if pillCheck == nil {
            pillCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updatePill() }
        }
    }

    /// A click on the pill: the session's app comes to the front with its window
    /// raised. Tabs in one window cannot be told apart, as for the glow.
    func goToPillSession() {
        guard let id = pillSession else { return }
        pillDismissed = id
        updatePill()
        goTo(id)
    }

    func goTo(_ id: String) {
        guard let host = host(of: id), let app = NSRunningApplication(processIdentifier: host) else {
            return Log.write("claude voice: no window known for \(project(of: id)), nothing to go to")
        }
        if let element = place(of: id, host: host)?.element, let window = SpeakingFrame.window(of: element) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        let activated = app.activate()
        Log.write("claude voice: went to \(sessions[id]?.project ?? id) in \(app.localizedName ?? "pid \(host)")"
                  + (activated ? "" : ", but the app did not come to the front"))
    }

    private func note(session id: String, agent: CodingAgent, event: [String: Any], pid: pid_t?) {
        let cwd = event["cwd"] as? String ?? ""
        let account = (event["transcript_path"] as? String)?
            .split(separator: "/")
            .first { $0.hasPrefix(".claude-") }
            .map { String($0.dropFirst(".claude-".count)) }
        if let pid {
            // The session file may still name the id this process had before a /clear.
            for (other, session) in sessions where other != id && session.idle && session.pid == pid {
                sessions[other] = nil
            }
        }
        var session = sessions[id] ?? Session(agent: agent, project: "", account: nil, seen: Date())
        session.idle = false
        // The first folder names the session: a `cd` into a subfolder gave one session two names.
        if session.project.isEmpty { session.project = (cwd as NSString).lastPathComponent }
        session.account = account
        session.seen = Date()
        if let pid, pid != session.pid {
            session.hostPid = nil
            session.window = nil
            session.rect = nil
            session.byTitle = false
            session.titleMissed = false
        }
        session.pid = pid ?? session.pid
        let transcript = Self.transcript(event)
        if transcript == nil, let path = (event["transcript_path"] as? String)?.nilIfEmpty {
            skip("transcript " + path, "\(session.project): \(ClaudeSpeakable.basename(path)) is compressed, not read")
        }
        session.transcript = transcript ?? session.transcript
        sessions[id] = session
        readTitle(id)
    }

    /// At most every 30 s: the person can rename a session, and the app names it after the first turn.
    private func readTitle(_ id: String) {
        guard let session = sessions[id], let transcript = session.transcript,
              session.titleRead.map({ Date().timeIntervalSince($0) >= 30 }) ?? true else { return }
        sessions[id]?.titleRead = Date()
        let agent = session.agent
        titleReads.async { [weak self] in
            let title = agent.title(transcript: transcript)
            DispatchQueue.main.async { self?.keepTitle(id, title) }
        }
    }

    private func keepTitle(_ id: String, _ title: String?) {
        guard let title, sessions[id]?.title != title else { return }
        sessions[id]?.title = title
        Log.write("claude voice: \(project(of: id)) is titled \"\(title)\"")
    }

    private var activeSessions: [String: Session] {
        sessions.filter { Date().timeIntervalSince($0.value.seen) < activeWindow }
    }

    /// Names the session when the line before came from another session
    /// that is still active, or when this one was quiet for two minutes and
    /// its window is not in front.
    private func prefix(for id: String) -> String {
        guard let this = sessions[id] else { return "" }
        // Still on that pane or window: you know which session this is.
        if watching(id) { return "" }
        let other = lastSpokenSession.flatMap { $0 == id ? nil : activeSessions[$0] } != nil
        let quiet = lastSpokenAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard Self.names(otherSpokeLast: other, quietFor: quiet, inFront: watching(id))
        else { return "" }
        let pick = Self.introductionIndex(after: lastIntroduction, seed: Int(Date().timeIntervalSince1970))
        if this.title?.nilIfEmpty != nil { lastIntroduction = pick }
        return Self.lead(title: this.title, reminder: this.reminder) {
            Self.introduction($0, pick, language: this.language ?? "en")
        }
    }

    /// The title names a session. A folder or an id would not, so a session with no title is told by what
    /// it is about.
    static func lead(title: String?, reminder: String?, introduce: (String) -> String) -> String {
        if let title = title?.nilIfEmpty { return introduce(title) }
        return reminder?.nilIfEmpty.map { $0 + " " } ?? ""
    }

    static func names(otherSpokeLast: Bool, quietFor: TimeInterval, inFront: Bool) -> Bool {
        otherSpokeLast || (quietFor >= 120 && !inFront)
    }

    static let introductions = [
        "Update from %@: ", "News from %@: ", "%@ here: ", "Quick one from %@: ", "From %@: ", "On %@: ",
    ]

    /// The same six, in order, per language. A language with none uses English.
    static let localIntroductions: [String: [String]] = [
        "fr": ["Du nouveau sur %@ : ", "Des nouvelles de %@ : ", "Ici %@ : ", "Petit point sur %@ : ",
               "De la part de %@ : ", "Sur %@ : "],
    ]

    static func introduction(_ name: String, _ index: Int, language: String = "en") -> String {
        let list = localIntroductions[language] ?? introductions
        return String(format: list[index % list.count], name)
    }

    /// Any introduction but the one used last.
    static func introductionIndex(after last: Int?, seed: Int) -> Int {
        let count = introductions.count
        var pick = abs(seed) % count
        if pick == last { pick = (pick + 1) % count }
        return pick
    }

    private static let terminalHosts: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2",
        "com.mitchellh.ghostty", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "dev.zed.Zed", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
    ]

    /// Whether this project's window is the one in front: a terminal or the
    /// agent's own app is frontmost and its window title names the project. A
    /// host window with no readable title counts as in front.
    static func inFront(project: String, agent: CodingAgent) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              terminalHosts.contains(bundle) || bundle == agent.desktopApp else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return true }
        var title: CFTypeRef?
        // swiftlint:disable:next force_cast
        AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
        guard let text = title as? String, !text.isEmpty else { return true }
        return text.localizedCaseInsensitiveContains(project)
    }

    /// A session keeps its voice. A new one takes the first voice no active
    /// session holds, or shares one when there are more sessions than voices.
    private func voice(for id: String) -> String {
        Self.pick(for: id, from: settings.remoteVoices(model: speaker.remote?.model ?? ""),
                  held: &voices, active: Set(activeSessions.keys))
    }

    private func localVoice(for id: String, language: String) -> String? {
        let pool = VoicePack.pool(settings.localVoices, language: language)
        guard !pool.isEmpty else { return nil }
        return Self.pick(for: id, from: pool, held: &localVoices[language, default: [:]],
                         active: Set(activeSessions.keys))
    }

    static func pick(for id: String, from pool: [String], held: inout [String: String], active: Set<String>) -> String {
        if let kept = held[id], pool.contains(kept) { return kept }
        let taken = Set(active.compactMap { $0 == id ? nil : held[$0] })
        let chosen = pool.first { !taken.contains($0) } ?? pool[held.count % max(pool.count, 1)]
        held[id] = chosen
        return chosen
    }

    /// Makes the session's reminder from its title, latest summary and request, off the main queue.
    private func remind(_ id: String, request: String, latest: String?, title: String?) {
        sessions[id]?.task = request
        keepTitle(id, title)
        let language = sessions[id]?.language ?? ClaudeSpeakable.language(of: request) ?? "en"
        guard config.llmEnabled, sessions[id]?.reminding != true,
              let prompt = VoicePrompt.reminder.current else { return }
        sessions[id]?.reminding = true
        let (settings, config) = (settings, config)
        Task.detached {
            let raw = await Self.reminder(prompt: prompt.text, request: request, latest: latest, title: title,
                                          language: language, settings: settings, config: config)
            let said = raw.flatMap { ClaudeSpeakable.spokenReminder($0, language: language) }
            await MainActor.run { [weak self] in
                self?.sessions[id]?.reminding = false
                guard let said else {
                    if raw != nil, self?.sessions[id]?.reminder == nil { self?.sessions[id]?.reminder = "" }
                    return
                }
                self?.sessions[id]?.reminder = said
                Log.write("claude voice: reminder for \(self?.sessions[id]?.project ?? id): \(said)")
            }
        }
    }

    /// The model's reminder of what a session is about, before `ClaudeSpeakable.spokenReminder`. Nil when the model fails.
    static func reminder(
        prompt: String, request: String, latest: String?, title: String?,
        language: String, settings: Config.Voice, config: Config
    ) async -> String? {
        let named = settings.model.trimmingCharacters(in: .whitespaces)
        let model = config.model(named: named) ?? config.model(for: .general)
        let raw = try? await LLM.complete(
            system: prompt,
            user: ClaudeSpeakable.reminderInput(request: request, latest: latest, task: title, language: language),
            json: false, maxTokens: 60, config: model
        )
        return raw.map(LLM.stripThinking)
    }

    /// A session first heard without a prompt this run: its reminder comes
    /// from the last request in its transcript, ready for next time.
    private func remindFromTranscript(_ id: String) {
        guard let session = sessions[id], session.reminder == nil, !session.reminding,
              let transcript = session.transcript else { return }
        let agent = session.agent
        Task.detached {
            guard let turn = agent.lastTurn(transcript: transcript),
                  let asked = turn.request, !asked.isEmpty else { return }
            let title = agent.title(transcript: transcript)
            await MainActor.run { [weak self] in
                self?.remind(id, request: asked, latest: turn.recap ?? turn.latestText, title: title)
            }
        }
    }

    /// What goes before a line: the session's name when it needs one, and
    /// what the session is about after a while away.
    private func opening(for session: String) -> String {
        let lead = prefix(for: session)
        if sessions[session]?.reminder == nil { remindFromTranscript(session) }
        sessions[session]?.heard = Date()
        lastSpokenSession = session
        lastSpokenAt = Date()
        return ClaudeSpeakable.spokenRedacted(lead)
    }

    /// The remote voice's style, or the session's local voice, for a line in `language`. A line the local
    /// voice may say starts its pack loading. Only a line in the language it was written for downloads one,
    /// so a line misread as another language fetches nothing.
    private func voicing(
        for session: String, language: String, writtenFor: String, progress: Bool, tone: String?
    ) -> (style: Speaker.Style?, local: String?) {
        let remote = speaker.remote != nil
        if !remote || progress && settings.progressLocal {
            speaker.prepare(language, download: language == writtenFor)
        }
        if Self.speaksLocally(remote: remote, progress: progress, progressLocal: settings.progressLocal,
                              ready: speaker.ready(language)) {
            return (nil, localVoice(for: session, language: language))
        }
        let shift = progress ? "quick, like a passing remark" : nil
        return (Speaker.Style(voice: voice(for: session),
                              tone: tone ?? ClaudeSpeakable.instructions(base: settings.speechTone, shift: shift)), nil)
    }

    /// With a remote voice, a progress line stays local only once its language's pack is loaded.
    static func speaksLocally(remote: Bool, progress: Bool, progressLocal: Bool, ready: Bool) -> Bool {
        !remote || progress && progressLocal && ready
    }

    /// The language the introductions are written in for this session.
    private func introductionLanguage(_ session: String) -> String {
        let language = sessions[session]?.language ?? "en"
        return Self.localIntroductions[language] == nil ? "en" : language
    }

    private func sayProgress(_ text: String, session: String, writtenFor: String) {
        let line = opening(for: session) + ClaudeSpeakable.spokenRedacted(text)
        // Whole, so scripts/tone-play.sh can replay it.
        Log.write("claude voice: said: \(line.prefix(800))")
        let language = ClaudeSpeakable.spokenLanguage(line, writtenFor: writtenFor)
        let voice = voicing(for: session, language: language, writtenFor: writtenFor, progress: true, tone: nil)
        speaker.say(line, style: voice.style, session: session, progress: true, localVoice: voice.local,
                    language: language)
    }
}

/// A Unix socket that hands each connection's bytes to `handler`.
final class SocketListener {
    private let fd: Int32
    private let path: String
    private let source: DispatchSourceRead

    init?(path: String, handler: @escaping (Data) -> Void) {
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            Log.write("claude voice: socket path is too long (\(path.utf8.count) of \(capacity) bytes)")
            return nil
        }
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            Log.write("claude voice: could not listen on \(path) — errno \(errno)")
            close(fd)
            return nil
        }
        chmod(path, 0o600)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        self.fd = fd
        self.path = path
        let queue = DispatchQueue(label: "parrotflow.claude-voice")
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { return }
                // Accepted sockets inherit O_NONBLOCK on macOS: a read before the hook wrote dropped the event.
                _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                var timeout = timeval(tv_sec: 1, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                var data = Data()
                var chunk = [UInt8](repeating: 0, count: 64 * 1024)
                while data.count < 8 * 1024 * 1024 {
                    let read = Darwin.read(client, &chunk, chunk.count)
                    guard read > 0 else { break }
                    data.append(chunk, count: read)
                }
                close(client)
                if !data.isEmpty { handler(data) }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        Log.write("claude voice: listening on \(path)")
    }

    deinit {
        source.cancel()
        unlink(path)
    }
}
