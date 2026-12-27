import Foundation
import MLX
import MLXLLM
import MLXLMCommon

/// Reads one boundary three ways and says which reading the language model
/// prefers.
///
/// For `…the LLM with. The vocabulary is slower` the three readings are
///
///     ". The vocabulary is slower"     the period is real
///     " the vocabulary is slower"      the pause cut one sentence in two
///     ", the vocabulary is slower"     it is really a comma
///
/// The first reading is the mark the transcriber actually wrote, so a
/// `word? Capital` boundary is read `"? Word"`, `", word"` and `" word"`.
/// Reading every configured ender at every boundary was measured too and is
/// worse: 259 of 325 question cuts repaired against 265, for a fourth forward
/// pass.
///
/// Each is scored as `sum of log P(token | everything before it)` over the
/// continuation, **divided by the token count**, and the highest wins. There is
/// no threshold and nothing to calibrate. On summed log-probability instead of
/// per-token the joined reading wins by being shortest — 97% of cuts repaired
/// and 33 real endings destroyed.
///
/// The comma is a reading, not a term in a subtraction. 26% of real sentence
/// endings pick it, and that is why none of them picks `join`. Scoring
/// `max(mark) - log P(next)` instead gives 64% against this shape's 81%.
///
/// **It is a marked-boundary reading only.** Where there is no mark, nothing is
/// written unless `join` wins, so a comma win there is not a decision but a veto
/// on a join that already beat both readings that keep the capital. Measured
/// over 616 bare capitals mined from 3,336 English dictations, 225 of which
/// reach the model: dropping it lowercases 129 against 87, and of the 42 it
/// changes, 40 are right and 2 destroy a correct capital. A margin threshold
/// does not buy those two back — 13 of the 40 repairs sit below their margin.
///
/// Qwen3-1.7B Base, 4-bit. A base model, not an instruct one: an instruct
/// quant of the 0.6B repaired 76% of cuts. A boundary costs about 100 ms
/// median, 2.5x the 0.6B, and the model peaks at 1.3 GB of MLX memory.
///
/// The three readings go into one padded batch, which reads the weights once.
/// At 0.6B that was 50 ms against 70 ms for three separate passes, and a
/// shared KV cache for the prefix was slower still: one forward cost 23 ms
/// whatever the length, so caching the prefix added a fourth pass.
@available(macOS 14, *)
actor SentenceReadings {

    static let shared = SentenceReadings()

    /// The row the setup screen draws for it.
    static let download = ModelDownload(
        id: "sentence-readings", name: "Qwen3 1.7B Base", megabytes: 935, peak: 935,
        group: .language, blocking: false,
        costOfFailure: "a sentence a pause cut in two is left as it arrived,"
            + " and every vocabulary place is left as it was heard"
    )

    /// mlx-community has no 4-bit 1.7B Base. This repository is
    /// `mlx_lm.convert -q --q-bits 4` of `Qwen/Qwen3-1.7B-Base`; its
    /// `model.safetensors` is sha256 3b299043…f0448d. Its `tokenizer.json`
    /// alone gives the ids of the 0.6B's tokenizer files on 8718 sequences.
    static let cache = MLXModelCache(
        repository: "bluevisor/Qwen3-1.7B-Base-4bit-mlx",
        revision: "d12621072e81eb70d6ba1f01583141785c74fa6a",
        files: [
            "config.json",
            "model.safetensors",
            "tokenizer.json",
            "tokenizer_config.json",
        ],
        directory: AppVariant.supportDirectory
            .appendingPathComponent("models/qwen3-1.7b-base-4bit", isDirectory: true),
        lockURL: AppVariant.supportDirectory
            .appendingPathComponent("models/qwen3-1.7b-base.lock"),
        label: "sentence readings",
        downloadID: download.id
    )

    static var directory: URL { cache.directory }
    static var isCached: Bool { cache.isCached }

    /// The key of the reading that removes the period.
    static let join = "join"

    /// Marks after which the next word keeps its capital.
    static let enders: Set<String> = [".", "?", "!"]

    /// Words kept either side of the boundary, the next word counting as the
    /// first on the right. The measurement was made at 12.
    static let radius = 12

    enum Failure: LocalizedError {
        case notQwen(String)
        case empty
        case notLoaded

        var errorDescription: String? {
            switch self {
            case .notQwen(let kind):
                return "the sentence model loaded as \(kind), not Qwen3"
            case .empty:
                return "sentence readings: nothing either side of the boundary"
            case .notLoaded:
                return "the sentence model is not in memory yet"
            }
        }
    }

    // MARK: - the three readings

    /// One reading of the boundary: the mark written there, and whether the
    /// word after it keeps its capital.
    struct Reading: Sendable {
        let key: String
        let mark: String
        let capital: Bool
    }

    /// One reading, scored.
    struct Score: Sendable {
        let key: String
        /// Log-probability per token of the continuation.
        let mean: Double
        let tokens: Int
        /// True when the boundary character merged into the last prefix token,
        /// so the score starts at the first token that actually differs.
        let retokenised: Bool
    }

    /// The readings, in the order the winner is picked from: the mark found in
    /// the text, then the configured marks that do not end a sentence, then
    /// the join. First past the post, so an exact tie leaves the boundary
    /// alone.
    ///
    /// The other enders are left out. A boundary already carries one, and
    /// swapping a period for a question mark is not a repair this stage makes.
    static func readings(found: String, marks: [String]) -> [Reading] {
        ([found] + marks.filter { !enders.contains($0) && $0 != found })
            .map { Reading(key: $0, mark: $0, capital: enders.contains($0)) }
            + [Reading(key: join, mark: "", capital: false)]
    }

    /// The shared prefix and one continuation per reading.
    ///
    /// The left side loses its trailing mark, so a caller that kept it and one
    /// that did not build the same window.
    ///
    /// Checked against hand-written expectations by
    /// `scripts/check-sentence-window.sh`. No model, so it runs in CI.
    static func build(
        left: String, right: String, found: String, marks: [String]
    ) -> (prefix: String, continuations: [String])? {
        var bare = left
        while let last = bare.last, enders.contains(String(last)) { bare.removeLast() }
        let leftWords = bare.split(whereSeparator: \.isWhitespace).map(String.init)
        let rightWords = right.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !leftWords.isEmpty, !rightWords.isEmpty else { return nil }
        let prefix = leftWords.suffix(radius).joined(separator: " ")
        let first = rightWords[0]
        let up = first.prefix(1).uppercased() + first.dropFirst()
        let lo = first.prefix(1).lowercased() + first.dropFirst()
        let rest = rightWords.count > 1
            ? Array(rightWords[1 ..< min(radius, rightWords.count)]) : []
        let tail = rest.isEmpty ? "" : " " + rest.joined(separator: " ")
        let continuations = readings(found: found, marks: marks).map {
            "\($0.mark) \($0.capital ? up : lo)\(tail)"
        }
        return (prefix, continuations)
    }

    // MARK: - loading

    private var loaded: ModelContext?

    /// The load in flight, if any. Actor isolation stops a torn read of
    /// `loaded`, not two callers both finding it nil across the same `await`.
    private var loading: Task<Built, Error>?

    /// The model and the states over it, made in one task. Every caller that
    /// shares the load gets both, before any of them can load an adapter.
    private struct Built {
        let context: ModelContext
        let states: Qwen3States?
    }

    /// True once the weights are in memory.
    ///
    /// The stage asks before it runs. A dictation must never wait on a 935 MB
    /// download and a 2 s load: the boundaries of that one dictation are left
    /// alone and the warm starts instead.
    var isLoaded: Bool { loaded != nil }

    /// Loaded into the model and switched off. See `SentenceReadings+Judge.swift`.
    var judge: Judge?

    /// Set by the app only. A CLI binary shares the release app's support
    /// folder, and a release from before the 1.7B still reads the 0.6B there.
    private var retiresOldModel = false

    /// Removes the 0.6B sentence model now if the 1.7B is loaded, else right
    /// after it loads. A failed load keeps it.
    func retireOldModelOnceLoaded() {
        retiresOldModel = true
        if loaded != nil { RetiredModels.prune(.qwenBase06, in: AppVariant.supportDirectory) }
    }

    /// The first `WordVectors.layer` blocks, sharing the loaded weights. Built
    /// with the model, so before any adapter. See `SentenceReadings+Vectors.swift`.
    /// Nil until built: the word vectors then throw, so the portrait and the
    /// slot test say nothing, and `warm` tries again.
    var states: Qwen3States?

    /// True once the word vectors can be read, which needs the model loaded and
    /// `states` built over it.
    var vectorsReady: Bool { states != nil }

    /// When a failed load may be tried again. A held `flock` on the model cache
    /// is the failure this exists for: another process is fetching, and the
    /// next dictation would otherwise never look again. Not a latch — but not
    /// every dictation either, because a damaged cache makes the load re-fetch
    /// 935 MB.
    private var retryAfter: Date?
    private static let backoff: TimeInterval = 300

    /// Forgets the backoff and starts the load, for the setup screen's repair
    /// button.
    ///
    /// The two steps are one call because they are one decision. Clearing the
    /// deadline and warming from separate tasks races: `warm` can reach the
    /// actor first, still see the deadline, and return — leaving the row back
    /// on "waiting" with nothing fetching.
    func retryNow() {
        retryAfter = nil
        warm()
    }

    /// Starts the load if nothing is doing it, and returns at once. With the
    /// model already loaded, builds `states` if they are missing.
    func warm() {
        if let loaded {
            buildStates(over: loaded.model)
            return
        }
        guard loading == nil else { return }
        if let retryAfter, Date() < retryAfter { return }
        Task { [weak self] in
            do { try await self?.prepare() } catch {
                await self?.hold(after: error)
            }
        }
    }

    private func hold(after error: Error) {
        retryAfter = Date().addingTimeInterval(Self.backoff)
        Log.write("sentence readings: \(error.localizedDescription);"
            + " boundaries are left as decoded until they load")
    }

    func prepare(progress: (@Sendable (String) -> Void)? = nil) async throws {
        _ = try await context(progress: progress)
    }

    func context(
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> ModelContext {
        if let loaded { return loaded }
        if let loading { return adopt(try await loading.value) }

        let task = Task<Built, Error> { try await Self.build(progress: progress) }
        loading = task
        defer { loading = nil }
        do {
            let context = adopt(try await task.value)
            ModelDownloads.report(Self.download.id, .installed)
            if retiresOldModel { RetiredModels.prune(.qwenBase06, in: AppVariant.supportDirectory) }
            return context
        } catch {
            ModelDownloads.report(
                Self.download.id,
                .failed(ModelDownloads.failure(error, needs: Self.download.peakLabel))
            )
            throw error
        }
    }

    /// Whichever sharer of the load resumes first takes it, so `states` is set
    /// in the same step as `loaded`, before any caller holds the model.
    private func adopt(_ built: Built) -> ModelContext {
        if loaded == nil {
            loaded = built.context
            states = built.states
        }
        return loaded ?? built.context
    }

    /// The retry after a failed build. Only while no adapter is loaded: built
    /// before the judge's LoRA, the states were measured to never see it.
    private func buildStates(over model: any LanguageModel) {
        guard states == nil else { return }
        guard judge == nil else {
            Log.write("sentence readings: no word vectors, and the term judge is loaded;"
                + " they are built at the next launch")
            return
        }
        states = Self.makeStates(over: model)
    }

    /// A failure is logged and left for the next `warm`.
    private static func makeStates(over model: any LanguageModel) -> Qwen3States? {
        do {
            return try Qwen3States(directory: cache.directory, sharing: model, layers: WordVectors.layer)
        } catch {
            Log.write("sentence readings: no word vectors yet — \(error.localizedDescription)")
            return nil
        }
    }

    /// Deletes the cache, so the next `prepare` fetches it again. `build`
    /// skips the fetch whenever `isCached` is true, weights that load as the
    /// wrong model included.
    static func discardCache() {
        try? FileManager.default.removeItem(at: cache.directory)
    }

    private static func build(
        progress: (@Sendable (String) -> Void)?
    ) async throws -> Built {
        try await cache.ensure(progress: progress)
        // 1.9s of load after the download, with the boundary stage standing
        // aside throughout. Reported, so the wait has a name.
        ModelDownloads.report(download.id, .loading)
        let context = try await loadModel(from: cache.directory, using: FolderTokenizer())
        guard context.model is Qwen3Model else {
            throw Failure.notQwen(String(describing: type(of: context.model)))
        }
        MLXModelCache.limitBufferPool()
        return Built(context: context, states: makeStates(over: context.model))
    }

    // MARK: - scoring

    /// The three readings of one boundary, scored.
    func read(
        left: String, right: String, found: String, marks: [String]
    ) async throws -> [Score] {
        guard let built = Self.build(
            left: left, right: right, found: found, marks: marks
        ) else {
            throw Failure.empty
        }
        let context = try await context()
        guard let model = context.model as? Qwen3Model else {
            throw Failure.notQwen(String(describing: type(of: context.model)))
        }
        return Self.score(
            prefix: built.prefix, continuations: built.continuations,
            keys: Self.readings(found: found, marks: marks).map(\.key),
            model: model, tokenizer: context.tokenizer
        )
    }

    /// The summed log-probability of each continuation after `prefix`, for
    /// `ContextSpelling`. Not divided by the token count.
    ///
    /// Split the way the prototype's scorer split it: the prefix is
    /// left-padded with newline tokens to a multiple of 64, and the score
    /// starts at the first token that differs from the padded prefix. The
    /// padding changes every score, so it stays.
    ///
    /// One row per forward pass. A 2000-character prefix is about 600 tokens,
    /// and the logits of one such row are about 200 MB. Stops at `budget`
    /// seconds and returns the totals finished by then, so the result can be
    /// shorter than `continuations`. A pass that ends late is dropped; one
    /// already running is not cut.
    func totals(
        prefix: String, continuations: [String], budget: TimeInterval
    ) async throws -> [Double] {
        let deadline = Date().addingTimeInterval(budget)
        let context = try await context()
        guard let model = context.model as? Qwen3Model else {
            throw Failure.notQwen(String(describing: type(of: context.model)))
        }
        let tokenizer = context.tokenizer
        let newline = tokenizer.encode(text: "\n", addSpecialTokens: false).last ?? 0
        let bare = tokenizer.encode(text: prefix, addSpecialTokens: false)
        let lead = Array(repeating: newline, count: (64 - bare.count % 64) % 64)
        let padded = lead + bare
        var totals: [Double] = []
        for continuation in continuations {
            guard Date() < deadline else { break }
            let full = lead + tokenizer.encode(text: prefix + continuation, addSpecialTokens: false)
            let from = max(1, zip(full, padded).prefix { $0.0 == $0.1 }.count)
            guard from < full.count else {
                totals.append(0)
                continue
            }
            let logits = model(MLXArray(full.map { Int32($0) }, [1, full.count]), cache: nil)
            let slice = logits[0, (from - 1) ..< (full.count - 1)].asType(.float32)
            let targets = MLXArray(full[from...].map { Int32($0) }, [full.count - from, 1])
            let total = (takeAlong(slice, targets, axis: 1)
                - logSumExp(slice, axis: 1, keepDims: true)).sum()
            total.eval()
            guard Date() < deadline else { break }
            totals.append(Double(total.item(Float.self)))
        }
        return totals
    }

    /// Every reading padded into one batch and scored in one forward pass.
    ///
    /// Right-padded with the prefix's last token, causal attention, and the pad
    /// columns are never scored, so the padding cannot reach a score.
    ///
    /// The prefix does not always tokenize the same inside the full sequence:
    /// on 2 of 972 bench sequences the boundary character merges into the last
    /// prefix token — the case is a left side ending `names).`. Slicing the
    /// continuation at the prefix's length would then score the wrong tokens,
    /// so the scored span starts at the first token that actually differs.
    private static func score(
        prefix: String, continuations: [String], keys: [String],
        model: Qwen3Model, tokenizer: any MLXLMCommon.Tokenizer
    ) -> [Score] {
        let prefixIds = tokenizer.encode(text: prefix, addSpecialTokens: false)
        let p = prefixIds.count
        let fulls = continuations.map {
            tokenizer.encode(text: prefix + $0, addSpecialTokens: false)
        }
        let width = fulls.map(\.count).max() ?? 0
        guard width > 0, p > 0 else { return [] }

        let pad = Int32(prefixIds.last ?? 0)
        var flat: [Int32] = []
        flat.reserveCapacity(width * fulls.count)
        for full in fulls {
            flat.append(contentsOf: full.map { Int32($0) })
            flat.append(contentsOf: Array(repeating: pad, count: width - full.count))
        }
        let logits = model(MLXArray(flat, [fulls.count, width]), cache: nil)

        var starts: [Int] = []
        var totals: [MLXArray] = []
        for (b, full) in fulls.enumerated() {
            let shared = zip(full, prefixIds).prefix { $0.0 == $0.1 }.count
            let from = max(1, min(shared, full.count - 1))
            starts.append(from)
            let n = full.count - from
            let slice = logits[b, (from - 1) ..< (full.count - 1)].asType(.float32)
            let targets = MLXArray(full[from...].map { Int32($0) }, [n, 1])
            let picked = takeAlong(slice, targets, axis: 1)
            totals.append((picked - logSumExp(slice, axis: 1, keepDims: true)).sum())
        }
        let stackedTotals = stacked(totals)
        stackedTotals.eval()
        let sums = stackedTotals.asArray(Float.self)

        return keys.indices.map { i in
            let n = fulls[i].count - starts[i]
            return Score(
                key: keys[i], mean: Double(sums[i]) / Double(n), tokens: n,
                retokenised: starts[i] != p
            )
        }
    }
}
