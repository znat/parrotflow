import CoreML
import Foundation

/// The words of a text a tagger model says the speaker took back.
///
/// The folder a transform's `tagger:` names holds `tagger.mlmodelc`,
/// `tokenizer.json` and `tagger.json`. The model reads `input_ids` and
/// `attention_mask`, [1, 256] int32, and returns `p`, [1, 256] float32: the
/// chance each subword's word goes. A word is read at its last subword.
struct WordTagger: @unchecked Sendable {

    struct Removal: Encodable, Sendable, Equatable {
        /// Code points into the envelope's `text`, so a Python string slices by them.
        let at: Int
        let len: Int

        enum CodingKeys: String, CodingKey, CaseIterable { case at, len }
    }

    struct Settings: Decodable {
        let threshold: Double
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
    private let tokenizer: ScalarBPE
    private let bos: Int
    private let eos: Int

    init(folder: URL) throws {
        settings = try JSONDecoder().decode(
            Settings.self, from: Data(contentsOf: folder.appendingPathComponent("tagger.json")))
        guard settings.words > 0, (0.0 ... 1.0).contains(settings.threshold) else {
            throw Failure.malformed("tagger.json has a threshold outside 0 to 1, or no words")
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

    func removals(in text: String) throws -> [Removal] {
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
        var out: [Removal] = []
        for window in Self.windows(strings, limit: settings.words) {
            let found = try probabilities(Array(strings[window]))
            for (at, p) in zip(window, found) where Double(p) >= settings.threshold {
                out.append(Removal(at: words[at].lowerBound, len: words[at].count))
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
        let output = try model.prediction(from: MLDictionaryFeatureProvider(
            dictionary: ["input_ids": input, "attention_mask": mask]))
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
            return tagger
        } catch {
            failed.insert(folder)
            throw error
        }
    }

    func warm(_ folders: [URL]) {
        for folder in folders { Task { try? await prepare(folder) } }
    }

    private func ready(_ folder: URL) async -> WordTagger? {
        if let tagger = loaded[folder] { return tagger }
        Task { try? await prepare(folder) }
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
            let started = Date()
            do {
                let tagger = try WordTagger(folder: folder)
                _ = try tagger.probabilities(["I", "mean", "it."])
                Log.write(String(format: "word tagger: loaded in %.1fs", Date().timeIntervalSince(started)))
                return tagger
            } catch {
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
        guard let tagger = await shared.ready(folder) else {
            Log.write("pipeline: \(stage) runs without its tagger — not loaded")
            return nil
        }
        guard tagger.settings.languages.contains(language) else { return nil }
        do {
            return try tagger.removals(in: text)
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
