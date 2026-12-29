import CoreML
import Foundation

/// The words of a text a tagger model says the speaker took back.
///
/// The folder a transform's `tagger:` names holds `tagger.mlmodelc`,
/// `tokenizer.json` and `tagger.json`. The model reads `input_ids` and
/// `attention_mask`, [1, 256] int32, and returns `p`, [1, 256] float32: the
/// chance each subword's word goes. A word is read at its last subword.
///
/// A folder can hold one such folder per language, named by its code: `fr`.
struct WordTagger: @unchecked Sendable {

    struct Removal: Encodable, Sendable, Equatable {
        /// Code points into the envelope's `text`, so a Python string slices by them.
        let at: Int
        let len: Int

        enum CodingKeys: String, CodingKey, CaseIterable { case at, len }
    }

    struct Settings: Decodable {
        let threshold: Double
        /// A run of words over `threshold` goes only if one of them reaches this.
        let start: Double?
        /// The words Qwen reads before the text when it checks a cut. Nil: no check.
        let check: String?
        let languages: [String]
        /// Words per call. The model learned from texts up to this long.
        let words: Int
    }

    enum Failure: LocalizedError {
        case malformed(String)
        var errorDescription: String? {
            switch self {
            case .malformed(let what): return "word tagger: \(what)"
            }
        }
    }

    static let length = 256

    let settings: Settings
    private let model: MLModel
    /// `MLModel.prediction` is not thread-safe, and dictations can overlap.
    private let lock = NSLock()
    private let tokenizer: ScalarBPE
    private let bos: Int
    private let eos: Int

    init(folder: URL) throws {
        settings = try JSONDecoder().decode(
            Settings.self, from: Data(contentsOf: folder.appendingPathComponent("tagger.json")))
        guard settings.words > 0, (0.0 ... 1.0).contains(settings.threshold),
              (0.0 ... 1.0).contains(settings.start ?? settings.threshold)
        else {
            throw Failure.malformed("tagger.json has a threshold or a start outside 0 to 1, or no words")
        }
        tokenizer = try ScalarBPE(contentsOf: folder.appendingPathComponent("tokenizer.json"))
        guard let bos = tokenizer.id(of: "<bos>"), let eos = tokenizer.id(of: "<eos>") else {
            throw Failure.malformed("the tokenizer has no <bos> or <eos>")
        }
        self.bos = bos
        self.eos = eos
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: folder.appendingPathComponent("tagger.mlmodelc"), configuration: configuration)
    }

    /// The folders `folder` names: itself, and one per language inside it.
    static func folders(in folder: URL) -> [URL] {
        let inside = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let own = inside.sorted { $0.path < $1.path }.filter(holdsTagger)
        return own.isEmpty || holdsTagger(folder) ? [folder] + own : own
    }

    /// The folder that answers for `language`.
    static func folder(_ folder: URL, for language: String) -> URL {
        if DisfluencyTaggers.isBuiltIn(folder) { return DisfluencyTaggers.folder(language) }
        let own = folder.appendingPathComponent(language, isDirectory: true)
        return !language.isEmpty && holdsTagger(own) ? own : folder
    }

    /// Whether its cuts are checked by Qwen, read without loading the model.
    static func isChecked(_ folder: URL) -> Bool {
        if let language = DisfluencyTaggers.language(of: folder) { return DisfluencyTaggers.checked.contains(language) }
        let file = folder.appendingPathComponent("tagger.json")
        return (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: file)))?.check != nil
    }

    private static func holdsTagger(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("tagger.json").path)
    }

    /// A text's words, and the runs of them the model cuts.
    struct Cuts {
        let words: [String]
        let places: [Range<Int>]
        var runs: [Range<Int>]

        var removals: [Removal] {
            runs.joined().map { Removal(at: places[$0].lowerBound, len: places[$0].count) }
        }
    }

    func cuts(in text: String) throws -> Cuts {
        let scalars = Array(text.unicodeScalars)
        var words: [Range<Int>] = []
        var start: Int?
        for at in 0 ... scalars.count {
            let inside = at < scalars.count && !scalars[at].properties.isWhitespace
            if inside, start == nil { start = at }
            if !inside, let from = start {
                words.append(from ..< at)
                start = nil
            }
        }
        let strings = words.map { String(String.UnicodeScalarView(scalars[$0])) }
        var found: [Double] = []
        for window in Self.windows(strings, limit: settings.words) {
            found += try probabilities(Array(strings[window])).map(Double.init)
        }
        return Cuts(words: strings, places: words, runs: Self.runs(
            found, threshold: settings.threshold, start: settings.start ?? settings.threshold))
    }

    /// Neighbours over `threshold`, one of them at `start` or more.
    static func runs(_ p: [Double], threshold: Double, start: Double) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var from: Int?
        for at in 0 ... p.count {
            let over = at < p.count && p[at] >= threshold
            if over, from == nil { from = at }
            if !over, let first = from {
                if p[first ..< at].contains(where: { $0 >= start }) { out.append(first ..< at) }
                from = nil
            }
        }
        return out
    }

    /// At most `limit` words each, ending on a sentence mark when one stands
    /// in the second half.
    static func windows(_ words: [String], limit: Int) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var from = 0
        while from < words.count {
            var to = min(words.count, from + limit)
            if to < words.count,
               let mark = (from + limit / 2 ..< to).last(where: { ".?!".contains(words[$0].last ?? " ") }) {
                to = mark + 1
            }
            out.append(from ..< to)
            from = to
        }
        return out
    }

    /// One value per word. Words that do not fit one call are halved.
    func probabilities(_ words: [String]) throws -> [Float] {
        var ids = [bos]
        var last: [Int] = []
        for word in words {
            let piece = tokenizer.encode(word)
            guard !piece.isEmpty else { throw Failure.malformed("a word with no subword") }
            ids += piece
            last.append(ids.count - 1)
        }
        ids.append(eos)
        guard ids.count <= Self.length else {
            guard words.count > 1 else { throw Failure.malformed("one word over \(Self.length) subwords") }
            let half = words.count / 2
            return try probabilities(Array(words[..<half])) + probabilities(Array(words[half...]))
        }
        let input = try MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32)
        let mask = try MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32)
        for at in 0 ..< Self.length {
            input[at] = NSNumber(value: at < ids.count ? ids[at] : 0)
            mask[at] = NSNumber(value: at < ids.count ? 1 : 0)
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["input_ids": input, "attention_mask": mask])
        let output = try lock.withLock { try model.prediction(from: features) }
        guard let p = output.featureValue(for: "p")?.multiArrayValue,
              p.shape.map(\.intValue) == [1, Self.length]
        else { throw Failure.malformed("p is not [1, \(Self.length)]") }
        let found = last.map { p[$0].floatValue }
        guard found.allSatisfy(\.isFinite) else { throw Failure.malformed("a probability that is not a number") }
        return found
    }
}

/// Loads each folder's tagger once.
actor WordTaggers {

    static let shared = WordTaggers()

    /// A dictation waits this long for a load, then goes on without.
    static let dictationWait: Double = 2.0

    private var loads: [URL: Task<WordTagger, Error>] = [:]
    private var loaded: [URL: WordTagger] = [:]
    private var failed: Set<URL> = []

    func prepare(_ folder: URL) async throws -> WordTagger {
        let load = load(folder)
        do {
            let tagger = try await load.value
            loaded[folder] = tagger
            if tagger.settings.check != nil, #available(macOS 14, *) { await SentenceReadings.shared.warm() }
            return tagger
        } catch {
            if DisfluencyTaggers.language(of: folder) != nil {
                loads[folder] = nil  // the next dictation fetches again
            } else {
                failed.insert(folder)
            }
            throw error
        }
    }

    func warm(_ folders: [URL]) {
        for folder in folders {
            // The folder may have been repaired since.
            if failed.remove(folder) != nil { loads[folder] = nil }
            Task { try? await prepare(folder) }
        }
    }

    private func ready(_ folder: URL) async -> WordTagger? {
        if let tagger = loaded[folder] { return tagger }
        Task { try? await prepare(folder) }
        if let language = DisfluencyTaggers.language(of: folder), !DisfluencyTaggers.isCached(language) { return nil }
        let deadline = Date().addingTimeInterval(Self.dictationWait)
        while Date() < deadline, !failed.contains(folder) {
            if let tagger = loaded[folder] { return tagger }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return loaded[folder]
    }

    private func load(_ folder: URL) -> Task<WordTagger, Error> {
        if let load = loads[folder] { return load }
        let load = Task.detached(priority: .userInitiated) {
            let row = DisfluencyTaggers.language(of: folder).map(DisfluencyTaggers.download)
            do {
                if let row, let language = DisfluencyTaggers.language(of: folder) {
                    try await DisfluencyTaggers.fetch(language)
                    ModelDownloads.report(row.id, .loading)
                }
                let started = Date()
                let tagger = try WordTagger(folder: folder)
                _ = try tagger.probabilities(["I", "mean", "it."])
                Log.write(String(format: "word tagger: loaded in %.1fs", Date().timeIntervalSince(started)))
                if let row { ModelDownloads.report(row.id, .installed) }
                return tagger
            } catch {
                if let row {
                    ModelDownloads.report(row.id, .failed(ModelDownloads.failure(error, needs: row.peakLabel)))
                }
                Log.write("word tagger: \(folder.path) does not load — \(error.localizedDescription)")
                throw error
            }
        }
        loads[folder] = load
        return load
    }

    /// Nil, with a log line, when the tagger cannot answer. The transform then
    /// runs as if it named none.
    static func removals(
        in text: String, language: String, folder: URL, stage: String
    ) async -> [WordTagger.Removal]? {
        if DisfluencyTaggers.isBuiltIn(folder), !DisfluencyTaggers.languages.contains(language) { return nil }
        let folder = WordTagger.folder(folder, for: language)
        guard let tagger = await shared.ready(folder) else {
            Log.write("pipeline: \(stage) runs without its tagger — not loaded")
            return nil
        }
        guard tagger.settings.languages.contains(language) else { return nil }
        do {
            var cuts = try tagger.cuts(in: text)
            guard let lead = tagger.settings.check, !cuts.runs.isEmpty else { return cuts.removals }
            guard #available(macOS 14, *) else { return nil }
            let found = cuts.runs.count
            cuts.runs = try await SentenceReadings.shared.keeping(cuts, lead: lead)
            if cuts.runs.count < found {
                Log.write("pipeline: \(stage) — the check refused \(found - cuts.runs.count) of \(found) cuts")
            }
            return cuts.removals
        } catch {
            Log.write("pipeline: \(stage) runs without its tagger — \(error.localizedDescription)")
            return nil
        }
    }
}

extension WordTagger.Removal: EnvelopeDescribed {
    static let schemaName = "Removal"
    static func field(_ key: CodingKeys) -> EnvelopeField { .required(.integer) }
}
