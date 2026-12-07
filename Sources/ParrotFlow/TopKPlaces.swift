import AVFoundation
@preconcurrency import CoreML
import FluidAudio
import Foundation

/// Parakeet's own top-64 joint output, read back at a written word: how much
/// likelier the decoder finds a term's spelling there than the word it wrote.
/// The rule is frozen in parakeet-terms/results/topk-places/RULE.md; this is a
/// port of its `tkp.py`, equal to it to 1e-14 nats on 28 synthetic clips.
///
/// Only the person's own terms are scored: on replay they wrote 45 right and
/// 2 wrong, where built-in pack terms the person never says wrote 67 right and
/// 64 wrong.
enum TopKPlaces {
    static let doubtful: Float = 0.95
    static let opens = 3.0
    /// How far the search reaches. Past `opens` only for a replay with
    /// `PARROTFLOW_JUDGE_DUMP`: 6 nats cost 2.8x the model calls with a
    /// 545-term pack, 4 nats 1.3x.
    static let reach = ProcessInfo.processInfo.environment["PARROTFLOW_JUDGE_DUMP"] == nil ? opens : 6.0
    static let maxPieces = 8
    static let mark = "▁"
    static let blank = 8192

    /// A place the rule opened on the decoder's text: the `occurrence`-th
    /// of `matches` matches, from 0, of `written` read as an `expect:`
    /// spelling of `term`.
    struct Place: Equatable, Sendable {
        let written: String
        let occurrence: Int
        let matches: Int
        let term: String
        let gap: Double
    }

    /// The places of the dictation being run, for the vocabulary step.
    @TaskLocal static var heard: [Place] = []

    /// The terms in `vocabulary.yaml` or in a pack listed by path. A term
    /// that only a built-in pack lists is never scored, and neither is one
    /// with `floor: off`, which is never matched by sound.
    static func ownTerms(_ vocabulary: Config.Vocabulary) -> [String] {
        vocabulary.terms.filter { name, term in
            !term.never && !vocabulary.builtInOnly.contains(name.lowercased())
        }.keys.sorted()
    }

    /// A term's spellings in `language`: its name, its `expect:` and its
    /// renderings, each as written, in lowercase and with a capital first
    /// letter.
    static func spellings(of vocabulary: Config.Vocabulary, in language: String) -> [(term: String, spelling: String)] {
        ownTerms(vocabulary).flatMap { name -> [(term: String, spelling: String)] in
            guard let term = vocabulary.terms[name] else { return [] }
            let written = [name]
                + term.expect.filter { $0.lang == nil || $0.lang == language }.map(\.spelling)
                + term.pronunciations.filter { $0.lang == nil || $0.lang == language }.map(\.heard)
            var out: [String] = []
            for said in written {
                let said = said.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let first = said.first else { continue }
                for form in [said, said.lowercased(), first.uppercased() + said.dropFirst()]
                where !out.contains(form) {
                    out.append(form)
                }
            }
            return out.map { (term: name, spelling: $0) }
        }
    }

    /// Opens the rule's places on one single-window decode. Throws `Skip`
    /// when the decode cannot be read back.
    static func places(
        in result: ASRResult, audio: URL, models: AsrModels, lexicon: TopKLexicon
    ) throws -> Found {
        let scorer = TopKScorer(models: models)
        // A token at decode frame 0 or 1 both come back at 0 s; read as 1.
        // The window starts at frame 0 either way.
        guard let timings = result.tokenTimings, !timings.isEmpty || result.text.isEmpty
        else { throw Skip.noTimings }
        let tokens = timings.map {
            HeardToken(
                id: $0.tokenId,
                frame: Int(($0.startTime / ASRConstants.secondsPerEncoderFrame).rounded()) + 1,
                probability: $0.confidence
            )
        }
        guard tokens.allSatisfy({ (0..<TopKPlaces.blank).contains($0.id) }) else { throw Skip.unknownToken }
        let words = scorer.words(tokens)
        var at = Date()
        func lap() -> Double {
            defer { at = Date() }
            return Date().timeIntervalSince(at) * 1000
        }
        let file = try AVAudioFile(forReading: audio)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        guard seconds * Double(ASRConstants.sampleRate) <= Double(ASRConstants.maxModelSamples)
        else { throw Skip.overOneWindow }
        let unsure = words.indices.filter { (words[$0].lowest ?? 1) < Self.doubtful }
        let lowest = words.compactMap { word in word.lowest.map { (word: word.text, probability: $0) } }
            .min { $0.probability < $1.probability }
        guard let last = unsure.last else { return Found(lowest: lowest) }
        let text = words.map(\.text).joined(separator: " ")
        guard text == result.text else { throw Skip.textDiffers }
        var found = Found(doubtful: unsure.count, lowest: lowest)
        let terms = Set(lexicon.owners.values.joined().map(\.term))
        let samples = try AudioConverter().resampleAudioFile(audio)
        guard samples.count <= ASRConstants.maxModelSamples else { throw Skip.overOneWindow }
        found.readMs = lap()
        let frames = try scorer.encode(samples)
        found.encodeMs = lap()
        let states = try scorer.states(tokens, upTo: words[last].tokens.lowerBound)
        found.contextMs = lap()
        func open(_ index: Int, _ gaps: [TermGap]?) -> Doubt.Outcome {
            guard let gaps else { return .noScore }
            guard let best = gaps.first else { return .noTerm }
            guard best.gap <= opens else { return .tooFar }
            let written = TopKScorer.strippingEnds(words[index].text)
            guard let pattern = ExpectedSpelling(term: best.term, spelling: written, lang: nil).pattern
            else { return .noPattern }
            let offset = words[..<index].map { $0.text.count + 1 }.reduce(0, +)
            let start = text.index(text.startIndex, offsetBy: offset)
            let before = pattern.matches(in: text, range: NSRange(text.startIndex..<start, in: text)).count
            let all = pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            guard before < all else { return .notInText }
            found.places.append(Place(
                written: written, occurrence: before, matches: all, term: best.term, gap: best.gap
            ))
            return .place
        }
        for index in unsure {
            let word = words[index]
            let gaps = try scorer.gaps(
                at: word, frames: frames, context: states[word.tokens.lowerBound],
                lexicon: lexicon, bound: reach
            )?.gaps
            found.words.append(Doubt(
                written: TopKScorer.strippingEnds(word.text), lowest: word.lowest ?? 1, best: gaps?.first,
                itself: terms.filter { TopKScorer.isSameWord(word.text, term: $0) }.min(),
                outcome: open(index, gaps)
            ))
        }
        found.scoreMs = lap()
        found.calls = scorer.decoderCalls + scorer.jointCalls
        return found
    }

    struct Found {
        var places: [Place] = []
        var doubtful = 0
        var words: [Doubt] = []
        /// The least sure word of the decode, doubtful or not.
        var lowest: (word: String, probability: Float)?
        var readMs = 0.0, encodeMs = 0.0, contextMs = 0.0, scoreMs = 0.0
        var calls = 0
    }

    /// One doubtful word: the closest term within `reach`, and why it did
    /// or did not open a place. `itself` is a term the word already spells,
    /// which is never scored against it.
    struct Doubt: CustomStringConvertible {
        enum Outcome { case place, tooFar, noTerm, noScore, noPattern, notInText }
        let written: String
        let lowest: Float
        let best: TermGap?
        let itself: String?
        let outcome: Outcome

        var description: String {
            var line = String(format: "\"%@\" min %.3f", written, lowest)
            if let itself { line += ", already the term \(itself)" }
            if let best {
                let gap = String(format: "%.2f", best.gap).replacingOccurrences(of: "-0.00", with: "0.00")
                line += String(format: ", best %@ (\"%@\") gap %@", best.term, best.spelling, gap)
            } else if outcome == .noTerm {
                line += String(format: ", no term within %g nats", TopKPlaces.reach)
            }
            switch outcome {
            case .place: return line + " — place"
            case .tooFar: return line + String(format: " — no place (gap > %g)", TopKPlaces.opens)
            case .noTerm: return line + " — no place"
            case .noScore: return line + " — no place (the written word has no score)"
            case .noPattern: return line + " — no place (no pattern for the written word)"
            case .notInText: return line + " — no place (not found again in the text)"
            }
        }
    }

    enum Skip: Error, CustomStringConvertible {
        case textDiffers, overOneWindow, unknownToken, noTimings
        var description: String {
            switch self {
            case .textDiffers: return "the text and its tokens differ"
            case .unknownToken: return "a token outside the model's vocabulary"
            case .noTimings: return "the decode has no token timings"
            case .overOneWindow: return "over 15 s"
            }
        }
    }

    /// Each place found again in the vocabulary step's text, where no other
    /// part stands. When an earlier stage changed how often its word appears,
    /// the place is dropped: its occurrence no longer names the same word.
    static func parts(
        _ places: [Place], in text: String, claimed: [VocabularyPass.Part]
    ) -> [VocabularyPass.Part] {
        var found: [VocabularyPass.Part] = []
        var taken = claimed.map(\.range)
        for place in places {
            let spelling = ExpectedSpelling(term: place.term, spelling: place.written, lang: nil)
            guard let pattern = spelling.pattern else { continue }
            let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            guard matches.count == place.matches, place.occurrence < matches.count,
                  let range = Range(matches[place.occurrence].range, in: text),
                  !taken.contains(where: { $0.overlaps(range) })
            else { continue }
            let decoded = String(text[range])
            found.append(VocabularyPass.Part(
                range: range, decoded: decoded, other: spelling.written(over: decoded),
                term: place.term, standing: .sound
            ))
            taken.append(range)
        }
        return found
    }
}

struct HeardToken {
    let id: Int
    let frame: Int
    let probability: Float
}

struct HeardWord {
    let text: String
    let tokens: Range<Int>
    let firstFrame: Int
    let lastFrame: Int
    /// Lowest probability over the word's pieces that hold a letter or digit.
    let lowest: Float?
}

struct TermGap {
    let term: String
    let spelling: String
    let score: Double
    let gap: Double
}

/// Every spelling of every term, as piece text ("▁" for a space), in one trie.
final class TopKLexicon {
    final class Node {
        var children: [Unicode.Scalar: Node] = [:]
        var target: String?
    }

    let root = Node()
    let owners: [String: [(term: String, spelling: String)]]
    fileprivate var candidates: [ObjectIdentifier: [(id: Int, child: Node)]] = [:]

    init(spellings: [(term: String, spelling: String)]) {
        var owners: [String: [(term: String, spelling: String)]] = [:]
        for (term, spelling) in spellings {
            let target = TopKPlaces.mark + spelling.replacingOccurrences(of: " ", with: TopKPlaces.mark)
            owners[target, default: []].append((term, spelling))
        }
        self.owners = owners
        for target in owners.keys { Self.insert(target, into: root) }
    }

    private static func insert(_ target: String, into root: Node) {
        var node = root
        for scalar in target.unicodeScalars {
            if let next = node.children[scalar] {
                node = next
            } else {
                let next = Node()
                node.children[scalar] = next
                node = next
            }
        }
        node.target = target
    }
}

/// Forced scoring over the app's own Core ML Parakeet files. One per clip:
/// it holds the clip's encoder frames.
final class TopKScorer {
    struct DecoderState {
        let output: MLMultiArray
        let hidden: MLMultiArray
        let cell: MLMultiArray
    }

    private let models: AsrModels
    private let pieces: [String]
    private let pieceID: [String: Int]
    private let longestPiece: Int
    private(set) var decoderCalls = 0
    private(set) var jointCalls = 0

    init(models: AsrModels) {
        self.models = models
        var pieces = Array(repeating: "", count: TopKPlaces.blank + 1)
        for (id, text) in models.vocabulary where pieces.indices.contains(id) {
            pieces[id] = text.replacingOccurrences(of: " ", with: TopKPlaces.mark)
        }
        var pieceID: [String: Int] = [:]
        for (id, text) in pieces.enumerated() where !text.isEmpty { pieceID[text] = id }
        self.pieces = pieces
        self.pieceID = pieceID
        longestPiece = pieceID.keys.map { $0.unicodeScalars.count }.max() ?? 1
    }

    // MARK: Words

    static func isLetterPiece(_ piece: String) -> Bool {
        piece.contains { $0.isLetter || $0.isNumber }
    }

    static func strippingEnds(_ word: String) -> String {
        let scalars = Array(word.unicodeScalars)
        let isAlnum = { (s: Unicode.Scalar) in CharacterSet.alphanumerics.contains(s) }
        guard let first = scalars.firstIndex(where: isAlnum),
              let last = scalars.lastIndex(where: isAlnum) else { return "" }
        return String(String.UnicodeScalarView(scalars[first...last]))
    }

    static func isSameWord(_ written: String, term: String) -> Bool {
        var word = strippingEnds(written).lowercased()
        for tail in ["'s", "’s"] where word.hasSuffix(tail) {
            word.removeLast(tail.count)
        }
        return word == term.lowercased()
    }

    /// Parakeet words: a piece that starts with "▁" starts one. `<unk>` is skipped.
    func words(_ tokens: [HeardToken]) -> [HeardWord] {
        var groups: [[Int]] = []
        for (index, token) in tokens.enumerated() where token.id != 0 {
            if pieces[token.id].hasPrefix(TopKPlaces.mark) || groups.isEmpty {
                groups.append([index])
            } else {
                groups[groups.count - 1].append(index)
            }
        }
        return groups.map { group in
            let text = group.map { pieces[tokens[$0].id] }.joined()
                .replacingOccurrences(of: TopKPlaces.mark, with: " ")
                .trimmingCharacters(in: .whitespaces)
            let letters = group.filter { Self.isLetterPiece(pieces[tokens[$0].id]) }
            return HeardWord(
                text: text,
                tokens: group.first!..<(group.last! + 1),
                firstFrame: tokens[group.first!].frame,
                lastFrame: tokens[group.last!].frame,
                lowest: letters.map { tokens[$0].probability }.min()
            )
        }
    }

    // MARK: Model calls

    /// Encoder frames for one window of at most 15 s, as `AsrManager` builds it.
    func encode(_ samples: [Float]) throws -> (frames: [Float], count: Int) {
        let window = ASRConstants.maxModelSamples
        let perFrame = ASRConstants.samplesPerEncoderFrame
        let used = min(samples.count, window)
        let aligned = min((used + perFrame - 1) / perFrame * perFrame, window)
        let audio = try MLMultiArray(shape: [1, NSNumber(value: window)], dataType: .float32)
        let pointer = audio.dataPointer.bindMemory(to: Float.self, capacity: window)
        pointer.initialize(repeating: 0, count: window)
        samples.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: used) }
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: aligned)
        let mel = try models.preprocessor.prediction(from: MLDictionaryFeatureProvider(
            dictionary: ["audio_signal": audio, "audio_length": length]
        ))
        guard let encoder = models.encoder else { throw TopKError.noEncoder }
        guard let melFrames = mel.featureValue(for: "mel"), let melLength = mel.featureValue(for: "mel_length")
        else { throw TopKError.badOutput("preprocessor") }
        let out = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "mel": melFrames, "mel_length": melLength,
        ]))
        guard let array = out.featureValue(for: "encoder")?.multiArrayValue,
              let encoded = out.featureValue(for: "encoder_length")?.multiArrayValue,
              array.dataType == .float32, array.shape.count == 3, array.shape[1].intValue == 1024
        else { throw TopKError.badOutput("encoder") }
        let hidden = array.shape[1].intValue
        let steps = array.shape[2].intValue
        let count = min(encoded[0].intValue, (aligned + perFrame - 1) / perFrame, steps)
        let strides = array.strides.map(\.intValue)
        var frames = [Float](repeating: 0, count: steps * hidden)
        let source = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
        for t in 0..<steps {
            for d in 0..<hidden {
                frames[t * hidden + d] = source[d * strides[1] + t * strides[2]]
            }
        }
        return (frames, count)
    }

    func start() throws -> DecoderState {
        let zeros = { () throws -> MLMultiArray in
            let array = try MLMultiArray(shape: [2, 1, 640], dataType: .float32)
            array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
                .initialize(repeating: 0, count: array.count)
            return array
        }
        let empty = DecoderState(output: try zeros(), hidden: try zeros(), cell: try zeros())
        return try step(TopKPlaces.blank, from: empty)
    }

    func step(_ token: Int, from state: DecoderState) throws -> DecoderState {
        let target = try MLMultiArray(shape: [1, 1], dataType: .int32)
        target[0] = NSNumber(value: token)
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = 1
        let out = try models.decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "targets": target, "target_length": length, "h_in": state.hidden, "c_in": state.cell,
        ]))
        decoderCalls += 1
        guard let output = out.featureValue(for: "decoder")?.multiArrayValue,
              let hidden = out.featureValue(for: "h_out")?.multiArrayValue,
              let cell = out.featureValue(for: "c_out")?.multiArrayValue
        else { throw TopKError.badOutput("decoder") }
        return DecoderState(output: output, hidden: hidden, cell: cell)
    }

    /// Decoder states after each prefix of the decoded tokens: `[i]` is the
    /// state after `tokens[..<i]`.
    func states(_ tokens: [HeardToken], upTo end: Int) throws -> [DecoderState] {
        var out = [try start()]
        for token in tokens.prefix(end) {
            out.append(try step(token.id, from: out[out.count - 1]))
        }
        return out
    }

    /// log P over the joint's top 64 at one frame, keyed by piece id.
    /// One encoder frame as the joint's `encoder_step`.
    static func step(_ frame: ArraySlice<Float>) throws -> MLMultiArray {
        let step = try MLMultiArray(shape: [1, 1024, 1], dataType: .float32)
        let pointer = step.dataPointer.bindMemory(to: Float.self, capacity: 1024)
        frame.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: 1024) }
        return step
    }

    /// log P over the joint's top 64 at each frame, keyed by piece id.
    /// Batched: 48 ms against 74 ms one call at a time, on 4 doubtful words.
    func joint(frames: [MLMultiArray], state: DecoderState) throws -> [[Int: Double]] {
        let batch = MLArrayBatchProvider(array: try frames.map {
            try MLDictionaryFeatureProvider(dictionary: ["encoder_step": $0, "decoder_step": state.output])
        })
        let out = try models.joint.predictions(fromBatch: batch)
        jointCalls += frames.count
        return try (0..<out.count).map { index in
            let row = out.features(at: index)
            guard let ids = row.featureValue(for: "top_k_ids")?.multiArrayValue,
                  let logits = row.featureValue(for: "top_k_logits")?.multiArrayValue,
                  ids.count == logits.count
            else { throw TopKError.badOutput("joint") }
            let values = (0..<logits.count).map { logits[$0].doubleValue }
            let top = values.max() ?? 0
            let normaliser = log(values.reduce(0) { $0 + exp($1 - top) }) + top
            var out64: [Int: Double] = [:]
            for k in 0..<ids.count { out64[ids[k].intValue] = values[k] - normaliser }
            return out64
        }
    }

    // MARK: Forced scoring

    /// Every piece that continues some target from `node`, longest first.
    private func candidates(
        at node: TopKLexicon.Node, in lexicon: TopKLexicon
    ) -> [(id: Int, child: TopKLexicon.Node)] {
        if let known = lexicon.candidates[ObjectIdentifier(node)] { return known }
        var found: [(length: Int, id: Int, child: TopKLexicon.Node)] = []
        var frontier: [(String.UnicodeScalarView, TopKLexicon.Node)] = [(.init(), node)]
        while let (prefix, current) = frontier.popLast() {
            for (scalar, child) in current.children {
                var piece = prefix
                piece.append(scalar)
                if piece.count > longestPiece { continue }
                if let id = pieceID[String(piece)] { found.append((piece.count, id, child)) }
                frontier.append((piece, child))
            }
        }
        let sorted = found.sorted { $0.length > $1.length }.map { (id: $0.id, child: $0.child) }
        lexicon.candidates[ObjectIdentifier(node)] = sorted
        return sorted
    }

    /// One word's window: frames [first - 1, last + 2], shared caches keyed
    /// by the pieces forced after the word's left context.
    final class Window {
        let scorer: TopKScorer
        let frames: [MLMultiArray]
        var states: [[Int]: DecoderState]
        var joints: [[Int]: [[Int: Double]]] = [:]

        init(scorer: TopKScorer, frames: [MLMultiArray], context: DecoderState) {
            self.scorer = scorer
            self.frames = frames
            states = [[]: context]
        }

        func state(_ path: [Int]) throws -> DecoderState {
            if let known = states[path] { return known }
            let next = try scorer.step(path.last!, from: try state(Array(path.dropLast())))
            states[path] = next
            return next
        }

        func joint(_ path: [Int]) throws -> [[Int: Double]] {
            if let known = joints[path] { return known }
            let state = try state(path)
            let rows = try scorer.joint(frames: frames, state: state)
            joints[path] = rows
            return rows
        }

        /// Best forced log P of each target whose best is at least `bound`.
        /// With `single`, the bound rises to the best found so far, which
        /// gives the exact best of a one-target trie.
        func best(_ lexicon: TopKLexicon, bound: Double, single: Bool = false) throws -> [String: Double] {
            var found: [String: Double] = [:]
            var limit = bound
            let none = -Double.greatestFiniteMagnitude
            let count = frames.count

            func walk(_ node: TopKLexicon.Node, _ path: [Int], _ previous: [Double]) throws {
                let rows = try joint(path)
                for (id, child) in scorer.candidates(at: node, in: lexicon) {
                    var running = none
                    var next = [Double](repeating: none, count: count)
                    for k in 0..<count {
                        if previous[k] > running { running = previous[k] }
                        if let value = rows[k][id], running > none { next[k] = running + value }
                    }
                    let top = next.max() ?? none
                    if top < limit { continue }
                    if let target = child.target {
                        if top > found[target] ?? none { found[target] = top }
                        if single { limit = max(limit, top) }
                    }
                    let hasChildren = !child.children.isEmpty
                    if hasChildren && path.count + 1 < TopKPlaces.maxPieces {
                        try walk(child, path + [id], next)
                    }
                }
            }

            try walk(lexicon.root, [], [Double](repeating: 0, count: count))
            return found
        }
    }

    /// The written word's forced score and each term's gap within `bound` nats.
    func gaps(
        at word: HeardWord, frames: (frames: [Float], count: Int), context: DecoderState,
        lexicon: TopKLexicon, bound: Double
    ) throws -> (written: Double, gaps: [TermGap])? {
        let letters = Self.strippingEnds(word.text)
        guard !letters.isEmpty else { return nil }
        let last = frames.count - 1
        let first = max(0, word.firstFrame - 1)
        let end = min(last, word.lastFrame + 2)
        guard first <= end else { return nil }
        let rows = try (first...end).map { t in
            try Self.step(frames.frames[(t * 1024)..<((t + 1) * 1024)])
        }
        let window = Window(scorer: self, frames: rows, context: context)
        let own = TopKLexicon(spellings: [("", letters)])
        guard let target = own.owners.keys.first,
              let written = try window.best(own, bound: -1e9, single: true)[target] else { return nil }
        var best: [String: TermGap] = [:]
        for (target, score) in try window.best(lexicon, bound: written - bound) {
            for (term, spelling) in lexicon.owners[target] ?? [] {
                if Self.isSameWord(word.text, term: term) { continue }
                if score > best[term]?.score ?? -Double.greatestFiniteMagnitude {
                    best[term] = TermGap(term: term, spelling: spelling, score: score, gap: written - score)
                }
            }
        }
        return (written, best.values.sorted { ($0.gap, $0.term) < ($1.gap, $1.term) })
    }
}

enum TopKError: LocalizedError {
    case noEncoder
    case badOutput(String)

    var errorDescription: String? {
        switch self {
        case .noEncoder: return "the speech model has no separate encoder"
        case .badOutput(let model): return "the \(model) returned no usable output"
        }
    }
}
