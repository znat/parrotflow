import Foundation

/// `--portrait <term> ["<sentence>" <span>]` — what a term's confirmed uses say.
///
///     ParrotFlow --portrait Praisy
///     uses 3   tightness 0.874   floor 0.821
///
///     ParrotFlow --portrait Praisy "Let us praise the team." praise
///     uses 3   tightness 0.874   floor 0.821
///     score 0.795   no opinion
///
/// A term with a counter-example is read against those instead of against the
/// floor, and both scores are printed. A term with fewer than
/// `TermPortrait.floorMinimum` uses has no floor, and the column reads `—`:
///
///     ParrotFlow --portrait BetterStack "…a better stack for us." "better stack"
///     uses 5   against 4   tightness 0.882   floor 0.858
///     score 0.928   counters 1.018   refuses
///
/// The floor is read off the term's own sentences and never chosen, so printing
/// it is the only way to see what a term has decided about itself.
@available(macOS 14, *)
enum TermPortraitCommand {

    /// Every term that has uses, with what each has decided about itself.
    static func all() -> Int32 {
        let stored = TermUses.load()
        guard !stored.isEmpty else {
            print("no confirmed uses yet — correct a name, or seed one with --learn --in")
            return 0
        }
        print("  term            uses  seeded  against  floor   last sentence")
        for term in stored.keys.sorted() {
            guard let all = stored[term] else { continue }
            // `uses` and `seeded` count what a portrait is built from, so a
            // counter shows in one column only.
            let uses = all.filter { !$0.counter }
            let against = all.count - uses.count
            let seeded = uses.filter { $0.from == .seeded }.count
            let floor = Blocking.run { () async -> Double? in
                (try? await TermPortrait.shared.summary(for: term))??.floor
            }
            let shown = floor.map { String(format: "%.3f", $0) } ?? "   —"
            let last = uses.last?.said ?? ""
            print("  \(pad(term, 15)) \(pad(String(uses.count), 5)) \(pad(String(seeded), 7))"
                + " \(pad(String(against), 8)) \(shown)   \(last.prefix(44))")
        }
        return 0
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    /// `--portrait <heard> "<sentence>"` — the group that word opens, and what
    /// each member says about the sentence.
    ///
    ///     ParrotFlow --portrait Mick "Mick is adjusting the piano."
    ///     group  Mick Mik   opened by "Mick"
    ///       Mick   uses 3   score 0.912   floor 0.880   stands
    ///       Mik    uses 5   score 0.874   floor 0.901   out
    ///       plain  rows 4   score 0.803
    ///     write Mick
    ///
    /// The window is the one the gate reads — `TermPortrait.window` — so this
    /// scores the shipped path. A word that opens no group of two or more
    /// falls through to the term form above, which is what it has always
    /// printed.
    static func group(heard: String, sentence: String) -> Int32 {
        let config = (try? ConfigStore.load()) ?? Config()
        let groups = SoundGroup.groups(terms: config.vocabulary.terms, uses: TermUses.load())
        // Any group, a group of one included: the cold start of a new name is
        // exactly what this has to show, and that is a member with one use, no
        // floor and no counter row anywhere.
        let needle = heard.lowercased()
        guard let group = groups.first(where: { $0.openings.contains(needle) }) else {
            return run(term: heard, sentence: sentence, span: nil)
        }
        let near = TermUses.occurrence(of: heard, in: sentence).map {
            TermPortrait.window(around: $0, in: sentence)
        } ?? sentence
        let outcome = Blocking.run { () async -> Result<TermPortrait.GroupReading, Error> in
            do {
                return .success(
                    try await TermPortrait.shared.read(
                        group: group.members, heard, in: near, language: WordVectors.language(of: sentence)
                    )
                )
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .failure(let error):
            print("✗ \(error.localizedDescription)")
            return 1
        case .success(let reading):
            print("group  \(group.members.joined(separator: " "))   opened by \"\(heard)\"")
            for member in reading.members {
                let score = member.score.map { String(format: "%.3f", $0) } ?? "—"
                let floor = member.floor.map { String(format: "%.3f", $0) } ?? "—"
                let how = member.unknown ? "unknown" : (member.stands ? "stands" : "out")
                print("  \(pad(member.term, 14)) uses \(pad(String(member.uses), 4))"
                    + " score \(pad(score, 7)) floor \(pad(floor, 7)) \(how)")
            }
            if let plain = reading.plain {
                print("  \(pad("plain", 14)) rows \(pad(String(reading.plainRows), 4))"
                    + " score \(pad(String(format: "%.3f", plain), 7))")
            } else {
                print("  \(pad("plain", 14)) no counter row in the group")
            }
            // A group of one is read by the term's own portrait, not by the
            // group rule — that is the regression gate, and printing the group
            // rule's answer here would describe a path the app does not take.
            guard group.isGroup else {
                print(SoundGroupCommand.said(
                    alone(group.members[0], heard, in: near, language: WordVectors.language(of: sentence))
                ))
                return 0
            }
            print(SoundGroupCommand.said(reading.verdict))
            return 0
        }
    }

    /// What the app does at a place where one term shares the word: the term's
    /// own portrait, read the way `SentenceGate` reads it.
    ///
    /// Nothing either way leaves the place open, and an open place is the one
    /// the pill asks about.
    private static func alone(
        _ term: String, _ heard: String, in near: String, language: String
    ) -> SoundGroup.Verdict {
        let reading = Blocking.run { () async -> TermPortrait.Reading? in
            try? await TermPortrait.shared.read(heard, in: near, as: term, language: language)
        }
        switch reading?.verdict {
        case .authorises: return .write(term)
        case .refuses: return .keep
        case .nothing, nil: return .open([term])
        }
    }

    static func run(term: String, sentence: String?, span: String?) -> Int32 {
        typealias Answer = (TermPortrait.Summary?, TermPortrait.Reading?)
        let outcome = Blocking.run { () async -> Result<Answer, Error> in
            do {
                let summary = try await TermPortrait.shared.summary(for: term)
                guard summary != nil, let sentence, let span else {
                    return .success((summary, nil))
                }
                // Windowed the way the gate windows, so this scores the
                // shipped path and not a wider version of it. The gate is
                // handed a range; here the span has to be found, and it is
                // found as a word for the same reason `TermUses` does.
                let near = TermUses.occurrence(of: span, in: sentence).map {
                    TermPortrait.window(around: $0, in: sentence)
                } ?? sentence
                let reading = try await TermPortrait.shared.read(
                    span, in: near, as: term, language: WordVectors.language(of: sentence)
                )
                return .success((summary, reading))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .failure(let error):
            print("✗ \(error.localizedDescription)")
            return 1
        case .success(let (summary, reading)):
            guard let summary else {
                let all = TermUses.load()[term] ?? []
                let held = all.filter { !$0.counter }.count
                print("no portrait: \(held) confirmed use(s),"
                    + " \(all.count - held) counter-example(s)"
                    + " — needs a use and a counter, or \(TermPortrait.floorMinimum) uses")
                return 0
            }
            // `against` only when there is one, so a term with no counters
            // prints the line it has always printed.
            let against = summary.counters > 0 ? "against \(summary.counters)   " : ""
            let floor = summary.floor.map { String(format: "%.3f", $0) } ?? "—"
            print(
                "uses \(summary.uses)   \(against)"
                    + "tightness \(String(format: "%.3f", summary.tightness))"
                    + "   floor \(floor)"
            )
            if sentence == nil {
                for use in TermUses.load()[term] ?? [] {
                    let mark = use.counter
                        ? "against"
                        : (use.from == .seeded ? "seeded " : "learned")
                    print("  \(mark) \(use.said)")
                }
            }
            if let reading {
                let verdict: String
                switch reading.verdict {
                case .authorises: verdict = "authorises"
                case .refuses:    verdict = "refuses"
                case .nothing:    verdict = "no opinion"
                }
                let counters = reading.against
                    .map { "counters \(String(format: "%.3f", $0))   " } ?? ""
                print("score \(String(format: "%.3f", reading.own))   \(counters)\(verdict)")
            }
            return 0
        }
    }
}
