import Foundation

/// What a `returns: json` transform that declares `readings: true` gets as `readings`.
struct ReadingsField: Encodable, Sendable {
    struct Boundary: Encodable, Sendable {
        /// Character offset of the mark in the envelope's `text`.
        let at: Int
        let mark: String
        /// Character offset of the capital or digit after it.
        let wordAt: Int
        /// Per-token mean log-probability of each reading, by `SentenceReadings` key.
        let means: [String: Double]
        let winner: String
        /// Whether the last word before the mark hangs off a word after it,
        /// in a parse of the text with every boundary joined. Nil without that parse.
        let attachesAcross: Bool?

        enum CodingKeys: String, CodingKey, CaseIterable {
            case at, mark, wordAt = "word_at", means, winner, attachesAcross = "attaches_across"
        }
    }

    let language: String
    let boundaries: [Boundary]
    /// Why there are no readings when there should be some.
    let missing: String?

    enum CodingKeys: String, CodingKey, CaseIterable { case language, boundaries, missing }

    /// Every boundary where a sentence mark is followed by a capital or a
    /// digit, read after the doubled-stop collapse, one padded batch per
    /// boundary. `word. lowercase` is `sentence_repair`'s periods rule.
    ///
    /// Never loads the model.
    @available(macOS 14, *)
    static func of(_ text: String, language: String, config: Config, stage: String) async -> ReadingsField {
        func missing(_ reason: String) -> ReadingsField {
            Log.write("pipeline: \(stage) runs without the sentence readings — \(reason)")
            return ReadingsField(language: language, boundaries: [], missing: reason)
        }
        guard SentenceJoin.languages.contains(language) else {
            return missing("they are read in English and French only")
        }
        let (collapsed, from) = Pipeline.collapsingDoubledStopMapped(text)
        let marks = config.transcription.marks(for: language)
        let found = SentenceJoin.boundaries(
            in: collapsed, scanning: SentenceJoin.scanned(marks), refusing: config.abbreviations
        ).filter {
            let first = collapsed[$0.next.lowerBound]
            return first.isUppercase || first.isNumber
        }
        guard !found.isEmpty else {
            return ReadingsField(language: language, boundaries: [], missing: nil)
        }
        guard await SentenceReadings.shared.isLoaded else {
            return missing("the sentence model is not in memory yet")
        }
        let across = await attachesAcross(collapsed, at: found, language: language, stage: stage)
        var out: [Boundary] = []
        for (k, boundary) in found.enumerated() {
            let mark = String(boundary.mark)
            let scores: [SentenceReadings.Score]
            do {
                scores = try await SentenceReadings.shared.read(
                    left: String(collapsed[..<boundary.at]),
                    right: String(collapsed[boundary.next.lowerBound...]),
                    found: mark, marks: marks
                )
            } catch {
                return missing(error.localizedDescription)
            }
            guard let best = SentenceJoin.winner(of: scores),
                  scores.allSatisfy({ $0.mean.isFinite }) else {
                return missing("a reading that is not a number")
            }
            out.append(Boundary(
                at: from[collapsed.distance(from: collapsed.startIndex, to: boundary.at)],
                mark: mark,
                wordAt: from[collapsed.distance(from: collapsed.startIndex, to: boundary.next.lowerBound)],
                means: Dictionary(scores.map { ($0.key, $0.mean) }) { first, _ in first },
                winner: best.key,
                attachesAcross: across?[k]
            ))
        }
        return ReadingsField(language: language, boundaries: out, missing: nil)
    }

    /// Per boundary, whether the last word before it hangs off a word after
    /// it and is not a reparandum, or nil for the boundary without such a word.
    /// Nil when the joined text has no parse. Parsing the text as cut instead
    /// lost most of what this catches.
    @available(macOS 14, *)
    static func attachesAcross(
        _ text: String, at found: [SentenceJoin.Boundary], language: String, stage: String
    ) async -> [Bool?]? {
        var joined = "", cuts: [Int] = [], cursor = text.startIndex
        for boundary in found {
            joined += text[cursor..<boundary.at]
            while joined.last?.isWhitespace == true { joined.removeLast() }
            cuts.append(joined.count)
            joined += " " + text[boundary.next.lowerBound].lowercased()
            cursor = text.index(after: boundary.next.lowerBound)
        }
        joined += text[cursor...]
        guard let parse = await SyrinxParser.field(
            for: joined, language: language, stage: "\(stage) (joined)", vectors: false
        ) else { return nil }
        let words = parse.words
        return cuts.map { cut in
            guard let last = words.lastIndex(where: {
                $0.at < cut && $0.text.contains { $0.isLetter || $0.isNumber }
            }) else { return nil }
            let word = words[last]
            return word.head > 0 && words[word.head - 1].at >= cut && word.deprel != "reparandum"
        }
    }
}

extension ReadingsField: EnvelopeDescribed {
    static let schemaName = "Readings"
    static func field(_ key: CodingKeys) -> EnvelopeField {
        switch key {
        case .language: return .required(.string)
        case .boundaries: return .required(.array(.type(Boundary.self)))
        case .missing: return .optional(.string)
        }
    }
}

extension ReadingsField.Boundary: EnvelopeDescribed {
    static let schemaName = "Boundary"
    static func field(_ key: CodingKeys) -> EnvelopeField {
        switch key {
        case .at, .wordAt: return .required(.integer)
        case .mark, .winner: return .required(.string)
        case .means: return .required(.map(.number))
        case .attachesAcross: return .optional(.boolean)
        }
    }
}
