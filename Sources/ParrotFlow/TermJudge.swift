import Foundation

/// Reads P(" yes") as the last-position softmax over " yes" and " no".
protocol JudgeScoring: Sendable {
    func judgeYes(_ prompt: String) async throws -> Double
}

/// Asks the term adapter whether one vocabulary place should become its term.
///
/// Two prompts, one per adapter. `v1` must match `term-skill-pilot/scripts/eval.py`
/// (`with_lists`) byte for byte, `v2` must match `judge-v2/scripts/v2fmt.py`.
/// The adapter learned on invented names, so the person's own terms only ever
/// arrive through the term lines.
enum TermJudge {

    /// The prompt the adapter was trained on. Written `term_judge_prompt:`.
    enum Format: String, Codable, CaseIterable {
        /// A `Terms:` line of the candidate and ten others.
        case v1
        /// A `Term:` line per name the heard word could be, the candidate
        /// first, each with its definition when it has one, and the place in
        /// brackets.
        case v2
    }

    /// How one run asks its places.
    enum Asking {
        case v1(vocabulary: [String])
        /// `rivals[i]` is what `rivals(of:candidate:terms:alike:)` gave for
        /// change `i`. A group place lists its other members instead.
        case v2(definitions: [String: String], rivals: [[String]], cut: ClauseCut? = nil)
    }

    /// Ends the sentence after the place at the first clause joiner of the
    /// dictation's language. Written `term_judge_clause_cut:`. Ported from
    /// `judge-v2/scripts/context.py` (`s2`).
    struct ClauseCut {
        let joiner: NSRegularExpression

        /// Measured on English only (judge-v2/CONTEXT-RESULT.md). French is not
        /// measured, so it is not cut. Neither is a language with no entry.
        static let joiners: [String: [String]] = [
            "en": [#",\s*and\s"#, #"\s(?:and|but|so|then)\s"#, ";", #"\s—\s"#],
            "fr": [],
        ]

        init?(language: String) {
            guard let list = Self.joiners[language], !list.isEmpty,
                  let joiner = try? NSRegularExpression(pattern: list.joined(separator: "|"),
                                                        options: .caseInsensitive)
            else { return nil }
            self.joiner = joiner
        }

        /// `tail` up to its first joiner, without the marks before it, plus the
        /// sentence's own end mark. Unchanged when it holds no joiner.
        func callAsFunction(_ tail: String) -> String {
            guard let hit = joiner.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
                  let at = Range(hit.range, in: tail) else { return tail }
            func trimmed(_ text: Substring, _ drop: (Character) -> Bool) -> Substring {
                var text = text
                while let last = text.last, drop(last) { text = text.dropLast() }
                return text
            }
            let space = { (c: Character) in c.isWhitespace }
            let closing = trimmed(trimmed(tail[...], space)) { "\"'\u{201D}\u{2019}\u{00BB})]".contains($0) }
            let mark = closing.last.flatMap { ".?!".contains($0) ? $0 : nil }
            let kept = trimmed(trimmed(trimmed(tail[..<at.lowerBound], space)) { ",;:\u{2014}-".contains($0) }, space)
            guard let mark, !(kept.last.map { ".?!".contains($0) } ?? false) else { return String(kept) }
            return kept + String(mark)
        }
    }

    /// One `Term:` line of the v2 prompt.
    struct Line: Equatable {
        let term: String
        let definition: String?

        var text: String {
            definition.map { "Term: \(term) \u{2014} \($0)" } ?? "Term: \(term)"
        }
    }

    /// The candidate plus 10 others, as in `eval.py`.
    static let listSize = 11

    enum Verdict: String {
        case write
        /// The pill opens.
        case ask
        case leave

        /// As `VocabularyPass.settling` reads it: write, keep what was heard, or open.
        var decided: Bool? {
            switch self {
            case .write: return true
            case .ask: return nil
            case .leave: return false
            }
        }
    }

    /// `write` at or above `write`, `leave` below `leave`, `ask` between.
    /// A place a learned `heard:` spelling opened writes at `taughtWrite`.
    /// A NaN P(yes) compares false both ways, so it asks.
    struct Cutoffs: Equatable, Codable {
        let write: Double
        let leave: Double
        let taughtWrite: Double

        init(write: Double, leave: Double, taughtWrite: Double? = nil) {
            precondition(leave <= write, "the leave cut-off is above the write cut-off")
            precondition(leave <= taughtWrite ?? write, "the leave cut-off is above the taught write cut-off")
            self.write = write
            self.leave = leave
            self.taughtWrite = taughtWrite ?? write
        }

        /// Placeholders. PR D2 measures the real ones on the shipped adapter.
        static let placeholder = Cutoffs(write: 0.9, leave: 0.1)

        /// The cut-offs a step judges by when it writes none. The v2 pair was
        /// measured with the v2.1 adapter on one speaker's real places and on
        /// invented pack places cut to sound >= 0.85 (judge-v2/V29-RESULT.md).
        static func defaults(for format: Format) -> Cutoffs {
            switch format {
            case .v1: return placeholder
            case .v2: return Cutoffs(write: 0.7, leave: 0.02, taughtWrite: taughtDefault(for: .v2))
            }
        }

        /// Nil with v1, where a learned spelling writes at `write`. The v2
        /// value was measured on 544 labelled places a learned spelling opened
        /// in that speaker's dictations: 387 right, 4 wrong, 15 asked, against
        /// 291, 2 and 113 at 0.7.
        static func taughtDefault(for format: Format) -> Double? {
            format == .v2 ? 0.05 : nil
        }
    }

    /// One question and its answer.
    struct Asked: Equatable {
        let term: String
        let prompt: String
        let yes: Double
    }

    struct Judgement: Equatable {
        let verdict: Verdict
        /// One per question: the place's term, or each member of a group place.
        let asked: [Asked]
        /// The member a group place writes.
        var member: String?

        /// The verdict, and the member a group place writes.
        var said: String { member.map { "write \($0)" } ?? verdict.rawValue }
    }

    static func verdict(_ yes: Double, by cutoffs: Cutoffs, taught: Bool = false) -> Verdict {
        if yes >= (taught ? cutoffs.taughtWrite : cutoffs.write) { return .write }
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
        let heard = heard(change, in: text)
        // A newline would add a line to the prompt.
        return heard.text[heard.sentence].trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).joined(separator: " ")
    }

    /// The text as heard, the place in it, and the sentence holding the place.
    private static func heard(
        _ change: VocabularyPass.Change, in text: String
    ) -> (text: String, place: Range<String.Index>, sentence: Range<String.Index>) {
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
        return (heard, from ..< upto, bounds)
    }

    /// The v2 sentence of a place, cut as `sentence(of:in:)` cuts it, with the
    /// span in brackets. The span loses what training's `clean` stripped from
    /// both ends: anything but a letter, a digit, `_` or `'`. Nil when nothing
    /// is left.
    static func marked(
        _ change: VocabularyPass.Change, in text: String, cut: ClauseCut? = nil
    ) -> (sentence: String, span: String)? {
        let heard = heard(change, in: text)
        let word = { (c: Character) in c.isLetter || c.isNumber || c == "_" || c == "'" }
        let said = heard.text[heard.place]
        guard let first = said.firstIndex(where: word), let last = said.lastIndex(where: word) else { return nil }
        return marked(heard.text[heard.sentence], place: first ..< heard.text.index(after: last), cut: cut)
    }

    /// `text` with `[` and `]` around `place`. Brackets already there become
    /// parentheses, as they did in training, so the marker is the only pair.
    static func marked(
        _ text: Substring, place: Range<String.Index>, cut: ClauseCut? = nil
    ) -> (sentence: String, span: String) {
        func plain(_ part: Substring) -> String {
            String(part.map { $0 == "[" ? "(" : $0 == "]" ? ")" : $0.isNewline ? " " : $0 })
        }
        let span = plain(text[place])
        let tail = plain(text[place.upperBound...])
        let sentence = plain(text[..<place.lowerBound]) + "[" + span + "]" + (cut.map { $0(tail) } ?? tail)
        return (sentence.trimmingCharacters(in: .whitespaces), span)
    }

    /// The v2 format, `lines` with the candidate first. No trailing newline.
    static func prompt(lines: [Line], sentence: String, span: String) -> String {
        (lines.map(\.text) + ["Sentence: \(sentence)", "Change \"\(span)\" to \"\(lines[0].term)\"?"])
            .joined(separator: "\n")
    }

    /// The other listed terms the heard word could be, alphabetical: spelled as
    /// the span with case ignored, or in `alike`, the terms the sound matcher
    /// reaches from the span at the step's floor. Training listed exactly
    /// these: the sound-alike partner, or the listed name the heard word
    /// already is.
    static func rivals(
        of span: String, candidate: String, terms: some Sequence<String>, alike: Set<String>
    ) -> [String] {
        terms.filter { term in
            term != candidate && (term.caseInsensitiveCompare(span) == .orderedSame || alike.contains(term))
        }.sorted()
    }

    /// The v2 questions of one place. A group place asks once per member not
    /// already written there, each prompt listing the other members.
    static func questions(
        for change: VocabularyPass.Change, in text: String,
        definitions: [String: String], rivals: [String], cut: ClauseCut? = nil
    ) -> [(term: String, prompt: String)] {
        guard let place = marked(change, in: text, cut: cut) else { return [] }
        let candidates = change.group.count > 1
            ? change.group.filter { $0.caseInsensitiveCompare(place.span) != .orderedSame }
            : [term(of: change)]
        return candidates.map { candidate in
            let others = change.group.count > 1 ? change.group.filter { $0 != candidate } : rivals
            let lines = ([candidate] + others).map { Line(term: $0, definition: definitions[$0]) }
            return (candidate, prompt(lines: lines, sentence: place.sentence, span: place.span))
        }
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
        let prompt = prompt(for: change, in: text, vocabulary: vocabulary)
        let yes = try await scorer.judgeYes(prompt)
        return Judgement(verdict: verdict(yes, by: cutoffs, taught: change.taught),
                         asked: [Asked(term: term(of: change), prompt: prompt, yes: yes)])
    }

    /// A group place: the one member at or above `write` when every other is
    /// below `leave`, left when every member is below `leave`, asked otherwise.
    static func judgement(group asked: [Asked], by cutoffs: Cutoffs) -> Judgement {
        let writes = asked.filter { $0.yes >= cutoffs.write }
        let low = asked.filter { $0.yes < cutoffs.leave }.count
        if writes.count == 1, low == asked.count - 1 {
            return Judgement(verdict: .write, asked: asked, member: writes[0].term)
        }
        return Judgement(verdict: low == asked.count ? .leave : .ask, asked: asked)
    }

    /// One judgement per change, nil where the judge gives none: every place
    /// when the scorer fails, even after some were answered. The failure comes
    /// back too.
    ///
    /// With `v1` a group place is skipped too: that adapter was trained on one
    /// candidate per question, and the best of several P(yes) is not a number
    /// the cut-offs were measured on. `v2` was trained with the other members
    /// listed, so it asks each one.
    static func judge(
        _ changes: [VocabularyPass.Change], cutoffs: Cutoffs, in text: String,
        asking: Asking, by scorer: some JudgeScoring
    ) async -> (judged: [Judgement?], failure: Error?) {
        var judged = [Judgement?](repeating: nil, count: changes.count)
        for (index, change) in changes.enumerated() {
            let group = change.group.count > 1
            do {
                switch asking {
                case .v1(let vocabulary):
                    guard !group else { continue }
                    judged[index] = try await judge(change, in: text, vocabulary: vocabulary,
                                                    by: scorer, cutoffs: cutoffs)
                case .v2(let definitions, let rivals, let cut):
                    let questions = questions(for: change, in: text, definitions: definitions,
                                              rivals: index < rivals.count ? rivals[index] : [], cut: cut)
                    guard !questions.isEmpty else { continue }
                    var asked: [Asked] = []
                    for question in questions {
                        asked.append(Asked(term: question.term, prompt: question.prompt,
                                           yes: try await scorer.judgeYes(question.prompt)))
                    }
                    judged[index] = group
                        ? judgement(group: asked, by: cutoffs)
                        : Judgement(verdict: verdict(asked[0].yes, by: cutoffs, taught: change.taught),
                                    asked: asked)
                }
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
