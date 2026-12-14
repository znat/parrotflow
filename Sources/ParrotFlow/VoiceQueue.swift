import Foundation

/// The coding agents' answers: the one playing, the ones waiting, and the last
/// ones heard. One list for every session, oldest first. Progress lines never
/// enter it.
struct VoiceQueue {

    /// Why the voice is held. It plays only when there is none.
    enum Hold: String {
        /// The Pause button.
        case user
        /// From hotkey down to the end of the dictation.
        case dictation
        /// Another app is using the mic: `CallState`.
        case call
    }

    /// A real answer as the agent wrote it, kept for a rewrite or a catch-up.
    struct Reply: Equatable {
        var request: String?
        /// Cleaned, its table rows kept.
        var reply: String
        var recap: String?
        var earlier: ClaudeSpeakable.Earlier?
        var language: String
        /// As written, for its own language.
        var written: String
        /// What is said without a model: the recap, else `ClaudeSpeakable.plainAnswer`.
        var plain: String
        var at = Date()
    }

    struct Entry: Equatable {
        let id: Int
        let session: String
        fileprivate(set) var text: String
        /// Split as `Speaker.say` splits, so a sentence index means the same in both.
        fileprivate(set) var sentences: [String]
        fileprivate(set) var style: Speaker.Style?
        fileprivate(set) var localVoice: String?
        /// Read from the text once, so a resumed or remade answer keeps its pack.
        fileprivate(set) var language: String
        let added: Date
        /// The sentence to start from: the one that was playing when it was held.
        fileprivate(set) var resume = 0
        /// Asked for from the menu: it plays through a pause or a call, not through a dictation.
        fileprivate(set) var asked = false
        /// Each sentence's samples, kept for a replay. Nil when not made in one go.
        fileprivate(set) var audio: [[Float]]?
        /// The answers it says: one, or several in a catch-up. None for a notification or a question.
        fileprivate(set) var replies: [Reply] = []
        /// `text` is the plain fallback until a model call fills it. It does not play before.
        fileprivate(set) var draft = false
        /// A catch-up the model wrote: its opener names the session.
        fileprivate(set) var opened = false

        var remaining: [String] { Array(sentences[resume...]) }
    }

    private(set) var playing: Entry?
    /// Next first: an answer held while playing goes back to the front.
    private(set) var waiting: [Entry] = []
    /// Newest first.
    private(set) var heard: [Entry] = []
    private(set) var holds: Set<Hold> = []
    /// Sessions paused one by one.
    private(set) var pausedSessions: Set<String> = []
    /// The one session whose answers play. Nil: no focus.
    private(set) var focus: String?

    /// Why one session's answers wait. Its notifications and questions still play.
    enum SessionHold: Equatable {
        case paused
        case focus(on: String)
    }
    static let heardLimit = 10
    /// Samples of `heard` audio kept in all: about 30 MB of Float. Past it, the oldest lose theirs.
    var audioLimit = 7_500_000

    private var lastID = 0
    /// Answers finished since the list started playing, for "2 of 3".
    private var played = 0
    /// The run playing now began when a hold let go of a list.
    private(set) var resumed = false
    /// `voice.catch_up`: after a pause or a call, a session's answers are said as one, one session at a time.
    var catchUp = false { didSet { if !catchUp { step = nil } } }

    /// After a pause or a call, with `catchUp`: one session's update at a time, oldest first. Nil otherwise.
    struct Step: Equatable {
        enum Phase { case playing, waitingForNext, caughtUp }
        enum Front {
            /// Resume or Next: the session's window comes to the front before its update plays.
            case owed
            case raised
            /// A pause that ran out: nobody asked, so no window moves.
            case none
        }
        var session: String
        /// From 1.
        var position: Int
        var phase = Phase.playing
        var front: Front
    }
    private(set) var step: Step?

    /// The playing answer's place in the run, and the run's length so far.
    var place: (position: Int, count: Int)? {
        playing == nil ? nil : (played + 1, played + 1 + unheld.count)
    }

    /// What waits to play: the waiting entries no session hold keeps.
    var unheld: [Entry] { waiting.filter { !isHeld($0) } }

    /// Another session's focus first: resuming alone would not let it speak.
    func sessionHold(_ session: String) -> SessionHold? {
        if let focus, focus != session { return .focus(on: focus) }
        return pausedSessions.contains(session) ? .paused : nil
    }

    /// An answer whose session is held. One asked for from the menu still plays.
    func isHeld(_ entry: Entry) -> Bool {
        !entry.asked && !entry.replies.isEmpty && sessionHold(entry.session) != nil
    }

    /// The answer playing is held now: stop it, then `takeBack`.
    var playingIsHeld: Bool { playing.map(isHeld) ?? false }

    /// The sessions whose updates wait, oldest first, past the one playing its update. Only answers
    /// count: a notification or a question plays when it comes.
    var stepsLeft: [String] {
        var sessions: [String] = []
        for entry in waiting where !entry.replies.isEmpty && !entry.asked && !isHeld(entry)
            && !sessions.contains(entry.session) {
            if step?.phase == .playing && entry.session == step?.session { continue }
            sessions.append(entry.session)
        }
        return sessions
    }

    /// Nil, and nothing queued, when the text has nothing to say. Every text that enters the
    /// queue loses its secrets here: it is logged and may go to a remote voice.
    @discardableResult
    mutating func add(
        session: String, text: String, style: Speaker.Style? = nil, localVoice: String? = nil,
        language: String = "en", at now: Date = Date(), reply: Reply? = nil, draft: Bool = false
    ) -> Int? {
        let text = ClaudeSpeakable.spokenRedacted(text)
        let sentences = ClaudeSpeakable.voiceSentences(text)
        guard !sentences.isEmpty else { return nil }
        lastID += 1
        var entry = Entry(id: lastID, session: session, text: text, sentences: sentences, style: style,
                          localVoice: localVoice, language: language, added: now)
        entry.replies = reply.map { [$0] } ?? []
        entry.draft = draft && reply != nil
        waiting.append(entry)
        return lastID
    }

    /// The answer due now, draft or not: nil while held, while one plays, or when none waits. During
    /// the steps, only the step's session's answers, once its window is in front.
    var due: Entry? {
        guard playing == nil else { return nil }
        return waiting.first { entry in
            if entry.asked { return holds.isSubset(of: [.user, .call]) }
            guard holds.isEmpty, !isHeld(entry) else { return false }
            guard let step, step.phase != .caughtUp, !entry.replies.isEmpty else { return true }
            return step.phase == .playing && entry.session == step.session && step.front != .owed
        }
    }

    /// The answer to say now. A draft waits for its text, and the rest wait behind it.
    mutating func startNext() -> Entry? {
        guard let next = due, !next.draft else { return nil }
        waiting.removeAll { $0.id == next.id }
        playing = next
        return playing
    }

    /// The step's window is in front: its update may play.
    mutating func raised() {
        if step?.front == .owed { step?.front = .raised }
    }

    /// Next update: the next session's turn. False when none waits.
    @discardableResult
    mutating func nextStep() -> Bool {
        guard let current = step, current.phase == .waitingForNext, let session = stepsLeft.first else { return false }
        step = Step(session: session, position: current.position + 1, front: .owed)
        return true
    }

    /// "All caught up" has been shown.
    mutating func endSteps() {
        if step?.phase == .caughtUp { step = nil }
    }

    /// The step's update is over once none of its session's answers waits or plays.
    private mutating func settle() {
        guard let current = step else { return }
        switch current.phase {
        case .playing:
            let update = { (entry: Entry) in
                entry.session == current.session && !entry.replies.isEmpty && !self.isHeld(entry)
            }
            guard !waiting.contains(where: update), !(playing.map(update) ?? false) else { return }
            let phase: Step.Phase = stepsLeft.isEmpty ? .caughtUp : .waitingForNext
            step?.phase = phase
        case .waitingForNext:
            if stepsLeft.isEmpty { step?.phase = .caughtUp }
        case .caughtUp:
            break
        }
    }

    /// A draft's text, written by a model. Nil keeps the plain fallback. False when `id` is gone.
    @discardableResult
    mutating func fill(
        _ id: Int, text: String?, style: Speaker.Style?, localVoice: String? = nil, language: String? = nil
    ) -> Bool {
        guard let index = waiting.firstIndex(where: { $0.id == id && $0.draft }) else { return false }
        let text = text.map(ClaudeSpeakable.spokenRedacted)
        let sentences = text.map(ClaudeSpeakable.voiceSentences) ?? []
        if let text, !sentences.isEmpty {
            waiting[index].text = text
            waiting[index].sentences = sentences
            waiting[index].opened = waiting[index].replies.count > 1
        }
        waiting[index].style = style
        waiting[index].localVoice = localVoice
        if let language { waiting[index].language = language }
        waiting[index].draft = false
        return true
    }

    func entry(_ id: Int) -> Entry? {
        ([playing].compactMap { $0 } + waiting + heard).first { $0.id == id }
    }

    /// `id` goes first and is asked: a heard answer again from its start, or a waiting one now.
    /// The one playing goes back in front of the rest, at `stoppedAt`. False when `id` is gone.
    @discardableResult
    mutating func ask(_ id: Int, stoppedAt sentence: Int? = nil) -> Bool {
        guard entry(id) != nil else { return false }
        putBack(stoppedAt: sentence)
        guard var asked = waiting.first(where: { $0.id == id }) ?? heard.first(where: { $0.id == id }) else {
            return false
        }
        waiting.removeAll { $0.id == id }
        asked.asked = true
        waiting.insert(asked, at: 0)
        return true
    }

    /// Progress lines are said only when no answer plays and nothing holds the voice or the session.
    func takesProgress(from session: String) -> Bool {
        holds.isEmpty && playing == nil && sessionHold(session) == nil
    }

    /// `stoppedAt`: the sentence that was playing, counted in `remaining`, as Speaker
    /// counts the line it was given. Nil when no sound had started.
    /// A pause or a call takes back every ask: those answers wait like the others.
    /// A pause or a call also ends the steps: the next resume starts them again from the oldest.
    mutating func hold(_ cause: Hold, stoppedAt sentence: Int? = nil) {
        holds.insert(cause)
        putBack(stoppedAt: sentence)
        guard cause != .dictation else { return }
        waiting.indices.forEach { waiting[$0].asked = false }
        step = nil
    }

    private mutating func putBack(stoppedAt sentence: Int?) {
        played = 0
        resumed = false
        guard var entry = playing else { return }
        if let sentence { entry.resume = min(entry.resume + max(sentence, 0), entry.sentences.count - 1) }
        waiting.insert(entry, at: 0)
        playing = nil
    }

    /// `raise`: you resumed, so each step brings its window to the front. A pause that ran out raises
    /// no window for the first step.
    mutating func release(_ cause: Hold, raise: Bool = false) {
        holds.remove(cause)
        if !unheld.isEmpty { resumed = true }
        guard catchUp, cause != .dictation, holds.isDisjoint(with: [.user, .call]) else { return }
        let queue = self
        gather { queue.sessionHold($0) == nil }
        step = stepsLeft.first.map { Step(session: $0, position: 1, front: raise ? .owed : .none) }
    }

    /// Its answers wait. The others keep playing.
    mutating func pause(session: String) {
        let before = self
        pausedSessions.insert(session)
        heldChanged(since: before, and: session)
    }

    /// Its answers play where they wait, two or more as one catch-up. No step: you are at its window.
    mutating func resume(session: String) {
        guard pausedSessions.remove(session) != nil else { return }
        gather(freed: session)
        settle()
    }

    /// Only `session` speaks. A focus elsewhere moves here; a pause of `session` ends. The steps under way
    /// stop: `endFocus` starts them again for the sessions held.
    mutating func focus(on session: String) {
        let before = self
        focus = session
        pausedSessions.remove(session)
        step = nil
        gather(freed: session)
        heldChanged(since: before)
    }

    /// The sessions it held catch up one at a time, as after a pause. Not while a pause or a call holds the
    /// voice: their release starts the steps. The steps under way take them at the end. `raise`: false when
    /// nobody asked, so no window moves.
    mutating func endFocus(raise: Bool = true) {
        guard let focused = focus else { return }
        focus = nil
        guard catchUp else { return }
        let queue = self
        gather { $0 != focused && queue.sessionHold($0) == nil }
        if holds.isDisjoint(with: [.user, .call]), step == nil || step?.phase == .caughtUp, let first = stepsLeft.first {
            step = Step(session: first, position: 1, front: raise ? .owed : .none)
        }
        settle()
    }

    /// The answer playing goes back in front, at `stoppedAt`, as for `hold`.
    mutating func takeBack(stoppedAt sentence: Int?) {
        putBack(stoppedAt: sentence)
        settle()
    }

    private mutating func gather(freed session: String) {
        if catchUp, sessionHold(session) == nil { gather { $0 == session } }
    }

    /// A session held now, and not `before`, loses its asks, as a pause takes back every ask. So does `paused`.
    private mutating func heldChanged(since before: VoiceQueue, and paused: String? = nil) {
        let queue = self
        let newly = { (session: String) in
            session == paused || queue.sessionHold(session) != nil && before.sessionHold(session) == nil
        }
        for index in waiting.indices where newly(waiting[index].session) { waiting[index].asked = false }
        if let session = playing?.session, newly(session) { playing?.asked = false }
        endRunIfIdle()
        settle()
    }

    /// Nothing plays and nothing left can: the next answer starts a new run.
    private mutating func endRunIfIdle() {
        guard playing == nil, unheld.isEmpty else { return }
        played = 0
        resumed = false
    }

    /// Per session, two or more answers become one draft where the oldest was, and the
    /// answers it covers leave the list. Notifications, questions and asks keep their place.
    private mutating func gather(_ sessions: (String) -> Bool) {
        var first: [String: Int] = [:]
        var kept: [Entry] = []
        for entry in waiting {
            guard !entry.replies.isEmpty, !entry.asked, sessions(entry.session) else {
                kept.append(entry)
                continue
            }
            guard let at = first[entry.session] else {
                first[entry.session] = kept.count
                kept.append(entry)
                continue
            }
            lastID += 1
            let replies = kept[at].replies + entry.replies
            let text = ClaudeSpeakable.spokenRedacted(replies.map(\.plain).joined(separator: " "))
            var merged = Entry(id: lastID, session: entry.session, text: text,
                               sentences: ClaudeSpeakable.voiceSentences(text),
                               style: nil, localVoice: kept[at].localVoice, language: kept[at].language,
                               added: kept[at].added)
            merged.replies = replies
            merged.draft = true
            kept[at] = merged
        }
        waiting = kept
    }

    /// Ignored unless `id` is the one playing: a late callback for a held answer. `audio`: every
    /// sentence, made in this one go. An answer heard before keeps its place in `heard`.
    mutating func finish(_ id: Int, audio: [[Float]]? = nil) {
        guard var entry = playing, entry.id == id else { return }
        entry.resume = 0
        entry.asked = false
        if let index = heard.firstIndex(where: { $0.id == id }) {
            heard[index].audio = heard[index].audio ?? audio
        } else {
            entry.audio = entry.audio ?? audio
            heard.insert(entry, at: 0)
            if heard.count > Self.heardLimit { heard.removeLast(heard.count - Self.heardLimit) }
        }
        var kept = 0
        for index in heard.indices {
            let size = heard[index].audio?.reduce(0) { $0 + $1.count } ?? 0
            if kept + size > audioLimit { heard[index].audio = nil } else { kept += size }
        }
        playing = nil
        played += 1
        endRunIfIdle()
        settle()
    }

    /// The one playing is heard, as if it had ended. During the steps, the rest of its session's
    /// update goes to the heard ones too.
    mutating func skip(audio: [[Float]]? = nil) {
        let skipped = playing
        if let skipped { finish(skipped.id, audio: audio) }
        guard let current = step, current.phase == .playing,
              skipped.map({ $0.session == current.session && !$0.asked }) ?? true else { return }
        let rest = waiting.filter { $0.session == current.session && !$0.replies.isEmpty }
        waiting.removeAll { entry in rest.contains { $0.id == entry.id } }
        for var entry in rest.reversed() {
            entry.draft = false
            entry.resume = 0
            heard.insert(entry, at: 0)
        }
        if heard.count > Self.heardLimit { heard.removeLast(heard.count - Self.heardLimit) }
        settle()
    }

    /// A new prompt in `session`: its answers, waiting or playing, are stale. Returns how many.
    @discardableResult
    mutating func drop(session: String) -> Int {
        let before = waiting.count
        waiting.removeAll { $0.session == session }
        var dropped = before - waiting.count
        if playing?.session == session {
            playing = nil
            dropped += 1
        }
        endRunIfIdle()
        settle()
        return dropped
    }
}

/// What a call did to the voice.
enum VoiceCall: Equatable {
    /// The app holds the voice: the `.call` hold.
    case on(String)
    /// It ended with answers waiting. The voice stays paused, `.user`, until resumed.
    case over
    /// Not now: still paused, and no pill.
    case dismissed
}

/// What the pill says about the voice.
enum VoicePill: Equatable {
    /// `status` is "2 waiting", "1 of 3" or nil.
    case speaking(name: String, status: String?, goToSession: Bool)
    case paused(waiting: Int)
    case call(app: String)
    case callOver(waiting: Int)
    /// A step's session is coming to the front, or its update is being written: "1 of 3" or nil.
    case catchingUp(name: String, status: String?)
    /// A step's update is over and nothing plays until Next update. `key` is the Skip key's, or nil.
    case nextUpdate(name: String, next: String, left: Int, key: String?)
    case caughtUp

    /// A dictation hold alone shows nothing: the recording pill has the screen.
    /// `name` gives a session's name, or nil to show nothing. A call shows only while answers wait.
    /// An answer asked for from the menu shows as speaking, even through a pause.
    static func of(
        _ queue: VoiceQueue, name: (String) -> String?, goToSession: Bool, call: VoiceCall? = nil, key: String? = nil
    ) -> VoicePill? {
        if let playing = queue.playing, playing.asked, let name = name(playing.session) {
            return .speaking(name: name, status: nil, goToSession: goToSession)
        }
        if queue.holds.contains(.user) {
            switch call {
            case .over? where queue.waiting.isEmpty: return nil
            case .over?: return .callOver(waiting: queue.waiting.count)
            case .dismissed?: return nil
            case .on?, nil: return .paused(waiting: queue.waiting.count)
            }
        }
        if queue.holds.contains(.call) {
            guard case .on(let app)? = call, !queue.waiting.isEmpty else { return nil }
            return .call(app: app)
        }
        guard queue.holds.isEmpty else { return nil }
        if let step = queue.step { return of(step, queue, name: name, key: key) }
        guard let playing = queue.playing, let name = name(playing.session) else { return nil }
        let place = queue.place.flatMap { queue.resumed && $0.count > 1 ? "\($0.position) of \($0.count)" : nil }
        return .speaking(name: name, status: place ?? waiting(queue.waiting.count), goToSession: goToSession)
    }

    /// A notification or a question that comes during the steps speaks with its own name and no place.
    private static func of(
        _ step: VoiceQueue.Step, _ queue: VoiceQueue, name: (String) -> String?, key: String?
    ) -> VoicePill? {
        let left = queue.stepsLeft
        let total = step.position + (step.phase == .playing ? left.count : 0)
        let place = total > 1 ? "\(step.position) of \(total)" : nil
        if let playing = queue.playing {
            return name(playing.session).map {
                .speaking(name: $0, status: step.phase == .playing && playing.session == step.session ? place : nil,
                          goToSession: false)
            }
        }
        guard let current = name(step.session) else { return nil }
        switch step.phase {
        case .playing: return .catchingUp(name: current, status: place)
        case .waitingForNext:
            return left.first.flatMap(name).map { .nextUpdate(name: current, next: $0, left: left.count, key: key) }
        case .caughtUp: return .caughtUp
        }
    }

    /// None when nothing waits.
    static func waiting(_ count: Int) -> String? { count > 0 ? "\(count) waiting" : nil }

    /// For the log and the test cases: "speaking a · 2 waiting · go to session", "paused · 3 waiting".
    var summary: String {
        switch self {
        case .speaking(let name, let status, let goTo):
            return (["speaking " + name, status] + [goTo ? "go to session" : nil]).compactMap { $0 }.joined(separator: " · ")
        case .paused(let waiting):
            return "paused · \(waiting) waiting"
        case .call(let app):
            return "paused · \(app) is using the mic"
        case .callOver(let waiting):
            return "call over · \(waiting) waiting"
        case .catchingUp(let name, let status):
            return ["catching up · " + name, status].compactMap { $0 }.joined(separator: " · ")
        case .nextUpdate(let name, let next, let left, let key):
            return ["\(name) · next update: \(next)", key, "\(left) left"].compactMap { $0 }.joined(separator: " · ")
        case .caughtUp:
            return "all caught up"
        }
    }
}

/// What one session's own pill shows: canvas "Voice Controls Bar", boards 6 and 7. Counts are answers,
/// a catch-up counting each it covers, except `speaking`'s, which counts what the main pill counts.
enum SessionVoice: Equatable {
    case idle
    case speaking(waiting: Int)
    case paused(waiting: Int)
    /// `speaking`: its answer is playing, so Skip applies.
    case inFocus(heldElsewhere: Int, speaking: Bool)
    case held(by: String, waiting: Int)

    /// A pause of a session in focus shows as paused: Resume brings the focus back.
    static func of(_ queue: VoiceQueue, session: String, name: (String) -> String) -> SessionVoice {
        let answers = { (mine: Bool) in
            queue.waiting.filter { ($0.session == session) == mine }.reduce(0) { $0 + $1.replies.count }
        }
        let speaking = queue.playing?.session == session
        switch queue.sessionHold(session) {
        case .focus(let other)?: return .held(by: name(other), waiting: answers(true))
        case .paused?: return .paused(waiting: answers(true))
        case nil where queue.focus == session: return .inFocus(heldElsewhere: answers(false), speaking: speaking)
        case nil: return speaking ? .speaking(waiting: queue.waiting.count) : .idle
        }
    }

    /// For the log and the test cases: "in focus · 3 held elsewhere · speaking", "held by b · 1 waiting".
    var summary: String {
        switch self {
        case .idle: return "idle"
        case .speaking(let waiting): return "speaking · \(waiting) waiting"
        case .paused(let waiting): return "paused · \(waiting) waiting"
        case .inFocus(let held, let speaking):
            return "in focus · \(held) held elsewhere" + (speaking ? " · speaking" : "")
        case .held(let name, let waiting): return "held by \(name) · \(waiting) waiting"
        }
    }
}
