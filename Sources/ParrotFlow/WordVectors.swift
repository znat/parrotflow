import CryptoKit
import Foundation
import MLXLMCommon

/// The vectors the vocabulary step compares: the sentence model's per-token
/// states after block 24 of 28, pooled. `SentenceReadings.vector` computes them.
///
/// Two vectors come out of the same forward pass. The **word** vector is the
/// mean of the sub-token states of one word where it sits in the sentence. The
/// **context** vector is the mean of every other token. A vocabulary term is
/// unknown to the tokenizer by construction, so it has no static embedding of
/// its own; these are the only vectors it has.
///
/// Three things make a causal LM's states usable here, each measured on the
/// 24 portrait cases. `<|endoftext|>` goes in front and is never pooled: the
/// model parks a huge-norm state on position 0, and without the prefix that is
/// the sentence's first word. Block 24 and not the last: the last layer's
/// spread is ten times narrower. And a centre per language is subtracted
/// before the vector is normalised. On a 348-row bench of real dictations this
/// tied Qwen3-Embedding 0.6B, AUC 0.867 against 0.869, so that model is no
/// longer downloaded.
enum WordVectors {

    /// Blocks run before the states are read.
    static let layer = 24

    /// `<|endoftext|>` in the Qwen3 tokenizer.
    static let sink = 151_643

    enum Failure: LocalizedError {
        case spanNotFound(word: String, in: String)
        case noStates
        case centre(String)

        var errorDescription: String? {
            switch self {
            case .spanNotFound(let word, let sentence):
                return "\"\(word)\" has no clean token span in \"\(sentence)\""
            case .noStates:
                return "the sentence model's states could not be read"
            case .centre(let why):
                return "the vector centre \(why)"
            }
        }
    }

    /// Which side of the slot a vector is taken from.
    enum Side {
        /// The sub-tokens of the word itself.
        case word
        /// Every token except the word's.
        case around
    }

    // MARK: - the centre

    /// One centre per language: the mean state of 40 invented sentences in
    /// built-in/data/portrait-centre-<language>.txt. `--vector-centre`
    /// rebuilds each byte for byte. With the English centre alone, French
    /// scored 25/19/20 right/wrong/quiet on the dev-pack bench against 43/16/5
    /// for Qwen3-Embedding; with its own, 42/16/6.
    static let centreSHA256 = [
        "en": "183aa5c5fe7c388a36246c6d971fd6c32080102a4ffe59e677d7d18a3603f582",
        "fr": "d809d132aadb16b198c2c6a53f887fb2a01116ed9630d24446c8dbd01869adc1",
    ]

    /// A language with no centre of its own reads with this one.
    static let fallbackLanguage = "en"

    /// Part of the portrait cache's name, so a new centre rebuilds every
    /// portrait.
    static var centreTag: String {
        centreSHA256.sorted { $0.key < $1.key }.map { $0.key + $0.value.prefix(8) }.joined(separator: "-")
    }

    /// The language a sentence is read in, among those with a centre.
    static func language(of text: String) -> String {
        DictationLanguage.detect(text, allowed: centreSHA256.keys.sorted(), fallback: fallbackLanguage)
    }

    static func centre(for language: String) throws -> [Float] {
        guard let found = centres[language] ?? centres[fallbackLanguage] else {
            throw Failure.centre("for \(language) is missing")
        }
        return try found.get()
    }

    private static let centres = Dictionary(uniqueKeysWithValues: centreSHA256.map { language, sum in
        (language, Result { try loadCentre(language, sum: sum) })
    })

    private static func loadCentre(_ language: String, sum: String) throws -> [Float] {
        let url = centreURL(language)
        let data = try Data(contentsOf: url)
        let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard got == sum else { throw Failure.centre("at \(url.path) fails its sha256") }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static func centreURL(_ language: String) -> URL {
        let name = "portrait-centre-\(language).f32"
        if !Permissions.isRunningFromBuildDirectory,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent(name),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("built-in/data/\(name)")
    }

    /// Cosine between two unit vectors of the same length.
    static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var total = 0.0
        for i in a.indices { total += Double(a[i]) * Double(b[i]) }
        return total
    }

    // MARK: - finding the word's tokens

    /// The token indices that cover the characters of `word`.
    ///
    /// `swift-transformers` gives no character offsets, so they are rebuilt:
    /// decoding the first k tokens gives the offset after token k, for every k.
    /// That is `offset_mapping` by another route, and it is the only route that
    /// works — counting the tokens of the text before the word and the text
    /// including it disagrees by one whenever a leading space merges into the
    /// word, which is most of the time.
    ///
    /// Refused rather than guessed if the decoded text does not reproduce the
    /// sentence: a span read off a text the tokenizer did not write would pick
    /// the wrong states silently.
    static func span(
        of word: String, in sentence: String, using tokenizer: any MLXLMCommon.Tokenizer,
        ids: [Int]
    ) -> Range<Int>? {
        guard let found = sentence.range(of: word) else { return nil }
        let from = sentence.distance(from: sentence.startIndex, to: found.lowerBound)
        let upTo = sentence.distance(from: sentence.startIndex, to: found.upperBound)

        var offsets: [Int] = [0]
        offsets.reserveCapacity(ids.count + 1)
        for k in 1 ... ids.count {
            let text = tokenizer.decode(tokenIds: Array(ids[0 ..< k]), skipSpecialTokens: true)
            offsets.append(text.count)
        }
        guard offsets.last == sentence.count else { return nil }

        let covering = (0 ..< ids.count).filter { offsets[$0] < upTo && offsets[$0 + 1] > from }
        guard let first = covering.first, let last = covering.last else { return nil }
        return first ..< (last + 1)
    }
}
