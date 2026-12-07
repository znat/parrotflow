import Foundation

/// `--judge-check <rows.jsonl> [--judge-adapter <dir>] [--windows <cases.json>] [--out <rows.json>]`
///
/// Scores each row's `prompt` with the term judge, the downloaded adapter
/// unless `--judge-adapter` or the config's `term_judge_adapter:` names a
/// folder. The config's folder is read whether or not `term_judge` is on. Where a row carries the
/// `p_yes` that the pilot's `eval.py` wrote, fails when the median difference
/// reaches 0.01 or when more than 5 rows change side at 0.5, or any of them
/// sits further than 0.07 from it. A side is `p > 0.5`, as in `eval.py`.
/// Both sides' logits are bf16, so near 0.5 P(yes) moves in steps of 0.062,
/// and 1,240 of 1,646 pilot rows match to 4 places.
///
/// With `--windows`, reads those boundaries before the adapter loads, then
/// again after every judge question, and fails on any change.
enum JudgeCheckCommand {

    struct Row: Decodable {
        let id: String?
        let prompt: String
        let pYes: Double?

        enum CodingKeys: String, CodingKey {
            case id, prompt
            case pYes = "p_yes"
        }
    }

    struct Window: Decodable {
        let left: String
        let right: String
        let mark: String?
        let language: String?
    }

    /// For `--judge-adapter <dir>` on the commands that score readings, so
    /// they can be compared with the adapter loaded and off against never
    /// loaded.
    static func preload(_ directory: String?) -> Bool {
        guard let directory else { return true }
        return Blocking.run { () async -> Bool in
            do {
                try await SentenceReadings.shared.loadJudge(from: URL(fileURLWithPath: directory))
                return true
            } catch {
                print("✗ the term judge did not load: \(error.localizedDescription)")
                return false
            }
        }
    }

    /// For `--pipeline` with `term_judge: true`: the adapter in
    /// `directory` (`--judge-adapter`, else `term_judge_adapter:`), else the
    /// download. A failure is printed and the run goes on, and every place is
    /// left as it stands.
    static func loadForVocabulary(_ directory: String?, if wanted: Bool) {
        guard wanted else { return }
        Blocking.run { () async in
            do {
                if let directory {
                    try await SentenceReadings.shared.loadJudge(from: URL(fileURLWithPath: directory))
                } else {
                    try await SentenceReadings.shared.loadJudge()
                }
            } catch {
                print("⚠ the term judge did not load: \(error.localizedDescription)")
            }
        }
    }

    /// `--judge-model [<dir>]`: fetches and checks the downloaded adapter, or
    /// checks `<dir>` as if it were the download. No model is loaded.
    static func model(_ path: String?) -> Int32 {
        Blocking.run { () async -> Int32 in
            do {
                let directory: URL
                if let path {
                    directory = URL(fileURLWithPath: path)
                    try SentenceReadings.verifyJudge(at: directory)
                } else {
                    directory = try await SentenceReadings.judgeDirectory()
                }
                print("✓ term judge adapter at \(directory.path): base and sha256 match")
                return 0
            } catch {
                print("✗ \(error.localizedDescription)")
                return 1
            }
        }
    }

    static func run(adapter: String?, rows path: String, windows: String?, out: String?) -> Int32 {
        Blocking.run { () async -> Int32 in
            do {
                return try await check(adapter: adapter, rows: path, windows: windows, out: out) ? 0 : 1
            } catch {
                print("✗ \(error.localizedDescription)")
                return 1
            }
        }
    }

    private static func check(
        adapter: String?, rows path: String, windows: String?, out: String?
    ) async throws -> Bool {
        let model = SentenceReadings.shared
        let rows = try String(contentsOfFile: path, encoding: .utf8)
            .split(separator: "\n")
            .map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        guard !rows.isEmpty else {
            print("✗ \(path) has no rows")
            return false
        }
        let boundaries = try windows.map {
            try JSONDecoder().decode([Window].self, from: Data(contentsOf: URL(fileURLWithPath: $0)))
        } ?? []
        let config = (try? ConfigStore.load()) ?? Config()
        let transcription = config.transcription
        let configured = config.judgeAdapter?.path
        if adapter == nil, let configured { print("term judge adapter from term_judge_adapter: \(configured)") }
        let adapter = adapter ?? configured

        func reading(_ window: Window) async -> [Double]? {
            let marks = transcription.marks(for: window.language ?? "en")
            let found = window.mark.flatMap { $0.isEmpty ? nil : $0 }
                ?? SentenceProbeCommand.found(in: window.left, marks: marks)
            return try? await model.read(
                left: window.left, right: window.right, found: found, marks: marks
            ).map(\.mean)
        }

        try await model.prepare()
        var never: [[Double]?] = []
        for window in boundaries { never.append(await reading(window)) }
        if let adapter {
            try await model.loadJudge(from: URL(fileURLWithPath: adapter))
        } else {
            try await model.loadJudge()
        }

        var answers: [(p: Double, ms: Double)] = []
        var changed = 0
        for (i, row) in rows.enumerated() {
            let start = DispatchTime.now().uptimeNanoseconds
            let p = try await model.judgeYes(row.prompt)
            answers.append((p, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6))
            if !boundaries.isEmpty, await reading(boundaries[i % boundaries.count]) != never[i % boundaries.count] {
                changed += 1
            }
        }
        for (window, before) in zip(boundaries, never) {
            if await reading(window) != before { changed += 1 }
        }

        let median = { (values: [Double]) in values.sorted()[values.count / 2] }
        print("\(rows.count) questions, median \(String(format: "%.1f", median(answers.map(\.ms)))) ms")
        var pass = true
        let compared = zip(rows, answers).compactMap { row, answer in
            row.pYes.map { (row: row, python: $0, swift: answer.p) }
        }
        if !compared.isEmpty {
            let gaps = compared.map { abs($0.swift - $0.python) }
            let flips = compared.filter { ($0.swift > 0.5) != ($0.python > 0.5) }
            print("P(yes) against the reference on \(compared.count): max |Δ| "
                + String(format: "%.4f, median %.5f", gaps.max() ?? 0, median(gaps))
                + ", \(flips.count) change side at 0.5")
            for flip in flips {
                print("  \(flip.row.id ?? "?")  python \(flip.python)  swift "
                    + String(format: "%.4f", flip.swift))
            }
            pass = median(gaps) < 0.01 && flips.count <= 5
                && flips.allSatisfy { abs($0.python - 0.5) <= 0.07 }
        }
        if !boundaries.isEmpty {
            print("boundary readings with the adapter loaded and off: \(changed) of "
                + "\(rows.count + boundaries.count) reads differ from never loaded")
            pass = pass && changed == 0
        }

        if let out {
            let json = zip(rows, answers).map { row, answer -> [String: Any] in
                ["id": row.id ?? "", "p_yes": answer.p, "ms": answer.ms]
            }
            try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
                .write(to: URL(fileURLWithPath: out))
        }
        print(pass ? "✓ term judge" : "✗ term judge")
        return pass
    }
}
