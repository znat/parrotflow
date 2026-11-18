import Foundation

/// A spelling the recogniser is expected to write for a term, from a term's
/// `expect:` in `vocabulary.yaml`. It opens a place for the term judge like a
/// learned `heard:` spelling, and never writes by itself.
///
/// Matching ignores case, a trailing plural or possessive `s`, and a French
/// `l'` or `d'` before the word. A spelling of one letter, or of small words
/// only, is refused: French "est" expected for `Gin` opened a place in most
/// French sentences.
struct ExpectedSpelling: Equatable {
    let term: String
    let spelling: String
    /// Nil: every language.
    let lang: String?
    /// `normalised(spelling)`: what the pattern matches.
    let words: [String]

    /// Lowercase, edge punctuation trimmed, `’` read as `'`, a leading `l'`
    /// or `d'` and a trailing `'s` dropped, then a trailing `s` after a letter
    /// when `plural` is true.
    static func normalised(_ text: String, plural: Bool = true) -> [String] {
        var s = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        for prefix in ["l'", "d'"] where s.hasPrefix(prefix) && s.count > prefix.count {
            s = String(s.dropFirst(prefix.count))
        }
        if s.hasSuffix("'s") { s = String(s.dropLast(2)) }
        if plural, s.hasSuffix("s"), s.dropLast().last?.isLetter == true { s = String(s.dropLast()) }
        return s.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// From `SMALL` in the fingerprint gate that measured `expect:`
    /// (parakeet-terms/scripts/fp_gate.py), split by language.
    static let smallWords: [String: Set<String>] = [
        "en": Set("""
            a an the and or but if so because of in on at to for from with by as is are was were be been am do does
            did have has had will would can could should may might must i you he she it we they me him her us them my
            your his its our their this that these those there here not no yes um uh oh what who which when where how
            than then
            """.split(whereSeparator: \.isWhitespace).map(String.init)),
        "fr": Set("""
            le la les l un une des du de d et ou mais donc car si que qu qui quoi ce cet cette ces se s il elle on nous
            vous ils elles je j tu me m te t lui leur y en au aux à dans par pour sur sous avec sans est sont était être
            ai as avons avez ont a ne n pas plus oui non euh ben bah ça c mon ton son ma ta sa mes tes ses notre votre
            nos vos
            """.split(whereSeparator: \.isWhitespace).map(String.init)),
    ]

    /// Whether every word, split on spaces and apostrophes, is a small word of
    /// `language`. Nil: of English or of French. A word counts with or without
    /// a trailing `s`, so "hers" is "her".
    static func onlySmallWords(_ words: [String], in language: String?) -> Bool {
        let pieces = words.flatMap { $0.split(separator: "'").map(String.init) }
        let lists = language.map { [smallWords[$0]].compactMap { $0 } } ?? Array(smallWords.values)
        return lists.contains { list in
            pieces.allSatisfy { list.contains($0) || ($0.hasSuffix("s") && list.contains(String($0.dropLast()))) }
        }
    }

    /// Every term's spellings, and one notice line for those refused.
    static func read(_ terms: [String: Config.Vocabulary.Term]) -> (kept: [ExpectedSpelling], notices: [String]) {
        let spelled = Dictionary(terms.keys.map { (normalised($0), $0) }, uniquingKeysWith: { first, _ in first })
        var candidates: [ExpectedSpelling] = []
        var refused: [String] = []
        for name in terms.keys.sorted() {
            for said in terms[name]?.expect ?? [] {
                let words = normalised(said.spelling)
                let why: String?
                if words.joined().filter({ $0.isLetter || $0.isNumber }).count <= 1 {
                    why = "one letter"
                } else if onlySmallWords(normalised(said.spelling, plural: false), in: said.lang) {
                    why = "only small words"
                } else if let other = spelled[words] {
                    why = other == name ? "the term itself" : "the spelling of \(other)"
                } else {
                    why = nil
                }
                if let why {
                    refused.append("\(name)/\(said.spelling) (\(why))")
                } else {
                    candidates.append(ExpectedSpelling(term: name, spelling: said.spelling, lang: said.lang, words: words))
                }
            }
        }
        let kept = candidates.filter { one in
            let rival = candidates.first {
                $0.term != one.term && $0.words == one.words
                    && ($0.lang == nil || one.lang == nil || $0.lang == one.lang)
            }
            if let rival { refused.append("\(one.term)/\(one.spelling) (also expected for \(rival.term))") }
            return rival == nil
        }
        var notices: [String] = []
        if !refused.isEmpty {
            notices.append("`expect:` spellings refused, never matched: \(refused.joined(separator: ", "))")
        }
        let unreadable = terms.filter { $0.value.unreadableExpect }.keys.sorted()
        if !unreadable.isEmpty {
            notices.append("`expect:` on \(unreadable.joined(separator: ", ")) is not a list of spellings or a map"
                + " from a language to a list. It is ignored; the term still loads")
        }
        return (kept, notices)
    }

    /// Case-insensitive. Covers the word and its plural `s`; a possessive
    /// `'s` and a leading `l'` or `d'` stay outside.
    var pattern: NSRegularExpression? {
        let body = words.map { word in
            word.split(separator: "'", omittingEmptySubsequences: false)
                .map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: "['\u{2019}]")
        }.joined(separator: "\\s+")
        return try? NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}])\(body)s?(?![\\p{L}\\p{N}])", options: [.caseInsensitive])
    }
}
