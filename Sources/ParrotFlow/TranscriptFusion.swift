import Foundation

/// Cohere's transcript, with the runs of Parakeet words Cohere dropped put back.
///
/// Measured on 2022 live dictations: Cohere Transcribe 2.0 Nano had the word the
/// user later typed in 34 of 137 hand edits, Parakeet in 11, and never the
/// other way round. It also writes less over silence: 300 words outside the
/// speech gate's segments, against 715. But it drops whole clauses that
/// Parakeet heard: 27 runs of 5 words or more. This takes Cohere's text and
/// puts a Parakeet run back where Cohere has nothing, which left 14.
///
/// Three things look like a dropped run and are not:
/// - a false start Cohere left out on purpose: "je veux mettre, je veux changer";
/// - Parakeet's reading of words Cohere wrote at the same time, such as a
///   number Cohere wrote in digits;
/// - a run Parakeet wrote over silence, where its own confidence is low.
enum TranscriptFusion {

    struct Word: Equatable {
        let text: String
        let start: Double
        let end: Double
        /// Parakeet's score. Nil on Cohere's side.
        let confidence: Float?
    }

    struct Fused: Equatable {
        let text: String
        /// Parakeet words put back. Zero means `text` is Cohere's own.
        let taken: Int
    }

    /// The shortest run put back. 2 also took back one-word fillers and
    /// cost 2 corrections; 5 left 6 more runs lost.
    static let run = 3
    /// A run outside the speech segments is kept at this mean confidence.
    /// Parakeet's inventions over silence score 0.05 to 0.3, and speech the
    /// gate missed scored 0.6 to 1.0.
    static let sure: Float = 0.7
    /// Any run put back needs this mean confidence, as the pad lets in a run
    /// invented at a segment's edge. Two such runs scored 0.12 and 0.44; right
    /// runs scored 0.73 and up, and the first was lost at 0.8.
    static let heard: Float = 0.5
    /// How far outside a speech segment a word may sit and still count as in.
    static let pad = 0.5
    /// The alignment holds one Int per pair of words. Past this, about 2,000
    /// words a side, Cohere's text is kept as it is.
    static let cells = 4_000_000

    /// Nil when Cohere wrote nothing: the dictation is then Parakeet's.
    static func fuse(
        parakeet: [Word], cohere: [Word], cohereText: String,
        segments: [(start: Double, end: Double)]
    ) -> Fused? {
        guard !cohereText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let segments = segments.isEmpty ? [(start: 0.0, end: Double.infinity)] : segments
        guard !cohere.isEmpty, parakeet.count * cohere.count <= cells else { return Fused(text: cohereText, taken: 0) }
        // Words that do not cover the text would rebuild it short.
        guard let cohere = withSigns(cohere, from: cohereText) else { return Fused(text: cohereText, taken: 0) }
        var out: [Word] = []
        var taken = 0
        for op in opcodes(parakeet.map { key($0.text) }, cohere.map { key($0.text) }) {
            let said = Array(parakeet[op.parakeet])
            let wrote = Array(cohere[op.cohere])
            if op.kind == .equal {
                out += wrote
                continue
            }
            var keep = said.filter { inside($0, segments) }
            let outside = said.filter { !inside($0, segments) }
            if !outside.isEmpty,
               outside.reduce(0, { $0 + ($1.confidence ?? 0) }) / Float(outside.count) >= sure {
                keep = said
            }
            // A Parakeet word Cohere wrote over at the same time is a different
            // reading of that word, not a drop. Only this block's words count:
            // checking all of Cohere's put back 3 fewer right words on 37
            // hand-checked dictations, as its word times stretch over pauses.
            let missing = keep.filter { word in !wrote.contains { $0.start < word.end && word.start < $0.end } }
            let take = op.kind != .insert
                && missing.count >= run
                && missing.reduce(0, { $0 + ($1.confidence ?? 0) }) / Float(missing.count) >= heard
                && !isRestart(missing, before: cohere[..<op.cohere.lowerBound], after: cohere[op.cohere.upperBound...])
            if take {
                out += (wrote + missing).sorted { $0.start < $1.start }
                taken += missing.count
            } else if op.kind != .delete {
                out += wrote
            }
        }
        return Fused(text: taken > 0 ? out.map(\.text).joined(separator: " ") : cohereText, taken: taken)
    }

    /// French text spaces "?", "!" and "%" off the word, and Cohere's word list
    /// leaves those signs out: 15 of 344 dictations. Each goes back on the word
    /// before it. Case and punctuation on a word may differ. Nil when the text
    /// and the words disagree on anything else.
    static func withSigns(_ words: [Word], from text: String) -> [Word]? {
        var out = words
        var next = 0
        for token in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            if next < out.count, token == out[next].text || (!key(token).isEmpty && key(token) == key(out[next].text)) {
                next += 1
            } else if next > 0, !token.contains(where: { $0.isLetter || $0.isNumber }) {
                let word = out[next - 1]
                if word.text.hasSuffix(token) { continue }
                out[next - 1] = Word(text: word.text + " " + token, start: word.start, end: word.end, confidence: word.confidence)
            } else {
                return nil
            }
        }
        return next == out.count ? out : nil
    }

    static func key(_ word: String) -> String {
        String(word.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" })
    }

    private static func inside(_ word: Word, _ segments: [(start: Double, end: Double)]) -> Bool {
        let middle = (word.start + word.end) / 2
        return segments.contains { $0.start - pad <= middle && middle <= $0.end + pad }
    }

    /// Half the run's words stand right before or after it in Cohere's text.
    private static func isRestart(
        _ run: [Word], before: ArraySlice<Word>, after: ArraySlice<Word>
    ) -> Bool {
        let reach = run.count + 3
        let near = Set((before.suffix(reach) + after.prefix(reach)).map { key($0.text) })
        return Double(run.filter { near.contains(key($0.text)) }.count) >= 0.5 * Double(run.count)
    }

    // MARK: - Alignment

    enum Kind { case equal, replace, delete, insert }

    struct Opcode: Equatable {
        let kind: Kind
        let parakeet: Range<Int>
        let cohere: Range<Int>
    }

    /// A longest common subsequence, walked from the start. Each matched word
    /// is its own `equal`; what lies between two matches is one other opcode.
    static func opcodes(_ a: [String], _ b: [String]) -> [Opcode] {
        let n = a.count, m = b.count
        var length = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                length[i][j] = a[i] == b[j]
                    ? length[i + 1][j + 1] + 1
                    : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var ops: [Opcode] = []
        var i = 0, j = 0, si = 0, sj = 0
        func gap(_ i2: Int, _ j2: Int) {
            guard i2 > si || j2 > sj else { return }
            let kind: Kind = i2 > si && j2 > sj ? .replace : i2 > si ? .delete : .insert
            ops.append(Opcode(kind: kind, parakeet: si..<i2, cohere: sj..<j2))
        }
        while i < n, j < m {
            if a[i] == b[j] {
                gap(i, j)
                ops.append(Opcode(kind: .equal, parakeet: i..<(i + 1), cohere: j..<(j + 1)))
                i += 1; j += 1; si = i; sj = j
            } else if length[i + 1][j] >= length[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        gap(n, m)
        return ops
    }
}
