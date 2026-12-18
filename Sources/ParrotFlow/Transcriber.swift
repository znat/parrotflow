import AVFoundation
import FluidAudio
import Foundation

/// Parakeet TDT v3 transcription. Models are downloaded on first use.
///
/// Acoustic vocabulary boosting was tried and removed. Measured against the
/// recordings on disk it altered 48 of 50 transcripts that contained none of
/// its terms — "Hey there, my name is Nathan." became "Matthieu my name is
/// Nathan." — on the streaming path, on the batch path FluidAudio's own
/// benchmark uses, and with the similarity threshold swept to 0.90. It is
/// built for long-form audio with hundreds of domain terms, where 15% WER is
/// an acceptable price; a four-word list against ordinary speech is the
/// opposite case. `transcription.replacements` does the job instead.
@available(macOS 14, *)
actor Transcriber {

    enum Status: Equatable {
        case idle
        /// `blocking` is false for a fetch no dictation is waiting on. The
        /// sentence model is fetched in the background, so the pill must not
        /// say a dictation is stuck behind it and the setup window must not
        /// say the speech model is still coming.
        case downloading(String, blocking: Bool)
        case loading
        case ready
        case failed(String)
    }

    private(set) var status: Status = .idle

    /// The two rows the setup screen draws for this file. `blocking` is read
    /// back out where the status is set, so a row's severity and the flag on
    /// `Status.downloading` cannot drift apart.
    static let speechDownload = ModelDownload(
        id: "speech", name: "Parakeet TDT 0.6B v3", megabytes: 461, peak: 461,
        group: .sound, blocking: true,
        costOfFailure: "nothing transcribes without it"
    )

    static let voiceDownload = ModelDownload(
        id: "voice-detector", name: "Silero VAD", megabytes: 1, peak: 1,
        group: .sound, blocking: true,
        costOfFailure: "dictation runs without it, transcribing the whole clip"
            + " rather than only where you spoke"
    )

    private var vad: VadManager?
    private var models: AsrModels?

    /// The download in flight, if any. Actor isolation stops a torn read or
    /// write of `models`/`vad`, but not two callers both finding them nil on
    /// either side of the same `await` — an eager warm-up at launch racing
    /// the first dictation's own call, say. A caller that arrives mid-load
    /// joins this task instead of starting a second download.
    private var loadingModels: Task<AsrModels, Error>?
    private var loadingVad: Task<VadManager?, Error>?

    /// Reported on the main queue so the menu bar can show download progress.
    nonisolated let onStatusChange: @Sendable (Status) -> Void

    init(onStatusChange: @escaping @Sendable (Status) -> Void = { _ in }) {
        self.onStatusChange = onStatusChange
    }

    private func setStatus(_ new: Status) {
        status = new
        onStatusChange(new)
    }

    // MARK: - Model loading

    /// Downloads and loads models if needed. Safe to call repeatedly, and
    /// safe to call concurrently: overlapping callers converge on the same
    /// in-progress load instead of racing separate downloads.
    func prepare(config: Config) async throws {
        if models == nil {
            models = try await loadModels()
        }

        if config.audio.speechGate, vad == nil {
            vad = try await loadVad()
        }

        setStatus(.ready)
    }

    private func loadModels() async throws -> AsrModels {
        if let loadingModels { return try await loadingModels.value }
        let row = Self.speechDownload
        setStatus(.downloading("speech model", blocking: row.blocking))
        // Before the first percentage, which does not arrive for a copy that
        // is already on disk.
        ModelDownloads.report(row.id, .downloading(percent: nil))
        let task = Task<AsrModels, Error> {
            try await AsrModels.downloadAndLoad(
                progressHandler: { [weak self] progress in
                    guard let self else { return }
                    Task { await self.reportDownload("speech model", progress) }
                }
            )
        }
        loadingModels = task
        defer { loadingModels = nil }
        do {
            let loaded = try await task.value
            ModelDownloads.report(row.id, .installed)
            return loaded
        } catch {
            ModelDownloads.report(
                row.id, .failed(ModelDownloads.failure(error, needs: row.peakLabel))
            )
            throw error
        }
    }

    /// Deletes the speech model, so the next `prepare` fetches it again.
    ///
    /// `AsrModels.downloadAndLoad` skips the download when the files are there,
    /// so a copy that will not load is handed back to the loader for ever
    /// unless the bytes go first. FluidAudio's cache is shared with the other
    /// build of this app; a copy that will not load is broken for both, so
    /// throwing it away repairs both.
    static func discardSpeechModel() {
        let cache = AsrModels.defaultCacheDirectory()
        do {
            try FileManager.default.removeItem(at: cache)
            Log.write("speech model: deleted the damaged copy at \(cache.path)")
        } catch {
            Log.write("speech model: could not delete \(cache.path)"
                + " — \(error.localizedDescription)")
        }
    }

    /// The same, for the voice detector. Its own folder in the same cache.
    static func discardVoiceDetector() {
        let cache = MLModelConfigurationUtils.defaultModelsDirectory(for: .vad)
        do {
            try FileManager.default.removeItem(at: cache)
            Log.write("voice detector: deleted the damaged copy at \(cache.path)")
        } catch {
            Log.write("voice detector: could not delete \(cache.path)"
                + " — \(error.localizedDescription)")
        }
    }

    private func loadVad() async throws -> VadManager? {
        if let loadingVad { return try await loadingVad.value }
        let row = Self.voiceDownload
        setStatus(.downloading("voice detector", blocking: row.blocking))
        ModelDownloads.report(row.id, .downloading(percent: nil))
        let task = Task<VadManager?, Error> {
            do {
                let vad = try await VadManager(config: .default)
                ModelDownloads.report(row.id, .installed)
                return vad
            } catch {
                // Swallowed, as it always was: without the gate the app
                // transcribes everything rather than nothing. The row says so.
                Log.write("speech gate: VAD unavailable; transcribing everything")
                ModelDownloads.report(
                    row.id, .failed(ModelDownloads.failure(error, needs: row.peakLabel))
                )
                return nil
            }
        }
        loadingVad = task
        defer { loadingVad = nil }
        return try await task.value
    }

    /// One decode of silence, so the first real clip does not pay for the
    /// graph being run for the first time.
    ///
    /// `prepare` loads the weights and stops there. Core ML compiles and lays
    /// out its kernels on the first inference, and over the archive that shows
    /// up as the first dictation after a gap being slower: 0.074s of processing
    /// per second of audio on the 20 dictations that opened a session, against
    /// 0.046s on the other 849, and 0.30s on the worst one.
    ///
    /// A second of silence rather than a real clip. The encoder is the part
    /// that compiles and it runs on whatever it is given; the decoder runs its
    /// frames too and commits nothing, which is the point.
    ///
    /// Nothing waits on this and nothing reads its result. A failure is logged
    /// and dropped: the first dictation is then as slow as it is today.
    func warmDecode() async {
        guard let models else { return }
        let started = Date()
        let asr = AsrManager(models: models)
        var state = await TdtDecoderState.make(decoderLayers: asr.decoderLayerCount)
        let silence = [Float](repeating: 0, count: Int(Self.sampleRate))
        do {
            _ = try await asr.transcribe(silence, decoderState: &state)
            Log.write(String(
                format: "transcriber: warm decode in %.2fs", Date().timeIntervalSince(started)
            ))
        } catch {
            Log.write("transcriber: warm decode failed — \(error.localizedDescription)")
        }
    }

    private var lastReportedPercent: Int = -1

    private func reportDownload(_ label: String, _ progress: DownloadProgress) {
        // The handler fires far more often than the percentage changes; without
        // this the status churns hundreds of times per point.
        let percent = Int((progress.fractionCompleted * 100).rounded())
        guard percent != lastReportedPercent else { return }
        lastReportedPercent = percent
        setStatus(.downloading("\(label) \(percent)%", blocking: Self.speechDownload.blocking))
        ModelDownloads.report(Self.speechDownload.id, .downloading(percent: percent))
    }

    /// The sound model fetch, once per process. Cleared when it fails, so the
    /// next dictation tries again.
    private var soundModelFetch: Task<Void, Never>?
    private var soundModelRunning = false

    /// Starts the grapheme-to-phoneme download and does not wait for it.
    ///
    /// 81 MB, and the vocabulary's sound pass is the only thing that reads it.
    /// Parking a dictation behind it would cost the dictation and buy nothing:
    /// the pass simply proposes nothing until the model is there, which is
    /// what it already does on a machine with neither ear.
    private func warmSoundModel() {
        guard soundModelFetch == nil else { return }
        soundModelRunning = true
        soundModelFetch = Task { [weak self] in
            guard let self else { return }
            var failed = false
            do {
                try await NeuralPhonemes.download { label in
                    Task { await self.reportSoundModel(label) }
                }
            } catch {
                Log.write("sound model: \(error.localizedDescription);"
                    + " names are matched by spelling until it arrives")
                failed = true
            }
            await self.finishSoundModel(failed: failed)
        }
    }

    private func reportSoundModel(_ label: String) {
        guard soundModelRunning else { return }
        onStatusChange(.downloading(label, blocking: NeuralPhonemes.soundDownload.blocking))
    }

    private func finishSoundModel(failed: Bool) {
        soundModelRunning = false
        if failed { soundModelFetch = nil }
        restoreStatusIfIdle()
    }

    /// Puts the ordinary status back, but only when no fetch is still running.
    ///
    /// Several downloads can be in flight at once, and each used to restore the
    /// status on its own. The first to finish then wiped the other's
    /// percentage out of the menu bar, and the one somebody was watching
    /// appeared to stall.
    private func restoreStatusIfIdle() {
        guard !soundModelRunning else { return }
        onStatusChange(status)
    }

    // MARK: - Transcription

    /// What the decoder made of one clip, for a surface that draws it.
    struct Decode: Sendable {
        /// The decoder's own words with their scores, before any stage
        /// rewrote them.
        let words: [Trace.Word]
        /// Its one score for the whole utterance. Read by
        /// `Confidence.warning`, which needs a decode to be poor overall before
        /// it will name a word. It is not shown: see `OfferContent`.
        let confidence: Float
        /// The terms the vocabulary pass wrote into the text.
        let vocabulary: [String]
    }

    /// Transcribes a finished recording. Returns the cleaned-up text.
    ///
    /// `heard` is handed what the decoder made of the clip — see `Decode`.
    /// Handed over rather than read back off `Trace` for the same reason
    /// the scope values below are: the collector is only bound when somebody
    /// asked for a trace, and a feature that worked on the runs you are watching
    /// and stopped on the runs you are not would be worse than no feature.
    ///
    /// - Parameter press: Which hotkey press this clip came from, published to
    ///   the pipeline as `press.run`. It is how a stage reaches what was read
    ///   at *its own* press: dictations overlap, so a stage that took the
    ///   newest capture would describe the wrong field. Nil off the hotkey
    ///   path, where there is no press to belong to.
    func transcribe(
        url: URL, config: Config, app: Pipeline.App? = nil, press: Int? = nil,
        progress: (@Sendable (String) -> Void)? = nil,
        heard: (@Sendable (Decode) -> Void)? = nil
    ) async throws -> String {
        // A span, not only a number. This is the largest thing on a cold
        // dictation — 29.9s measured on the first one after a launch — and
        // recorded as a field it left the timeline with a half-minute hole in
        // it where the whole wait was, which reads as nothing having happened.
        let loading = Date()
        let span = Trace.current?.open("load models", kind: .load)
        try await prepare(config: config)
        let loaded = Date().timeIntervalSince(loading)
        // Only when it actually loaded. A stage timed against a cold start is
        // not comparable with one timed against a warm process, and the two
        // look identical without this.
        if loaded > 0.05 {
            Trace.current?.recordPrepare(loaded)
            span?.close(String(format: "%.1fs cold", loaded))
        } else {
            span?.close("warm")
        }

        var gated: SpeechGate?
        if config.audio.speechGate {
            let span = Trace.current?.open("gate", kind: .gate)
            gated = try await runSpeechGate(url: url)
            span?.close(gated.map { String(format: "%.2fs of speech", Self.speechSeconds($0)) })
            if let gated, gated.segments.isEmpty {
                Log.write("speech gate: no speech detected; not transcribing")
                return ""
            }
        }

        guard let models else { throw TranscriberError.notReady }

        // A finished clip goes through the batch path in one call, not through
        // SlidingWindowAsrManager. That manager is built for a stream whose end
        // has not arrived yet: it decodes in fixed windows, and a clip longer
        // than its chunk gets split and the seam between windows swallows
        // words. It is the reason dictations came back with their endings
        // missing — a 12s clip returned its first sentence and dropped the two
        // after it, reproducibly, from the file on disk.
        //
        // Re-run over the 518 recordings in ~/Recordings: 65 clips came back
        // with more of what was said, several recovering whole clauses; the 65
        // that came back shorter are punctuation and casing, bar two where the
        // old path had been inventing sentences over silence.
        //
        // The batch path decodes a clip up to 15s as a single window and chunks
        // longer ones itself, with the overlap merge FluidAudio's own benchmarks
        // use. Nothing here needs a partial transcript before the recording
        // ends, so there is no reason to pay for one. It is no slower: 12s of
        // audio in 0.2s either way.
        //
        // A manager per clip, not one cached: the decoder state below is
        // per-clip, and a shared manager would carry one clip's state into the
        // next. The models are the expensive part and those are cached.
        let asr = AsrManager(models: models)
        var decoderState = await TdtDecoderState.make(decoderLayers: asr.decoderLayerCount)

        // `audio.second_opinion`: the same clip decoded again with silence at
        // both ends, started here so it runs beside the first pass instead of
        // after it. Nothing below is allowed to depend on it — every arm can
        // come back empty and the dictation is whatever the first pass said.
        var opinions: [Task<(pad: Double, result: ASRResult)?, Never>] = []
        if config.audio.secondOpinion, let gated {
            opinions = Self.startSecondOpinions(gate: gated, models: models)
        }
        let cohere = await Self.startCohere(gate: gated, url: url, config: config)

        // Above 15s that batch path still chunks — 14.88s windows on a 12.88s
        // stride — so the seam is only gone for clips that fit one window. A
        // long pause mid-dictation can leave a whole window holding nothing
        // but room tone and the last second of speech, and such a window
        // decodes to nothing: measured on a 37.3s clip whose speaker paused
        // 13.9s, where windows 1 and 2 alone returned exactly the text that
        // was delivered and window 3 — the one holding "view transforms" —
        // returned empty.
        let firstPass = Trace.current?.open("decode pass 1", kind: .decode)
        var result = try await asr.transcribe(url, decoderState: &decoderState)
        // How the result stopped being the first pass, when it did. Its token
        // frames then no longer index the clip, and `topk_places` skips it.
        var repaired: String?
        firstPass?.close(String(format: "reached %.2fs", Self.lastWordEnd(result)))

        // Here rather than after the retries below, because an invented ending
        // is clamped to the end of the clip and every check downstream reads
        // that as the decoder having reached the end: `droppedTail` stops
        // firing, and no padded arm can reach further than a first pass that
        // already claims the last frame.
        let speechEnd = gated.map(Self.lastSpeechEnd)
        result = Self.withoutInventedTail(result, speechEnd: speechEnd)

        // Closing the pause up and decoding again puts those words in a window
        // with speech either side of them. It is a retry rather than the first
        // thing tried, because moving the windows is not free: done to every
        // long-pause clip it changed 32 of 1219 in the archive, and one of
        // those changes was a *new* dropped ending — the same bug, moved. So
        // it runs only when the gate can see that this clip lost its tail, and
        // only sticks when it recovers speech that the first pass missed.
        // Every clip that decoded to the end is left exactly as it was.
        if let gated, Self.droppedTail(result, gate: gated), let closed = Self.closeLongPauses(gated) {
            var retryState = await TdtDecoderState.make(decoderLayers: asr.decoderLayerCount)
            let span = Trace.current?.open("long-pause retry", kind: .decode)
            let raw = try await asr.transcribe(closed.samples, decoderState: &retryState)
            span?.close(String(format: "reached %.2fs", Self.lastWordEnd(raw)))
            let retried = Self.withoutInventedTail(
                Self.restoreTimings(raw, closed: closed, seconds: gated.seconds),
                speechEnd: speechEnd,
                note: "long-pause retry: "
            )
            if let spliced = Self.splicingTail(into: result, from: retried, gate: gated) {
                Log.write(String(
                    format: "decoder stopped %.2fs before the speech did; "
                        + "closed %d long pause(s); spliced %d word(s) from %.2fs to %.2fs",
                    Self.lastSpeechEnd(gated) - Self.lastWordEnd(result),
                    closed.pauses, spliced.words, spliced.from, spliced.to
                ))
                Trace.current?.recordArm("long-pause retry")
                result = spliced.result
                repaired = "long-pause splice"
            } else if Self.lastWordEnd(retried) > Self.lastWordEnd(result) {
                Log.write(String(
                    format: "closed %d long pause(s) and reached %.2fs, but nothing could be "
                        + "spliced; keeping the first pass",
                    closed.pauses, Self.lastWordEnd(retried)
                ))
            }
        }
        // A clip can decode to nothing at all. The gate hears speech, the
        // decoder commits no token, and the dictation is lost with no sign of
        // why. Measured on three clips of "I don't know" said into Slack:
        // 0.85s, 1.11s and 1.87s of speech at normal level, all three empty,
        // all three still empty when replayed from the file.
        //
        // It is not level and it is not duration. Decoding those same clips
        // with silence added at both ends returned the words every time, and a
        // sweep of the pad — 0, 50, 100, 200, 300, 400, 500, 800ms — recovered
        // them at every step but 200 and 300, and there on one clip only. A
        // rule that is not monotonic in the pad is not a threshold; it is
        // where the encoder's frames land against the speech. Silence either
        // side moves them.
        //
        // Any text beats none, so a non-empty retry is taken as it stands.
        // There is nothing to protect: the first pass decoded nothing. Over
        // the archive this recovered 30 of the 56 clips that had been lost
        // this way, and invented nothing on the other 26.
        //
        // Separate from the retry above, which needs words to measure a
        // dropped tail against and so cannot reach this case at all:
        // `droppedTail` is false on an empty decode by definition.
        //
        // One unsure "Yeah." is the same failure wearing a word, and goes the
        // same way — see `decodedOnlyYeah`.
        if let gated, Self.decodedNothing(result, gate: gated) {
            let speech = Self.speechSeconds(gated)
            let wrote = Self.decodedOnlyYeah(result)
                ? "only \"\(result.text.trimmingCharacters(in: .whitespacesAndNewlines))\""
                : "nothing"
            var recovered: (pad: Double, result: ASRResult)?
            if opinions.isEmpty {
                for pad in Self.silenceRetryPads where recovered == nil {
                    do {
                        guard let retried = try await Self.decodePadded(gated, pad: pad, asr: asr),
                            !retried.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        else { continue }
                        recovered = (pad, retried)
                    } catch {
                        // A retry that fails leaves the clip as the first pass
                        // decoded it. Letting this throw would turn a lost
                        // dictation — bad, and already the case — into a failed
                        // one, which is worse and would be caused by the repair.
                        Log.write(String(
                            format: "padded retry at %.0fms: %@",
                            pad * 1000, error.localizedDescription
                        ))
                    }
                }
            } else {
                // The same pads, already decoded beside the first pass. Taken
                // from there rather than decoded again, so a dictation costs
                // at most one decode per arm however it ends up being repaired.
                recovered = await Self.collect(opinions).first {
                    !$0.result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
            if let recovered {
                Log.write(String(
                    format: "decoder returned %@ for %.2fs of speech; "
                        + "%.0fms of silence either side recovered it",
                    wrote, speech, recovered.pad * 1000
                ))
                Trace.current?.recordArm(Self.silenceArm(recovered.pad))
                result = recovered.result
                repaired = "padded retry"
            } else {
                Log.write(String(
                    format: "decoder returned %@ for %.2fs of speech, "
                        + "and no padded retry returned anything either",
                    wrote, speech
                ))
            }
        } else if !opinions.isEmpty {
            // The first pass wrote something, so the padded arms have to beat
            // it rather than replace it. Two guards, both already used by the
            // long-pause retry above: an arm must reach further into the clip,
            // and it must say everything the first pass said before it says
            // anything new. The second is what stops a recovered ending being
            // paid for with a silently rewritten opening. There is a third
            // guard below, stricter than either.
            let further = await Self.collect(opinions)
                .filter { Self.lastWordEnd($0.result) > Self.lastWordEnd(result) }
            // Ranked on what an arm recovered, not on how far it reached.
            // Reach cannot separate two arms: `unpadTimings` clamps a word
            // running past the end of the clip back to the clip's length, and
            // on a short clip every arm lands there. On the three clips that
            // lost their ending, both arms reported that same clamped end
            // while the 1.0s arm returned "that's a good one" and "scorer"
            // and the 0.5s arm stopped at "that's the same" and "score".
            func mostRecovered(
                _ arms: [(pad: Double, result: ASRResult)]
            ) -> (pad: Double, result: ASRResult)? {
                arms.max { Self.recovered($0.result) < Self.recovered($1.result) }
            }
            // `extends` is a prefix test, so it also passes an arm that says
            // exactly what the first pass said. Taking one of those swaps a
            // decode for an equivalent decode — same words, different token
            // split and casing. Over 60 archived clips that was the only
            // thing it ever did, on 2 of them: "RXV" for "RX V", and "red
            // rock roadmap" for "Red Rock Roadmap". So an arm has to add
            // words, not just reach a later timestamp.
            let added = further.filter {
                Self.extends(result, by: $0.result)
                    && Self.recovered($0.result) > Self.recovered(result)
            }
            if let best = mostRecovered(added) {
                Log.write(String(
                    format: "second opinion: the first pass stopped at %.2fs, "
                        + "%.0fms of silence either side reached %.2fs; taking it",
                    Self.lastWordEnd(result), best.pad * 1000, Self.lastWordEnd(best.result)
                ))
                Trace.current?.recordArm(Self.silenceArm(best.pad))
                result = best.result
                repaired = "second opinion"
            } else if let rejected = mostRecovered(
                further.filter { !Self.extends(result, by: $0.result) }
            ) {
                Log.write(String(
                    format: "second opinion: %.0fms of silence either side reached %.2fs, but it "
                        + "rewrote text the first pass had already decoded; keeping the first pass",
                    rejected.pad * 1000, Self.lastWordEnd(rejected.result)
                ))
            }
        }
        // FluidAudio's chunked path leaves `duration` at 0, which is every
        // clip over one window: measured at 167 of 637 recent traces, all of
        // them 15.1s or longer, against 1 of 470 under it. The gate already
        // knows how long the clip is, so a real-time factor stays computable.
        if result.duration == 0, let gated {
            result = Self.withDuration(result, seconds: gated.seconds)
        }
        Trace.current?.recordASR(result, model: Repo.parakeetV3.rawValue)

        // Nothing else rewrites the transcript here. The pipeline does.
        var text = result.text
        if let cohere,
           let reading = await Self.inScript(
               await cohere.value, parakeet: result.text, gate: gated, url: url, config: config
           ),
           let fused = Self.fuse(result, with: reading, gate: gated) {
            Trace.current?.recordCohere(reading, fused: fused.text, taken: fused.taken)
            Log.write(String(
                format: "cohere: %@ in %.2fs",
                fused.taken > 0 ? "its text, \(fused.taken) Parakeet word(s) put back" : "its text",
                reading.seconds
            ))
            if fused.text != text {
                text = fused.text
                repaired = "cohere"
            }
        }
        var vocabularyCount = 0
        var vocabularyChanges = ""
        // What the pass proposed and did not write, with the text it measured
        // those positions against. Handed to the pipeline as a value rather
        // than published as a variable: a range is not a string, and the
        // prototype's JSON hand-off is where four of its bugs lived (F5, F9).
        // The acoustic pass is gone — see the commit that removed it. What is
        // left of the vocabulary runs in the pipeline, on text, and needs no
        // audio and no model of its own.
        // 935 MB and a 2s load, and a dictation never waits for either.
        // Fetched only where something reads it.
        if config.readsSentenceModel {
            Task { await SentenceReadings.shared.warm() }
        }
        // The sound pass is English only — espeak's letter-to-sound answers for
        // French words and the answer is noise.
        if Pipeline.language(of: text, config: config) == "en" {
            // The set the sound pass actually reads, not the shorter one the
            // audio search needed. `vocabularyTerms` drops anything under five
            // letters or with a space in it, so a vocabulary of `Claude Code`
            // and `crawl file` alone would never fetch the model that is the
            // only thing able to match them.
            if !config.vocabularySounds(in: config.primaryLanguage).isEmpty { warmSoundModel() }
        }

        // After the vocabulary pass rather than before it, though the words
        // handed over are still the decoder's own. Whoever reads a score needs
        // to know which words the pass wrote: those carry the score of the
        // decode they replaced, which is low by definition — that is why the
        // pass fired — and warning about a name the app has already fixed is
        // warning about the fix. See `Confidence.warning`.
        if let heard {
            heard(Decode(
                words: Trace.words(from: result.tokenTimings ?? []),
                confidence: result.confidence,
                vocabulary: []
            ))
        }

        // The same numbers the trace records, handed to the pipeline as well.
        //
        // Not read back off `Trace`, deliberately. The collector is bound only
        // when somebody asked for a trace — `Trace.current` is nil the rest of
        // the time — and a condition reading `asr.confidence` must not work on
        // the runs you are watching and quietly stop on the runs you are not.
        // So the trace consumes these; it does not own them.
        var seed = Scope(values: [
                "asr.model": .string(Repo.parakeetV3.rawValue),
                "asr.confidence": .double(Double(result.confidence)),
                "asr.duration": .double(result.duration),
                "asr.processing": .double(result.processingTime),
                "asr.words": .int(result.tokenTimings?.count ?? 0),
                // What the vocabulary pass wrote, for a stage that judges the
                // substitutions rather than making them. Seeded even when it
                // did nothing, so `vocabulary.count > 0` is a condition a
                // pipeline can read rather than an error about a missing path.
                "vocabulary.count": .int(vocabularyCount),
                "vocabulary.changes": .string(vocabularyChanges),
        ])
        // Only when there is one. Absent says "no press", which is the honest
        // answer off the hotkey path and the one `input` declines on.
        if let press { seed.set("press.run", .int(press)) }
        let places = topKPlaces(result, audio: url, config: config, models: models, repaired: repaired)
        return await TopKPlaces.$heard.withValue(places) {
            await Self.applyReplacements(
                to: text, config: config, app: app, seed: seed, progress: progress
            )
        }
    }

    /// `topk_places`: the rule's places on this decode, and one trace line
    /// saying what it did or why it skipped. FluidAudio drops `<unk>` from
    /// the timings, so a word after one is scored on a left context that
    /// lacks it.
    private func topKPlaces(
        _ result: ASRResult, audio: URL, config: Config, models: AsrModels, repaired: String?
    ) -> [TopKPlaces.Place] {
        guard config.findsTopKPlaces else { return [] }
        let span = Trace.current?.open("top-64 places", kind: .part)
        func done(_ said: String, _ places: [TopKPlaces.Place] = []) -> [TopKPlaces.Place] {
            Log.write("top-64 places: \(said)")
            span?.close(said)
            return places
        }
        if let repaired { return done("skipped: \(repaired)") }
        let language = Pipeline.language(of: result.text, config: config)
        let spellings = TopKPlaces.spellings(of: config.vocabulary, in: language)
        guard !spellings.isEmpty else { return done("skipped: no terms of yours") }
        do {
            let found = try TopKPlaces.places(
                in: result, audio: audio, models: models, lexicon: TopKLexicon(spellings: spellings)
            )
            guard found.doubtful > 0 else {
                if let lowest = found.lowest {
                    Log.write(String(format: "top-64 word: none under %.2f; lowest \"%@\" %.3f",
                                     TopKPlaces.doubtful, lowest.word, lowest.probability))
                }
                return done("no doubtful word")
            }
            for word in found.words { Log.write("top-64 word: \(word)") }
            if ProcessInfo.processInfo.environment["PARROTFLOW_JUDGE_DUMP"] != nil {
                for place in found.places {
                    Log.write(String(format: "top-64 place: \"%@\" -> %@, gap %.6f nats",
                                     place.written, place.term, place.gap))
                }
            }
            return done(String(
                format: "%d place(s) at %d doubtful word(s); read %.0f ms, encode %.0f ms,"
                    + " context %.0f ms, scoring %.0f ms, %d model calls",
                found.places.count, found.doubtful, found.readMs, found.encodeMs,
                found.contextMs, found.scoreMs, found.calls
            ), found.places)
        } catch let skip as TopKPlaces.Skip {
            return done("skipped: \(skip)")
        } catch {
            return done("skipped: \(error.localizedDescription)")
        }
    }

    /// Decodes the clip again with silence at both ends, on a decoder state of
    /// its own, and puts the timings back on the recording's clock.
    ///
    /// A fresh `TdtDecoderState` per pass: the state is per-clip, and handing
    /// the first pass's state to the second would decode the padded copy as a
    /// continuation of the clip it is a copy of.
    /// The same result, saying how long the clip was.
    private nonisolated static func withDuration(
        _ result: ASRResult, seconds: Double
    ) -> ASRResult {
        ASRResult(
            text: result.text,
            confidence: result.confidence,
            duration: seconds,
            processingTime: result.processingTime,
            tokenTimings: result.tokenTimings,
            ctcDetectedTerms: result.ctcDetectedTerms,
            ctcAppliedTerms: result.ctcAppliedTerms
        )
    }

    /// What an arm is called, on the timeline and in `asr.arm`. One function,
    /// so the two cannot drift into naming the same decode differently.
    ///
    /// Numbered rather than named after its padding. What a reader wants from
    /// the timeline is how many decodes this dictation paid for and which one
    /// was taken; how far the silence was moved is a detail of the third one,
    /// and it stays in the note. The rungs are a fixed list, so the numbers are
    /// stable across dictations and a query can group on them.
    nonisolated static func silenceArm(_ pad: Double) -> String {
        "decode pass \((silenceRetryPads.firstIndex(of: pad) ?? 0) + 2)"
    }

    private nonisolated static func decodePadded(
        _ gate: SpeechGate, pad: Double, asr: AsrManager
    ) async throws -> ASRResult? {
        guard let padded = paddedWithSilence(gate, pad: pad) else { return nil }
        var state = await TdtDecoderState.make(decoderLayers: asr.decoderLayerCount)
        let span = Trace.current?.open(silenceArm(pad), kind: .decode)
        let raw = try await asr.transcribe(padded, decoderState: &state)
        // Before the arm is compared with anything. An arm whose only addition
        // is an invented run then adds nothing, and loses on the guards that
        // are already there. Unpadding clamps a word running past the end of
        // the clip back to the clip's length, so those words land on one point
        // on the clock and the burst rule sees them.
        let decoded = withoutInventedTail(
            unpadTimings(raw, by: pad, seconds: gate.seconds),
            speechEnd: lastSpeechEnd(gate),
            note: String(format: "second opinion at %.0fms: ", pad * 1000)
        )
        // Measured after unpadding, not before. The padded clip's clock starts
        // `pad` seconds early, so a raw reading is that much further along than
        // the arm really got — and read beside the first pass, which has no
        // pad, it makes every arm look like it found seconds that are not
        // there.
        span?.close(String(
            format: "%.0fms pad, reached %.2fs", pad * 1000, lastWordEnd(decoded)
        ))
        return decoded
    }

    /// Starts one padded decode per rung of `silenceRetryPads`, running now.
    ///
    /// A manager per arm. `AsrManager` is an actor, so arms sharing one would
    /// decode one after another and the whole point is that they do not.
    /// `AsrModels` is a struct of references, so the arms share the ~1GB of
    /// weights and cost about 12MB each.
    ///
    /// `nonisolated` so the tasks do not inherit `Transcriber`'s executor,
    /// which would put them back in the same queue as the first pass.
    private nonisolated static func startSecondOpinions(
        gate: SpeechGate, models: AsrModels
    ) -> [Task<(pad: Double, result: ASRResult)?, Never>] {
        silenceRetryPads.map { pad in
            Task {
                do {
                    guard let decoded = try await decodePadded(
                        gate, pad: pad, asr: AsrManager(models: models)
                    ) else { return nil }
                    return (pad, decoded)
                } catch {
                    // An arm that fails is an arm that has nothing to say. It
                    // must never turn a dictation the first pass completed
                    // into a thrown one — the repair would be the cause.
                    Log.write(String(
                        format: "second opinion at %.0fms: %@",
                        pad * 1000, error.localizedDescription
                    ))
                    return nil
                }
            }
        }
    }

    /// Cohere on the same clip, beside the first pass. Nil until its model is
    /// in memory, which this starts. The language is passed only when the
    /// config names one: Cohere detects it otherwise.
    private nonisolated static func startCohere(
        gate: SpeechGate?, url: URL, config: Config
    ) async -> Task<CohereOpinion.Reading?, Never>? {
        guard let models = await CohereOpinion.shared.ready() else {
            Log.write("cohere: not loaded yet; Parakeet alone")
            return nil
        }
        guard let samples = gate.flatMap({ $0.decodable ? $0.samples : nil }) ?? samples(at: url) else {
            Log.write("cohere: the clip is not 16 kHz mono; Parakeet alone")
            return nil
        }
        let languages = config.transcription.languages
        let language = languages.count == 1 ? languages[0] : nil
        return Task {
            let span = Trace.current?.open("cohere", kind: .decode)
            do {
                let reading = try await CohereOpinion.transcribe(samples, models: models, language: language)
                span?.close(String(format: "reached %.2fs", reading.words.last?.end ?? 0))
                return reading
            } catch {
                span?.close("failed")
                Log.write("cohere: \(error.localizedDescription); Parakeet alone")
                return nil
            }
        }
    }

    /// With two languages configured, Cohere guesses which one it heard, and
    /// on a short clip it can guess neither: "C'est bon." came back "でも。".
    /// That reading is decoded again in the language Parakeet's text reads
    /// as, and dropped if it still is not in the configured script.
    private nonisolated static func inScript(
        _ reading: CohereOpinion.Reading?, parakeet: String, gate: SpeechGate?, url: URL, config: Config
    ) async -> CohereOpinion.Reading? {
        let languages = config.transcription.languages
        guard let reading, !DictationLanguage.fits(reading.text, languages: languages) else { return reading }
        let language = DictationLanguage.guess(parakeet, allowed: languages, fallback: config.primaryLanguage)
        Log.write("cohere: \"\(reading.text)\" is not in \(languages.joined(separator: ", ")); again in \(language)")
        guard let models = await CohereOpinion.shared.ready(),
              let samples = gate.flatMap({ $0.decodable ? $0.samples : nil }) ?? samples(at: url)
        else { return nil }
        let span = Trace.current?.open("cohere \(language)", kind: .decode)
        do {
            let again = try await CohereOpinion.transcribe(samples, models: models, language: language)
            span?.close(String(format: "reached %.2fs", again.words.last?.end ?? 0))
            guard DictationLanguage.fits(again.text, languages: languages) else {
                Log.write("cohere: \"\(again.text)\" again; Parakeet alone")
                return nil
            }
            return again
        } catch {
            span?.close("failed")
            Log.write("cohere: \(error.localizedDescription); Parakeet alone")
            return nil
        }
    }

    private nonisolated static func fuse(
        _ result: ASRResult, with reading: CohereOpinion.Reading, gate: SpeechGate?
    ) -> TranscriptFusion.Fused? {
        // No word times, no way to see what Cohere dropped.
        guard !reading.words.isEmpty else {
            if !reading.text.isEmpty { Log.write("cohere: no word times; Parakeet alone") }
            return nil
        }
        let parakeet = Trace.words(from: result.tokenTimings ?? []).map {
            TranscriptFusion.Word(text: $0.word, start: $0.start, end: $0.end, confidence: $0.confidence)
        }
        return TranscriptFusion.fuse(
            parakeet: parakeet, cohere: reading.words, cohereText: reading.text,
            segments: gate?.segments ?? []
        )
    }

    /// Waits for every arm and keeps the ones that decoded, in ladder order.
    private nonisolated static func collect(
        _ opinions: [Task<(pad: Double, result: ASRResult)?, Never>]
    ) async -> [(pad: Double, result: ASRResult)] {
        var decoded: [(pad: Double, result: ASRResult)] = []
        for opinion in opinions {
            if let value = await opinion.value { decoded.append(value) }
        }
        return decoded
    }

    /// What the speech gate found: the clip's samples and its speech
    /// boundaries, kept rather than reduced to a yes/no. The decoder wants
    /// both — see `closeLongPauses`.
    struct SpeechGate: Sendable {
        let samples: [Float]
        let segments: [(start: Double, end: Double)]
        /// False when the clip is not the 16 kHz mono the recorder writes, in
        /// which case `samples` must not be handed to the decoder directly:
        /// the URL path resamples and this one cannot.
        let decodable: Bool

        var seconds: Double { Double(samples.count) / Transcriber.sampleRate }
    }

    /// Runs the speech gate, or returns nil when there is no detector to run —
    /// which is the fail-open case, and leaves the clip to be decoded whole.
    /// No segments means no speech worth transcribing.
    ///
    /// An acoustic model asked to decode silence decodes *something* — five
    /// clips in one session of real use, all under 0.51s of stray hotkey
    /// press, came back as "Yeah." It is the same mechanism behind Whisper's
    /// "Thank you for watching". A hallucination cannot appear if the decoder
    /// never runs, so silence is caught before it gets there rather than
    /// filtered out of the text afterwards.
    ///
    /// The test is presence, not duration. On the clips that produced the
    /// artifacts, VAD found *zero* speech — 0.00s across 0 segments — while
    /// the shortest genuine utterance held 0.34s across one. There is no
    /// threshold to tune between those, and any threshold would eventually
    /// eat a real one-word answer. So a single detected segment is enough to
    /// let a clip through, however brief.
    ///
    /// Fails open: if the detector is unavailable the clip is transcribed.
    /// Losing real speech is far worse than an occasional stray "Yeah."
    ///
    /// A clip it cannot read fails open too. Reading it used to throw here and
    /// lose the dictation; the decoder is handed the same URL a line later and
    /// reports the real failure itself, so there is nothing for this to add.
    private func runSpeechGate(url: URL) async throws -> SpeechGate? {
        guard let vad else { return nil }

        // Reading the whole clip off disk is part of what the gate costs, so
        // the clock starts here rather than at the model call.
        let started = Date()
        guard let clip = Self.read(url) else { return nil }
        let samples = clip.samples
        guard !samples.isEmpty else {
            return SpeechGate(samples: samples, segments: [], decodable: clip.is16kMono)
        }

        let segments = try await vad.segmentSpeech(samples)
        let speech = segments.reduce(0.0) { $0 + ($1.endTime - $1.startTime) }
        let total = Double(samples.count) / Self.sampleRate

        Log.write(String(
            format: "speech gate: %.2fs speech in %.2fs (%d segment(s))",
            speech, total, segments.count
        ))
        // The boundaries, not just the totals: "the ending was cut off" is
        // answered by where the last segment stops against where the words
        // stop, and the log line above cannot tell you either.
        Trace.current?.recordVAD(
            speech: speech, total: total,
            segments: segments.map { ($0.startTime, $0.endTime) },
            seconds: Date().timeIntervalSince(started)
        )
        return SpeechGate(
            samples: samples,
            segments: segments.map { ($0.startTime, $0.endTime) },
            decodable: clip.is16kMono
        )
    }

    // MARK: - The seam the vocabulary pass sits on

    /// Which of the two readers produced the samples handed to `Vocabulary`.
    ///
    /// There is one call site and two branches, and for a clip the recorder
    /// wrote they must produce the same array: both read the same file at its
    /// own `processingFormat`. Naming the branch in the log is what makes that
    /// checkable instead of assumed.
    enum SampleSource: String {
        /// Already read by `runSpeechGate`.
        case gate
        /// Read here, because the gate is off or could not use what it read.
        case file
    }

    /// One line saying exactly what the vocabulary pass was given.
    ///
    /// A dictation and a replay of its archived wav scored the same term ~12
    /// nats apart (finding F12), and nothing on disk could say whether the two
    /// runs even saw the same audio. This line answers that with a grep. One
    /// helper for both branches on purpose: two format strings would drift and
    /// the comparison would stop being mechanical.
    ///
    /// The run's own origin comes from the trace, which already records `live`
    /// or `cli` per dictation. `unknown` means no collector was bound — a
    /// command that does not trace, not a third audio path.
    nonisolated static func logVocabularySamples(_ samples: [Float], from source: SampleSource) {
        let seconds = Double(samples.count) / sampleRate
        let head = String(
            format: "vocabulary samples: %d samples, %.2fs, checksum %08x",
            samples.count, seconds, checksum(samples)
        )
        Log.write("\(head) (\(Trace.current?.source.rawValue ?? "unknown"), \(source.rawValue))")
    }

    /// FNV-1a over the raw bits of every sample.
    ///
    /// Not a digest anyone should trust for anything else. It has one job: to
    /// change when a single sample changes, so two runs can be compared by
    /// eye. Hashing the bit pattern rather than the value keeps `-0.0` and
    /// `0.0` distinct, which is what "the same array" has to mean here.
    nonisolated static func checksum(_ samples: [Float]) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for sample in samples {
            var bits = sample.bitPattern
            for _ in 0..<4 {
                hash = (hash ^ (bits & 0xFF)) &* 16_777_619
                bits >>= 8
            }
        }
        return hash
    }

    /// The one reader. Everything that needs the clip as numbers goes through
    /// here — the speech gate, and the vocabulary pass when the gate is off.
    ///
    /// It used to be two readers with the same body written twice, and they
    /// only agreed by luck. A live dictation and a replay of its archived wav
    /// scored the same term far apart (finding F12), and the first thing that
    /// had to be ruled out was whether the two runs were even looking at the
    /// same samples. Two copies of a file read cannot be ruled out; one can.
    ///
    /// Nil rather than throwing: a name left misheard is worth less than a
    /// lost dictation.
    ///
    /// - Parameter require16kMono: nil for any other format, decided from the
    ///   header before a buffer is allocated. A caller that cannot use the
    ///   samples should not pay to read an hour of audio to find that out.
    static func read(
        _ url: URL, require16kMono: Bool = false
    ) -> (samples: [Float], is16kMono: Bool)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let is16kMono = format.sampleRate == sampleRate && format.channelCount == 1
        guard is16kMono || !require16kMono else { return nil }
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(file.length)
        ),
            (try? file.read(into: buffer)) != nil,
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        return (
            Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))),
            is16kMono
        )
    }

    /// The clip as 16 kHz mono samples, for the vocabulary pass when the
    /// speech gate is off and has not already read them.
    ///
    /// Nil for anything else: the decoder reaches those clips through the URL,
    /// which resamples, and this does not. Handing the pass a differently
    /// sampled array would be the second audio path all over again.
    static func samples(at url: URL) -> [Float]? {
        read(url, require16kMono: true)?.samples
    }

    // MARK: - Closing long pauses

    static let sampleRate = 16_000.0

    /// How far the decoder may stop short of the last speech the gate heard
    /// before the ending counts as dropped rather than trimmed.
    ///
    /// The two are not close together, which is what makes this checkable
    /// rather than tunable. Across the archive the ordinary distance between
    /// the last word and the last segment is under 2s — VAD pads a boundary,
    /// and a final consonant is not a word — while the clip that lost its
    /// ending sat at 15.6s. Nothing lives in between.
    static let droppedTailSeconds = 3.0

    /// Where the decoder stopped, and where the gate heard speech stop.
    nonisolated static func lastWordEnd(_ result: ASRResult) -> Double {
        result.tokenTimings?.last?.endTime ?? 0
    }

    nonisolated static func lastSpeechEnd(_ gate: SpeechGate) -> Double {
        gate.segments.last?.end ?? 0
    }

    /// True when a second decode says everything the first pass said, in the
    /// same order, before it says anything new.
    ///
    /// Used by the padded arms, which are taken or dropped whole: reaching
    /// further into the clip is not on its own a reason to swap in a second
    /// decode of the opening. Prefix rather than equality, because what makes
    /// an arm worth having is the words it adds at the end. Compared on letters
    /// and digits alone so that a different token split, a comma or a capital
    /// is not read as rewritten speech.
    nonisolated static func extends(_ result: ASRResult, by retried: ASRResult) -> Bool {
        let first = comparable(result.text)
        guard !first.isEmpty else { return false }
        return comparable(retried.text).hasPrefix(first)
    }

    private nonisolated static func comparable(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// How much a decode said, on the same letters-and-digits view `extends`
    /// compares on, so a comma or a capital does not count as a word.
    private nonisolated static func recovered(_ result: ASRResult) -> Int {
        comparable(result.text).count
    }

    /// True when the decoder stopped well before the speech did — the symptom
    /// this whole retry exists for, and the only thing that triggers it.
    nonisolated static func droppedTail(_ result: ASRResult, gate: SpeechGate) -> Bool {
        guard !gate.segments.isEmpty, result.tokenTimings?.isEmpty == false else { return false }
        return lastSpeechEnd(gate) - lastWordEnd(result) > droppedTailSeconds
    }

    // MARK: - Endings the decoder invented

    /// Two words are at the same place on the clock. Half the length of one
    /// encoder frame, so nothing the decoder can actually separate lands here.
    private static let sameTimeSeconds = 0.005

    /// How far past the last speech the gate heard a word has to start before
    /// it is read as invented. On top of the VAD's own 0.75s hangover, so the
    /// boundary this measures against is already generous.
    static let inventedTailMargin = 0.3

    /// A word at or above this is left alone by the after-speech rule. The one
    /// thing that separates an invented ending from a real late clause: "C'est
    /// le signal qu'on ne peut pas savoir." decodes its last five words after
    /// the gate's last segment, at 0.94 to 1.00.
    static let inventedTailConfidence: Float = 0.8

    /// The trailing words the decoder wrote over silence, and which rule found
    /// them. Nil when the decode ends in speech.
    ///
    /// Two shapes, measured over 7315 first-pass decodes and checked against
    /// Whisper large-v3-turbo on every clip that still had a wav.
    ///
    /// A burst is two or more trailing words sharing one start and one end.
    /// The decoder emitted them at a single point on the clock, which speech
    /// never is. 45 clips, and Whisper heard none of the dropped words on the
    /// 41 that had a wav — including bursts holding a word scored 0.9 and
    /// above, which is why there is no confidence test on this half.
    ///
    /// After the speech is two or more trailing words that start at least
    /// `inventedTailMargin` past the gate's last segment, none of them
    /// confident. Together the two fire on 56 of the 7315, with no false
    /// positive found.
    ///
    /// `speechEnd` is nil when there was no gate, which turns the second rule
    /// off — it has nothing to measure against.
    nonisolated static func inventedTail(
        words: [Trace.Word], speechEnd: Double?
    ) -> (count: Int, reason: String)? {
        guard words.count >= 2 else { return nil }

        var first = words.count - 1
        while first > 0, sameTime(words[first], words[first - 1]) { first -= 1 }
        let burst = words.count - first >= 2 ? words.count - first : 0

        var after = 0
        if let speechEnd {
            var late = words.count
            while late > 0, words[late - 1].start >= speechEnd + inventedTailMargin {
                late -= 1
            }
            let run = words[late...]
            if run.count >= 2, run.allSatisfy({ $0.confidence < inventedTailConfidence }) {
                after = run.count
            }
        }

        if burst > 0, burst >= after { return (burst, "burst") }
        if after > 0 { return (after, "after speech") }
        return nil
    }

    private nonisolated static func sameTime(_ one: Trace.Word, _ other: Trace.Word) -> Bool {
        abs(one.start - other.start) < sameTimeSeconds
            && abs(one.end - other.end) < sameTimeSeconds
    }

    /// The decode without the ending it invented, text and timings together.
    ///
    /// Both or neither. `ASRResult.text` is a separate string from the
    /// timings, so trimming one and not the other leaves the HUD, the trace
    /// and the pipeline disagreeing about what was said. The two agreed on the
    /// word count in all 22136 trace records that carry both, so the text is
    /// cut back word by word from its end and the original spacing of what
    /// survives is left as it was. A decode where they ever disagree is kept
    /// whole: a wrong cut is worse than a kept invention.
    nonisolated static func withoutInventedTail(
        _ result: ASRResult, speechEnd: Double?, note: String = ""
    ) -> ASRResult {
        let timings = result.tokenTimings ?? []
        let grouped = Trace.grouped(from: timings)
        guard let tail = inventedTail(words: grouped.map(\.word), speechEnd: speechEnd) else {
            return result
        }
        let keep = grouped.count - tail.count
        guard let text = trimmedText(result.text, dropping: tail.count, of: grouped.count) else {
            Log.write(
                "\(note)\(tail.count) trailing word(s) look invented, but the text and the "
                    + "timings do not line up; keeping the decode as it is"
            )
            return result
        }
        let dropped = grouped[keep...].map(\.word.word).joined(separator: " ")
        Log.write(
            "\(note)dropped \(tail.count) invented trailing word(s), "
                + "\(tail.reason): \"\(dropped)\""
        )
        let kept = Array(timings[0..<(keep > 0 ? grouped[keep - 1].tokens.upperBound : 0)])
        return ASRResult(
            text: text,
            confidence: confidence(of: kept) ?? result.confidence,
            duration: result.duration,
            processingTime: result.processingTime,
            tokenTimings: kept,
            performanceMetrics: result.performanceMetrics,
            ctcDetectedTerms: result.ctcDetectedTerms,
            ctcAppliedTerms: result.ctcAppliedTerms
        )
    }

    /// The aggregate the decoder would have reported for these tokens alone:
    /// FluidAudio's `calculateConfidence`, the mean token confidence clamped
    /// to 0.1...1. Recomputed after a trim so the low-confidence warning and
    /// `asr.confidence` conditions read the words that were delivered, not the
    /// ones that were cut. Nil with no tokens.
    private nonisolated static func confidence(of timings: [TokenTiming]) -> Float? {
        guard !timings.isEmpty else { return nil }
        let mean = timings.map(\.confidence).reduce(0, +) / Float(timings.count)
        return max(0.1, min(1, mean))
    }

    /// `text` without its last `dropping` whitespace-separated words, or nil
    /// when it does not hold exactly `of` of them.
    nonisolated static func trimmedText(
        _ text: String, dropping: Int, of words: Int
    ) -> String? {
        guard text.split(whereSeparator: \.isWhitespace).count == words else { return nil }
        var end = text.endIndex
        for _ in 0..<dropping {
            while end > text.startIndex, text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }
            while end > text.startIndex, !text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }
        }
        while end > text.startIndex, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        return String(text[text.startIndex..<end])
    }

    /// How far outside a gate segment a spliced word may start. Small because
    /// the VAD's own 0.75s hangover has already stretched the bounds outwards.
    static let splicedWordMargin = 0.3

    /// The first pass with the retry's tail added to it, plus how many words
    /// that was and where they sit. Nil when the retry added nothing.
    ///
    /// The first pass keeps its text and its tokens exactly. The retry decodes
    /// the whole clip with every window boundary after the first pause moved,
    /// so its opening is a second decode of audio the first pass may already
    /// have got right. On the clip that prompted this it wrote "71%" where the
    /// first pass wrote "seventy-one percent".
    ///
    /// The words taken are a run: from the first one that starts after the
    /// first pass stopped and that the gate heard speech at, up to the first
    /// one after that which the gate did not.
    nonisolated static func splicingTail(
        into result: ASRResult, from retried: ASRResult, gate: SpeechGate
    ) -> (result: ASRResult, words: Int, from: Double, to: Double)? {
        let timings = retried.tokenTimings ?? []
        let grouped = Trace.grouped(from: timings)
        let cutoff = lastWordEnd(result)
        guard let lower = grouped.firstIndex(where: {
            $0.word.start > cutoff && inSpeech($0.word.start, gate: gate)
        }) else { return nil }
        var upper = lower
        while upper < grouped.count, inSpeech(grouped[upper].word.start, gate: gate) { upper += 1 }

        // A first token with no word-start mark would be glued onto the first
        // pass's last word the next time these timings are grouped, and the
        // text and the tokens would stop agreeing on the word count.
        let head = grouped[lower].tokens.lowerBound
        let mark = timings[head].token
        guard mark.hasPrefix("\u{2581}") || mark.hasPrefix(" ") else { return nil }

        guard let before = trimmedText(retried.text, dropping: grouped.count - lower, of: grouped.count),
              let through = trimmedText(retried.text, dropping: grouped.count - upper, of: grouped.count)
        else { return nil }
        var tail = through.dropFirst(before.count).trimmingCharacters(in: .whitespaces)
        guard !tail.isEmpty else { return nil }
        // The retry read the closed-up pause as one sentence, so its first
        // spliced word is lowercase. On the recording that pause is 8s or more
        // of silence, and the first pass put a full stop before it.
        if let last = result.text.last, SentenceReadings.enders.contains(String(last)) {
            tail = tail.prefix(1).uppercased() + tail.dropFirst()
        }

        let tokens = (result.tokenTimings ?? [])
            + Array(timings[head..<grouped[upper - 1].tokens.upperBound])
        let joined = ASRResult(
            text: result.text + " " + tail,
            confidence: confidence(of: tokens) ?? result.confidence,
            duration: result.duration,
            processingTime: result.processingTime,
            tokenTimings: tokens,
            performanceMetrics: result.performanceMetrics,
            ctcDetectedTerms: result.ctcDetectedTerms,
            ctcAppliedTerms: result.ctcAppliedTerms
        )
        return (joined, upper - lower, grouped[lower].word.start, grouped[upper - 1].word.end)
    }

    /// True when the gate heard speech where this word starts.
    private nonisolated static func inSpeech(_ time: Double, gate: SpeechGate) -> Bool {
        gate.segments.contains {
            time >= $0.start - splicedWordMargin && time <= $0.end + splicedWordMargin
        }
    }

    /// A word this unsure, on its own, is not a word.
    static let loneYeahConfidence: Float = 0.6

    /// True when the whole decode is one unsure "Yeah." — a failed alignment
    /// rather than something somebody said.
    ///
    /// Measured on 24 such clips: Whisper heard "yeah" in none of them, and a
    /// padded decode returned real words on 19 of the 23 it could read. So it
    /// is handed to the empty-decode recovery rather than deleted.
    nonisolated static func decodedOnlyYeah(_ result: ASRResult) -> Bool {
        let words = Trace.words(from: result.tokenTimings ?? [])
        guard words.count == 1, words[0].confidence < loneYeahConfidence else { return false }
        return words[0].word.lowercased().filter(\.isLetter) == "yeah"
    }

    /// How much silence the empty-decode retry puts either side of the clip,
    /// tried in order until one of them decodes to something.
    ///
    /// Two rungs rather than one, because the pad is an alignment and not an
    /// amount. Parakeet decides how many encoder frames to skip after each
    /// token — up to 4 of them, 80ms each — so where the speech falls against
    /// that frame grid decides what gets skipped, and padding moves it. On the
    /// three clips that prompted this, 400, 500 and 800ms all recovered the
    /// words while 200 and 300ms did not, on one of them. Nothing monotonic to
    /// tune, so a second alignment is worth more than a better first one.
    ///
    /// Measured over the 55 archived clips that had been lost this way: 0.5s
    /// alone recovers 29 of them, and adding 1.0s takes it to 39. A rung at
    /// 2.0s was measured and rejected — it recovers a *different* 10, loses 4
    /// that 1.0s finds, and starts repeating itself ("As the rest of the
    /// rest."). The 16 that stay empty stay empty at every pad tried.
    static let silenceRetryPads: [Double] = [0.5, 1.0]

    nonisolated static func speechSeconds(_ gate: SpeechGate) -> Double {
        gate.segments.reduce(0) { $0 + ($1.end - $1.start) }
    }

    /// True when the gate heard speech and the decoder wrote nothing worth
    /// keeping — no text at all, or one unsure "Yeah."
    ///
    /// The text, not the timings: a decode with no words is the thing being
    /// caught, and whether it also carried an empty timing array is a detail
    /// of the decoder rather than the symptom.
    nonisolated static func decodedNothing(_ result: ASRResult, gate: SpeechGate) -> Bool {
        guard !gate.segments.isEmpty else { return false }
        if result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return decodedOnlyYeah(result)
    }

    /// The clip with `pad` seconds of silence at each end, or nil when the
    /// retry cannot help.
    ///
    /// Nil for a clip whose samples cannot go to the decoder directly, and nil
    /// when the padding would push it past a single decoder window. Past that
    /// the batch path chunks, and the seam it opens is the bug the first pass
    /// already works around — so a retry that created one would be trading
    /// this failure for that one.
    nonisolated static func paddedWithSilence(_ gate: SpeechGate, pad: Double) -> [Float]? {
        guard gate.decodable, !gate.samples.isEmpty else { return nil }
        let count = Int((pad * sampleRate).rounded())
        guard gate.samples.count + 2 * count <= ASRConstants.maxModelSamples else { return nil }
        return [Float](repeating: 0, count: count) + gate.samples
            + [Float](repeating: 0, count: count)
    }

    /// Takes the padding back off the word timings, so they refer to the
    /// recording and not to the padded copy this pass decoded. Same job as
    /// `restoreTimings`, one subtraction rather than a piece map.
    nonisolated static func unpadTimings(
        _ result: ASRResult, by pad: Double, seconds: Double
    ) -> ASRResult {
        ASRResult(
            text: result.text,
            confidence: result.confidence,
            duration: seconds,
            processingTime: result.processingTime,
            tokenTimings: result.tokenTimings.map { timings in
                timings.map {
                    TokenTiming(
                        token: $0.token,
                        tokenId: $0.tokenId,
                        startTime: min(max($0.startTime - pad, 0), seconds),
                        endTime: min(max($0.endTime - pad, 0), seconds),
                        confidence: $0.confidence
                    )
                }
            },
            performanceMetrics: result.performanceMetrics,
            ctcDetectedTerms: result.ctcDetectedTerms,
            ctcAppliedTerms: result.ctcAppliedTerms
        )
    }

    /// Pauses of 1-5s also lost tails under FluidAudio 0.15.5, measured on
    /// 2026-08-17 and again on 2026-09-11; 0.15.7 repairs its own window seams,
    /// so those no longer reach here. What is left is a tail after a pause the
    /// library's repair cannot see, and 8s is where a sweep of the archive
    /// stops moving clips that were never at risk: 166 of 1219 changed at 2s,
    /// 33 at 8s.
    static let minPauseToClose = 8.0

    /// What a closed pause is cut down to, half kept on each side so a sentence
    /// boundary still sounds like one.
    ///
    /// Measured on the clip that prompted this: the tail came back at every
    /// residual pause from 0s to 4s and was lost at the original 13.9s, so the
    /// value is picked from the middle of a wide plateau rather than tuned to
    /// an edge.
    static let maxPauseSeconds = 2.0

    /// A clip with its long internal pauses cut out, and the map back to where
    /// its audio came from.
    struct ClosedClip {
        let samples: [Float]
        /// One per surviving run, in seconds: where it sits now, where it sat
        /// in the recording, and how long it is.
        let pieces: [(now: Double, was: Double, length: Double)]
        let pauses: Int

        var seconds: Double { Double(samples.count) / Transcriber.sampleRate }
    }

    /// Cuts the middle out of any pause longer than `minPauseToClose`, leaving
    /// `maxPauseSeconds` of it behind.
    ///
    /// Returns nil — meaning "decode the clip as it is" — for everything that
    /// cannot hit the seam: clips that fit a single decoder window, clips whose
    /// pauses are all short, and clips not in the recorder's own format. That
    /// nil is most of them, and it is what keeps this off the common path.
    nonisolated static func closeLongPauses(_ gate: SpeechGate) -> ClosedClip? {
        guard gate.decodable else { return nil }
        // One window, no seam, nothing to fix.
        guard gate.samples.count > ASRConstants.maxModelSamples else { return nil }
        guard gate.segments.count > 1 else { return nil }

        let keep = maxPauseSeconds / 2
        let count = gate.samples.count
        func index(_ seconds: Double) -> Int {
            min(max(Int((seconds * sampleRate).rounded()), 0), count)
        }

        var runs: [Range<Int>] = []
        var cursor = 0
        var pauses = 0
        for i in 1..<gate.segments.count {
            let pause = gate.segments[i].start - gate.segments[i - 1].end
            guard pause > minPauseToClose else { continue }
            let cut = index(gate.segments[i - 1].end + keep)
            let resume = index(gate.segments[i].start - keep)
            guard cut > cursor, resume > cut else { continue }
            runs.append(cursor..<cut)
            cursor = resume
            pauses += 1
        }
        guard pauses > 0 else { return nil }
        if cursor < count { runs.append(cursor..<count) }

        var samples: [Float] = []
        samples.reserveCapacity(runs.reduce(0) { $0 + $1.count })
        var pieces: [(now: Double, was: Double, length: Double)] = []
        for run in runs {
            pieces.append((
                now: Double(samples.count) / sampleRate,
                was: Double(run.lowerBound) / sampleRate,
                length: Double(run.count) / sampleRate
            ))
            samples.append(contentsOf: gate.samples[run])
        }
        return ClosedClip(samples: samples, pieces: pieces, pauses: pauses)
    }

    /// Puts the word timings back on the recording's own clock.
    ///
    /// Without this every timestamp in the trace would refer to a clip that
    /// exists only inside this function, and `docs/cli.md`'s "did the decoder
    /// stop, or the gate?" query — which reads `asr.words` against
    /// `vad.segments` — would compare two different timelines.
    nonisolated static func restoreTimings(
        _ result: ASRResult, closed: ClosedClip, seconds: Double
    ) -> ASRResult {
        func was(_ now: Double) -> Double {
            for piece in closed.pieces where now < piece.now + piece.length {
                return piece.was + max(0, now - piece.now)
            }
            guard let last = closed.pieces.last else { return now }
            return last.was + last.length
        }

        return ASRResult(
            text: result.text,
            confidence: result.confidence,
            duration: seconds,
            processingTime: result.processingTime,
            tokenTimings: result.tokenTimings.map { timings in
                timings.map {
                    TokenTiming(
                        token: $0.token,
                        tokenId: $0.tokenId,
                        startTime: was($0.startTime),
                        endTime: was($0.endTime),
                        confidence: $0.confidence
                    )
                }
            },
            performanceMetrics: result.performanceMetrics,
            ctcDetectedTerms: result.ctcDetectedTerms,
            ctcAppliedTerms: result.ctcAppliedTerms
        )
    }

    /// The last, blunt pass: literal substitutions from the config.
    ///
    /// Runs after vocabulary boosting has had its go, and only helps for terms
    /// that boosting missed. Word-boundary matched and case-insensitive so
    /// "mick" and "Mick" both land, but "Mickey" is left alone.
    /// How names get fixed — see `Replacements`.
    nonisolated static func applyReplacements(
        to text: String, config: Config, app: Pipeline.App? = nil,
        seed: Scope = Scope(),
        progress: (@Sendable (String) -> Void)? = nil
    ) async -> String {
        await Replacements.apply(
            to: text, config: config, app: app, seed: seed, progress: progress
        )
    }
}

enum TranscriberError: LocalizedError {
    case notReady
    case unsupportedSystem

    var errorDescription: String? {
        switch self {
        case .notReady:
            return "The speech model isn't loaded yet."
        case .unsupportedSystem:
            return "Transcription needs macOS 14 or later."
        }
    }
}
