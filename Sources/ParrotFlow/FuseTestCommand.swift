import Foundation

/// `--fuse-test [--cases <file>]` — `TranscriptFusion` over recorded decodes.
///
/// A case holds both decodes as word arrays, the speech segments, and the
/// text the fusion must return: `want` is null when Cohere wrote nothing and
/// the dictation stays Parakeet's.
enum FuseTestCommand {

    private struct Case: Decodable {
        let name: String?
        let wav: String?
        /// `[word, start, end, confidence]`
        let parakeet: [[Value]]
        /// `[word, start, end]`
        let cohere: [[Value]]
        let cohereText: String
        let segments: [[Double]]
        let want: String?

        enum CodingKeys: String, CodingKey {
            case name, wav, parakeet, cohere, segments, want
            case cohereText = "cohere_text"
        }
    }

    private enum Value: Decodable {
        case text(String)
        case number(Double)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .text(try c.decode(String.self)) }
        }

        var text: String? { if case .text(let s) = self { return s }; return nil }
        var number: Double? { if case .number(let d) = self { return d }; return nil }
    }

    static func run(casesPath: String?) -> Int32 {
        let path = casesPath ?? FileManager.default.currentDirectoryPath + "/tests/fusion-cases.json"
        let cases: [Case]
        do {
            cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        } catch {
            print("✗ \(path): \(error.localizedDescription)")
            return 2
        }
        func valid(_ row: [Value], numbers: Int) -> Bool {
            row.count == 1 + numbers && row[0].text != nil && row.dropFirst().allSatisfy { $0.number != nil }
        }
        let malformed = cases.firstIndex {
            !$0.parakeet.allSatisfy { valid($0, numbers: 3) } || !$0.cohere.allSatisfy { valid($0, numbers: 2) }
                || $0.segments.contains { $0.count != 2 }
        }
        if let malformed {
            print("✗ \(path): case \(malformed) has a malformed row. Rows are [word, start, end, confidence],"
                + " [word, start, end] and [start, end], words as strings and the rest as numbers.")
            return 2
        }
        var failed = 0
        var taking = 0
        for (index, c) in cases.enumerated() {
            let got = TranscriptFusion.fuse(
                parakeet: c.parakeet.map {
                    .init(text: $0[0].text ?? "", start: $0[1].number ?? 0, end: $0[2].number ?? 0, confidence: Float($0[3].number ?? 0))
                },
                cohere: c.cohere.map { .init(text: $0[0].text ?? "", start: $0[1].number ?? 0, end: $0[2].number ?? 0, confidence: nil) },
                cohereText: c.cohereText,
                segments: c.segments.map { (start: $0[0], end: $0[1]) }
            )
            if (got?.taken ?? 0) > 0 { taking += 1 }
            guard got?.text != c.want else { continue }
            failed += 1
            print("✗ \(c.name ?? c.wav ?? "case \(index)")")
            print("    want: \(c.want ?? "nil (Parakeet's)")")
            print("    got:  \(got?.text ?? "nil (Parakeet's)")")
        }
        print("\(cases.count - failed)/\(cases.count) cases; \(taking) put Parakeet words back")
        return failed == 0 ? 0 : 1
    }
}
