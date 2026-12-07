import Foundation

/// `--term-judge <rows.jsonl> [--prompts]` — checks `TermJudge` against rows
/// the training scripts scored, and its verdicts against a fake scorer.
///
/// Each row carries the prompt `eval.py` built. Its term list was sampled at
/// random, so only the formatter can be compared byte for byte. The chooser is
/// checked on what does not depend on the draw. The vocabulary for a row is
/// every candidate and listed term of its `set`, which is the pool `eval.py`
/// sampled from.
///
/// Rows with `lines` are v2 rows, as `judge-v2/scripts/v2fmt.py` built them:
/// the prompt is rebuilt from the sentence, the place's offsets in code
/// points, and the lines, and must match byte for byte.
enum TermJudgeCommand {

    private struct Row: Decodable {
        let id: String
        let set: String
        let heardText: String
        let heard: String
        let cand: String
        let prompt: String

        enum CodingKeys: String, CodingKey {
            case id, set, heard, cand, prompt
            case heardText = "heard_text"
        }

        var listed: [String] {
            let first = prompt.prefix { $0 != "\n" }
            return first.dropFirst("Terms: ".count).components(separatedBy: ", ")
        }
    }

    private struct FakeScorer: JudgeScoring {
        struct Unexpected: Error {}
        let answers: [String: Double]

        func judgeYes(_ prompt: String) async throws -> Double {
            guard let yes = answers[prompt] else { throw Unexpected() }
            return yes
        }
    }

    private struct V2Row: Decodable {
        let id: String
        let sentence: String
        let start: Int
        let end: Int
        let cand: String
        let lines: [[String?]]
        let prompt: String
        /// Asked with this language's clause cut.
        let language: String?
    }

    static func run(rows path: String, printPrompts: Bool) async -> Int32 {
        let rows: [Row]
        do {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            if let first = text.split(separator: "\n").first,
               (try? JSONDecoder().decode(V2Row.self, from: Data(first.utf8))) != nil {
                return try await runV2(text.split(separator: "\n").map {
                    try JSONDecoder().decode(V2Row.self, from: Data($0.utf8))
                }, printPrompts: printPrompts)
            }
            rows = try text.split(separator: "\n").map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        } catch {
            print("cannot read \(path): \(error)")
            return 2
        }
        var pools: [String: Set<String>] = [:]
        for row in rows { pools[row.set, default: []].formUnion(row.listed + [row.cand]) }

        var failures: [String] = []
        var formatted = 0, chosen = 0, steady = 0, whole = 0, cut = 0
        for row in rows {
            let pool = pools[row.set] ?? []
            if TermJudge.prompt(terms: row.listed, sentence: row.heardText, span: row.heard,
                                term: row.cand) == row.prompt {
                formatted += 1
            } else {
                failures.append("\(row.id): the formatter does not rebuild the row's prompt")
            }

            guard let range = row.heardText.range(of: row.heard) else {
                failures.append("\(row.id): the span is not in the sentence")
                continue
            }
            let change = VocabularyPass.Change(range: range, was: row.heard, now: row.cand,
                                               terms: [row.cand], owner: row.cand, standing: .sound)
            let built = TermJudge.prompt(for: change, in: row.heardText, vocabulary: pool)
            if printPrompts { print(built.debugDescription) }
            let lines = built.components(separatedBy: "\n")
            guard lines.count == 3, lines[0].hasPrefix("Terms: "), lines[1].hasPrefix("Sentence: ") else {
                failures.append("\(row.id): not the three training lines")
                continue
            }
            let list = lines[0].dropFirst("Terms: ".count).components(separatedBy: ", ")
            let sentence = String(lines[1].dropFirst("Sentence: ".count))
            var wrong: [String] = []
            if lines.last != row.prompt.components(separatedBy: "\n").last { wrong.append("question differs") }
            if list.count != min(TermJudge.listSize, pool.count) { wrong.append("\(list.count) terms") }
            if Set(list).count != list.count { wrong.append("a term repeats") }
            if !list.contains(row.cand) { wrong.append("no candidate") }
            if !Set(list).isSubset(of: pool) { wrong.append("a term outside the vocabulary") }
            if !sentence.contains(row.heard) || !row.heardText.contains(sentence) {
                wrong.append("sentence \"\(sentence)\"")
            }
            if wrong.isEmpty { chosen += 1 } else { failures.append("\(row.id): \(wrong.joined(separator: "; "))") }
            if sentence == row.heardText.trimmingCharacters(in: .whitespacesAndNewlines) { whole += 1 } else { cut += 1 }
            let again = TermJudge.prompt(for: change, in: row.heardText, vocabulary: pool.sorted().reversed())
            if again == built { steady += 1 } else { failures.append("\(row.id): the vocabulary's order moved the prompt") }
        }
        if printPrompts { return failures.isEmpty ? 0 : 1 }

        failures += await literalCases()
        for failure in failures { print("✗ \(failure)") }
        print("""
            \(formatted)/\(rows.count) rows rebuilt byte for byte from their own term list
            \(chosen)/\(rows.count) rows built from the vocabulary have the training shape
            \(steady)/\(rows.count) rows give the same prompt with the vocabulary reversed
            \(whole) rows keep the whole heard text, \(cut) are cut to the span's sentence
            """)
        return failures.isEmpty ? 0 : 1
    }

    /// Rebuilds each v2 prompt twice: from the row's sentence and offsets
    /// alone, and as the vocabulary step does, from a place whose span runs to
    /// the spaces around it, so the edge marks training stripped are there.
    private static func runV2(_ rows: [V2Row], printPrompts: Bool) async throws -> Int32 {
        var failures: [String] = []
        var formatted = 0, placed = 0, cut = 0
        for row in rows {
            let scalars = row.sentence.unicodeScalars
            guard row.start >= 0, row.start < row.end, row.end <= scalars.count else {
                failures.append("\(row.id): the offsets \(row.start)..<\(row.end) are not inside the sentence")
                continue
            }
            let lower = scalars.index(scalars.startIndex, offsetBy: row.start)
            let upper = scalars.index(scalars.startIndex, offsetBy: row.end)
            guard !row.lines.isEmpty, row.lines.allSatisfy({ $0.count == 2 && $0[0]?.isEmpty == false }) else {
                failures.append("\(row.id): each line must be [name, definition or null]")
                continue
            }
            let lines = row.lines.map { TermJudge.Line(term: $0[0] ?? "", definition: $0[1]) }
            let clauseCut = row.language.flatMap(TermJudge.ClauseCut.init(language:))
            let marked = TermJudge.marked(row.sentence[...], place: lower ..< upper, cut: clauseCut)
            if TermJudge.prompt(lines: lines, sentence: marked.sentence, span: marked.span) == row.prompt {
                formatted += 1
            } else {
                failures.append("\(row.id): the formatter does not rebuild the row's prompt")
            }

            let text = row.sentence
            var from = lower, upto = upper
            while from > text.startIndex, !text[text.index(before: from)].isWhitespace { from = text.index(before: from) }
            while upto < text.endIndex, !text[upto].isWhitespace { upto = text.index(after: upto) }
            let change = VocabularyPass.Change(range: from ..< upto, was: String(text[from ..< upto]), now: row.cand,
                                               terms: [row.cand], owner: row.cand, standing: .sound)
            var definitions: [String: String] = [:]
            for line in lines { definitions[line.term] = line.definition }
            let built = TermJudge.questions(for: change, in: text, definitions: definitions,
                                            rivals: lines.dropFirst().map(\.term), cut: clauseCut).first?.prompt
            if printPrompts { print((built ?? "nil").debugDescription) }
            let got = (built ?? "").components(separatedBy: "\n"), want = row.prompt.components(separatedBy: "\n")
            let isSentence = { (line: String) in line.hasPrefix("Sentence: ") }
            if built == row.prompt {
                placed += 1
            } else if got.filter({ !isSentence($0) }) == want.filter({ !isSentence($0) }),
                      let mine = got.first(where: isSentence), let theirs = want.first(where: isSentence),
                      theirs.contains(mine.dropFirst("Sentence: ".count)) {
                cut += 1
            } else {
                failures.append("\(row.id): the step builds \((built ?? "nil").debugDescription)")
            }
        }
        if printPrompts { return failures.isEmpty ? 0 : 1 }
        failures += await literalCases()
        for failure in failures { print("✗ \(failure)") }
        print("""
            \(formatted)/\(rows.count) v2 rows rebuilt byte for byte from their sentence, offsets and lines
            \(placed)/\(rows.count) also rebuilt from a place as the vocabulary step reads it
            \(cut) differ only because the step cuts the text to the place's sentence
            """)
        return failures.isEmpty ? 0 : 1
    }

    private static func literalCases() async -> [String] {
        var failures: [String] = []
        func expect(_ got: some Equatable, _ want: some Equatable, _ name: String) {
            if "\(got)" != "\(want)" { failures.append("\(name): got \(got), wanted \(want)") }
        }
        func place(_ was: String, now: String, at written: String, in text: String) -> VocabularyPass.Change {
            let range = text.range(of: written) ?? text.startIndex ..< text.startIndex
            return VocabularyPass.Change(range: range, was: was, now: now, terms: [now],
                                         owner: now, standing: .rule)
        }

        let two = "We moved off Zod last week. The gardener laid fresh sod. It rained."
        let second = place("sod", now: "Zod", at: "sod", in: two)
        expect(TermJudge.sentence(of: second, in: two), "The gardener laid fresh sod.", "second sentence")
        let rule = "I deploy on Vercel. Then I sleep."
        expect(TermJudge.sentence(of: place("Versal", now: "Vercel", at: "Vercel", in: rule), in: rule),
               "I deploy on Versal.", "a rule place reads as heard")
        let across = "It ran on hog. Farm is ready."
        expect(TermJudge.sentence(of: place("hog. Farm", now: "HogFarm", at: "hog. Farm", in: across),
                                  in: across), across, "a span across two sentences")
        let lines = "Ship it on\nhog farm."
        expect(TermJudge.sentence(of: place("on\nhog", now: "Onhog", at: "on\nhog", in: lines), in: lines),
               "Ship it on hog farm.", "a newline in the sentence")

        let vocabulary = ["Zod", "Bun", "Vercel", "Hono", "Drizzle", "Qwen", "Linear", "PostHog",
                          "Resend", "Paddle", "Jest", "Cline", "Rust", "Supabase"]
        let golden = "Terms: Hono, Bun, Qwen, Rust, Zod, Paddle, Supabase, Linear, Cline, Jest, Drizzle"
            + "\nSentence: The gardener laid fresh sod.\nChange \"sod\" to \"Zod\"?"
        let prompt = TermJudge.prompt(for: second, in: two, vocabulary: vocabulary)
        expect(prompt, golden, "the golden prompt")
        expect(TermJudge.terms(for: "Zod", sentence: "s", from: ["Bun", "Zod", ""]).sorted(),
               ["Bun", "Zod"], "a short vocabulary")

        let cutoffs = TermJudge.Cutoffs(write: 0.8, leave: 0.2)
        for (yes, want) in [(0.8, "write"), (0.99, "write"), (0.79, "ask"), (0.2, "ask"),
                            (0.19, "leave"), (Double.nan, "ask")] {
            expect(TermJudge.verdict(yes, by: cutoffs).rawValue, want, "P(yes) \(yes)")
        }
        let scorer = FakeScorer(answers: [golden: 0.5])
        let judged = try? await TermJudge.judge(second, in: two, vocabulary: vocabulary, by: scorer,
                                                cutoffs: cutoffs)
        expect(judged.map { "\($0.verdict) \($0.asked[0].yes)" } ?? "threw", "ask 0.5", "judge sends the built prompt")
        let missing = try? await TermJudge.judge(second, in: two, vocabulary: ["Zod"], by: scorer)
        expect(missing == nil, true, "judge passes the scorer's error on")

        let quoted = VocabularyPass.Change(range: second.range, was: "\"sod.\"", now: "Zod",
                                           terms: ["Zod"], owner: "Zod", standing: .sound)
        expect(TermJudge.span(of: quoted), "sod", "the span loses the marks training stripped")
        var group = second
        group.group = ["Zod", "Sodium"]
        let places = await TermJudge.judge([second, group], cutoffs: cutoffs, in: two,
                                           asking: .v1(vocabulary: vocabulary), by: scorer)
        expect(places.judged.map { $0.map { "\($0.verdict)" } ?? "none" }, ["ask", "none"],
               "v1 judges a place outside a group only")
        let failed = await TermJudge.judge([second, second], cutoffs: cutoffs, in: two,
                                           asking: .v1(vocabulary: ["Zod"]), by: scorer)
        expect(failed.judged.allSatisfy { $0 == nil } && failed.failure != nil, true,
               "a scorer failure judges no place")
        let rained = place("rained", now: "Zod", at: "rained", in: two)
        let midway = await TermJudge.judge([second, rained], cutoffs: cutoffs, in: two,
                                           asking: .v1(vocabulary: vocabulary), by: scorer)
        expect(midway.judged.allSatisfy { $0 == nil } && midway.failure != nil, true,
               "a failure after one answer judges no place")
        let kept = VocabularyPass.settling(midway.judged.map { $0?.verdict.decided }, in: two,
                                           changes: [second, rained])
        expect(kept, two, "a place the judge does not answer keeps what is in the text")
        return failures + (await v2Cases())
    }

    private static func v2Cases() async -> [String] {
        var failures: [String] = []
        func expect(_ got: some Equatable, _ want: some Equatable, _ name: String) {
            if "\(got)" != "\(want)" { failures.append("v2 \(name): got \(got), wanted \(want)") }
        }
        let definitions = ["Groq": "fast inference provider", "Grok": "xAI's chatbot model",
                           "Kaelin": "person, data scientist", "Kaelan": "person, DevOps engineer"]
        let twice = "Grok is Elon's model, but we use Grok for fast inference."
        let mentions = twice.ranges(of: "Grok")
        let first = VocabularyPass.Change(range: mentions[0], was: "Grok", now: "Groq", terms: ["Groq"],
                                          owner: "Groq", standing: .sound)
        let second = VocabularyPass.Change(range: mentions[1], was: "Grok", now: "Groq", terms: ["Groq"],
                                           owner: "Groq", standing: .sound)
        let rivals = TermJudge.rivals(of: "Grok", candidate: "Groq", terms: ["Groq", "Grok", "Vercel"], alike: [])
        expect(rivals, ["Grok"], "a term spelled as the span is a rival")
        expect(TermJudge.rivals(of: "kaylin", candidate: "Kaelin", terms: ["Kaelan", "Kaelin", "Zod"],
                                alike: ["Kaelin", "Kaelan"]), ["Kaelan"], "a term the sound reaches is a rival")
        let golden = "Term: Groq \u{2014} fast inference provider\nTerm: Grok \u{2014} xAI's chatbot model"
            + "\nSentence: Grok is Elon's model, but we use [Grok] for fast inference.\nChange \"Grok\" to \"Groq\"?"
        expect(TermJudge.questions(for: second, in: twice, definitions: definitions, rivals: rivals).map(\.prompt),
               [golden], "the second mention is the one marked")
        expect(TermJudge.questions(for: first, in: twice, definitions: definitions, rivals: rivals)
            .first?.prompt.contains("Sentence: [Grok] is Elon's") ?? false, true, "the first mention is the one marked")

        let bracketed = "Ship [beta] on Versal, then (ask).\nDone."
        let comma = bracketed.range(of: "Versal,") ?? bracketed.startIndex ..< bracketed.startIndex
        let versal = VocabularyPass.Change(range: comma, was: "Versal,", now: "Vercel",
                                           terms: ["Vercel"], owner: "Vercel", standing: .rule)
        expect(TermJudge.questions(for: versal, in: bracketed, definitions: [:], rivals: []).map(\.prompt),
               ["Term: Vercel\nSentence: Ship (beta) on [Versal], then (ask).\nChange \"Versal\" to \"Vercel\"?"],
               "brackets become parentheses and the span loses its comma")
        let english = TermJudge.ClauseCut(language: "en")
        expect(TermJudge.questions(for: versal, in: bracketed, definitions: [:], rivals: [], cut: english)
            .map(\.prompt), ["Term: Vercel\nSentence: Ship (beta) on [Versal].\nChange \"Versal\" to \"Vercel\"?"],
               "the clause cut ends the sentence at the joiner after the place")
        let hiking = "We ate and then we deploy on Versal and then go hiking? Next one."
        let late = VocabularyPass.Change(range: hiking.range(of: "Versal") ?? hiking.startIndex ..< hiking.startIndex,
                                         was: "Versal", now: "Vercel", terms: ["Vercel"], owner: "Vercel",
                                         standing: .sound)
        expect(TermJudge.marked(late, in: hiking, cut: english)?.sentence ?? "nil",
               "We ate and then we deploy on [Versal]?", "a joiner before the place stays, the end mark follows")
        expect(TermJudge.ClauseCut(language: "fr") == nil && TermJudge.ClauseCut(language: "de") == nil, true,
               "French and an unlisted language are not cut")

        let cutoffs = TermJudge.Cutoffs(write: 0.8, leave: 0.2)
        func group(_ yes: [(String, Double)]) -> String {
            let judged = TermJudge.judgement(group: yes.map { TermJudge.Asked(term: $0.0, prompt: "", yes: $0.1) },
                                             by: cutoffs)
            return "\(judged.verdict) \(judged.member ?? "-")"
        }
        expect(group([("Kaelin", 0.9), ("Kaelan", 0.1)]), "write Kaelin", "one member writes, the other is low")
        expect(group([("Kaelin", 0.9), ("Kaelan", 0.85)]), "ask -", "two members write")
        expect(group([("Kaelin", 0.9), ("Kaelan", 0.3)]), "ask -", "the other member is not low enough")
        expect(group([("Kaelin", 0.1), ("Kaelan", 0.05)]), "leave -", "every member is low")
        expect(group([("Kaelin", 0.5), ("Kaelan", 0.05)]), "ask -", "one member in between")

        let kaylin = "Kaylin trains the model while Kaylin rotates the certificates."
        var place = VocabularyPass.Change(range: kaylin.ranges(of: "Kaylin")[1], was: "Kaylin", now: "Kaelan",
                                          terms: ["Kaelan", "Kaelin"], owner: "Kaelan", standing: .sound)
        place.group = ["Kaelan", "Kaelin"]
        let asked = TermJudge.questions(for: place, in: kaylin, definitions: definitions, rivals: [])
        expect(asked.map(\.term), ["Kaelan", "Kaelin"], "a group place asks once per member")
        expect(asked.map { $0.prompt.components(separatedBy: "\n").prefix(2).joined(separator: " | ") },
               ["Term: Kaelan \u{2014} person, DevOps engineer | Term: Kaelin \u{2014} person, data scientist",
                "Term: Kaelin \u{2014} person, data scientist | Term: Kaelan \u{2014} person, DevOps engineer"],
               "each question lists the other members after its candidate")
        var heardAsMember = place
        heardAsMember.group = ["Kaelan", "Kaelin", "Kaylin"]
        expect(TermJudge.questions(for: heardAsMember, in: kaylin, definitions: [:], rivals: []).map(\.term),
               ["Kaelan", "Kaelin"], "a member spelled as the heard word is not asked")

        let scorer = FakeScorer(answers: Dictionary(uniqueKeysWithValues: zip(asked.map(\.prompt), [0.95, 0.02])))
        let judged = await TermJudge.judge([place], cutoffs: cutoffs, in: kaylin,
                                           asking: .v2(definitions: definitions, rivals: [[]]),
                                           by: scorer)
        expect(judged.judged.map { $0.map { "\($0.verdict) \($0.member ?? "-")" } ?? "none" }, ["write Kaelan"],
               "v2 judges a group place")

        let taught = TermJudge.Cutoffs(write: 0.7, leave: 0.02, taughtWrite: 0.05)
        let deploy = "We deploy on Versal."
        func placed(_ parts: [VocabularyPass.Part]) -> [VocabularyPass.Change] {
            VocabularyPass.changes(in: deploy, from: VocabularyPass.slots(in: deploy, from: parts, caps: .standard))
        }
        let learned = placed(VocabularyPass.heardParts(
            in: deploy, rules: [Config.Transcription.Rule(source: "Versal", replacement: "Vercel")],
            expand: { $0 }, claimed: []))
        let expected = placed(VocabularyPass.expectedParts(
            in: deploy, spellings: [ExpectedSpelling(term: "Vercel", spelling: "versal", lang: nil)],
            language: "en", claimed: [], terms: ["Vercel"]))
        expect(learned.map(\.taught) + expected.map(\.taught), [true, false],
               "a learned spelling's place is taught, an expect: place is not")
        guard let versal = learned.first else { return failures }
        let sound = VocabularyPass.Change(range: versal.range, was: "Versal", now: "Vercel",
                                          terms: ["Vercel"], owner: "Vercel", standing: .sound)
        let question = TermJudge.questions(for: versal, in: deploy, definitions: [:], rivals: []).map(\.prompt)
        func verdicts(_ changes: [VocabularyPass.Change], at yes: Double) async -> [String] {
            let scorer = FakeScorer(answers: Dictionary(uniqueKeysWithValues: question.map { ($0, yes) }))
            return await TermJudge.judge(changes, cutoffs: taught, in: deploy,
                                         asking: .v2(definitions: [:], rivals: changes.map { _ in [] }), by: scorer)
                .judged.map { $0.map { "\($0.verdict)" } ?? "none" }
        }
        expect(await verdicts(learned + expected + [sound], at: 0.3), ["write", "ask", "ask"],
               "at P(yes) 0.3 a learned spelling writes, an expect: or sound place asks")
        expect(await verdicts(learned, at: 0.04), ["ask"], "a learned spelling below its write cut-off asks")
        return failures
    }
}
