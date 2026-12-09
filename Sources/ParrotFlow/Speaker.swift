import AVFoundation
import FluidAudio

/// Says text one sentence at a time, so the first words play while the rest
/// are still being made. PocketTTS on this Mac, or `remote` for a line that
/// has a style, with PocketTTS taking over any sentence the remote one fails
/// on. PocketTTS streams: a sentence arrives in pieces, and they play back to
/// back. Each PocketTTS pack speaks one language: a line goes to its language's
/// pack once loaded, to English until then.
///
/// Used from the main queue. The async methods are `@MainActor`: without it
/// they run off the main thread and race the rest of the state.
final class Speaker {

    /// The remote voice's speed. PocketTTS has none.
    var speed: Float = 1.0
    var remote: ModelSpec?
    var localVoice = PocketTtsConstants.defaultVoice
    /// Where PocketTTS runs. Off the GPU, it does not wait on a local model there.
    var localPlacement: PocketTtsModelPlacement = .gpu {
        didSet {
            if localPlacement != oldValue {
                packs = [:]
                loading = [:]
            }
        }
    }

    /// A remote voice and tone for one line. PocketTTS ignores both.
    struct Style: Equatable {
        var voice: String
        var tone: String?
    }
    /// Called on the main queue when the session being heard changes; nil when silent.
    var onSpeakingSession: ((String?) -> Void)?
    /// The output's loudness (RMS), on the main queue, about 45 times a second.
    var onLevel: ((Float) -> Void)?
    /// A line that `say` returned has left: played, dropped, or none of it could be made. Not called after `stop`.
    var onLineDone: ((Int) -> Void)?
    /// A sentence made whole for a line `say` returned: the line, the sentence's index in it, its samples.
    var onSentence: ((Int, Int, [Float]) -> Void)?
    /// Takes the audio instead of the speakers, as fast as it is made.
    var sink: (([Float]) -> Void)?

    var isSpeaking: Bool { !scheduled.isEmpty || !ready.isEmpty || !lines.isEmpty || synthesizing }
    private(set) var speakingSession: String? {
        didSet { if speakingSession != oldValue { onSpeakingSession?(speakingSession) } }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private var packs: [PocketTtsLanguage: PocketTtsManager] = [:]
    private var loading: [PocketTtsLanguage: Task<PocketTtsManager, Error>] = [:]
    private var lastUsed: [PocketTtsLanguage: Date] = [:]
    /// Offline, each line would start the download again.
    private var failedAt: [PocketTtsLanguage: Date] = [:]
    /// Its files appear before the download ends, so `VoicePack.onDisk` cannot tell.
    private var downloading: Set<PocketTtsLanguage> = []
    /// Sentences that were not made whole.
    private(set) var unmade = 0
    /// Packs deleted after a failed load: once per run, so a pack that never loads cannot loop on 1.6 GB.
    private var refetched: Set<PocketTtsLanguage> = []
    /// FluidAudio's cache root; nil is `~/.cache/fluidaudio`.
    var cache: URL?
    /// French 24L adds about 800 MB to English's 400, so a pack other than English goes after this long unused.
    private let packIdle: TimeInterval = 600

    /// One spoken line: its sentences, in order, and whose it is.
    private struct Line {
        var id: Int
        var session: String
        var progress: Bool
        var style: Style?
        /// The local voice for this line, when the session has its own.
        var localVoice: String?
        /// Picks the PocketTTS pack.
        var language: String
        var sentences: [String]
        /// Made before, one per sentence: played as it is, no voice called.
        var audio: [[Float]]?
        /// The next sentence to make.
        var next = 0
    }
    private struct Chunk {
        var seq: Int
        var line: Int
        var sentence: Int
        var session: String
        var progress: Bool
        var samples: [Float]
    }
    /// Lines with sentences still to make, oldest first.
    private var lines: [Line] = []
    /// Made and waiting to play, in order.
    private var ready: [Chunk] = []
    /// Handed to the player, all from one line, oldest first.
    private var scheduled: [Chunk] = []
    private var nextChunk = 0
    /// The sentence being made, so a drop that lands meanwhile still applies.
    private var inFlight: (line: Int, sentence: Int, session: String, progress: Bool)?
    private var inFlightDropped = false
    private var lastPlayed: (session: String, ended: Date)?
    private var nextLine = 0
    /// Lines said and not yet reported to `onLineDone`.
    private var open: Set<Int> = []
    /// Bumped by `stop()`, so work started before it drops its result.
    private var generation = 0
    private var synthesizing = false
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var engineStop: DispatchWorkItem?
    /// Between two sessions, so one does not run into the other.
    private let handover: TimeInterval = 0.5

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for index in 0..<Int(buffer.frameLength) { sum += data[index] * data[index] }
            let rms = (sum / Float(buffer.frameLength)).squareRoot()
            DispatchQueue.main.async { self?.onLevel?(rms) }
        }
    }

    @discardableResult
    func say(
        _ text: String, style: Style? = nil, session: String = "", progress: Bool = false, localVoice: String? = nil,
        language: String
    ) -> Int? {
        say(sentences: ClaudeSpeakable.sentences(ClaudeSpeakable.speakable(text)), style: style, session: session,
            progress: progress, localVoice: localVoice, language: language)
    }

    /// Already split, so a sentence index means the same to the caller. `audio`, one per sentence, plays
    /// instead of making them.
    @discardableResult
    func say(
        sentences: [String], style: Style? = nil, session: String = "", progress: Bool = false,
        localVoice: String? = nil, language: String, audio: [[Float]]? = nil
    ) -> Int? {
        guard !sentences.isEmpty else { return nil }
        nextLine += 1
        lines.append(Line(id: nextLine, session: session, progress: progress, style: style, localVoice: localVoice,
                          language: language, sentences: sentences, audio: audio?.count == sentences.count ? audio : nil))
        open.insert(nextLine)
        if !synthesizing { synthesize(generation) }
        return nextLine
    }

    /// Stops everything, now. Returns the line that was playing and the first
    /// of its sentences not heard in full: the one playing, else the one being
    /// made. Nil when nothing was said.
    func pause() -> (line: Int, sentence: Int)? {
        let at = scheduled.first.map { ($0.line, $0.sentence) }
            ?? inFlight.flatMap { inFlightDropped ? nil : ($0.line, $0.sentence) }
            ?? lines.first.map { ($0.id, $0.next) }
        stop()
        return at
    }

    /// Everything, now.
    func stop() {
        generation += 1
        open.removeAll()
        lines.removeAll()
        ready.removeAll()
        synthesizing = false
        scheduled.removeAll()
        inFlight = nil
        if engine.isRunning { player.stop() }
        finishIfIdle()
    }

    /// One session's lines, queued or playing. Other sessions keep their place.
    func stop(session: String) {
        drop { $0 == session } progress: { _ in true }
    }

    /// Progress lines give way to an answer.
    func dropProgress() {
        drop { _ in true } progress: { $0 }
    }

    private func drop(session matches: (String) -> Bool, progress kind: (Bool) -> Bool) {
        lines.removeAll { matches($0.session) && kind($0.progress) }
        ready.removeAll { matches($0.session) && kind($0.progress) }
        if let making = inFlight, matches(making.session), kind(making.progress) { inFlightDropped = true }
        if let playing = scheduled.first, matches(playing.session), kind(playing.progress) {
            scheduled.removeAll()
            player.stop()
            pump()
        }
        finishIfIdle()
    }

    @MainActor func waitUntilIdle() async {
        guard isSpeaking else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    /// Loads a pack now, so the first line in its language is not the one that pays for it. English by default.
    @discardableResult @MainActor func warm(_ language: String = "en") async -> Bool {
        (try? await loaded(VoicePack.pack(for: language) ?? .english)) != nil
    }

    /// Its pack is loaded: a line in it is said in its own language.
    func ready(_ language: String) -> Bool { Self.ready(language, loaded: Set(packs.keys)) }

    static func ready(_ language: String, loaded: Set<PocketTtsLanguage>) -> Bool {
        VoicePack.pack(for: language).map { $0 == .english || loaded.contains($0) } ?? false
    }

    /// Starts loading `language`'s pack when it is on this Mac, or when `download` allows fetching it.
    func prepare(_ language: String, download: Bool) {
        guard let pack = VoicePack.pack(for: language), pack != .english, packs[pack] == nil, loading[pack] == nil,
              !failedLately(pack) else { return }
        let present = VoicePack.onDisk(pack, configured: localPlacement, cache: cache)
        guard download || present else { return }
        if !present { downloading.insert(pack) }
        Log.write("claude voice: loading the \(ClaudeSpeakable.languageName(language)) voice ("
            + VoicePack.describe(pack, configured: localPlacement) + ")")
        Task { @MainActor in
            _ = try? await loaded(pack)
            downloading.remove(pack)
        }
    }

    private func failedLately(_ pack: PocketTtsLanguage) -> Bool {
        failedAt[pack].map { Date().timeIntervalSince($0) < 300 } ?? false
    }

    /// The pack that says a line in `language`, and why it is not that language's own.
    /// A pack on disk is waited for: English would mispronounce the line.
    static func localPack(
        for language: String, loaded: Set<PocketTtsLanguage>, loading: Set<PocketTtsLanguage>,
        onDisk: Set<PocketTtsLanguage>
    ) -> (pack: PocketTtsLanguage, why: String?) {
        let name = ClaudeSpeakable.languageName(language)
        guard let pack = VoicePack.pack(for: language) else { return (.english, "no local voice speaks \(name)") }
        if pack == .english || loaded.contains(pack) || onDisk.contains(pack) { return (pack, nil) }
        return (.english, "the \(name) voice is " + (loading.contains(pack) ? "still loading" : "not loaded"))
    }

    @MainActor private func loaded(_ pack: PocketTtsLanguage) async throws -> PocketTtsManager {
        if let made = packs[pack] { return made }
        let configured = localPlacement
        let task: Task<PocketTtsManager, Error>
        if let running = loading[pack] {
            task = running
        } else {
            let voice = VoicePack.speaks(localVoice, pack) ? localVoice : VoicePack.voice(of: pack)
            let placement = VoicePack.placement(configured, for: pack)
            let precision = VoicePack.precision(pack)
            let described = VoicePack.describe(pack, configured: configured)
            let cache = cache
            task = Task { () throws -> PocketTtsManager in
                let started = Date()
                let made = PocketTtsManager(defaultVoice: voice, language: pack, directory: cache,
                                            precision: precision, placement: placement)
                try await made.initialize()
                Log.write(String(format: "claude voice: PocketTTS ready in %.1fs (voice %@, %@)",
                                 Date().timeIntervalSince(started), voice, described))
                return made
            }
            loading[pack] = task
        }
        let result = await task.result
        // A placement change during the load clears `loading`: that load is dropped and the new one used.
        guard configured == localPlacement else { return try await loaded(pack) }
        if loading[pack] == task {
            loading[pack] = nil
            packs[pack] = try? result.get()
            failedAt[pack] = packs[pack] == nil ? Date() : nil
            if case .failure(let error) = result { refetchIfBroken(pack, error) }
            used(pack)
        }
        return try result.get()
    }

    /// Deletes a pack whose files failed to load, so the next line in its language downloads it again.
    private func refetchIfBroken(_ pack: PocketTtsLanguage, _ error: Error) {
        guard pack != .english, let folder = VoicePack.folder(pack, cache: cache) else { return }
        let failure = VoicePack.failure(of: error)
        let free = (try? folder.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage.map { Double($0) / 1e9 } ?? 0
        let name = Self.languageName(of: pack)
        let damaged = VoicePack.damaged(pack, configured: localPlacement, cache: cache)
        if let why = VoicePack.refetch(pack, failure: failure, damaged: damaged, freeGB: free,
                                       before: refetched.contains(pack)) {
            Log.write("claude voice: the \(name) voice did not load, its files are kept: \(why) — "
                + Self.describe(error))
            return
        }
        refetched.insert(pack)
        do {
            try FileManager.default.removeItem(at: folder)
            failedAt[pack] = nil
            Log.write("claude voice: the \(name) voice did not load, its files are removed and fetched again — "
                + (damaged.map { "\($0); " } ?? "") + Self.describe(error))
        } catch {
            Log.write("claude voice: the \(name) voice's files could not be removed — \(error.localizedDescription)")
        }
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(error.localizedDescription) (\(ns.domain) \(ns.code))"
    }

    private static func languageName(of pack: PocketTtsLanguage) -> String {
        VoicePack.packs.first { $0.value == pack }.map { ClaudeSpeakable.languageName($0.key) } ?? pack.rawValue
    }

    private func used(_ pack: PocketTtsLanguage) {
        guard pack != .english else { return }
        lastUsed[pack] = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + packIdle + 1) { [weak self] in
            guard let self, let last = self.lastUsed[pack], Date().timeIntervalSince(last) >= self.packIdle else { return }
            self.release(pack, why: "unused for \(Int(self.packIdle / 60)) minutes")
        }
    }

    /// Unloads a pack. The next line in its language loads it again.
    func release(_ pack: PocketTtsLanguage, why: String) {
        guard packs.removeValue(forKey: pack) != nil else { return }
        lastUsed[pack] = nil
        Log.write("claude voice: unloaded \(pack.rawValue), \(why)")
    }

    /// Makes the next sentence while the one before plays.
    private func synthesize(_ started: Int) {
        synthesizing = true
        Task { @MainActor in
            while started == generation, let line = lines.first {
                let index = line.next
                let sentence = line.sentences[index]
                if index + 1 < line.sentences.count { lines[0].next += 1 } else { lines.removeFirst() }
                inFlight = (line.id, index, line.session, line.progress)
                inFlightDropped = false
                var made: [Float] = []
                let emit: @MainActor ([Float]) -> Bool = { samples in
                    guard started == self.generation, !self.inFlightDropped, !samples.isEmpty else { return false }
                    made += samples
                    self.nextChunk += 1
                    self.ready.append(Chunk(seq: self.nextChunk, line: line.id, sentence: index,
                                            session: line.session, progress: line.progress, samples: samples))
                    self.pump()
                    return true
                }
                if let audio = line.audio {
                    _ = emit(audio[index])
                } else if await make(sentence, style: line.style, localVoice: line.localVoice, language: line.language,
                                     emit: emit) {
                    if started == generation, !inFlightDropped, !made.isEmpty { onSentence?(line.id, index, made) }
                } else {
                    unmade += 1
                }
                guard started == generation else { return }
                inFlight = nil
                finishIfIdle()
            }
            guard started == generation else { return }
            synthesizing = false
            finishIfIdle()
        }
    }

    /// Hands the sentence's audio to `emit`, in pieces as they are made.
    /// `emit` says false once the line is dropped. False when the sentence was not made whole.
    @MainActor private func make(
        _ sentence: String, style: Style?, localVoice lineVoice: String?, language: String,
        emit: @escaping @MainActor ([Float]) -> Bool
    ) async -> Bool {
        if let remote, let style {
            // A stream that breaks after its first piece would be said twice
            // if PocketTTS took the whole sentence.
            var started = false
            let tracked: @MainActor ([Float]) -> Bool = { samples in
                started = true
                return emit(samples)
            }
            do {
                let timing = try await RemoteSpeech.stream(
                    sentence, voice: style.voice, tone: style.tone, speed: speed, config: remote, emit: tracked
                )
                Log.write(String(format: "claude voice: %@ (%@) first sound %.2fs, %d chars in %.2fs, %@ at %d Hz",
                                 remote.name, style.voice, timing.firstAudio, sentence.count, timing.total,
                                 timing.contentType, timing.rate))
                return true
            } catch where started {
                Log.write("claude voice: \(remote.name) stopped part way, the rest is skipped — "
                    + error.localizedDescription)
                return false
            } catch {
                Log.write("claude voice: \(remote.name) failed, PocketTTS takes this one — "
                    + error.localizedDescription)
            }
        }
        let own = VoicePack.pack(for: language)
        let onDisk = Set([own].compactMap { $0 }.filter {
            $0 != .english && packs[$0] == nil && !downloading.contains($0) && !failedLately($0)
                && VoicePack.onDisk($0, configured: localPlacement, cache: cache)
        })
        var (pack, why) = Self.localPack(for: language, loaded: Set(packs.keys), loading: Set(loading.keys),
                                         onDisk: onDisk)
        if let why { Log.write("claude voice: \(why), English says \"\(sentence.prefix(60))\"") }
        if !onDisk.isEmpty {
            Log.write("claude voice: waiting for the \(ClaudeSpeakable.languageName(language)) voice to load")
            if (try? await loaded(pack)) == nil {
                Log.write("claude voice: the \(ClaudeSpeakable.languageName(language)) voice did not load, "
                    + "English says \"\(sentence.prefix(60))\"")
                pack = .english
            }
        }
        let described = VoicePack.describe(pack, configured: localPlacement)
        do {
            let manager = try await loaded(pack)
            used(pack)
            let begun = Date()
            let wanted = lineVoice ?? localVoice
            let speaking = VoicePack.speaks(wanted, pack) ? wanted : VoicePack.voice(of: pack)
            // A stream that never ends would hold every line queued behind it.
            let limit = 6 + 0.12 * Double(sentence.count)
            let first: TimeInterval?
            do {
                first = try await withThrowingTaskGroup(of: TimeInterval?.self) { group in
                    group.addTask {
                        var first: TimeInterval?
                        var piece: [Float] = []
                        for try await frame in try await manager.synthesizeStreaming(text: sentence, voice: speaking) {
                            try Task.checkCancellation()
                            piece += frame.samples
                            // About 160 ms per piece: fewer hand-offs, and the first words still start early.
                            if piece.count >= 3_840 {
                                if first == nil { first = Date().timeIntervalSince(begun) }
                                guard await emit(piece) else { return first }
                                piece.removeAll(keepingCapacity: true)
                            }
                        }
                        if !piece.isEmpty { _ = await emit(piece) }
                        return first
                    }
                    group.addTask {
                        try await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                        throw CancellationError()
                    }
                    let result = try await group.next() ?? nil
                    group.cancelAll()
                    return result
                }
            } catch is CancellationError {
                Log.write(String(format: "claude voice: PocketTTS (%@, %@) did not finish \"%@\" in %.0fs, skipped",
                                 speaking, described, String(sentence.prefix(60)), limit))
                packs[pack] = nil
                return false
            }
            Log.write(String(format: "claude voice: PocketTTS (%@, %@) first sound %.2fs, %d chars in %.2fs",
                             speaking, described, first ?? Date().timeIntervalSince(begun),
                             sentence.count,
                             Date().timeIntervalSince(begun)))
            return true
        } catch {
            Log.write("claude voice: PocketTTS failed on \"\(sentence.prefix(60))\" — \(error.localizedDescription)")
            return false
        }
    }

    /// Starts the next line when nothing plays, after a pause when the session
    /// changes; queues the rest of the playing line back to back.
    private func pump() {
        if scheduled.isEmpty {
            guard !ready.isEmpty else { return }
            var chunk = ready.removeFirst()
            if let last = lastPlayed, last.session != chunk.session, Date().timeIntervalSince(last.ended) < 2 {
                chunk.samples = [Float](repeating: 0, count: Int(handover * 24_000)) + chunk.samples
            }
            schedule(chunk)
        }
        while let next = ready.first, next.line == scheduled.last?.line {
            schedule(ready.removeFirst())
        }
    }

    private func schedule(_ chunk: Chunk) {
        scheduled.append(chunk)
        speakingSession = chunk.session
        let started = generation
        play(chunk.samples) { [weak self] in
            guard let self, started == self.generation, self.scheduled.first?.seq == chunk.seq else { return }
            self.scheduled.removeFirst()
            if self.scheduled.isEmpty { self.lastPlayed = (chunk.session, Date()) }
            self.pump()
            self.finishIfIdle()
        }
    }

    private func play(_ samples: [Float], done: @escaping () -> Void) {
        if let sink {
            sink(samples)
            return DispatchQueue.main.async { done() }
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return done() }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        engineStop?.cancel()
        if !engine.isRunning {
            do { try engine.start() } catch {
                Log.write("claude voice: audio output did not start — \(error.localizedDescription)")
                return done()
            }
        }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            DispatchQueue.main.async { done() }
        }
        if !player.isPlaying { player.play() }
    }

    /// Audio still to come for this session: queued, being made, or ready.
    private func hasMore(_ session: String) -> Bool {
        lines.contains { $0.session == session } || ready.contains { $0.session == session }
            || (inFlight?.session == session && !inFlightDropped)
    }

    private func finishIfIdle() {
        // Before the idle check, so a line said from `onLineDone` keeps the voice busy.
        let live = Set(lines.map(\.id) + ready.map(\.line) + scheduled.map(\.line)
                       + (inFlightDropped ? [] : [inFlight?.line].compactMap { $0 }))
        let done = open.subtracting(live)
        open.formIntersection(live)
        done.sorted().forEach { onLineDone?($0) }
        guard !isSpeaking else {
            // Silent while another session's line is made: nobody is heard, so the glow goes.
            if scheduled.isEmpty, let session = speakingSession, !hasMore(session) { speakingSession = nil }
            return
        }
        speakingSession = nil
        let waiters = idleWaiters
        idleWaiters.removeAll()
        waiters.forEach { $0.resume() }
        // Idle output keeps the audio device awake, so let it go after a pause.
        let stopping = DispatchWorkItem { [weak self] in
            guard let self, !self.isSpeaking else { return }
            self.player.stop()
            self.engine.stop()
        }
        engineStop = stopping
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: stopping)
    }
}
