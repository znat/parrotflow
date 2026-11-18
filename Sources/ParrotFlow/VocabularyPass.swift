import Foundation

/// Every place in a sentence a vocabulary term may claim, and the free rules
/// that settle them.
///
/// The vocabulary pass matches spelling and sound. It cannot read the
/// sentence, so it writes names over ordinary words that happen to look or
/// sound like one. This file gathers those places — from a `replacements`
/// rule, from a near miss, from the sound path — and holds the rules that
/// decide the ones that can be decided for free.
///
/// ## There used to be a model here
///
/// Every place the free rules left open was put to a local model, one KEEP or
/// REVERT per substitution. It worked. **Measured on 74 substitutions from one
/// speaker's own dictation**, three replays, zero flips:
///
///     arm                                 all      name said   name not
///     one verdict per change              63/74    21/22       42/52
///     the lettered menu                   29/74    18/22       11/52
///     blind: every substitution stands    22/74    22/22       0/52
///     blind: every substitution goes      52/74    0/22        52/52
///
/// On `tests/judge-cases.yaml` it scored 46 of 50, where reverting every
/// substitution scores 33 of 50. It cost about 900 ms per dictation and an
/// Ollama running on the machine.
///
/// It is gone because the free gates now cover what it covered: the two word
/// lists (`settle`), the slot's part of speech (`SlotGate`), and the two tests
/// that read the sentence (`SentenceGate`). What none of them settles keeps
/// what arrived.
///
/// The numbers are kept because they are what any replacement has to beat.
/// PR #102 holds the 74 clips. The scripts that ran them are in git history
/// before the commit that removed them.
///
/// ## Why this is in the app
///
/// It was a Python transform reading `vocabulary.proposals` out of a JSON
/// variable. Four of the prototype's bugs lived in that hand-off (F5, F9): the
/// positions had to be re-derived from occurrence counts, the JSON escaped two
/// characters out of the ones that need it, and a config that installed the
/// script without rebuilding the app left the stage silently off. Nothing
/// crosses a process boundary now, so nothing can be re-derived wrongly.
enum VocabularyPass {

    /// How many places one sentence may offer, and how many readings each.
    /// Optional stage params, because they are the numbers a person tuning
    /// their own pipeline wants to move, and an environment variable is not
    /// something a config file can say.
    struct Caps: Equatable, Codable {
        /// Readings per place, the decoder's own included.
        ///
        /// Two, and two is the ceiling as well as the default: a place is one
        /// span with one alternative, so a third reading of it cannot be
        /// expressed. It was 3 while the answer was a letter on a menu. A
        /// place that offers `Praisy` and `Praisy's` over "praise" loses the
        /// second of them here, which is the price of the shape.
        ///
        /// A sound group is the one place that shape does not hold. Several
        /// terms share the word that was heard, and each of them is a reading
        /// of it, so a group place carries up to `SoundGroup.ceiling` members
        /// beside what was heard. This number does not bound those: it is
        /// about a span with an alternative, and a group place is a span with
        /// a list.
        var perSlot = 2
        /// Places in one sentence that may be about the same term.
        ///
        /// `perSlot` bounds one place. Nothing bounded a term across places,
        /// and a term reaches the list from five directions at once — a
        /// `replacements` rule that already rewrote the text, a `heard:`
        /// rendering matched fuzzily, the rescorer's own proposal, the wider
        /// spans built around it, and the CTC spotter hearing it somewhere
        /// else entirely. On `17-39-40` that is six slots for three terms
        /// about three names.
        ///
        /// So the list grows with the size of the vocabulary rather than with
        /// how noisily one term fires. Two, because a name said twice in one
        /// sentence is ordinary and a name said three times is rare enough
        /// that the third mention is more often the spotter than the speaker.
        /// See `slots(in:from:caps:)` for which two survive.
        var perTerm = 2

        /// `max_readings:` and `max_slots:`, kept only so they can be refused
        /// by name.
        ///
        /// `max_readings` capped a lettered menu. `max_slots` capped one model
        /// call — past that many open places the stage declined the sentence
        /// rather than send a list nobody could read. There is no menu and no
        /// model call, so both numbers would do nothing, and a number in a
        /// config file doing nothing is the failure this type's `problems`
        /// exists to prevent.
        var readings: Int?
        var slots: Int?

        enum CodingKeys: String, CodingKey, CaseIterable {
            case perSlot, perTerm, readings, slots
        }

        static let standard = Caps()

        /// Two readings a place, whatever was typed: the word that was heard,
        /// and the term.
        static let readingCeiling = 2

        /// What is wrong with these numbers, in the words `--check-config`
        /// uses. A cap of zero silences the stage on every transcript, which
        /// reads as the vocabulary being broken rather than as a number being
        /// wrong.
        ///
        /// **Refused, not clamped.** A number quietly rounded down is a
        /// configuration that says one thing and does another, and the person
        /// who typed it learns nothing. Both cases below were found by review:
        /// `max_per_slot: 3` built a third reading that `changes(in:from:)`
        /// then dropped without a word, and `max_readings:` was read and
        /// ignored.
        var problems: [String] {
            var found: [String] = []
            for (name, value) in [
                ("max_per_slot", perSlot), ("max_per_term", perTerm),
            ] where value < 1 {
                found.append("vocabulary: \(name) is \(value) — it has to be at least 1")
            }
            if perSlot > Self.readingCeiling {
                found.append("vocabulary: max_per_slot is \(perSlot), and a place is one"
                    + " span with one alternative — \(Self.readingCeiling) is the most it"
                    + " can offer. Anything past the second reading would be built and"
                    + " never shown. A place where several terms share the heard word is"
                    + " the exception, and it is not this number: see SoundGroup.ceiling")
            }
            if let readings {
                found.append("vocabulary: max_readings is \(readings) and nothing reads it."
                    + " It capped a lettered menu of whole sentences, and there has been no"
                    + " menu for some time. Delete the line")
            }
            if let slots {
                found.append("vocabulary: max_slots is \(slots) and nothing reads it."
                    + " It capped one model call, and this stage makes none — the word"
                    + " lists, the slot's part of speech and the two sentence tests decide,"
                    + " and every place they leave open keeps what arrived. Delete the line")
            }
            return found
        }
    }

    /// How well evidenced a reading is, best first.
    ///
    /// Only `perTerm` reads this, and only to decide which places survive when
    /// one term claims too many. It is a rank rather than a score because
    /// there is no number the five sources share: a rule has none at all, a
    /// wider span was never measured acoustically, and the spotter scores the
    /// term without scoring the word the decoder wrote.
    enum Standing: Int, Comparable {
        /// A `heard:` spelling, matched exactly, or an `expect:` spelling.
        /// Strongest: dropping a slot the exact pass already wrote leaves the
        /// speaker a substitution with no way to refuse it. The pass writes a
        /// case-only spelling, and every `heard:` spelling when the term judge
        /// cannot answer. Otherwise the place is only proposed — see
        /// `heardParts` and `expectedParts`.
        case rule = 0
        /// A `heard:` rendering one edit away from what the decoder wrote.
        /// Below a rule because nothing has acted on it yet, and above the
        /// acoustic sources because a spelling one edit from a rendering
        /// somebody wrote down is narrower evidence than a sound.
        case fuzzy = 1
        /// A rendering the words sound like. Beside `fuzzy` because it comes
        /// from the same place — a rendering somebody wrote down — and below
        /// it because a spelling one edit away is the narrower claim.
        case sound = 2
        /// A `replacements` rule that fired on a spelling nobody wrote down,
        /// which is the weakest claim of the three because nothing has acted
        /// on it and no sound agreed with it.
        case wide = 3

        static func < (a: Standing, b: Standing) -> Bool { a.rawValue < b.rawValue }
    }

    /// One place in the sentence still in question, and the readings of it.
    struct Slot {
        let range: Range<String.Index>
        /// The decoder's own reading first, always. Measured on
        /// `tests/judge-cases.yaml` with gemma4:e4b, the only change being
        /// which reading sits at A:
        ///
        ///     untouched first    approve 69%   decline 74%   overall 72%
        ///     substituted first  approve 94%   decline 52%   overall 64%
        ///
        /// The second row is a model agreeing with whatever it is shown first,
        /// which reads as confidence and is worth eight points of damage.
        var options: [String]
        /// The vocabulary terms this slot is about, carried into `Change`.
        ///
        /// Every term of every part that overlaps this span, as a sorted set.
        /// So the first of them is alphabetical and says nothing about which
        /// reading is on offer — see `owner`.
        let terms: [String]
        /// The term that produced `options[1]`, when one did.
        ///
        /// Several parts can overlap one span, and only one of them wins the
        /// reading. `terms.first` is then a different term, and anything that
        /// records what a person answered about this place would record it
        /// against the wrong name. Nil when the reading is the untouched span.
        ///
        /// Two parts that write the *same* reading share one entry, and the
        /// first by position takes it — which is no better an answer than
        /// alphabetical was. That needs two terms whose renderings over one
        /// span come out identical, and nothing in this speaker's vocabulary
        /// does it. What this fixes is the ordinary case: two different
        /// readings, one of them offered.
        let owner: String?
        /// The best-evidenced of the readings in it, for `Caps.perTerm`.
        let standing: Standing
        /// The terms of the sound group this place opens, when it opens one.
        ///
        /// Empty everywhere else, which is every place in a vocabulary where
        /// no two terms share a sound. A group place carries every member as a
        /// reading rather than one alternative, and only the portrait decides
        /// it — see `SoundGroup`.
        var group: [String] = []
    }

    /// One proposal reduced to what the question needs: a span, what stands
    /// there now, and the other reading of it.
    ///
    /// Two sources fill this. The acoustic pass hands over a span holding the
    /// *decoded* word with the term as the alternative; a `replacements` rule
    /// has already rewritten the text, so its span holds the term and the
    /// decoded word is what has to be offered back.
    struct Part {
        let range: Range<String.Index>
        /// What the decoder wrote here, whether or not it is what stands there.
        let decoded: String
        /// The other reading.
        let other: String
        /// The vocabulary term at stake.
        let term: String
        /// Where this reading came from, for `Caps.perTerm`.
        let standing: Standing
    }

    // MARK: - Gathering

    /// The same, for substitutions a `replacements` rule already made.
    ///
    /// A rule has no position to publish — it fired during the `replacements`
    /// stage, which rewrites text and reports pairs. So these are found by
    /// searching for the term, which is the least-resistance path this plan
    /// settled on rather than teaching `replacements` to publish ranges. A rule
    /// fires on an exact spelling and so proposes far less often than the
    /// acoustic pass, which is why the same shortcut was not survivable there.
    ///
    /// **A term the decoder already wrote is not a substitution.** Searching
    /// for the term finds every occurrence, including the ones no rule touched
    /// — and a slot built on one of those puts the *rule's source spelling*
    /// first, in the place the model agrees with most readily. So
    /// "deployed on Vercel and the Versailles castle" would be offered
    /// "deployed on Versailles" as the decoder's own reading, which it never
    /// was.
    ///
    /// `before` is the transcript `replacements` was handed, and it says which
    /// occurrence is which. A rule rewrites in place and reorders nothing, so
    /// the terms standing in the text now are, in order, the occurrences of the
    /// rule sources and of `term` in `before` — and only the first kind is a
    /// substitution to offer back. See `rewritten(_:_:in:became:)`.
    ///
    /// **The pairs are read per term, not one at a time.** Two rules can write
    /// the same term in one sentence: `Versal -> Vercel; Versailles -> Vercel`
    /// for "deployed on Vercel against the Versailles Castle". A pair counted on
    /// its own accounts for one of the two `Vercel`s standing, so it fails its
    /// count and takes its reading down with it, and nothing is asked.
    /// Counted together the two pairs account for both occurrences, and each one
    /// is offered its own spelling back.
    ///
    /// When the counts still do not line up, something else wrote the term as
    /// well — a pattern rule, or a rule whose target contains it — and nothing
    /// here can say which occurrence came from where. Then none of them are
    /// offered, and the log says so.
    ///
    /// A rule whose source is a pattern is skipped. `/(\w+) dot (\w+)/` names
    /// no spelling to offer back, and showing the model a pattern would ask
    /// it to judge a regular expression. It still wrote the term, so the
    /// count above is what stops the literal rules beside it from claiming its
    /// occurrence.
    static func ruleParts(_ changes: String, in text: String, before: String?) -> [Part] {
        // Grouped before anything is counted, because the count is per term and
        // not per pair. First-seen order is kept so the parts still come out in
        // the order the rules are reported in. The key is lowercased because
        // `spans` finds the term that way — two pairs naming it in different
        // case are one term here, as they are in the text.
        var order: [String] = []
        var sources: [String: [String]] = [:]
        var spelled: [String: String] = [:]
        for pair in changes.split(separator: ";") {
            let pairText = pair.split(separator: "@").first.map(String.init) ?? String(pair)
            guard let arrow = pairText.range(of: "->") else { continue }
            let heard = pairText[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
            let term = pairText[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !heard.isEmpty, !term.isEmpty, heard != term,
                  !heard.hasPrefix("/"), !term.contains("$")
            else { continue }
            let key = term.lowercased()
            if sources[key] == nil {
                order.append(key)
                spelled[key] = term
            }
            sources[key, default: []].append(heard)
        }

        var parts: [Part] = []
        for key in order {
            guard let term = spelled[key], let heard = sources[key] else { continue }
            let stands = Vocabulary.spans(of: term, in: text, ignoringCase: true)
            guard let before else {
                // No earlier text to compare against. `replacements` publishes
                // it whenever that stage ran, so this is now only a pipeline
                // with a `vocabulary:` stage and no `replacements` above it —
                // where a rule pair can still arrive from a scope seeded
                // elsewhere. It used to be every path with no audio, and that
                // cost the pass a reading under `vocabulary.acoustic: false`.
                // One occurrence is still decidable without it: the rule is in
                // `changes`, so it fired at least once, and a pre-existing term
                // would be a second occurrence. More than one and nothing here
                // can say which, so none are offered. Grouping does not help
                // here — with no earlier text there is nothing to line the
                // occurrences up against.
                if stands.count == 1 {
                    for source in heard {
                        parts.append(Part(
                            range: stands[0], decoded: source, other: source, term: term,
                            standing: .rule
                        ))
                    }
                } else if stands.count > 1 {
                    for source in heard {
                        Log.write("vocabulary pass: \"\(term)\" stands \(stands.count) time(s)"
                            + " and no acoustic pass ran, so which one \"\(source)\" became"
                            + " cannot be told; that reading is not offered")
                    }
                }
                continue
            }
            guard let mine = rewritten(heard, term, in: before, became: stands.count) else {
                Log.write("vocabulary pass: \"\(term)\" stands \(stands.count) time(s) and"
                    + " the transcript before the rules cannot account for that many;"
                    + " not offering \(heard.map { "\"\($0)\"" }.joined(separator: ", ")) back")
                continue
            }
            for (index, source) in mine.enumerated() {
                guard let source else { continue }
                parts.append(Part(
                    range: stands[index], decoded: source, other: source, term: term,
                    standing: .rule
                ))
            }
        }
        return parts
    }

    /// Each place a `heard:` spelling matches, as a proposal. Nothing is
    /// written. The same match the exact pass makes, and in the same rule
    /// order: the first rule to reach a span owns it.
    static func heardParts(
        in text: String, rules: [Config.Transcription.Rule], expand: (String) -> String?,
        claimed: [Part]
    ) -> [Part] {
        var found: [Part] = []
        var taken = claimed.map(\.range)
        for rule in rules where !rule.isRegex && !rule.isDeletion {
            guard let source = expand(rule.pattern),
                  let pattern = try? NSRegularExpression(pattern: source, options: [.caseInsensitive])
            else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text),
                      !taken.contains(where: { $0.overlaps(range) })
                else { continue }
                found.append(Part(
                    range: range, decoded: String(text[range]), other: rule.replacement,
                    term: rule.replacement, standing: .rule
                ))
                taken.append(range)
            }
        }
        return found
    }

    /// Each place an `expect:` spelling matches, as a proposal, like
    /// `heardParts`, the spelling of most words first. A match made only of
    /// small words of `language` is skipped, and so is one inside a listed
    /// term the text already spells: "Next" in "Next.js".
    static func expectedParts(
        in text: String, spellings: [ExpectedSpelling], language: String, claimed: [Part],
        terms: some Collection<String>
    ) -> [Part] {
        var found: [Part] = []
        var taken = claimed.map(\.range)
        let widest = spellings.sorted {
            ($0.words.count, $1.term, $1.spelling) > ($1.words.count, $0.term, $0.spelling)
        }
        let lowered = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        for spelling in widest where spelling.words.first.map(lowered.contains) ?? false {
            guard let pattern = spelling.pattern else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text),
                      !taken.contains(where: { $0.overlaps(range) }),
                      !ExpectedSpelling.onlySmallWords(
                          ExpectedSpelling.normalised(String(text[range]), plural: false), in: language),
                      !insideTerm(range, in: text, terms: terms)
                else { continue }
                found.append(Part(
                    range: range, decoded: String(text[range]), other: spelling.written(over: String(text[range])),
                    term: spelling.term, standing: .rule
                ))
                taken.append(range)
            }
        }
        return found
    }

    private static func insideTerm(
        _ range: Range<String.Index>, in text: String, terms: some Collection<String>
    ) -> Bool {
        let matched = text[range]
        return terms.contains { term in
            term.count > matched.count && term.range(of: matched, options: .caseInsensitive) != nil
                && Vocabulary.spans(of: term, in: text, ignoringCase: true).contains {
                    $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound
                }
        }
    }

    /// Which of the terms standing in the text now were written by a rule, and
    /// by which one.
    ///
    /// Each rule turns its own source into `term` and leaves every `term` where
    /// it was. Rules rewrite in place, so the order is preserved: the *i*-th
    /// term in the text now is the *i*-th of those occurrences in the text
    /// before. The ones that were a rule source are the substitutions; the rest
    /// were already right and must not be offered a reading the decoder never
    /// produced.
    ///
    /// **Every rule that wrote this term is counted at once.** One at a time,
    /// two rules writing one term each account for a single occurrence, both
    /// fail the count, and the sentence is not judged at all.
    ///
    /// Nil when the counts disagree, which means something other than these
    /// rules also wrote the term. Guessing there is how a correct word gets a
    /// wrong spelling offered as what the decoder wrote.
    ///
    /// Nil as well when two of the marks overlap. Only one rule can have fired
    /// on a given span, so a count that lines up across an overlap lined up by
    /// accident, and matching the marks to the occurrences by position past that
    /// point would hand a reading to a span it does not own.
    ///
    /// - Returns: one entry per term standing in the text now, in order — the
    ///   rule source that wrote it, or nil where the decoder wrote it itself.
    static func rewritten(
        _ heard: [String], _ term: String, in before: String, became stands: Int
    ) -> [String?]? {
        var marks: [(at: Range<String.Index>, rule: String?)] =
            Vocabulary.spans(of: term, in: before, ignoringCase: true).map { ($0, nil) }
        for source in heard {
            marks += Vocabulary.spans(of: source, in: before, ignoringCase: true)
                .map { ($0, source) }
        }
        marks.sort { $0.at.lowerBound < $1.at.lowerBound }
        guard marks.count == stands else { return nil }
        guard !marks.indices.dropFirst().contains(where: {
            marks[$0].at.lowerBound < marks[$0 - 1].at.upperBound
        }) else { return nil }
        return marks.map(\.rule)
    }

    // MARK: - Slots and readings

    /// The places one term may claim, cut to `limit`, best evidenced first.
    ///
    /// The order the survivors are chosen in is the point. A term arrives from
    /// five sources at once and they are not equally worth a line, so the
    /// cut is by `Standing` first and by position second — earliest wins a tie,
    /// because a reader meets the leftmost place first and because the spotter's
    /// spans, which are the ones this mostly cuts, arrive sorted by score and
    /// not by where they sit.
    ///
    /// Measured on `17-39-40`, six slots for three terms: `Vercel` claims the
    /// two places a rule rewrote plus "universal", and "universal" is the one
    /// that goes. What survives is returned in the order it arrived in, so the
    /// list still reads left to right.
    ///
    /// A slot naming several terms is charged to all of them and kept while
    /// **any** of them has room. Refusing it because one term is full would drop
    /// a place that is still a live question about another.
    ///
    /// Applied to finished slots, not to the groups they are built from. A group
    /// whose readings all collapse to the decoder's own is not a question and is
    /// dropped anyway — letting it spend a term's budget on the way out would
    /// cost a real place for nothing.
    /// A learned spelling is never dropped, as it never was while its exact
    /// write stood: it is charged, and only the places after it are cut.
    ///
    /// `spent` are places already kept, charged before any of `slots`.
    private static func capped(
        _ slots: [Slot], in text: String, to limit: Int, spent: [Slot] = []
    ) -> [Slot] {
        guard limit >= 1, !slots.isEmpty else { return slots }
        let ranked = slots.indices.sorted { left, right in
            if slots[left].standing != slots[right].standing {
                return slots[left].standing < slots[right].standing
            }
            return slots[left].range.lowerBound < slots[right].range.lowerBound
        }
        var used: [String: Int] = [:]
        for slot in spent { for term in slot.terms { used[term, default: 0] += 1 } }
        var keep = Set<Int>()
        for index in ranked {
            let slot = slots[index]
            guard slot.standing == .rule || slot.terms.contains(where: { used[$0, default: 0] < limit }) else {
                Log.write("vocabulary pass: \"\(text[slot.range])\" is a"
                    + " \(slot.terms.joined(separator: "/")) reading past max_per_term"
                    + " \(limit); not offered")
                continue
            }
            for term in slot.terms { used[term, default: 0] += 1 }
            keep.insert(index)
        }
        return slots.indices.filter(keep.contains).map { slots[$0] }
    }

    /// Every position still in question, left to right, as one slot each.
    ///
    /// Overlapping spans used to be dropped, earliest wins. That was right when
    /// they were competing substitutions and wrong now they are readings of the
    /// same words: `Praisy` decoded as "praise he" arrives as both "praise" and
    /// "praise he", and dropping one leaves a question where every answer strands a
    /// word. So they are grouped, and the slot covers the widest of them.
    ///
    /// A slot with one reading is not a question, so it is left out.
    ///
    /// `caps.perTerm` is applied to the slots rather than to the parts. Two
    /// readings of one span — `Praisy` and `Praisy's` over "praise" — are one
    /// place, not two, and counting them separately would spend the budget on
    /// the case this stage exists for.
    static func slots(in text: String, from parts: [Part], caps: Caps) -> [Slot] {
        let sorted = parts.sorted { left, right in
            left.range.lowerBound == right.range.lowerBound
                ? left.range.upperBound < right.range.upperBound
                : left.range.lowerBound < right.range.lowerBound
        }
        var groups: [(range: Range<String.Index>, parts: [Part])] = []
        for part in sorted {
            if let last = groups.last, part.range.lowerBound < last.range.upperBound {
                groups[groups.count - 1].range =
                    last.range.lowerBound..<max(last.range.upperBound, part.range.upperBound)
                groups[groups.count - 1].parts.append(part)
            } else {
                groups.append((part.range, [part]))
            }
        }

        var built: [Slot] = []
        for group in groups {
            let span = group.range
            /// The group's words with one part rewritten.
            func written(_ part: Part, _ word: String) -> String {
                String(text[span.lowerBound..<part.range.lowerBound]) + word
                    + String(text[part.range.upperBound..<span.upperBound])
            }

            // The decoder's own reading goes first, and for a rule that is not
            // the text — the rule already rewrote it.
            var options = [String(text[span])]
            for part in group.parts where String(text[part.range]) != part.decoded {
                options = [written(part, part.decoded)]
                break
            }

            var widths: [String: Int] = [:]
            // And whose reading each one is. First part wins, the same as
            // `widths`, so the two tables always describe the same part.
            var owners: [String: String] = [:]
            for part in group.parts {
                let reading = written(part, part.other)
                guard widths[reading] == nil else { continue }
                widths[reading] = text.distance(
                    from: part.range.lowerBound, to: part.range.upperBound
                )
                owners[reading] = part.term
            }
            var rest: [String] = []
            for part in group.parts.sorted(by: { left, right in
                text.distance(from: left.range.lowerBound, to: left.range.upperBound)
                    < text.distance(from: right.range.lowerBound, to: right.range.upperBound)
            }) {
                let reading = written(part, part.other)
                if !options.contains(reading), !rest.contains(reading) { rest.append(reading) }
            }
            let plain = String(text[span])
            if !options.contains(plain), !rest.contains(plain) { rest.append(plain) }

            // Widest first, possessive as the tiebreak. The other way round
            // cost three cases: a wide span and its possessive are the same
            // width, and ranking possessives last dropped `Praisy's` over
            // "praise his" in favour of `Praisy` over "his" — which leaves the
            // stranded word the wide span exists to absorb.
            //
            // Sorted by index as the final key so equal ranks keep the order
            // they were built in, which Swift's sort does not promise.
            let possessive = { (reading: String) in
                reading.hasSuffix("'s") || reading.contains("'s ")
            }
            let ranked = rest.enumerated().sorted { left, right in
                let a = (widths[left.element] ?? 0, possessive(left.element), left.offset)
                let b = (widths[right.element] ?? 0, possessive(right.element), right.offset)
                if a.0 != b.0 { return a.0 > b.0 }
                if a.1 != b.1 { return !a.1 }
                return a.2 < b.2
            }.map(\.element)

            let kept = [options[0]] + ranked.prefix(max(0, caps.perSlot - 1))
            guard kept.count > 1 else { continue }
            built.append(Slot(
                range: span, options: kept,
                terms: Array(Set(group.parts.map(\.term))).sorted(),
                owner: kept.count > 1 ? owners[kept[1]] : nil,
                standing: group.parts.map(\.standing).min() ?? .wide
            ))
        }
        return capped(built, in: text, to: caps.perTerm)
    }

    /// Every place a heard word opens a sound group, as one slot each.
    ///
    /// A group place is not built from parts. A part carries one alternative,
    /// and here the alternatives are the other members — several readings of
    /// one span, all of them equally proposed. The heard spelling comes first,
    /// as it does everywhere else, and the members follow in their own order,
    /// capped at `SoundGroup.ceiling`.
    ///
    /// The word itself is a member's spelling as often as not: "Mick" opens
    /// the group Mick and Mik belong to, and Mick is then what is already
    /// written. It is offered once, as the heard reading.
    ///
    /// Nothing is written here. A group place always reaches the portrait —
    /// the word lists cannot separate two names that are both names.
    static func groupSlots(in text: String, groups: [SoundGroup.Group]) -> [Slot] {
        var found: [(at: Range<String.Index>, group: SoundGroup.Group, order: Int)] = []
        for group in groups where group.isGroup {
            for opening in group.openings.sorted() {
                for at in TermPortrait.places(of: opening, in: text) {
                    found.append((at, group, found.count))
                }
            }
        }
        // Left to right, and the widest opening first where two start at the
        // same word. Taken in the order the openings sort in, `Mik` claimed
        // the span inside `Mik Jagger` and the wider reading was dropped.
        found.sort { left, right in
            if left.at.lowerBound != right.at.lowerBound {
                return left.at.lowerBound < right.at.lowerBound
            }
            let a = text.distance(from: left.at.lowerBound, to: left.at.upperBound)
            let b = text.distance(from: right.at.lowerBound, to: right.at.upperBound)
            return a != b ? a > b : left.order < right.order
        }
        var built: [Slot] = []
        var taken: [Range<String.Index>] = []
        for (at, group, _) in found {
            guard !taken.contains(where: { $0.overlaps(at) }) else { continue }
            let options = SoundGroup.offered(String(text[at]), of: group.members)
            guard options.count > 1 else { continue }
            taken.append(at)
            built.append(Slot(
                range: at, options: options, terms: group.members,
                owner: options.dropFirst().first, standing: .sound, group: group.members
            ))
        }
        return built
    }

    /// Every place where the heard word is already one listed term and the
    /// sound matcher reaches another from it at `floor`: "Grok" with `Groq`
    /// listed. `phonemeParts` skips a word that is its own term, so without
    /// this the other term is never asked about.
    ///
    /// Shaped like a `groupSlots` place, the heard term among the members and
    /// the closest-sounding others up to `SoundGroup.ceiling`. A span
    /// overlapping `claimed` is left alone, and so is a term inside a wider
    /// one. `perTerm` is `Caps.perTerm`, shared with the `spent` places.
    static func rivalSlots(
        in text: String, sounds: [(term: String, form: String, phonemes: String?)],
        ears: Ears, voice: String, language: String, floor: Float,
        claimed: [Range<String.Index>], perTerm: Int, spent: [Slot]
    ) async -> [Slot] {
        var found: [(at: Range<String.Index>, term: String)] = []
        for term in Set(sounds.map(\.term)) {
            found += TermPortrait.places(of: term, in: text).map { ($0, term) }
        }
        found.sort { left, right in
            if left.at.lowerBound != right.at.lowerBound { return left.at.lowerBound < right.at.lowerBound }
            if left.at.upperBound != right.at.upperBound { return left.at.upperBound > right.at.upperBound }
            return left.term < right.term
        }
        var taken = claimed
        var held: [(at: Range<String.Index>, term: String)] = []
        for place in found where !taken.contains(where: { $0.overlaps(place.at) }) {
            taken.append(place.at)
            held.append(place)
        }
        let reached = await alike(held.map { String(text[$0.at]) }, sounds: sounds, ears: ears,
                                  voice: voice, language: language, floor: floor)
        let built = zip(held, reached).compactMap { place, scores -> Slot? in
            let rivals = scores.filter { $0.key != place.term }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(SoundGroup.ceiling - 1).map(\.key)
            guard !rivals.isEmpty else { return nil }
            let members = ([place.term] + rivals).sorted()
            let heard = String(text[place.at])
            let options = SoundGroup.offered(heard, of: members)
            Log.write("vocabulary sound: \"\(heard)\" is \(place.term) and sounds like "
                + rivals.joined(separator: "/") + "; a place between them")
            return Slot(range: place.at, options: options, terms: members,
                        owner: options.dropFirst().first, standing: .sound, group: members)
        }
        return capped(built, in: text, to: perTerm, spent: spent)
    }

    // MARK: - Fuzzy renderings

    /// How far from a `heard:` rendering a word may sit and still match it.
    ///
    /// One edit, and never onto a word the spell checker recognises. Both
    /// halves are measured, over 58,265 tokens of this speaker's own dictation
    /// — every word and every two-word window in 2,000-odd clips — against the
    /// 37 renderings in their vocabulary:
    ///
    ///     edits  rendering  spell-check  words newly  fires   fires on an
    ///            length     gate         matched              ordinary word
    ///     1      any        no           43           200     139
    ///     1      any        yes          27           61      0
    ///     1      6+         yes          13           23      0
    ///     2      any        yes          88           209     0
    ///
    /// **The gate is what makes one edit safe, and a length floor is not.**
    /// `Praises` is a rendering of `Praisy` and is one edit from the ordinary
    /// word "praise", which this speaker says 111 times in the archive. No
    /// floor separates those — the rendering is seven characters and the word
    /// is six. Without the gate, 139 of the 200 fires land on a word somebody
    /// meant. With it, none of them do.
    ///
    /// **Two edits is dead.** With the gate it is still 209 fires against 61,
    /// and every extra one is a longer reach for the same evidence. Without
    /// the gate it writes `Claude` over "but" 123 times.
    ///
    /// **A length floor buys nothing on top of the gate and costs real
    /// matches.** At six characters the gate is already at zero and the fires
    /// drop from 61 to 23: `RXV` can no longer reach "RX" or "Rx V", which are
    /// 22 of them and every one a real garbling of `Arexvy`.
    ///
    /// **What it still costs.** Five of the 61 are "praised", which the word
    /// list this was measured against does not hold because it is inflected.
    /// `NSSpellChecker` is a better dictionary than that file, so the shipped
    /// gate should catch it; the measured number is the pessimistic one.
    ///
    /// Nothing here writes a word on its own. A match becomes one more place
    /// for the gates to settle, and a place none of them settles keeps the
    /// word that was heard — so being this loose costs a gate call, not a
    /// sentence.
    static let fuzzyEdits = 1

    /// Whether the two spellings differ only in apostrophes.
    ///
    /// The other half of `fuzzy`, and the half that motivated it. `Praisy`'s
    /// list holds `Praises`, the decoder wrote `Praise's`, `\bPraises\b` does
    /// not match an apostrophe, and the name was lost — measured, on live
    /// dictation, as the whole cost of `acoustic: false`.
    ///
    /// **Not an edit-distance match, and not gated on the dictionary.** The
    /// word *is* the rendering; it is written with a mark that is not a
    /// letter. The gate would refuse it, because `Praise's` is a real
    /// possessive of a real word — which is exactly why no dictionary can
    /// settle this one and the sentence has to.
    ///
    /// Measured over the same 58,265 tokens: **one** word matches this way,
    /// six times, and it is `Praise's`. There is no false-fire budget being
    /// spent here.
    static func apostrophesApart(_ a: String, _ b: String) -> Bool {
        let strip = { (text: String) in
            text.lowercased().filter { $0 != "'" && $0 != "\u{2019}" }
        }
        return a.lowercased() != b.lowercased() && strip(a) == strip(b)
    }

    /// Words a `heard:` rendering matches without an exact rule reaching them.
    ///
    /// Two ways in, and they are not the same mechanism. A word spelled like a
    /// rendering but for its apostrophes is that rendering — see
    /// `apostrophesApart`. Anything else has to be one edit away *and* be a
    /// word no dictionary knows, which is what keeps this off the ordinary
    /// words it would otherwise land on — see `fuzzyEdits`.
    ///
    /// Only the spans no rule reached. An exact rule has already fired on the
    /// spellings it knows, and a span another part already claims is not put
    /// on the list twice.
    ///
    /// Nothing is written here. Each match becomes one more change for the
    /// model to vote on.
    ///
    /// - Parameter rules: the vocabulary's rules — `Config.vocabularyRules`.
    ///   Not `transcription.rules`: those are a table somebody wrote for
    ///   themselves, and widening them by an edit is a different decision from
    ///   widening a rendering the app learnt. A pattern rule names no spelling
    ///   to be near, and a deletion names no term, so both are skipped here
    ///   whatever is passed.
    static func fuzzyParts(
        in text: String, rules: [Config.Transcription.Rule], claimed: [Part]
    ) -> [Part] {
        let renderings = rules.filter { !$0.isRegex && !$0.isDeletion && !$0.source.isEmpty }
        guard !renderings.isEmpty else { return [] }
        let widest = max(1, renderings.map { $0.source.split(separator: " ").count }.max() ?? 1)

        var found: [Part] = []
        var taken = claimed.map(\.range)
        let words = Replacements.wordRanges(in: text)
        for start in words.indices {
            // Widest window first. `red rock` should claim its span before a
            // one-word rendering inside it does, and the check below is what
            // stops the narrower one being offered afterwards.
            for count in stride(from: widest, through: 1, by: -1)
            where start + count <= words.count {
                let span = words[start].lowerBound..<words[start + count - 1].upperBound
                let word = String(text[span])
                // A span another part owns is already a question. Overlapping
                // rather than equal: a two-word window covering a claimed word
                // would put the same place on the list a second time.
                if taken.contains(where: {
                    $0.lowerBound < span.upperBound && span.lowerBound < $0.upperBound
                }) { continue }
                // Asked once per span and only when something is close enough
                // to need it. The spell service times out, and a timeout is
                // indistinguishable from a known word
                // (`Replacements.isRealWord`) — which falls the safe way here
                // as it does there: the span is left alone and a name is not
                // corrected, rather than an ordinary word being written over.
                var ordinary: Bool?
                for rule in renderings
                where rule.source.split(separator: " ").count == count {
                    // An exact match is the rule's own job, and a word that is
                    // already the term is not a substitution.
                    if word.compare(rule.source, options: .caseInsensitive) == .orderedSame
                        || word.compare(rule.replacement, options: .caseInsensitive)
                            == .orderedSame {
                        continue
                    }
                    if !apostrophesApart(word, rule.source) {
                        guard within(fuzzyEdits, word, rule.source) else { continue }
                        if ordinary == nil {
                            ordinary = word.split(separator: " ").allSatisfy {
                                Replacements.isRealWord(String($0))
                            }
                        }
                        guard ordinary == false else { continue }
                    }
                    found.append(Part(
                        range: span, decoded: word,
                        other: Vocabulary.inflected(rule.replacement, like: word),
                        term: rule.replacement, standing: .fuzzy
                    ))
                    taken.append(span)
                    break
                }
            }
        }
        return found
    }

    /// Windows of the transcript that *sound* like a term, whatever they are
    /// spelled like.
    ///
    /// The one thing letters cannot do. `geler` is 0.60 from `Gelar` by
    /// spelling and identical to it by sound; so are `Ghost E`/`Ghostty`,
    /// `Jemma`/`Gemma`, `eye brands`/`Ibrance`, `Prazi`/`Praisy`. Every one of
    /// those is a name this speaker lost, and no edit distance reaches them.
    ///
    /// **The floor is 0.85 and it was measured, not chosen.** Over 20891 real
    /// dictations, scoring every 1- and 2-word window against every term and
    /// every rendering:
    ///
    ///     floor   fires   per clip   distinct windows
    ///     0.70    11659     0.56
    ///     0.75     8262     0.40
    ///     0.80      826     0.04
    ///     0.85      147     0.007            41
    ///
    /// The cliff between 0.80 and 0.85 is two-word windows of ordinary words —
    /// `and me` and `and see` reach `Andrey` at 0.80, 312 times between them.
    /// Above it, 41 windows in the whole archive and 33 of them are a name
    /// this speaker actually lost. Below it the list is 6011 copies of
    /// `praise`, which sounds like `Praisy` because it is a homophone; that
    /// one is not a floor's to settle and never was.
    ///
    /// **No dictionary gate, unlike `fuzzyParts`.** That gate refuses any
    /// window a spell checker knows, which is right where a match may be
    /// written in and wrong here: the words this fires on are `pressed`,
    /// `phrases`, `geler`, `pretty` — ordinary words, every one, and the
    /// ordinary ones are the whole point. Nothing is written. Each match is
    /// one more place for the gates to settle, and a place none of them
    /// settles keeps the word that was heard; the floor is what pays for the
    /// gate calls.
    ///
    /// Both sides are read in the language that was dictated, and `voice` and
    /// `language` are the caller's answer for that one dictation.
    ///
    /// - Parameter sounds: `Config.vocabularySounds(in:)` — every term, and
    ///   the renderings belonging to this language, with the IPA the file
    ///   writes down for each. A rendering with no `phonemes:` is sounded out
    ///   from its spelling, which is right whenever the spelling is a word:
    ///   espeak reads `Preci` as /pɹɛsaɪ/ and that entry needs its sound
    ///   written down or it reaches nothing.
    /// Whether two sounds could clear `floor`, cheapest test first.
    ///
    /// The length ratio caps the score on its own, so a pair that cannot reach
    /// the floor even aligned perfectly is refused before the distance is
    /// computed. The scoring loop below does the same two steps in the same
    /// order, and so does the band that decides who the model is asked about.
    static func reachable(_ heard: String, _ form: String, over floor: Float) -> Bool {
        guard !heard.isEmpty, !form.isEmpty else { return false }
        let ratio = Float(min(heard.count, form.count)) / Float(max(heard.count, form.count))
        guard sqrt(ratio) >= floor else { return false }
        return Phonemes.similarity(heard, form) >= floor
    }

    /// What each ear read in one `phonemeParts` call, by word.
    struct Ears {
        var espeak: [String: String] = [:]
        var model: [String: String] = [:]
    }

    /// The terms each span sounds like at `floor`, with the best score any ear
    /// gave each, by the two ears and the written pronunciations
    /// `phonemeParts` compares. `ears` is what `phonemeParts` already read;
    /// only the words it lacks are asked.
    static func alike(
        _ spans: [String], sounds: [(term: String, form: String, phonemes: String?)],
        ears: Ears, voice: String, language: String, floor: Float
    ) async -> [[String: Float]] {
        guard !spans.isEmpty, !sounds.isEmpty else { return spans.map { _ in [:] } }
        let words = spans + sounds.map(\.form)
        var espeak = ears.espeak, model = ears.model
        let unread = words.filter { espeak[$0] == nil }
        if !unread.isEmpty {
            espeak.merge(Phonemes.of(unread, voice: voice)) { known, _ in known }
        }
        let unheard = words.filter { model[$0] == nil }
        if !unheard.isEmpty, let neural = NeuralPhonemes.language(language) {
            model.merge(await NeuralPhonemes.of(unheard, language: neural)) { known, _ in known }
        }
        return spans.map { span in
            var terms: [String: Float] = [:]
            for ear in [espeak, model] {
                guard let heard = ear[span], !heard.isEmpty else { continue }
                for entry in sounds {
                    for form in [ear[entry.form], entry.phonemes].compactMap({ $0 })
                    where reachable(heard, form, over: floor) {
                        terms[entry.term] = max(terms[entry.term] ?? 0, Phonemes.similarity(heard, form))
                    }
                }
            }
            return terms
        }
    }

    static func phonemeParts(
        in text: String,
        sounds: [(term: String, form: String, phonemes: String?)],
        voice: String, language: String, floor: Float, claimed: [Part]
    ) async -> (parts: [Part], ears: Ears) {
        guard !sounds.isEmpty else { return ([], Ears()) }
        let neural = NeuralPhonemes.language(language)
        guard Phonemes.binary != nil || neural != nil else { return ([], Ears()) }
        // Two words at least, whatever the vocabulary is spelled like. A sound
        // has no spaces in it — `parrot flow` and `ParrotFlow` are both
        // /pæɹətfloʊ/, and so are `cloud card` and `Cloudcard` — so a window
        // has to be able to be wider than any single term is written.
        let widest = max(2, sounds.map { $0.form.split(separator: " ").count }.max() ?? 1)

        // Every span worth asking about, gathered before espeak is called
        // once. Starting the process costs more than running it, so the
        // dictation asks in one go or the stage is not worth having.
        let words = Replacements.wordRanges(in: text)
        var taken = claimed.map(\.range)
        var windows: [(span: Range<String.Index>, text: String, width: Int, start: Int)] = []
        for start in words.indices {
            for count in stride(from: widest, through: 1, by: -1)
            where start + count <= words.count {
                let span = words[start].lowerBound..<words[start + count - 1].upperBound
                windows.append((span, String(text[span]), count, start))
            }
        }
        // What the terms are already spelled as. A window that *is* the term,
        // or is a rendering an exact rule has already fired on, is not a
        // question.
        let spelled = Set(sounds.flatMap { [$0.term.lowercased(), $0.form.lowercased()] })

        // Two ears, asked the same question, and never mixed. espeak's
        // inventory is not the model's — `ɫ` against `l`, `ɝ` against `ɚ` —
        // so a window's reading may only be compared with a form's reading
        // from the same ear. The best of the two scores wins; the average of
        // two incomparable numbers would not mean anything.
        let formList = sounds.map(\.form)
        let rules = Phonemes.of(windows.map(\.text) + formList, voice: voice)
        // A pronunciation somebody wrote down is compared with whatever each
        // ear heard. It is one person's IPA, not either inventory, and taking
        // the better of the two comparisons is the same rule as everywhere
        // else here.
        var written: [String: String] = [:]
        for entry in sounds where entry.phonemes != nil {
            written[entry.form] = entry.phonemes
        }

        // **The model is asked about the windows espeak already put near a
        // term, and not the rest.** It is the expensive ear by three orders of
        // magnitude: espeak reads every window of a dictation in one process
        // call, and the model costs one CoreML decode each — 15 ms, about 130
        // windows on a 65-word dictation, two seconds, on a stage that finds
        // something in 5% of them.
        //
        // The band is what the second ear can still be right about. Replayed
        // over this speaker's 8,444 live English dictations, 24 windows reach
        // a term by model and not by espeak — `Gosti`/Ghostty, four spellings
        // of `Darzalex`, `Pirateflow`, `Vibrevent`/Rybrevant. espeak scores 23
        // of those 24 at 0.40 or better; it is only ever wrong about them by a
        // margin, never blind to them. So at 0.40 the model is asked about
        // 14.3% of windows and keeps 23 of its 24 catches. The one below is
        // `Praethi`/Praisy at 0.33.
        //
        // **A band needs a first ear, and silence from espeak is not one.** No
        // reading for a window is not espeak saying the window is far from
        // every term — it is espeak saying nothing, and the whole call comes
        // back empty when the process failed or answered the wrong number of
        // lines (see `Phonemes.run`). Read as a refusal, an espeak that starts
        // and then fails would switch the stage off on a machine that has a
        // working model. So a window espeak did not read is asked about, and
        // with nothing to compare against at all there is no band.
        let formSounds = sounds
            .flatMap { [rules[$0.form], written[$0.form]] }
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        let near: [String]
        if Phonemes.binary == nil || formSounds.isEmpty {
            near = windows.map(\.text)
        } else {
            near = windows.map(\.text).filter { window in
                guard let heard = rules[window], !heard.isEmpty else { return true }
                return formSounds.contains {
                    reachable(heard, $0, over: Phonemes.secondEarBand)
                }
            }
        }
        let model = neural == nil
            ? [:] : await NeuralPhonemes.of(near + formList, language: neural!)
        // Widest first, so `parrot flow` claims its span before `flow` can.
        // The overlap check below is what stops the narrower one afterwards.
        var found: [Part] = []
        for window in windows.sorted(by: { $0.width > $1.width || ($0.width == $1.width && $0.span.lowerBound < $1.span.lowerBound) }) {
            guard !spelled.contains(window.text.lowercased()) else { continue }
            let ears = [("espeak", rules[window.text]), ("model", model[window.text])]
                .compactMap { name, ipa in ipa.map { (name, $0) } }
                .filter { !$0.1.isEmpty }
            guard !ears.isEmpty else { continue }
            if taken.contains(where: {
                $0.lowerBound < window.span.upperBound && window.span.lowerBound < $0.upperBound
            }) { continue }

            // Every form, whatever its width. `fuzzyParts` compares a window
            // only with renderings of the same word count, because it compares
            // spellings and a space is a letter's worth of difference. Here it
            // is not: the space is where the decoder guessed a word boundary,
            // and guessing it wrong is the mistake being caught.
            // The best each ear can do, kept apart. The winner is the better
            // of the two, and both numbers are logged: they are what says
            // whether the second ear is still earning its place.
            var perEar: [String: (score: Float, term: String)] = [:]
            var best: (score: Float, term: String, ear: String, heard: String, form: String)?
            for entry in sounds {
                for (ear, heard) in ears {
                    // The form as this ear reads it, and the one a person
                    // wrote down if they did.
                    let forms = [ear == "espeak" ? rules[entry.form] : model[entry.form],
                                 written[entry.form]].compactMap { $0 }.filter { !$0.isEmpty }
                    for form in forms {
                        // The length ratio caps the score on its own, so a
                        // pair that cannot reach the floor even aligned
                        // perfectly is skipped before the distance is
                        // computed.
                        let ratio = Float(min(heard.count, form.count))
                            / Float(max(heard.count, form.count))
                        guard sqrt(ratio) >= floor else { continue }
                        let score = Phonemes.similarity(heard, form)
                        if score > (perEar[ear]?.score ?? 0) {
                            perEar[ear] = (score, entry.term)
                        }
                        guard score >= floor, score > (best?.score ?? 0) else { continue }
                        best = (score, entry.term, ear, heard, form)
                    }
                }
            }
            guard let best else { continue }
            let held = Vocabulary.spans(of: best.term, in: text, from: window.span.lowerBound)
                .filter { $0.upperBound <= window.span.upperBound }
            guard held.isEmpty else {
                taken += held
                Log.write("vocabulary sound: \"\(window.text)\" already holds \(best.term); not offered")
                continue
            }
            // An edge word none of whose sounds match the term's is not part of
            // the place: "on" in "on upstash". Writing over it would delete it.
            var first = window.start, last = window.start + window.width - 1
            var heard = best.heard
            narrowing: while first < last {
                for (from, to) in [(first + 1, last), (first, last - 1)] {
                    let inner = String(text[words[from].lowerBound..<words[to].upperBound])
                    guard let narrow = (best.ear == "espeak" ? rules : model)[inner], !narrow.isEmpty,
                          Phonemes.distance(narrow, best.form) <= Phonemes.distance(heard, best.form)
                    else { continue }
                    (first, last, heard) = (from, to, narrow)
                    continue narrowing
                }
                break
            }
            let span = words[first].lowerBound..<words[last].upperBound
            let said = String(text[span])
            let score = Phonemes.similarity(heard, best.form)
            guard score >= floor else {
                Log.write(String(format: "vocabulary sound: \"%@\" -> %@ is %.2f as \"%@\"; not offered",
                                 window.text, best.term, score, said))
                continue
            }
            found.append(Part(
                range: span, decoded: said,
                other: Vocabulary.inflected(best.term, like: said),
                term: best.term, standing: .sound
            ))
            taken.append(span)
            // What each ear said, always, not only under a switch. The two
            // are kept because they find different names, and which one
            // earned a proposal is the only way to keep measuring that.
            let heardBy = ears.map { ear, ipa -> String in
                guard let mine = perEar[ear] else { return "\(ear) /\(ipa)/ —" }
                return String(format: "%@ /%@/ %.2f %@", ear, ipa, mine.score, mine.term)
            }.joined(separator: "  ")
            let trimmed = said == window.text ? "" : " (trimmed from \"\(window.text)\")"
            Log.write("vocabulary sound: \"\(said)\" -> \(best.term)"
                + String(format: " %.2f by %@", score, best.ear) + trimmed + " — " + heardBy)
        }
        return (found.sorted { $0.range.lowerBound < $1.range.lowerBound }, Ears(espeak: rules, model: model))
    }

    /// Whether two strings are `cap` edits apart or fewer, case ignored.
    ///
    /// Plain Levenshtein, given up as soon as it passes the cap — which is
    /// what the table above was measured with. `VoiceCommand.similarity` is
    /// the app's other distance and is not this one: it discounts confusable
    /// letters and returns a ratio, so a threshold on it does not mean "one
    /// edit" at any length.
    static func within(_ cap: Int, _ a: String, _ b: String) -> Bool {
        let left = Array(a.lowercased()), right = Array(b.lowercased())
        guard abs(left.count - right.count) <= cap else { return false }
        var previous = Array(0...right.count)
        for (index, character) in left.enumerated() {
            var row = [index + 1]
            for (column, other) in right.enumerated() {
                row.append(min(previous[column + 1] + 1, row[column] + 1,
                               previous[column] + (character == other ? 0 : 1)))
            }
            guard let best = row.min(), best <= cap else { return false }
            previous = row
        }
        return previous[right.count] <= cap
    }

    // MARK: - Changes and verdicts

    /// One place the pass changed: what the decoder wrote, and what stands
    /// there instead.
    struct Change {
        let range: Range<String.Index>
        /// What the decoder wrote over this span.
        let was: String
        /// The reading the pass wants there — the term, inflected as the span
        /// needs it.
        let now: String
        /// The vocabulary terms this place is about, for anything reporting
        /// what the stage decided. A sorted set, so its first entry is
        /// alphabetical — `owner` is the one that offered `now`.
        let terms: [String]
        /// The term that offered `now`, when one did. See `Slot.owner`.
        ///
        /// `SentenceGate` still reads `terms.first` for the portrait it asks,
        /// which has the same fault. Left alone here: which portrait that gate
        /// reads is a measured decision, and moving it belongs in a change
        /// that re-runs the bench.
        let owner: String?
        /// Where the reading came from, carried through from the slot. Read by
        /// `settle`, which gates one source and not the others.
        let standing: Standing
        /// The members of the sound group this place is between, or empty.
        ///
        /// Written by `groupSlots` and rewritten by `SentenceGate`, which
        /// leaves the members still standing here when it cannot pick one —
        /// that list is what the pill offers.
        var group: [String] = []

        /// The same place, with this member as the reading to write.
        func writing(_ member: String) -> Change {
            Change(range: range, was: was, now: member, terms: terms, owner: member,
                   standing: standing, group: group)
        }

        /// The same place, cut to the members still standing, best first.
        func offering(_ members: [String]) -> Change {
            Change(range: range, was: was, now: members.first ?? now, terms: terms,
                   owner: members.first ?? owner, standing: standing, group: members)
        }
    }

    /// The substitutions to settle, left to right.
    ///
    /// A slot offers the decoder's own reading first and the term's second, so
    /// a change is just those two. A slot with no second reading is not a
    /// question and does not appear.
    ///
    /// **A place the pass only proposed is a change too.** The sound pass
    /// hands over spans it has not written, and the text still holds the
    /// decoder's word there. The question is the same one either way — does
    /// this name belong here.
    ///
    /// Left to right and never overlapping, checked here rather than assumed.
    /// `settling` walks the list with one cursor, so a range
    /// that starts before the previous one ended would slice the string
    /// backwards and **trap** — losing the whole dictation, not one name.
    /// `slots` merges overlaps already; this is what keeps that a local
    /// property of `slots` instead of a rule every future caller has to know.
    static func changes(in text: String, from slots: [Slot]) -> [Change] {
        var built: [Change] = []
        for slot in slots.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard slot.options.count > 1, slot.options[0] != slot.options[1] else { continue }
            if let last = built.last, slot.range.lowerBound < last.range.upperBound {
                Log.write("vocabulary pass: \"\(text[slot.range])\" overlaps the place"
                    + " before it; not offered")
                continue
            }
            built.append(Change(range: slot.range, was: slot.options[0],
                                now: slot.options[1], terms: slot.terms,
                                owner: slot.owner, standing: slot.standing,
                                group: slot.group))
        }
        return built
    }

    /// The changes a spelling lesson settles, whatever else was proposed
    /// about them.
    ///
    /// "urza spells mirza" teaches a mapping. The word before `spells` is the
    /// source, and writing the term over it destroys the lesson — "Mirza spells
    /// mirza" teaches nothing. `true` means revert it.
    ///
    /// Matched on the word after the span, not on the activation phrase. That
    /// phrase is itself mangled in the archive — "Hey Barrot", "by the way
    /// pirate" — so `spells` is the only reliable tell.
    ///
    /// **Measured on the four cases in `tests/judge-cases.yaml`**: the rule is
    /// 4/4, and `gemma4:e4b-mlx` and `gemma3:4b` are both 0/4, each answering
    /// KEEP to all of them. The sentence looks exactly like the one where a
    /// name was misheard, so a model reading it has nothing to go on. Prose
    /// telling it about the pattern was in `prompt` and did not fix them.
    ///
    /// The honest false positive is a sentence really about spelling — "Vercel
    /// spells its name oddly" — which loses its substitution. Nothing in the
    /// archive does that, and the cost is one name left as the decoder wrote
    /// it, which is where every other failure in this stage lands.
    static func teaching(in text: String, changes: [Change]) -> [Bool] {
        changes.map { change in
            var cursor = change.range.upperBound
            while cursor < text.endIndex, text[cursor].isWhitespace {
                cursor = text.index(after: cursor)
            }
            var next = ""
            while cursor < text.endIndex, text[cursor].isLetter {
                next.append(text[cursor])
                cursor = text.index(after: cursor)
            }
            return next.compare("spells", options: .caseInsensitive) == .orderedSame
        }
    }

    /// Text with each span written the way it was settled, and every span
    /// nothing settled left exactly as `text` already has it.
    ///
    /// Three outcomes, and the third is the one that carries the stage:
    /// `nil` writes neither reading, it copies what is there. A rule
    /// substitution is already in the text, so copying keeps it; a sound
    /// proposal is not, so copying leaves the decoder's word. Both are "what
    /// arrived ships", which is this stage's contract wherever nothing can
    /// decide.
    static func settling(_ decided: [Bool?], in text: String, changes: [Change]) -> String {
        var out = "", cursor = text.startIndex
        for (index, change) in changes.enumerated() {
            out += text[cursor..<change.range.lowerBound]
            switch index < decided.count ? decided[index] : nil {
            case .some(true):  out += change.now
            case .some(false): out += change.was
            case .none:        out += String(text[change.range])
            }
            cursor = change.range.upperBound
        }
        return out + text[cursor...]
    }

    /// The heard span written in lowercase, or `nil` when it must stay exactly
    /// as heard.
    ///
    /// A span that glues to a term — `Better Stack` for `BetterStack` — and
    /// that the sentence then refused is the ordinary phrase, and the portrait
    /// has just said so. Putting back what the decoder wrote puts back its
    /// capitals too, and those are there because it thought it was writing a
    /// name.
    ///
    /// Each word is asked of `SentenceJoin.written`, which keeps a capital for
    /// `I`, for a word in capitals throughout, for a vocabulary term, for a
    /// name `NLTagger` knows, and for a word the lexicon gives no lemma for. A
    /// capital that survives any of those refuses the whole span: one word the
    /// lexicon has never seen makes the span a name rather than a phrase.
    /// Measured on `nameTypeOrLexicalClass` — `Better` and `Stack` are both
    /// `Noun` with a lemma, `Mont` and `Blanc` are both `PersonalName` with
    /// none, and `API` is in capitals throughout.
    ///
    /// `text` must already hold the span as heard, and `offset` is where the
    /// span starts in it. A rule has written its term into the transcript, and
    /// the term is a different length, so the caller rebuilds the text the way
    /// `SentenceGate` does.
    static func lowercased(
        _ span: String, in text: String, at offset: Int, terms: [String]
    ) -> String? {
        let opens = opensSentence(text, at: offset)
        var out = "", index = span.startIndex, isFirst = true
        while index < span.endIndex {
            guard !span[index].isWhitespace else {
                out.append(span[index])
                index = span.index(after: index)
                continue
            }
            var end = index
            while end < span.endIndex, !span[end].isWhitespace {
                end = span.index(after: end)
            }
            let word = String(span[index..<end])
            let at = offset + span.distance(from: span.startIndex, to: index)
            let now = SentenceJoin.written(word, in: text, at: at, terms: terms)
            if now == word, word.first?.isUppercase == true { return nil }
            out += isFirst && opens ? word : now
            isFirst = false
            index = end
        }
        return out == span ? nil : out
    }

    /// Whether the span at `offset` opens a sentence, so its first capital is
    /// there for the sentence and not for a name.
    ///
    /// A quote in front of the span counts on its own, whichever way it faces.
    /// `"` opens the sentence in `He said "Better Stack is down."` and closes
    /// the one before it in `He said "it is down." Better Stack is fine.`, and
    /// looking further back does not separate the two: the opening one has an
    /// ordinary word behind it. Both keep the capital, so the ambiguity costs
    /// nothing.
    ///
    /// A bracket does not. It is skipped and the scan carries on behind it, so
    /// `We migrated last year. (Better Stack is down.)` opens a sentence and
    /// `We use (Better Stack) today` does not.
    private static func opensSentence(_ text: String, at offset: Int) -> Bool {
        guard let start = text.index(
            text.startIndex, offsetBy: offset, limitedBy: text.endIndex
        ) else { return false }
        var cursor = start
        while cursor > text.startIndex {
            let before = text.index(before: cursor)
            let character = text[before]
            cursor = before
            if character.isWhitespace || Self.brackets.contains(character) { continue }
            return Self.enders.contains(character) || Self.quotes.contains(character)
        }
        return true
    }

    private static let quotes: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "«", "»"]
    private static let brackets: Set<Character> = ["(", ")", "[", "]", "{", "}"]
    private static let enders: Set<Character> = [".", "?", "!"]

    /// How far a source may be settled without a model.
    enum Gating {
        /// The two word lists, and nothing else. They can only say "keep what
        /// is written there", so a source gated this way is never refused and
        /// never has a name written over it that was not already there.
        case lists
        /// The lists, then the two questions `SlotGate` asks. This one can
        /// write a name the text did not have, and can refuse a reading
        /// outright.
        case full
    }

    /// What the two free rules settle about one change.
    enum Settled: Equatable {
        case open
        /// The slot model refused the reading.
        case refused
        /// A span that glues to the term, on the sound path.
        case glued
        /// The heard word is in neither word list. The term judge may still
        /// ask about it.
        case unseen

        /// `true` writes the term, `false` writes back what the decoder wrote,
        /// `nil` is still open. The shape `taught` has for a spelling lesson.
        var decided: Bool? {
            switch self {
            case .open: return nil
            case .refused: return false
            case .glued, .unseen: return true
            }
        }
    }

    /// A function word sounds like a short term at 0.60 to 0.67, over the
    /// sound floor, and the slot gate passes it at the start of a sentence.
    /// `NUM` is left out: "trois" is how `D3` is heard. `ADV` too: a misheard
    /// name that opens a sentence, "Praisey", is tagged ADV like "So".
    struct SmallWords {
        static let kinds: [String: String] = [
            "CCONJ": "a conjunction", "SCONJ": "a conjunction", "INTJ": "an interjection",
            "PRON": "a pronoun", "DET": "a determiner", "ADP": "a preposition",
            "AUX": "an auxiliary", "PART": "a particle",
        ]
        let parse: ParseField
        let terms: Set<String>

        init(parse: ParseField, terms: some Sequence<String>) {
            self.parse = parse
            self.terms = Set(terms.map { $0.lowercased() })
        }

        /// The word and what it is, when the span is one written word and every
        /// parsed word in it is a function word. Nil for a word spelled as a
        /// listed term.
        func kind(of change: Change, in text: String) -> (word: String, kind: String)? {
            let heard = change.was.trimmingCharacters(in: .whitespaces)
            guard !heard.contains(where: \.isWhitespace),
                  !terms.contains(SlotGate.bare(heard).lowercased()) else { return nil }
            let from = text.distance(from: text.startIndex, to: change.range.lowerBound)
            let to = text.distance(from: text.startIndex, to: change.range.upperBound)
            let covered = parse.words.filter { $0.at < to && $0.at + $0.len > from && $0.upos != "PUNCT" }
            guard let first = covered.first, let kind = Self.kinds[first.upos],
                  covered.allSatisfy({ Self.kinds[$0.upos] != nil }) else { return nil }
            return (covered.map(\.text).joined(), kind)
        }
    }

    static func logUnseen(_ change: Change) {
        Log.write("vocabulary gate: \"\(change.was)\" -> \"\(change.now)\""
            + " is in neither word list — written, not asked")
    }

    /// What the two free rules settle, one entry per change.
    ///
    /// The rules, in the order they are asked, which is the order they were
    /// measured in:
    ///
    /// 1. **The two word lists.** A word neither `NSSpellChecker` nor the
    ///    tokenizer's vocabulary has ever seen is not a word the speaker meant.
    ///    Write the term. Free, no model, and the only rule here that is
    ///    absolute rather than relative to the sentence.
    /// 2. **Can a name stand in that spot?** Mask the span, take the ten words
    ///    the model would put there, tag them. A spot that wants a verb, an
    ///    adverb or a preposition cannot hold a name, so the reading is
    ///    impossible and there is nothing to ask. Refuse it.
    ///
    /// There was a third — write the term when its span reads worst in the
    /// sentence — and it is gone. See `SlotGate` for what it cost.
    ///
    /// **What each source may be settled by is not the same.** A learned
    /// spelling gets `.lists`: the two word lists may write it, and nothing
    /// here refuses it. The term judge decides the rest. The sound path gets
    /// `.full`.
    ///
    /// This is what settles `Versal -> Vercel`. `Versal` is in neither list,
    /// so the term is written and there is nothing left to decide.
    /// `Versailles -> Vercel` comes from the same term in the same
    /// sentence and is *not* settled here: the spell checker knows the word
    /// and the lists say nothing, so it is left to the term judge and
    /// `SentenceGate`.
    ///
    /// `judgesUnseen`: the term judge will ask about an `.unseen` place, so its
    /// line is logged after the judge, not here.
    ///
    /// `smallWords`, when given, refuses a `.full` place whose heard word is a
    /// function word before anything else is asked.
    static func settle(
        _ changes: [Change], in text: String, by policy: [Standing: Gating],
        gate: SlotGate?, language: String, judgesUnseen: Bool, smallWords: SmallWords?
    ) -> [Settled] {
        changes.map { change -> Settled in
            if policy[change.standing] == .full, let small = smallWords?.kind(of: change, in: text) {
                Log.write("vocabulary gate: \"\(change.was)\" -> \"\(change.now)\" — \"\(small.word)\" is"
                    + " \(small.kind) here, a small word no term hides behind; refused")
                return .refused
            }
            // A place where several terms share the heard word is never
            // settled here. Both readings are names, so the word lists say
            // "not a word" about either of them, and the spot holds a name
            // whichever one wins. Only the portraits can separate them.
            guard change.group.count < 2 else {
                Log.write("vocabulary gate: \"\(change.was)\" opens"
                    + " \(change.group.joined(separator: "/")) — left to the portraits")
                return .open
            }
            guard let allowed = policy[change.standing] else { return .open }
            // The reading that is actually going in, not the canonical term.
            // `Precy's -> Praisy's` keeps its possessive; asking about
            // `Praisy` made `dropsPossessive` read it as one being thrown
            // away, and the name was reverted.
            if Vocabulary.autoApplies(heard: change.was, term: change.now) {
                // A span that glues to the term is matched before any list is
                // read, so `better stack -> BetterStack` was written in every
                // sentence and nothing could refuse it. Left open instead for a
                // learned spelling, so the judge or the two sentence tests see
                // the place. Under `.full` the glue still decides, which is
                // what keeps `Ghost E -> Ghostty` on the sound path.
                let glued = Vocabulary.glues(heard: change.was, term: change.now)
                if allowed == .lists, glued {
                    Log.write("vocabulary gate: \"\(change.was)\" -> \"\(change.now)\""
                        + " glues to the term — left open")
                    return .open
                }
                if glued || !judgesUnseen { logUnseen(change) }
                return glued ? .glued : .unseen
            }
            guard allowed == .full, let gate else { return .open }
            guard let reading = try? gate.read(in: text, at: change.range, language: language)
            else { return .open }
            switch reading.route {
            case .decline:
                Log.write("vocabulary gate: \"\(change.was)\" -> \"\(change.now)\""
                    + " — the spot wants \(reading.tag), which cannot hold a name; refused")
                return .refused
            case .open:
                return .open
            }
        }
    }
}
