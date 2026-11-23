import Foundation

/// `--judge-memory-replay <rows.jsonl> [--verbose]` — replays `JudgeMemory` on
/// labelled places in time order, with no judge model.
///
/// One row per place:
///
///     {"id": "a1", "term": "Vercel", "sentence": "Deploy it on [Versal] today.",
///      "label": 1, "at": "2026-11-01T10:00:00", "z": -1.2}
///
/// `sentence` is the judge's sentence with the heard spelling in brackets.
/// `heard` defaults to the bracketed text. `z` is the judge's logit, or `p`
/// its P(yes). The verdict uses the v2 cut-offs, and the taught write cut-off
/// when an earlier row said yes to the same term and heard spelling, unless
/// `taught` says otherwise. Rows with the same `at` are one dictation and never
/// see each other's answers; `at` is compared as a string. `words` (at, len,
/// text, upos) stands in for the parse; without it the cached parser reads
/// the sentence, and nothing is downloaded.
///
/// `want` (write, ask or leave) and `want_key` ([left, right]) are checked
/// when present. Prints counts, and with `--verbose` one line per row.
enum JudgeMemoryReplayCommand {

    private struct Row: Decodable {
        let id: String?
        let term: String
        let heard: String?
        let sentence: String
        let label: Int
        let at: String
        let z: Double?
        let p: Double?
        let taught: Bool?
        let language: String?
        let words: [JudgeMemory.Word]?
        let want: String?
        let wantKey: [String?]?

        enum CodingKeys: String, CodingKey {
            case id, term, heard, sentence, label, at, z, p, taught, language, words, want
            case wantKey = "want_key"
        }
    }

    private struct Place {
        let id: String
        let row: Row
        let heard: String
        let yes: Bool
        let key: JudgeMemory.Key?
    }

    private static let arms = ["live", "key", "prior", "memory"]

    static func run(rows path: String, verbose: Bool) async -> Int32 {
        var rows: [(String, Row)] = []
        do {
            let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
            for (number, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let row = try JSONDecoder().decode(Row.self, from: Data(line.utf8))
                guard row.z != nil || row.p != nil else {
                    print("row \(number + 1): needs z or p")
                    return 2
                }
                guard row.wantKey.map({ $0.count == 2 }) ?? true else {
                    print("row \(number + 1): want_key needs [left, right]")
                    return 2
                }
                rows.append((row.id ?? String(number + 1), row))
            }
        } catch {
            print("cannot read \(path): \(error)")
            return 2
        }

        var parser: Parser?
        var parserReason = ""
        if rows.contains(where: { $0.1.words == nil }), #available(macOS 14, *) {
            if SlotModel.isCached {
                do { parser = try await SyrinxParser.shared.prepare() } catch {
                    parserReason = error.localizedDescription
                }
            } else {
                parserReason = "parser not downloaded"
            }
        }

        var places: [Place] = []
        var given = 0, parsed = 0, unparsed = 0
        for (id, row) in rows {
            guard let place = JudgeMemory.place(marked: row.sentence) else {
                print("row \(id): no [place] in the sentence")
                return 2
            }
            let heard = row.heard ?? String(Array(place.text)[place.span])
            var key: JudgeMemory.Key?
            if let words = row.words {
                given += 1
                key = JudgeMemory.key(text: place.text, span: place.span, words: words, forms: [row.term, heard])
            } else if let parser {
                parsed += 1
                key = JudgeMemory.key(marked: row.sentence, term: row.term, heard: heard,
                                      language: row.language ?? "en", parser: parser)
            } else {
                unparsed += 1
            }
            places.append(Place(id: id, row: row, heard: heard, yes: row.label != 0, key: key))
        }
        places.sort { ($0.row.at, $0.id) < ($1.row.at, $1.id) }

        let cutoffs = TermJudge.Cutoffs.defaults(for: .v2)
        var counts = Dictionary(uniqueKeysWithValues: arms.map { ($0, [String: Int]()) })
        var moves: [String: Int] = [:]
        var failures: [String] = []
        var checked = 0, keyFired = 0, mixed = 0, ordinaryRows = 0, unkeyedMoves = 0
        for place in places {
            let row = place.row
            let past = places.filter {
                $0.row.term.caseInsensitiveCompare(row.term) == .orderedSame && $0.row.at < row.at
            }
            let taught = row.taught ?? past.contains {
                $0.yes && $0.heard.caseInsensitiveCompare(place.heard) == .orderedSame
            }
            let yes = row.p ?? 1 / (1 + exp(-(row.z ?? 0)))
            let live = TermJudge.verdict(yes, by: cutoffs, taught: taught)
            let history = past.map(\.yes)
            let ordinary = JudgeMemory.ordinary(heard: place.heard, term: row.term)
            let keyed = place.key.map { key in
                JudgeMemory.matching(key, in: past.compactMap { q in q.key.map { (yes: q.yes, key: $0) } })
            }
            keyFired += (keyed?.counted.isEmpty == false) ? 1 : 0
            mixed += Set(history).count > 1 ? 1 : 0
            ordinaryRows += ordinary ? 1 : 0

            let keyMove = keyed.flatMap {
                JudgeMemory.decide(live, counted: $0.counted, basis: .neighbours, matched: $0.matched)
            }
            let priorMove = JudgeMemory.decide(live, counted: history, basis: .history)
            let basis = JudgeMemory.basis(of: history, ordinary: ordinary)
            let memoryMove = basis == .history ? priorMove : keyMove
            if basis == .neighbours, place.key == nil, JudgeMemory.couldMove(live, history: history) {
                unkeyedMoves += 1
            }
            let memory = memoryMove?.verdict ?? live
            for (arm, verdict) in zip(arms, [live, keyMove?.verdict ?? live, priorMove?.verdict ?? live, memory]) {
                counts[arm, default: [:]][grade(verdict, yes: place.yes), default: 0] += 1
            }
            if let memoryMove {
                moves["\(grade(live, yes: place.yes)) -> \(grade(memory, yes: place.yes))"
                    + (basis == .history ? " (history)" : " (key)"), default: 0] += 1
            }
            if verbose {
                let key = place.key.map { "\($0.left ?? "-") \($0.right ?? "-")" } ?? "none"
                print("\(place.id)\t\(live.rawValue)\t\(memory.rawValue)\t\(key)\t\(memoryMove?.reason ?? "")")
            }
            if let want = row.want {
                checked += 1
                if want != memory.rawValue { failures.append("\(place.id): \(memory.rawValue), want \(want)") }
            }
            if let wantKey = row.wantKey {
                checked += 1
                let got = place.key ?? .none
                if got != JudgeMemory.Key(left: wantKey[0], right: wantKey[1]) {
                    failures.append("\(place.id): key \(got.left ?? "-") \(got.right ?? "-"),"
                        + " want \(wantKey[0] ?? "-") \(wantKey[1] ?? "-")")
                }
            }
        }

        print("rows \(places.count) in \(Set(places.map(\.row.at)).count) dictation(s)")
        var keys = "keys: \(parsed) parsed, \(given) given"
        if unparsed > 0 { keys += ", \(unparsed) without a key (\(parserReason))" }
        print(keys)
        print("key fired on \(keyFired), mixed history on \(mixed), ordinary heard word on \(ordinaryRows)")
        if unkeyedMoves > 0 { print("\(unkeyedMoves) row(s) could have moved but have no key") }
        let columns = ["right write", "wrong write", "right leave", "wrong leave", "ask yes", "ask no"]
        print("arm".padding(toLength: 8, withPad: " ", startingAt: 0) + columns.joined(separator: " | "))
        for arm in arms {
            let cells = columns.map { column in
                String(counts[arm]?[column] ?? 0).padding(toLength: column.count, withPad: " ", startingAt: 0)
            }
            print(arm.padding(toLength: 8, withPad: " ", startingAt: 0) + cells.joined(separator: " | "))
        }
        for (move, count) in moves.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) {
            print("move \(move): \(count)")
        }
        guard checked > 0 else { return 0 }
        for failure in failures { print("✗ \(failure)") }
        print("\(checked - failures.count)/\(checked) as expected")
        return failures.isEmpty ? 0 : 1
    }

    private static func grade(_ verdict: TermJudge.Verdict, yes: Bool) -> String {
        switch verdict {
        case .write: return yes ? "right write" : "wrong write"
        case .leave: return yes ? "wrong leave" : "right leave"
        case .ask: return yes ? "ask yes" : "ask no"
        }
    }
}
