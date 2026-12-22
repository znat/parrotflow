import Foundation

/// `--ordinary-leave <rows.jsonl> [--with-parse]` — runs `OrdinaryLeave.revise` on invented
/// places with the first vocabulary step of the loaded config, and the stored
/// answers in its `vocabulary-uses.yaml`. No judge model: each row gives the
/// judge's P(yes), and the step's cut-offs turn it into a verdict.
///
///     {"id": "q1", "term": "Qwen", "sentence": "Dis-moi [quand] tu pars.", "p": 0.3,
///      "want": "leave", "why": "ordinary"}
///
/// The dictation's language is read off the sentence as the vocabulary step
/// reads it, unless `language` names it. `taught` and `group` (the members) set the place. `why` is
/// `ordinary` when the ask or write leaves, else the reason it is kept. `ordinary` is
/// the word-list answer alone. Each is checked when present. `words` (`at`,
/// `len`, `text`, `upos`) stands in for the parse; with `--with-parse` the cached
/// parser reads a row that has none. Prints one line per row, `<n>/<n> as
/// expected` and `moved <n>`.
enum OrdinaryLeaveCommand {

    private struct Row: Decodable {
        let id: String
        let term: String
        let sentence: String
        let p: Double
        let taught: Bool?
        let group: [String]?
        let language: String?
        let want: String?
        let why: String?
        let ordinary: Bool?
        let words: [JudgeMemory.Word]?
    }

    static func run(rows path: String, parse: Bool) -> Int32 {
        if parse, !SlotModel.isCached {
            print("the parser is not downloaded")
            return 2
        }
        return Blocking.run { await score(path, parse: parse) }
    }

    private static func score(_ path: String, parse: Bool) async -> Int32 {
        if parse {
            do { _ = try await SyrinxParser.shared.prepare() } catch {
                print("the parser did not load: \(error.localizedDescription)")
                return 2
            }
        }
        let rows: [Row]
        do {
            rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        } catch {
            print("cannot read \(path): \(error)")
            return 2
        }
        let config: Config
        do { config = try ConfigStore.load() } catch {
            print("cannot load the config: \(error)")
            return 2
        }
        guard let step = Pipeline.resolved(config: config).steps.first(where: { $0.stage == .vocabulary }) else {
            print("the config has no vocabulary step")
            return 2
        }
        let uses = TermUses.load()
        var expected = 0, moved = 0
        for row in rows {
            guard let place = JudgeMemory.place(marked: row.sentence) else {
                print("\(row.id): no [place] in the sentence")
                return 2
            }
            let text = place.text
            let range = text.index(text.startIndex, offsetBy: place.span.lowerBound)
                ..< text.index(text.startIndex, offsetBy: place.span.upperBound)
            let members = row.group ?? []
            let change = VocabularyPass.Change(
                range: range, was: String(text[range]), now: row.term, terms: ([row.term] + members).sorted(),
                owner: row.term, standing: .rule, group: members, taught: row.taught ?? false)
            let language = row.language ?? Pipeline.language(of: text, config: config)
            let verdict = TermJudge.verdict(row.p, by: step.vocabulary.judgeCutoffs, taught: change.taught)
            let judged = TermJudge.Judgement(verdict: verdict, asked: [.init(term: row.term, prompt: "", yes: row.p)])
            var words = row.words
            if parse, words == nil {
                words = await SyrinxParser.field(for: text, language: language, stage: "vocabulary", vectors: false)?
                    .words.map { JudgeMemory.Word(at: $0.at, len: $0.len, text: $0.text, upos: $0.upos) }
            }
            let tagged = words ?? []
            let got = await OrdinaryLeave.revise(
                [judged], changes: [change], in: text, uses: uses, language: language, options: step.vocabulary
            ) { tagged }[0]?.verdict ?? verdict
            let said = OrdinaryLeave.said(range, in: text, words: tagged)
            let why = OrdinaryLeave.kept(
                change, verdict: verdict, said: said, uses: uses, language: language)?.rawValue ?? "ordinary"
            let ordinary = OrdinaryLeave.ordinary(change.was, language: language)
            if got != verdict { moved += 1 }
            let ok = (row.want.map { $0 == got.rawValue } ?? true) && (row.why.map { $0 == why } ?? true)
                && (row.ordinary.map { $0 == ordinary } ?? true)
            if ok { expected += 1 }
            print("\(ok ? "✓" : "✗") \(row.id) \(language) \"\(change.was)\" -> \(row.term)"
                + " \(verdict.rawValue) -> \(got.rawValue) (\(why); ordinary \(ordinary ? "yes" : "no"))"
                + (ok ? "" : " want \(row.want ?? got.rawValue) (\(row.why ?? why);"
                    + " ordinary \(row.ordinary.map { $0 ? "yes" : "no" } ?? "any"))"))
        }
        print("\(expected)/\(rows.count) as expected")
        print("moved \(moved)")
        return expected == rows.count ? 0 : 1
    }
}
