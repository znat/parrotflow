import Foundation

/// The answers a term already got, read back when the judge decides its next
/// place. Written `term_judge_memory:`. Ported from judge-v2
/// `scripts/v44_rule_baseline.py`.
///
/// A stored answer is a row of `vocabulary-uses.yaml` from a correction or a
/// pill answer: a use is yes, a counter is no. The answers that count are all
/// of the term's, when they all agree and the heard word is not an ordinary
/// word. Otherwise only those sharing a neighbour word with the place count.
/// Two or more that agree, and none against, move the verdict one step: an ask
/// becomes a write or a leave, and a write or a leave the answers contradict
/// becomes an ask.
enum JudgeMemory {

    /// The nearest content word left and right of a place, lowercased, read on
    /// the heard text. The term and the heard spelling are never a neighbour.
    struct Key: Equatable {
        let left: String?
        let right: String?

        static let none = Key(left: nil, right: nil)

        func shares(_ other: Key) -> Bool {
            (left != nil && left == other.left) || (right != nil && right == other.right)
        }
    }

    /// One parsed word, with character offsets into the parsed text as
    /// `ParseField.Word` counts them.
    struct Word: Decodable {
        let at: Int
        let len: Int
        let text: String
        let upos: String
    }

    static let content: Set<String> = ["NOUN", "PROPN", "VERB", "ADJ", "ADV"]

    /// The text of a bracketed sentence, as `TermJudge.marked` writes it, and
    /// the place in characters.
    static func place(marked sentence: String) -> (text: String, span: Range<Int>)? {
        guard let open = sentence.firstIndex(of: "["),
              let close = sentence[open...].firstIndex(of: "]") else { return nil }
        let before = sentence[..<open]
        let inside = sentence[sentence.index(after: open) ..< close]
        let text = before + inside + sentence[sentence.index(after: close)...]
        return (String(text), before.count ..< before.count + inside.count)
    }

    static func key(text: String, span: Range<Int>, words: [Word], forms: [String]) -> Key {
        let inside = words.indices.filter { words[$0].at < span.upperBound && words[$0].at + words[$0].len > span.lowerBound }
        guard let first = inside.first, let last = inside.last else { return .none }
        let copies = self.copies(of: forms, in: Array(text))
        let excluded = Set(inside).union(words.indices.filter { index in
            let word = words[index]
            return copies.contains { $0.lowerBound < word.at + word.len && $0.upperBound > word.at }
        })
        func kept(_ index: Int) -> Bool {
            !excluded.contains(index) && content.contains(words[index].upos) && words[index].text.contains(where: \.isLetter)
        }
        let left = words.indices[..<first].last(where: kept)
        let right = words.indices[(last + 1)...].first(where: kept)
        return Key(left: left.map { words[$0].text.lowercased() }, right: right.map { words[$0].text.lowercased() })
    }

    /// Every whole-word copy of a form, case ignored: no letter or digit on either side.
    private static func copies(of forms: [String], in text: [Character]) -> [Range<Int>] {
        func word(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        var found: [Range<Int>] = []
        for form in Set(forms.filter { !$0.isEmpty }) {
            let length = form.count
            guard length <= text.count else { continue }
            for start in 0 ... text.count - length {
                let end = start + length
                guard String(text[start ..< end]).caseInsensitiveCompare(form) == .orderedSame,
                      start == 0 || !word(text[start - 1]),
                      end == text.count || !word(text[end]) else { continue }
                found.append(start ..< end)
            }
        }
        return found
    }

    /// Which stored answers count for a place.
    enum Basis {
        /// Every answer of the term.
        case history
        /// Only the answers sharing a neighbour word with the place.
        case neighbours
    }

    /// The whole history when it is one-sided and the heard word is not an
    /// ordinary word. An empty history is one-sided.
    static func basis(of history: [Bool], ordinary: Bool) -> Basis {
        Set(history).count <= 1 && !ordinary ? .history : .neighbours
    }

    /// `Vocabulary.autoApplies` false: the word lists know the heard word.
    /// What `--word-gate <heard> <term>` prints as `open`.
    static func ordinary(heard: String, term: String) -> Bool {
        !Vocabulary.autoApplies(heard: heard, term: term, heardScore: -1, termScore: 0)
    }

    /// Yes or no when at least two answers agree and none disagree.
    static func evidence(_ answers: [Bool]) -> Bool? {
        let yes = answers.filter { $0 }.count, no = answers.count - yes
        if yes >= 2, no == 0 { return true }
        if no >= 2, yes == 0 { return false }
        return nil
    }

    /// One step, never straight to the opposite.
    static func moved(_ verdict: TermJudge.Verdict, by yes: Bool) -> TermJudge.Verdict {
        switch (verdict, yes) {
        case (.ask, true): return .write
        case (.ask, false): return .leave
        case (.leave, true), (.write, false): return .ask
        default: return verdict
        }
    }

    /// Whether some part of `history` could move `verdict`. When none can,
    /// no neighbour word needs to be read.
    static func couldMove(_ verdict: TermJudge.Verdict, history: [Bool]) -> Bool {
        let yes = history.filter { $0 }.count, no = history.count - yes
        return (verdict != .write && yes >= 2) || (verdict != .leave && no >= 2)
    }

    struct Move {
        let verdict: TermJudge.Verdict
        /// `history 3 yes / 0 no` or `key right=session: 2 yes / 0 no`.
        let reason: String
    }

    /// The verdict the counted answers give, nil when it stays.
    ///
    /// - Parameter jump: with this many answers agreeing, a leave the answers
    ///   contradict becomes a write, and a write a leave. Replay only.
    static func decide(
        _ verdict: TermJudge.Verdict, counted: [Bool], basis: Basis, matched: Key? = nil,
        jump: Int? = nil
    ) -> Move? {
        guard let yes = evidence(counted) else { return nil }
        var moved = moved(verdict, by: yes)
        if let jump, counted.count >= jump, verdict != .ask, moved == .ask {
            moved = yes ? .write : .leave
        }
        guard moved != verdict else { return nil }
        let tally = "\(counted.filter { $0 }.count) yes / \(counted.filter { !$0 }.count) no"
        switch basis {
        case .history:
            return Move(verdict: moved, reason: "history \(tally)")
        case .neighbours:
            let sides = [matched?.left.map { "left=\($0)" }, matched?.right.map { "right=\($0)" }].compactMap { $0 }
            return Move(verdict: moved, reason: "key \(sides.joined(separator: " ")): \(tally)")
        }
    }

    /// The answers sharing a neighbour word with `key`, and the sides of `key`
    /// that matched at least one of them.
    static func matching(_ key: Key, in stored: [(yes: Bool, key: Key)]) -> (counted: [Bool], matched: Key) {
        let hits = stored.filter { key.shares($0.key) }
        return (hits.map(\.yes), Key(
            left: hits.contains { key.left != nil && $0.key.left == key.left } ? key.left : nil,
            right: hits.contains { key.right != nil && $0.key.right == key.right } ? key.right : nil
        ))
    }
}

// MARK: The vocabulary step

extension JudgeMemory {

    /// A stored answer about one term, with the place in its heard spelling.
    struct Stored {
        let yes: Bool
        /// The sentence as `TermJudge.marked` writes it, heard spelling in brackets.
        let marked: String
        let heard: String
        /// A use with no `heard:`, read on the term's spelling.
        let termSpelling: Bool
    }

    /// The real answers of `term`: corrections and pill answers. A seeded row
    /// was typed, not answered. A row whose span no longer stands in its
    /// sentence is dropped.
    static func stored(_ uses: [String: [TermUses.Use]], of term: String, cut: TermJudge.ClauseCut?) -> [Stored] {
        uses.filter { $0.key.caseInsensitiveCompare(term) == .orderedSame }.flatMap(\.value)
            .filter { $0.from != .seeded }
            .compactMap { use in
                guard let at = TermUses.occurrence(of: use.span, in: use.said) else { return nil }
                // A counter's span is already the word that was heard. A use
                // written before `heard:` existed keeps the term's spelling.
                let heard = use.counter ? use.span : (use.heard ?? use.span)
                let start = use.said.distance(from: use.said.startIndex, to: at.lowerBound)
                let text = use.said.replacingCharacters(in: at, with: heard)
                let from = text.index(text.startIndex, offsetBy: start)
                let place = from ..< text.index(from, offsetBy: heard.count)
                return Stored(yes: !use.counter, marked: TermJudge.marked(text[...], place: place, cut: cut).sentence,
                              heard: heard, termSpelling: !use.counter && use.heard == nil)
            }
    }

    /// Parsed words by text, across dictations: a stored sentence is parsed once per launch.
    private final class Parses: @unchecked Sendable {
        private var words: [Data: [Word]?] = [:]
        private let lock = NSLock()

        func words(of text: String, language: String, parser: Parser) -> [Word]? {
            let key = Data((language + "\u{1F}" + text).utf8)
            lock.lock()
            if let hit = words[key] {
                lock.unlock()
                return hit
            }
            lock.unlock()
            let parsed = (try? ParseField.of(text, language: language, parser: parser))?.words.map {
                Word(at: $0.at, len: $0.len, text: $0.text, upos: $0.upos)
            }
            lock.lock()
            if words.count >= 4096 { words.removeAll() }
            words[key] = parsed
            lock.unlock()
            return parsed
        }
    }

    private static let parses = Parses()

    static func key(marked sentence: String, term: String, heard: String, language: String, parser: Parser) -> Key {
        guard let place = place(marked: sentence),
              let words = parses.words(of: place.text, language: language, parser: parser)
        else { return .none }
        return key(text: place.text, span: place.span, words: words, forms: [term, heard])
    }

    /// The judge's verdicts, each place of one term moved by that term's stored
    /// answers. A group place is left as judged: the rule was measured on
    /// places with one term. Every move is logged with its reason.
    @available(macOS 14, *)
    static func revise(
        _ judged: [TermJudge.Judgement?], changes: [VocabularyPass.Change], in text: String,
        uses: [String: [TermUses.Use]], language: String, cut: TermJudge.ClauseCut?
    ) async -> [TermJudge.Judgement?] {
        var revised = judged
        var parser: Parser?
        var asked = false
        for (index, judgement) in judged.enumerated() {
            guard let judgement, changes[index].group.count <= 1,
                  let place = TermJudge.marked(changes[index], in: text, cut: cut) else { continue }
            let term = TermJudge.term(of: changes[index])
            let stored = stored(uses, of: term, cut: cut)
            let history = stored.map(\.yes)
            let basis = basis(of: history, ordinary: ordinary(heard: place.span, term: term))
            var move: Move?
            switch basis {
            case .history:
                move = decide(judgement.verdict, counted: history, basis: .history)
            case .neighbours:
                guard couldMove(judgement.verdict, history: history) else { continue }
                if !asked {
                    asked = true
                    let ready = await SyrinxParser.shared.ready(within: SyrinxParser.dictationWait)
                    parser = ready.parser
                    if parser == nil { Log.write("judge memory: no neighbour words — \(ready.reason)") }
                }
                guard let parser else { continue }
                let key = key(marked: place.sentence, term: term, heard: place.span, language: language, parser: parser)
                let keyed = stored.map {
                    (yes: $0.yes, key: self.key(marked: $0.marked, term: term, heard: $0.heard,
                                                language: language, parser: parser))
                }
                let hits = matching(key, in: keyed)
                move = decide(judgement.verdict, counted: hits.counted, basis: .neighbours, matched: hits.matched)
                // Old rows, and a use whose heard word differed only in case.
                let fallback = stored.filter(\.termSpelling).count
                if fallback > 0 {
                    Log.write("judge memory: \(fallback) of \(stored.count) stored answers for \(term)"
                        + " have no heard: spelling and are read on the term's")
                }
            }
            guard let move else { continue }
            Log.write("judge memory: \"\(changes[index].was)\" -> \(term)"
                + " \(judgement.verdict.rawValue) -> \(move.verdict.rawValue) (\(move.reason))")
            revised[index] = TermJudge.Judgement(verdict: move.verdict, asked: judgement.asked)
        }
        return revised
    }
}
