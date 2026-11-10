import Foundation

/// `--term-judge <rows.jsonl> [--prompts]` — checks `TermJudge` against rows
/// the training scripts scored, and its verdicts against a fake scorer.
///
/// Each row carries the prompt `eval.py` built. Its term list was sampled at
/// random, so only the formatter can be compared byte for byte. The chooser is
/// checked on what does not depend on the draw. The vocabulary for a row is
/// every candidate and listed term of its `set`, which is the pool `eval.py`
/// sampled from.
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

    static func run(rows path: String, printPrompts: Bool) async -> Int32 {
        let rows: [Row]
        do {
            rows = try String(contentsOfFile: path, encoding: .utf8)
                .split(separator: "\n").map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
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
        expect(judged.map { "\($0.verdict) \($0.yes)" } ?? "threw", "ask 0.5", "judge sends the built prompt")
        let missing = try? await TermJudge.judge(second, in: two, vocabulary: ["Zod"], by: scorer)
        expect(missing == nil, true, "judge passes the scorer's error on")

        let quoted = VocabularyPass.Change(range: second.range, was: "\"sod.\"", now: "Zod",
                                           terms: ["Zod"], owner: "Zod", standing: .sound)
        expect(TermJudge.span(of: quoted), "sod", "the span loses the marks training stripped")
        var group = second
        group.group = ["Zod", "Sodium"]
        let places = await TermJudge.judge([second, second, group], open: [true, false, true], in: two,
                                           vocabulary: vocabulary, by: scorer, cutoffs: cutoffs)
        expect(places.judged.map { $0.map { "\($0.verdict)" } ?? "old" }, ["ask", "old", "old"],
               "only an open place outside a group is judged")
        let failed = await TermJudge.judge([second, second], open: [true, true], in: two,
                                           vocabulary: ["Zod"], by: scorer, cutoffs: cutoffs)
        expect(failed.judged.allSatisfy { $0 == nil } && failed.failure != nil, true,
               "a scorer failure leaves every place to the old gates")
        return failures
    }
}
