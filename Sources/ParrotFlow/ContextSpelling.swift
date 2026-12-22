import Foundation

/// Respells a dictated span the way the screen already writes it, when the
/// sentence model prefers the rewrite.
///
/// A port of the `context_spelling` prototype. Terms come from the screen
/// captured at press, and from Slack's names alone when the screen has no
/// text. Each span of one to four words is matched against each term by
/// letters, by sound (`Phonemes.nearSimilarity`) or by one misheard small
/// word, and Qwen scores the sentence as heard against each rewrite. A
/// rewrite is kept when its gain clears the floor for its kind of match.
///
/// Runs after the last pipeline step when `transcription.context_spelling` is
/// on. Offsets are UTF-16, into the transcript.
enum ContextSpelling {

    /// Floors on the gain in nats, one per kind of match. A near match by
    /// letters or sound needs `margin`: swept on 44 cases, 42/44 at 1 and 0,
    /// 41/44 at 3 and 2.
    static let margin = 1.0
    /// Same letters as an identifier. Every exact match of 44 measured was a
    /// wanted write.
    static let exactFloor = -6.0
    /// Same letters as a term that cannot be English. Two right writes scored
    /// -8.0 and -12.0.
    static let codeFloor = -35.0
    /// A name off the window, near-missed. Right writes scored -6.4 and -6.8.
    /// Only for a word said as a name, see `namesOnly`: "team" took "Teams"
    /// from the Slack app "Microsoft Teams Calls" at -7.0.
    static let personFloor = -8.0
    static let prefixChars = 2000
    /// Seconds of scoring, the prototype's client timeout. What finished by
    /// then is used; the rest is left out.
    static let budget: TimeInterval = 5
    static let minRatio = 0.8
    static let soundFloor = 0.85
    /// A person's name may be this far by sound from one word no dictionary
    /// knows. "Prizzy" for Praisy scored 0.76, "Porza" for Parsa 0.74. By
    /// letters instead, "shared" took the sidebar's "Saved" at 0.73.
    static let personSound = 0.7

    enum Kind: String {
        case plain, name, ident, code

        var isCode: Bool { self == .ident || self == .code }
    }

    /// What the capture read off the window, and the text above the caret when
    /// there is no screen.
    struct Screen {
        var text: String
        var code: [String] = []
        var place = ""
        var people: [String] = []
        var roster: [String] = []

        /// No text and no name. A `#channel` place is not a name.
        var isBlank: Bool {
            ContextSpelling.clean(text).isEmpty
                && !([place] + people + roster).contains { !$0.isEmpty && !$0.hasPrefix("#") }
        }
    }

    struct Candidate: Codable {
        let start: Int
        let end: Int
        let span: String
        let term: String
        let ratio: Double
        let sound: Double
        let exact: Bool
        let code: Bool
        var person: Bool
        let byword: Bool
        var delta: Double?
    }

    /// Terms in the order they were first seen. The order decides which
    /// candidate wins an exact tie.
    struct Terms {
        private(set) var order: [String] = []
        private(set) var kinds: [String: Kind] = [:]

        mutating func add(_ term: String, _ kind: Kind) {
            guard kinds[term] == nil else { return }
            order.append(term)
            kinds[term] = kind
        }

        mutating func set(_ term: String, _ kind: Kind) {
            if kinds[term] == nil { order.append(term) }
            kinds[term] = kind
        }

        mutating func remove(_ term: String) {
            guard kinds.removeValue(forKey: term) != nil else { return }
            order.removeAll { $0 == term }
        }
    }

    // MARK: - The stage

    static func apply(to text: String, scope: Scope, parses: ParseCache) async -> StageResult {
        let unchanged = StageResult(text: text, vars: ["count": .int(0)])
        var language = "en"
        if case .string(let named)? = scope["language"] { language = named }
        let screen = await captured(scope: scope)
        guard !screen.isBlank else {
            Log.write("context spelling: no screen and no text above the caret")
            return unchanged
        }
        let all = candidates(
            in: text, screen: screen, language: language,
            tokens: Tagger.tokens(in: text, language: language)
        )
        let clear = sparing(all, in: text, scope: scope)
        guard !clear.isEmpty else {
            if all.isEmpty { Log.write("context spelling: no candidate") }
            return unchanged
        }
        // Before `namesOnly`, which can wait 2 s for the parser.
        guard await SentenceReadings.shared.isLoaded else {
            Log.write("context spelling: \(clear.count) candidate(s) left alone;"
                + " the sentence model is not in memory yet")
            return unchanged
        }
        let found = capped(await namesOnly(clear, in: text, language: language, parses: parses))
        let started = CFAbsoluteTimeGetCurrent()
        let totals: [Double]
        do {
            totals = try await SentenceReadings.shared.totals(
                prefix: prefix(of: clean(screen.text)),
                continuations: [text] + found.map { rewrite(text, with: [$0]) },
                budget: budget
            )
        } catch {
            Log.write("context spelling: \(error.localizedDescription); left as dictated")
            return unchanged
        }
        let ms = ((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded()
        let scored = ranked(scoring(found, totals))
        let chosen = choose(scored)
        let changes = chosen.map(described).joined(separator: "; ")
        let best = scored.max { ($0.delta ?? 0) < ($1.delta ?? 0) }.map(described) ?? ""
        Log.write("context spelling: \(scored.count) candidate(s), best \(best)"
            + (changes.isEmpty ? "" : ", wrote \(changes)") + String(format: ", %.0fms", ms)
            + (scored.count < found.count
                ? ", \(found.count - scored.count) not scored within \(Int(budget))s" : ""))
        return StageResult(text: rewrite(text, with: chosen), vars: [
            "count": .int(chosen.count),
            "score_ms": .double(ms),
            "changes": .string(changes),
            "best": .string(best),
        ])
    }

    /// The screen at this dictation's press, or the text above the caret when
    /// the screen is blank. Read here rather than from `context.*`, so the
    /// switch works without the `context` stage. A newer press has replaced
    /// the screen when the runs differ, and that screen is not this one's.
    static func captured(scope: Scope) async -> Screen {
        var screen = Screen(text: "")
        guard case .int(let run)? = scope["press.run"] else { return screen }
        if let press = await Context.settledPress(run: run).press, press.run == run,
           case .success(let capture) = press.outcome {
            screen = Screen(text: capture.text, code: capture.code, place: capture.place,
                            people: capture.people, roster: capture.roster)
        }
        if screen.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           case .success(let box)? = InputBox.capture(for: run)?.outcome {
            screen.text = [box.before, box.text].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        }
        return screen
    }

    static func described(_ candidate: Candidate) -> String {
        "\(candidate.span) -> \(candidate.term) (" + String(format: "%+.1f", candidate.delta ?? 0) + ")"
    }

    // MARK: - Choosing

    /// Each candidate's gain over the sentence as heard. `totals[0]` is the
    /// sentence as heard. Totals can stop short at the budget, and a candidate
    /// with no total is left out.
    static func scoring(_ candidates: [Candidate], _ totals: [Double]) -> [Candidate] {
        guard let heard = totals.first else { return [] }
        return zip(candidates, totals.dropFirst()).map { candidate, total in
            var scored = candidate
            scored.delta = total - heard
            return scored
        }
    }

    /// The candidates clear of every place the vocabulary step asks about.
    /// The pill finds that word again in the text that lands, so a respelled
    /// word is a question it drops.
    static func sparing(_ candidates: [Candidate], in text: String, scope: Scope) -> [Candidate] {
        guard case .int(let run)? = scope["press.run"] else { return candidates }
        let held = OpenPlaces.find(OpenPlaces.peek(for: run), in: text).found.map {
            (word: $0.open.standing, range: NSRange($0.range, in: text))
        }
        var left: [String] = []
        let kept = candidates.filter { candidate in
            guard let place = held.first(where: {
                candidate.start < $0.range.upperBound && $0.range.location < candidate.end
            }) else { return true }
            if !left.contains(place.word) { left.append(place.word) }
            return false
        }
        if !left.isEmpty {
            Log.write("context spelling: left \(left.map { "\"\($0)\"" }.joined(separator: ", "))"
                + " alone; the vocabulary step asks about it")
        }
        return kept
    }

    /// One model pass each, about 100-200ms. The 47 prototype cases never
    /// found more than 5.
    static let maxScored = 8

    /// `person` stays on a span that is no ordinary word, or that the parse
    /// tags as a person: "Mark" is in the ordinary list. Without a parse, the
    /// list decides alone.
    static func namesOnly(
        _ candidates: [Candidate], in text: String, language: String, parses: ParseCache
    ) async -> [Candidate] {
        let unsure = candidates.map { $0.person && OrdinaryLeave.ordinary($0.span, language: language) }
        guard unsure.contains(true) else { return candidates }
        var words: [(range: NSRange, person: Bool)] = []
        // `field` would start a 283 MB fetch.
        if SlotModel.isCached,
           let parse = await parses.field(
               for: text, language: language, stage: "context spelling", vectors: false) {
            words = parse.words.filter { $0.text.contains(where: \.isLetter) }.map { word in
                let start = text.index(text.startIndex, offsetBy: word.at)
                let end = text.index(start, offsetBy: word.len)
                return (NSRange(start..<end, in: text), word.ner == "person")
            }
        }
        return zip(candidates, unsure).map { candidate, unsure in
            guard unsure else { return candidate }
            let said = words.filter {
                candidate.start < $0.range.upperBound && $0.range.location < candidate.end
            }
            var settled = candidate
            settled.person = !said.isEmpty && said.allSatisfy(\.person)
            return settled
        }
    }

    /// The candidates worth a model pass, in their original order: exact
    /// matches first, then the closest.
    static func capped(_ candidates: [Candidate]) -> [Candidate] {
        guard candidates.count > maxScored else { return candidates }
        let kept = Set(candidates.indices.sorted { i, j in
            let (a, b) = (candidates[i], candidates[j])
            if a.exact != b.exact { return a.exact }
            if closeness(a) != closeness(b) { return closeness(a) > closeness(b) }
            return i < j
        }.prefix(maxScored))
        return candidates.indices.filter(kept.contains).map { candidates[$0] }
    }

    /// Longest first, then the largest gain.
    static func ranked(_ candidates: [Candidate]) -> [Candidate] {
        candidates.enumerated().sorted {
            let (a, b) = ($0.element, $1.element)
            if a.end - a.start != b.end - b.start { return a.end - a.start > b.end - b.start }
            if a.delta != b.delta { return (a.delta ?? 0) > (b.delta ?? 0) }
            return $0.offset < $1.offset
        }.map(\.element)
    }

    /// How close a span is to its term: 1 for the same letters, otherwise the
    /// better of the letter and sound scores.
    static func closeness(_ candidate: Candidate) -> Double {
        max(candidate.ratio, candidate.sound)
    }

    /// Longest first among those that clear their floor, with no overlaps.
    ///
    /// Between overlapping spans for the same term, only the closest match is
    /// kept, whatever its length: "conversation health org" must not take
    /// `conversationHEALTH` from "conversation health" and eat "org". Length
    /// still decides between different terms, where a full name beats its
    /// surname.
    static func choose(_ candidates: [Candidate]) -> [Candidate] {
        let closest = candidates.filter { candidate in
            !candidates.contains {
                $0.term == candidate.term && $0.start < candidate.end && candidate.start < $0.end
                    && closeness($0) > closeness(candidate)
            }
        }
        var chosen: [Candidate] = []
        for candidate in ranked(closest) {
            let floor: Double
            if candidate.exact {
                floor = candidate.code ? codeFloor : exactFloor
            } else if candidate.byword {
                floor = -margin
            } else {
                floor = candidate.person ? personFloor : margin
            }
            guard let delta = candidate.delta, delta >= floor,
                  !chosen.contains(where: { candidate.start < $0.end && $0.start < candidate.end })
            else { continue }
            chosen.append(candidate)
        }
        return chosen
    }

    static func rewrite(_ text: String, with chosen: [Candidate]) -> String {
        let out = NSMutableString(string: text)
        for candidate in chosen.sorted(by: { $0.start > $1.start }) {
            out.replaceCharacters(
                in: NSRange(location: candidate.start, length: candidate.end - candidate.start),
                with: candidate.term)
        }
        return out as String
    }

    // MARK: - The screen

    static func clean(_ context: String) -> String {
        context
            .replacingOccurrences(
                of: #"[─-▟⎿❯✻※ ]+"#, with: " ",
                options: .regularExpression)
            .components(separatedBy: "\n")
            .map {
                $0.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// The last 2000 characters as Python counts them, then a newline.
    static func prefix(of context: String) -> String {
        String(context.unicodeScalars.suffix(prefixChars)) + "\n"
    }

    private static let identifier = try? NSRegularExpression(pattern:
        #"`([^`\n]{3,40})`"#
        + #"|(?<![\w.\-/])([A-Za-z][A-Za-z0-9]*(?:[._\-/][A-Za-z0-9]+)+"#
        + #"|[a-z]+[A-Z][A-Za-z0-9]*|[A-Z]{2,}[a-z][A-Za-z0-9]*|[A-Z][a-z]+[A-Z][A-Za-z0-9]*"#
        + #"|[A-Za-z]+\d[A-Za-z0-9]*)(?![\w])"#
        + #"|(?<=[\p{Ll},;] )(\p{Lu}\p{Ll}{2,})\b"#
        + #"|\b([a-z]{8,})\b"#)

    private static let fileStem = try? NSRegularExpression(
        pattern: #"^(.+)\.(?:py|swift|sh|ya?ml|json|md|js|ts|tsx|txt|toml|rs|go|rb|c|h|cpp)$"#)

    private static let url = try? NSRegularExpression(pattern: #"https?://([^\s<>"'`)]+)"#)

    /// A path or a name is said one segment at a time: `conversationHEALTH`
    /// out of `github.com/conversationHEALTH/Redcrawl/issues/2507`, `serve1`
    /// out of `redcrawl-serve1-prod`, and a file both whole and in parts. Only
    /// segments that cannot be English on their own.
    private static func addSegments(of path: String, to found: inout Terms) {
        let parts = path.split(separator: "/") + path.split(whereSeparator: { "/-_.".contains($0) })
        for segment in parts.map(String.init)
        where norm(segment).count >= 4 && segment.contains(where: \.isLetter)
            && shaped(segment, strippingSigil: false) {
            found.add(segment, .ident)
        }
    }

    /// Backticked runs, identifiers, capitalised names mid-sentence and long
    /// lowercase words, in the order the screen shows them.
    static func terms(in context: String) -> Terms {
        var found = Terms()
        let whole = context as NSString
        for match in identifier?.matches(in: context, range: NSRange(location: 0, length: whole.length)) ?? [] {
            guard let group = (1...4).first(where: { match.range(at: $0).location != NSNotFound })
            else { continue }
            var term = whole.substring(with: match.range(at: group))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // `#thank-you` on screen is the channel, not a bare `thank-you`.
            let before = match.range.location - 1
            if group == 2, before >= 0, [0x23, 0x40].contains(whole.character(at: before)) {
                term = whole.substring(with: NSRange(location: before, length: 1)) + term
            }
            let after = NSMaxRange(match.range)
            // A terminal draws `name()` without backticks.
            if group == 2, after < whole.length, whole.character(at: after) == 0x28 { term += "()" }
            guard norm(term).count >= 4, term.split(whereSeparator: \.isWhitespace).count <= 3
            else { continue }
            found.add(term, group == 4 ? .plain : group == 3 ? .name : .ident)
            // A file is often said without its extension.
            let range = NSRange(location: 0, length: (term as NSString).length)
            if let stem = fileStem?.firstMatch(in: term, range: range).map({
                (term as NSString).substring(with: $0.range(at: 1))
            }), stem.range(of: #"[_\-]|[a-z][A-Z]|\d"#, options: .regularExpression) != nil,
               norm(stem).count >= 4 {
                found.add(stem, .ident)
            }
            if group <= 2 { addSegments(of: term.replacingOccurrences(of: "()", with: ""), to: &found) }
        }
        // The identifier pattern cannot start after `//`, so a URL with a scheme
        // gives no term of its own.
        for match in url?.matches(in: context, range: NSRange(location: 0, length: whole.length)) ?? [] {
            addSegments(of: whole.substring(with: match.range(at: 1)), to: &found)
        }
        for term in found.order where term.hasSuffix("()") {
            found.remove(String(term.dropLast(2)))
        }
        return found
    }

    // MARK: - Candidates

    static let edgeTags: Set<String> = [
        "Determiner", "Pronoun", "Preposition", "Conjunction", "Particle", "Interjection", "Adverb",
        "Number",
    ]
    static let edgeWords: Set<String> = [
        "the", "a", "an", "to", "of", "and", "or", "in", "on", "at", "for", "is", "it", "that",
        "this", "my", "your", "we", "i", "here", "there",
    ]
    /// Small words the recogniser swaps.
    static let misheard: Set<Set<String>> = [
        ["of", "off"], ["to", "two"], ["to", "too"], ["too", "two"], ["for", "four"],
    ]

    private static let nonSpace = try? NSRegularExpression(pattern: #"[^\s]+"#)
    private static let trailing = Set(".,;:!?\"')".utf16)
    private static let leading = Set("\"'(".utf16)

    static func candidates(
        in text: String, screen: Screen, language: String, tokens: [Tagger.Token]
    ) -> [Candidate] {
        let context = clean(screen.text)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !screen.isBlank
        else { return [] }
        let people = (screen.people + screen.roster).filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let named = ([screen.place] + screen.people + screen.roster).filter { !$0.isEmpty }

        var terms = Self.terms(in: context)
        for span in screen.code where !span.isEmpty {
            for term in Self.terms(in: span).order { terms.set(term, .code) }
        }
        for term in named {
            terms.set(term, shaped(term, strippingSigil: false) ? .ident : .name)
        }
        // A surname said on its own, kept to parts of four letters and up.
        var parts: [String] = []
        for name in people {
            for part in name.split(whereSeparator: \.isWhitespace).map(String.init)
            where norm(part).count >= 4 && !parts.contains(part) {
                parts.append(part)
            }
        }
        for part in parts { terms.add(part, .name) }
        let persons = Set(people).union(parts)

        let stops = edgeStops(tokens, in: text)
        let whole = text as NSString
        let wordRuns = nonSpace?.matches(in: text, range: NSRange(location: 0, length: whole.length))
            .map { ($0.range.location, NSMaxRange($0.range)) } ?? []
        var spans: [(n: Int, start: Int, end: Int, lastAt: Int, text: String)] = []
        for n in 1...4 where wordRuns.count >= n {
            for i in 0...(wordRuns.count - n) {
                var start = wordRuns[i].0, end = wordRuns[i + n - 1].1
                let lastAt = wordRuns[i + n - 1].0
                while end > start, trailing.contains(whole.character(at: end - 1)) { end -= 1 }
                while start < end, leading.contains(whole.character(at: start)) { start += 1 }
                let span = whole.substring(with: NSRange(location: start, length: end - start))
                if norm(span).count >= 4, terms.kinds[span] == nil {
                    spans.append((n, start, end, lastAt, span))
                }
            }
        }

        var forms: [String: [String]] = [:]
        var written: [String: [String]] = [:]
        var heard: [String: String] = [:]
        var phrases: [String] = []
        // No near vowel on an ordinary word: it turned one into a listed name in the replay.
        var ordinary: Set<String> = []
        for span in spans where heard[span.text] == nil {
            heard[span.text] = spokenHeard(span.text)
            phrases.append(spokenHeard(span.text))
            if OrdinaryLeave.ordinary(span.text, language: language) { ordinary.insert(span.text) }
        }
        for term in terms.order {
            let all = spoken(term, language: language)
            forms[term] = all
            // Number words stay out of the misheard-word test: "serve to"
            // took `serve2` there at +2.1, over its -1 floor.
            written[term] = all.filter { $0.contains(where: \.isNumber) == term.contains(where: \.isNumber) }
            phrases += all
        }
        let ipa = sounds(of: phrases, voice: Phonemes.voice(for: language))

        func soundsLike(_ span: String, _ term: String) -> Double {
            guard let a = heard[span].flatMap({ ipa[$0] }), !a.isEmpty else { return 0 }
            var best = 0.0
            for form in forms[term] ?? [] {
                guard let b = ipa[form], !b.isEmpty else { continue }
                let (x, y) = (Double(a.unicodeScalars.count), Double(b.unicodeScalars.count))
                if min(x, y) / max(x, y) >= soundFloor * soundFloor {
                    best = max(best, Phonemes.nearSimilarity(a, b, vowels: !ordinary.contains(span)))
                }
            }
            return best
        }

        var out: [Candidate] = []
        /// A word as written, and without the sentence's marks: `.config,` is
        /// `.config`, and "dot config" holds no `.config`.
        func asWritten(_ word: Substring) -> [String] {
            var bare = word.lowercased()[...]
            while let last = bare.last, ".,;:!?\"')".contains(last) { bare = bare.dropLast() }
            while let first = bare.first, "\"'(".contains(first) { bare = bare.dropFirst() }
            return [word.lowercased(), String(bare)]
        }
        for span in spans {
            let ns = norm(span.text)
            let said = span.n > 1 ? span.text.split(whereSeparator: \.isWhitespace).map(asWritten) : []
            for term in terms.order {
                guard let kind = terms.kinds[term] else { continue }
                // The term is already there: "<name>, do" would eat "do".
                let want = term.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
                if said.count > want.count, (0...(said.count - want.count)).contains(where: { at in
                    want.indices.allSatisfy { said[at + $0].contains(want[$0]) }
                }) { continue }
                let nt = norm(term)
                if span.text.lowercased() == term.lowercased(), !kind.isCode || plainWord(term) {
                    continue
                }
                let exact = ns == nt
                let ratio = abs(nt.count - ns.count) <= 3 ? matchRatio(ns, nt) : 0
                let byLetters = exact || (nt.first != nil && nt.first == ns.first && ratio >= minRatio)
                let byWord = kind.isCode && oneWordMisheard(span.text, forms: written[term] ?? [])
                let similar = exact || byWord ? 1 : soundsLike(span.text, term)
                let near = span.n == 1 && persons.contains(term) && nt.first == ns.first
                    && !known(span.text) && similar >= personSound
                guard byLetters || byWord || similar >= soundFloor || near else { continue }
                if !(exact || byWord), span.n > 1 {
                    let said = runs(of: span.text.lowercased())
                    let named = Set((forms[term] ?? []).flatMap { runs(of: $0.lowercased()) })
                    let edges: [String?] = stops.isEmpty
                        ? [said.first, said.last].map { $0.flatMap { edgeWords.contains($0) ? $0 : nil } }
                        : [stops[span.start], stops[span.lastAt]]
                    if edges.contains(where: { $0.map { !named.contains($0) } ?? false }) { continue }
                }
                let unknown = words(in: span.text).filter { !known($0) }
                if kind == .plain, unknown.isEmpty, similar < soundFloor { continue }
                if !(exact || byWord), span.n > 1, unknown.isEmpty, similar < soundFloor { continue }
                out.append(Candidate(
                    start: span.start, end: span.end, span: span.text, term: term,
                    ratio: ratio, sound: (similar * 100).rounded() / 100,
                    exact: exact && kind.isCode,
                    code: kind == .code || codeShaped(term),
                    person: persons.contains(term),
                    byword: byWord
                ))
            }
        }
        return out
    }

    /// Character offsets, as UTF-16, a span may not start or end on. Only
    /// known words: the tagger also tags a misheard word, and called "helf" a
    /// pronoun.
    static func edgeStops(_ tokens: [Tagger.Token], in text: String) -> [Int: String] {
        var stops: [Int: String] = [:]
        for token in tokens where edgeTags.contains(token.tag) && known(token.text) {
            guard let at = text.index(text.startIndex, offsetBy: token.at, limitedBy: text.endIndex)
            else { continue }
            stops[at.utf16Offset(in: text)] = token.text.lowercased()
        }
        return stops
    }

    /// Whether a term could not have been said as ordinary English: a
    /// separator, an inner capital or a digit.
    static func shaped(_ term: String, strippingSigil: Bool) -> Bool {
        let bare = strippingSigil
            ? term.replacingOccurrences(of: "^[#@]", with: "", options: .regularExpression) : term
        return bare.range(of: #"[_\-./]|[a-z][A-Z]|\d"#, options: .regularExpression) != nil
    }

    /// Shaped, unless the only shape is hyphens between English words:
    /// `thank-you` is written English. Under the code floor, live dictation
    /// wrote `#thank-you` over "Thank you" at -24.2.
    static func codeShaped(_ term: String) -> Bool {
        guard shaped(term, strippingSigil: true) else { return false }
        let parts = term.replacingOccurrences(of: "^[#@]", with: "", options: .regularExpression)
            .split(separator: "-", omittingEmptySubsequences: false)
        return parts.count < 2
            || !parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isLetter) && known(String($0)) }
    }

    /// An English word written lowercase or with only its first letter
    /// capitalised. Respelling it by case alone wrote "Branch" and "Review"
    /// mid-sentence, at -3.2 to -7.1.
    static func plainWord(_ term: String) -> Bool {
        known(term) && term.dropFirst().allSatisfy(\.isLowercase)
    }

    /// All words the same except one small word the recogniser swaps.
    static func oneWordMisheard(_ span: String, forms: [String]) -> Bool {
        let said = runs(of: span.lowercased())
        for form in forms {
            let want = runs(of: form.lowercased())
            guard said.count == want.count, said.count >= 2 else { continue }
            let diff = zip(said, want).filter { $0 != $1 }
            if diff.count == 1, let pair = diff.first, misheard.contains([pair.0, pair.1]) {
                return true
            }
        }
        return false
    }

    // MARK: - Words

    static func norm(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).unicodeScalars.filter {
            ("a"..."z").contains($0) || ("0"..."9").contains($0)
        }.map(Character.init))
    }

    private static func runs(of text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").inverted)
            .filter { !$0.isEmpty }
    }

    private static let wordOrNumber = try? NSRegularExpression(pattern: #"[A-Za-z]+|\d+"#)

    private static func words(in text: String) -> [String] {
        let whole = text as NSString
        return wordOrNumber?.matches(in: text, range: NSRange(location: 0, length: whole.length))
            .map { whole.substring(with: $0.range) } ?? []
    }

    /// `/usr/share/dict/words`, lowercased. It has no plurals.
    static let dictionary: Set<String> = {
        guard let all = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)
        else { return [] }
        return Set(all.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
    }()

    static func known(_ word: String) -> Bool {
        let w = word.lowercased()
        if !w.isEmpty, w.allSatisfy(\.isNumber) { return false }
        return dictionary.contains(w)
            || (w.hasSuffix("s") && dictionary.contains(String(w.dropLast())))
            || (w.hasSuffix("es") && dictionary.contains(String(w.dropLast(2))))
    }

    /// `difflib.SequenceMatcher(None, a, b).ratio()`, without the junk
    /// heuristic, which only starts at 200 characters.
    static func matchRatio(_ a: String, _ b: String) -> Double {
        let (x, y) = (Array(a.utf8), Array(b.utf8))
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        return 2 * Double(matched(x, 0, x.count, y, 0, y.count)) / Double(x.count + y.count)
    }

    /// The longest common block, earliest in `a` then in `b` on a tie, and
    /// the same again either side of it.
    private static func matched(
        _ a: [UInt8], _ alo: Int, _ ahi: Int, _ b: [UInt8], _ blo: Int, _ bhi: Int
    ) -> Int {
        guard alo < ahi, blo < bhi else { return 0 }
        var (besti, bestj, size) = (alo, blo, 0)
        var previous = [Int](repeating: 0, count: bhi - blo + 1)
        for i in alo..<ahi {
            var current = [Int](repeating: 0, count: bhi - blo + 1)
            for j in blo..<bhi where a[i] == b[j] {
                let k = previous[j - blo] + 1
                current[j - blo + 1] = k
                if k > size { (besti, bestj, size) = (i - k + 1, j - k + 1, k) }
            }
            previous = current
        }
        guard size > 0 else { return 0 }
        return size + matched(a, alo, besti, b, blo, bestj)
            + matched(a, besti + size, ahi, b, bestj + size, bhi)
    }

    // MARK: - Sound

    /// The word for `.` in a name, English for a language not listed, as
    /// `Phonemes.voice` does. A dot is also said as nothing: espeak reads
    /// `parrotflow.io` with "dot" in English and with nothing in French.
    static let dotWords = ["en": "dot", "fr": "point"]

    /// How an identifier is said: `context_of()` as "context of", a dot said
    /// as its word or not at all, digits as digits or as number words.
    static func spoken(_ term: String, language: String) -> [String] {
        var said = term.replacingOccurrences(of: #"\(\)$"#, with: "", options: .regularExpression)
        said = said.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        said = said.replacingOccurrences(
            of: #"([A-Za-z])(\d)|(\d)([A-Za-z])"#, with: "$1$3 $2$4", options: .regularExpression)
        said = said.replacingOccurrences(of: #"[_\-/]+"#, with: " ", options: .regularExpression)
        func squeezed(_ text: String) -> String {
            text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let dots = [dotWords[language] ?? "dot", ""].map {
            squeezed(said.replacingOccurrences(of: ".", with: " \($0) "))
        }
        return Set(dots + dots.map { Phonemes.digitsSaid($0, language: language) }).sorted()
    }

    static func spokenHeard(_ span: String) -> String {
        span.replacingOccurrences(of: #"[^\w']+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// IPA per phrase, in one espeak call. Empty when espeak is missing or
    /// answers a different number of lines, which zeroes every sound match.
    static func sounds(of phrases: [String], voice: String) -> [String: String] {
        var unique: [String] = []
        var seen = Set<String>()
        for phrase in phrases where !phrase.isEmpty && seen.insert(phrase).inserted {
            unique.append(phrase)
        }
        // espeak starts a new output line at `, : ; ! ?`, and one extra line
        // voids the whole answer. Each phrase keeps its key and is read
        // without them; digits and `#` stay, since espeak reads them in line.
        let read = unique.map {
            $0.replacingOccurrences(of: "[,:;!?]", with: " ", options: .regularExpression)
        }
        guard !unique.isEmpty, let binary = Phonemes.binary,
              let lines = Phonemes.run(binary, read, voice: voice) else { return [:] }
        return Dictionary(zip(unique, lines), uniquingKeysWith: { first, _ in first })
    }
}
