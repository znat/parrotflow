import Foundation

/// Reads P(" yes") as the last-position softmax over " yes" and " no".
protocol JudgeScoring: Sendable {
    func judgeYes(_ prompt: String) async throws -> Double
}

/// Asks the term adapter whether one vocabulary place should become its term.
///
/// The prompt must match `term-skill-pilot/scripts/eval.py` (`with_lists`)
/// byte for byte. The adapter learned on invented names, so the person's own
/// terms only ever arrive through the `Terms:` line.
enum TermJudge {

    /// The candidate plus 10 others, as in `eval.py`.
    static let listSize = 11

    enum Verdict: String {
        case write
        /// The pill opens.
        case ask
        case leave

        /// As `VocabularyPass.settle` writes it: write, keep what was heard, or open.
        var decided: Bool? {
            switch self {
            case .write: return true
            case .ask: return nil
            case .leave: return false
            }
        }
    }

    /// `write` at or above `write`, `leave` below `leave`, `ask` between.
    /// A NaN P(yes) compares false both ways, so it asks.
    struct Cutoffs: Equatable, Codable {
        let write: Double
        let leave: Double

        init(write: Double, leave: Double) {
            precondition(leave <= write, "the leave cut-off is above the write cut-off")
            self.write = write
            self.leave = leave
        }

        /// Placeholders. PR D2 measures the real ones on the shipped adapter.
        static let placeholder = Cutoffs(write: 0.9, leave: 0.1)
    }

    struct Judgement: Equatable {
        let verdict: Verdict
        let yes: Double
    }

    static func verdict(_ yes: Double, by cutoffs: Cutoffs) -> Verdict {
        if yes >= cutoffs.write { return .write }
        if yes < cutoffs.leave { return .leave }
        return .ask
    }

    /// The training format. No escaping and no trailing newline: the scorer
    /// reads the token after the question mark.
    static func prompt(terms: [String], sentence: String, span: String, term: String) -> String {
        "Terms: \(terms.joined(separator: ", "))\nSentence: \(sentence)\nChange \"\(span)\" to \"\(term)\"?"
    }

    /// The candidate and up to 10 other vocabulary terms, in an order fixed by
    /// the candidate and the sentence.
    ///
    /// Training drew the others at random. This draws them the same way from a
    /// generator seeded with a hash of the candidate and the sentence, so one
    /// place gets one prompt on every run and every machine. `hashValue` is
    /// seeded per process, so it cannot be the hash.
    static func terms(for term: String, sentence: String, from vocabulary: some Sequence<String>) -> [String] {
        var others = Set(vocabulary).subtracting([term, ""]).sorted()
        var random = SplitMix(seed: fnv1a(term + "\u{0}" + sentence))
        let taken = min(listSize - 1, others.count)
        for index in 0 ..< taken {
            others.swapAt(index, index + random.below(others.count - index))
        }
        var list = [term] + others.prefix(taken)
        for index in stride(from: list.count - 1, to: 0, by: -1) {
            list.swapAt(index, random.below(index + 1))
        }
        return list
    }

    /// The sentence holding the place, as heard.
    ///
    /// A rule place already holds its term, so `was` goes back first: the
    /// question has to name a span the sentence contains. One sentence, like
    /// `TermPortrait.window` and `SlotGate.sentence`, and for the same reason:
    /// a name said in one sentence must not decide the next. A span that
    /// crosses a sentence end gets the whole text.
    static func sentence(of change: VocabularyPass.Change, in text: String) -> String {
        let start = text.distance(from: text.startIndex, to: change.range.lowerBound)
        let heard = text.replacingCharacters(in: change.range, with: change.was)
        let from = heard.index(heard.startIndex, offsetBy: start)
        let upto = heard.index(from, offsetBy: change.was.count)
        var bounds = heard.startIndex ..< heard.endIndex
        heard.enumerateSubstrings(
            in: heard.startIndex ..< heard.endIndex, options: [.bySentences, .substringNotRequired]
        ) { _, at, _, stop in
            if at.contains(from) || at.lowerBound == from {
                bounds = at
                stop = true
            }
        }
        if upto > bounds.upperBound { bounds = heard.startIndex ..< heard.endIndex }
        // A newline would add a line to the prompt.
        return heard[bounds].trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).joined(separator: " ")
    }

    /// The term the place is about: `owner`, not `now`, because `now` may be
    /// inflected (`Praisy's`) and training always named the bare list entry.
    static func term(of change: VocabularyPass.Change) -> String {
        change.owner ?? change.now
    }

    static func prompt(
        for change: VocabularyPass.Change, in text: String, vocabulary: some Sequence<String>
    ) -> String {
        let term = term(of: change)
        let sentence = sentence(of: change, in: text)
        return prompt(terms: terms(for: term, sentence: sentence, from: vocabulary),
                      sentence: sentence, span: span(of: change), term: term)
    }

    /// `was` without the marks training stripped from both ends of a span.
    static func span(of change: VocabularyPass.Change) -> String {
        let lead: Set<Character> = ["\"", "(", "'"]
        let tail: Set<Character> = [".", ",", ";", ":", "!", "?", "\"", "'", ")"]
        let cut = change.was.drop { lead.contains($0) }
        return String(cut.reversed().drop { tail.contains($0) }.reversed())
    }

    static func judge(
        _ change: VocabularyPass.Change, in text: String, vocabulary: some Sequence<String>,
        by scorer: some JudgeScoring, cutoffs: Cutoffs = .placeholder
    ) async throws -> Judgement {
        let yes = try await scorer.judgeYes(prompt(for: change, in: text, vocabulary: vocabulary))
        return Judgement(verdict: verdict(yes, by: cutoffs), yes: yes)
    }

    /// One judgement per change, nil where the old gates decide: a place they
    /// already settled, a group place, and every place when the scorer fails.
    /// The failure comes back too.
    ///
    /// A group place is skipped because the adapter was trained on one
    /// candidate per question, and the best of several P(yes) is not a number
    /// the cut-offs were measured on.
    static func judge(
        _ changes: [VocabularyPass.Change], open: [Bool], in text: String,
        vocabulary: [String], by scorer: some JudgeScoring, cutoffs: Cutoffs
    ) async -> (judged: [Judgement?], failure: Error?) {
        var judged = [Judgement?](repeating: nil, count: changes.count)
        for (index, change) in changes.enumerated() where open[index] && change.group.count <= 1 {
            do {
                judged[index] = try await judge(change, in: text, vocabulary: vocabulary,
                                                by: scorer, cutoffs: cutoffs)
            } catch {
                return ([Judgement?](repeating: nil, count: changes.count), error)
            }
        }
        return (judged, nil)
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    /// Our own generator: the standard library's shuffle may change between
    /// toolchains, and the prompt must not.
    private struct SplitMix {
        var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func below(_ bound: Int) -> Int {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
    }
}
