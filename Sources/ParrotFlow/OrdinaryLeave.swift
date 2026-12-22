import Foundation

/// Written `term_judge_ordinary_leave:`. After the judge and its memory, an ask
/// on a place heard as ordinary words of the dictation's language becomes a
/// leave, unless the term was confirmed at that heard spelling before. So does a
/// write over nothing but small words ("What" -> UAT) or words the parse tags as
/// grammar ("f" -> F#). Any other write stays a write, and a group place is left
/// as judged.
///
/// Replayed on the dev trace, group places kept: French 8 of 11 asks gone, 0
/// term answers lost; English 22 of 63 asks gone, 5 of 25 term answers lost.
enum OrdinaryLeave {

    /// Why a place keeps its ask.
    enum Kept: String {
        case notAsk = "not an ask"
        case group
        case taught
        case caseOnly = "case-only"
        case notOrdinary = "not ordinary"
        case confirmed
    }

    static func revise(
        _ judged: [TermJudge.Judgement?], changes: [VocabularyPass.Change],
        in text: String, uses: [String: [TermUses.Use]], language: String,
        options: Pipeline.VocabularyOptions, words: () async -> [JudgeMemory.Word]?
    ) async -> [TermJudge.Judgement?] {
        guard options.isOn(\.judgeOrdinaryLeave) else { return judged }
        func why(_ judgement: TermJudge.Judgement, _ change: VocabularyPass.Change, said: Said?) -> Kept? {
            kept(change, verdict: judgement.verdict, said: said, uses: uses, language: language)
        }
        // Parsed only when the tags could decide a write.
        let unsure = zip(judged, changes).contains { judgement, change in
            judgement.map { $0.verdict == .write && why($0, change, said: .grammar) == nil } ?? false
        }
        let words = unsure ? await words() ?? [] : []
        return zip(judged, changes).map { judgement, change in
            let said = said(change.range, in: text, words: words)
            guard let judgement, why(judgement, change, said: said) == nil else { return judgement }
            let reason = judgement.verdict == .write ? "grammar words" : "ordinary in \(language)"
            Log.write("ordinary word: \"\(change.was)\" -> \(TermJudge.term(of: change))"
                + " \(judgement.verdict.rawValue) -> leave (\(reason), never confirmed)")
            return TermJudge.Judgement(verdict: .leave, asked: judgement.asked)
        }
    }

    /// Nil when the place's ask, or its write over grammar words, becomes a leave.
    /// The small words need no parse, but one said as a name keeps its write:
    /// "Ask Will" -> Wil.
    static func kept(
        _ change: VocabularyPass.Change, verdict: TermJudge.Verdict, said: Said?,
        uses: [String: [TermUses.Use]], language: String
    ) -> Kept? {
        let term = TermJudge.term(of: change)
        if verdict == .leave { return .notAsk }
        if verdict == .write, said != .grammar, said == .name || !small(change.was, language: language) {
            return .notAsk
        }
        if change.group.count > 1 { return .group }
        if change.taught { return .taught }
        if letters(change.was) == letters(term) { return .caseOnly }
        if verdict == .ask, !ordinary(change.was, language: language) { return .notOrdinary }
        if confirmed(term, heard: change.was, uses: uses) { return .confirmed }
        return nil
    }

    private static let grammarTags: Set<String> = ["PRON", "DET", "ADP", "AUX", "CCONJ", "SCONJ", "PART", "INTJ"]

    /// How the parse reads a place.
    enum Said {
        /// Every word has a grammar tag.
        case grammar
        /// Some word is a proper noun.
        case name
        case other
    }

    /// Nil without a parse of the place.
    static func said(_ range: Range<String.Index>, in text: String, words: [JudgeMemory.Word]) -> Said? {
        let start = text.distance(from: text.startIndex, to: range.lowerBound)
        let end = text.distance(from: text.startIndex, to: range.upperBound)
        let inside = words.filter {
            $0.at < end && start < $0.at + $0.len && $0.text.contains { $0.isLetter || $0.isNumber }
        }
        if inside.isEmpty { return nil }
        if inside.contains(where: { $0.upos == "PROPN" }) { return .name }
        return inside.allSatisfy { grammarTags.contains($0.upos) } ? .grammar : .other
    }

    /// Every word is a function word of `language`.
    static func small(_ heard: String, language: String) -> Bool {
        let words = ExpectedSpelling.normalised(heard.replacingOccurrences(of: "/", with: " "), plural: false)
        return !words.isEmpty && ExpectedSpelling.onlySmallWords(words, in: language, plural: false)
    }

    /// Every word is in the language's list, and one has two letters or more:
    /// `T S` is spelled, not said. A word is split at hyphens, and an elided
    /// prefix of one or two letters is split off: "qu'en" is "qu" and "en".
    /// "cloud's" stays whole, as wordfreq keeps it.
    static func ordinary(_ heard: String, language: String) -> Bool {
        guard let list = lists.list(language) else { return false }
        let edges = CharacterSet.punctuationCharacters.union(.symbols)
        func plain(_ s: some StringProtocol) -> String? {
            let trimmed = s.trimmingCharacters(in: edges)
            return trimmed.contains(where: \.isLetter) ? trimmed : nil
        }
        func pieces(_ word: String) -> [String] {
            guard !list.contains(word), let mark = word.firstIndex(of: "'"),
                  word.distance(from: word.startIndex, to: mark) <= 2,
                  let head = plain(word[..<mark]), let rest = plain(word[word.index(after: mark)...])
            else { return [word] }
            return [head] + pieces(rest)
        }
        let words = heard.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "-" }).compactMap(plain)
            .flatMap(pieces)
        return !words.isEmpty && words.allSatisfy(list.contains) && words.contains { $0.count >= 2 }
    }

    /// Lowercase, only a-z, 0-9, `#` and `+`, as the replay compared them: `T S` is `TS`.
    static func letters(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "#" || $0 == "+"
        }))
    }

    /// A yes from a correction or the pill, at this heard spelling.
    static func confirmed(_ term: String, heard: String, uses: [String: [TermUses.Use]]) -> Bool {
        let said = heard.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return uses.contains { name, rows in
            name.caseInsensitiveCompare(term) == .orderedSame && rows.contains {
                !$0.counter && $0.from != .seeded
                    && $0.heard?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == said
            }
        }
    }

    // MARK: - the lists

    /// Built by scripts/build-ordinary-words.py from wordfreq, zipf 3.0 and up.
    static func listURL(_ language: String) -> URL {
        let name = "ordinary-\(language).txt"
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

    /// Each language read once, on first use. A missing list is logged once
    /// and makes no word ordinary.
    private final class Lists: @unchecked Sendable {
        private var read: [String: Set<String>?] = [:]
        private let lock = NSLock()

        func list(_ language: String) -> Set<String>? {
            lock.lock()
            defer { lock.unlock() }
            if let hit = read[language] { return hit }
            let url = OrdinaryLeave.listURL(language)
            let words = (try? String(contentsOf: url, encoding: .utf8)).map {
                Set($0.split(whereSeparator: \.isNewline).map(String.init))
            }
            if words == nil { Log.write("ordinary word: no list for \(language) at \(url.path)") }
            read[language] = .some(words)
            return words
        }
    }

    private static let lists = Lists()
}
