import Foundation

/// `--learn <heard> <corrected> [kind] [--in "<sentence>"] [--definition "<text>"]`
/// — adds a vocabulary pronunciation from the terminal.
///
/// The same code path the correction panel uses, minus the UI. Useful on its
/// own, and it makes the config-rewriting logic testable without a GUI.
///
/// `--in` records the sentence as well, which is what a term's portrait is
/// built from. The panel always has one; this command only has one if it is
/// given, so without it the mapping is saved and nothing else.
enum LearnCommand {
    static func run(
        heard: String, corrected: String, kind: WordKind? = nil, sentence: String? = nil,
        definition: String? = nil
    ) -> Int32 {
        // A pack term is spelled the pack's way, as the correction panel does.
        let terms = (try? ConfigStore.load())?.vocabulary.terms.keys
        let corrected = terms?.first { $0.caseInsensitiveCompare(corrected) == .orderedSame } ?? corrected
        do {
            try ConfigWriter.addVocabularyPronunciation(
                term: corrected, heard: heard, kind: kind
            )
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
        // The mapping is already saved by here, so a sentence that could not be
        // written is a warning and not a failure. Reporting it as one would say
        // the correction was lost when it was not.
        if let sentence, !sentence.isEmpty {
            do {
                // From the terminal, so it was typed and not lived. A portrait
                // built out of sentences somebody invented behaves differently
                // from one built out of real dictation.
                try TermUses.record(
                    term: corrected, said: sentence, span: corrected, from: .seeded,
                    heard: heard
                )
            } catch {
                print("! the sentence was not recorded in"
                    + " \(TermUses.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        Trace.correction(heard: heard, corrected: corrected, via: "learn")
        print("✓ \(heard) → \(corrected)")
        if let definition {
            do {
                try ConfigWriter.setVocabularyDefinition(definition, of: corrected)
                print("✓ \(corrected): \(definition)")
            } catch {
                print("✗ definition: \(error.localizedDescription)")
                return 1
            }
        }
        return 0
    }

    /// `--tidy-uses` — cuts every stored use down to its own sentence.
    ///
    /// The migration for `TermUses.narrowed`. Rows written before it exist hold
    /// the whole prompt line, and two of Ghostty's three uses were teaching it
    /// that "The night was very ghostly" is where it lives.
    static func tidy() -> Int32 {
        // `read`, not `load`. A file that does not parse reads as no uses, and
        // this writes what it read back over it.
        let all: [String: [TermUses.Use]]
        do { all = try TermUses.read() } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
        var out: [String: [TermUses.Use]] = [:]
        var cut = 0
        var notAWord = 0
        for (term, uses) in all {
            var kept: [TermUses.Use] = []
            for use in uses {
                let said = TermUses.narrowed(use.said, to: use.span)
                // The term only inside a longer word. `Vercelli` was stored as
                // a use of `Vercel` before `record` asked for a word.
                guard TermUses.occurrence(of: use.span, in: said) != nil else {
                    notAWord += 1
                    continue
                }
                if said != use.said { cut += 1 }
                let now = TermUses.Use(
                    said: said, span: use.span, from: use.from, counter: use.counter,
                    heard: use.heard
                )
                // The custom `==` is on the sentence and the span, so two rows
                // that narrow to the same sentence collapse into one. The last
                // wins, which is how `record` settles two rows that disagree
                // about whether the term belongs there.
                if let already = kept.firstIndex(of: now) {
                    kept[already] = now
                } else {
                    kept.append(now)
                }
            }
            if !kept.isEmpty { out[term] = kept }
        }
        do {
            try TermUses.write(out)
            let was = all.values.map(\.count).reduce(0, +)
            let now = out.values.map(\.count).reduce(0, +)
            print("✓ \(cut) use(s) cut to their own sentence,"
                + " \(was - now - notAWord) duplicate(s) dropped,"
                + " \(notAWord) where the term is not a word")
            return 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }

    /// `--for <term> "<sentence>" [word]` — a sentence the term *does* belong
    /// in, recorded without touching the pronunciations.
    ///
    /// `--learn` also seeds a use, but only alongside a `heard:` rendering, so
    /// there was no way to record a genuine use on its own.
    ///
    /// `word` is what stands where the term goes, for a sentence that inflects
    /// it — `Praisy's` — and defaults to the term itself.
    static func supporting(
        term: String, sentence: String, span: String? = nil, near word: Int? = nil
    ) -> Int32 {
        let written = span ?? term
        guard TermUses.occurrence(of: written, in: sentence) != nil else {
            print("✗ \"\(written)\" does not stand as a word in that sentence")
            return 1
        }
        do {
            try TermUses.record(
                term: term, said: sentence, span: written, from: .seeded, near: word
            )
            print("✓ \(term) belongs at \"\(written)\"")
            return 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }

    /// `--against <term> "<sentence>" <word>` — a sentence the term does *not*
    /// belong in, with the ordinary word that stands where it would go.
    ///
    /// No pronunciation is written: this teaches nothing about how a word
    /// sounds. It is the other half of a portrait: three of these and the term
    /// is read against them instead of against a floor.
    static func against(term: String, sentence: String, span: String) -> Int32 {
        guard TermUses.occurrence(of: span, in: sentence) != nil else {
            print("✗ \"\(span)\" does not stand as a word in that sentence")
            return 1
        }
        // The term standing in its own sentence is a use, not a counter. Stored
        // as one it would say the term does not belong where it belongs.
        guard span.caseInsensitiveCompare(term) != .orderedSame else {
            print("✗ \"\(span)\" is the term itself — use --for")
            return 1
        }
        do {
            try TermUses.record(
                term: term, said: sentence, span: span, from: .seeded, counter: true
            )
            print("✓ \(term) does not belong at \"\(span)\"")
            return 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }
}
