import Foundation

// The part of Apple's NaturalLanguage the text code calls. The tagger has no
// answer. The language guess is French or English only: see language_weights.py.

public struct NLLanguage: RawRepresentable, Hashable, Sendable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static let english = NLLanguage("en")
    public static let french = NLLanguage("fr")
}

public struct NLTag: RawRepresentable, Hashable, Sendable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public enum NLTagScheme: Sendable { case nameTypeOrLexicalClass, lexicalClass, nameType, lemma }
public enum NLTokenUnit: Sendable { case word, sentence }

public final class NLTagger {
    public struct Options: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let omitWhitespace = Options(rawValue: 1)
        public static let omitPunctuation = Options(rawValue: 2)
        public static let joinNames = Options(rawValue: 4)
        public static let omitOther = Options(rawValue: 8)
    }

    public var string: String?
    public init(tagSchemes: [NLTagScheme]) {}
    @discardableResult
    public func setLanguage(_ language: NLLanguage, range: Range<String.Index>) -> Bool { false }
    public func tag(at index: String.Index, unit: NLTokenUnit, scheme: NLTagScheme) -> (NLTag?, Range<String.Index>) {
        (nil, index ..< index)
    }
    public func enumerateTags(
        in range: Range<String.Index>, unit: NLTokenUnit, scheme: NLTagScheme, options: Options = [],
        using block: (NLTag?, Range<String.Index>) -> Bool
    ) {}
}

public final class NLLanguageRecognizer {
    private static let weights: [Substring: Int] = Dictionary(uniqueKeysWithValues:
        languageWeights.split(separator: "\n").map { line in
            let parts = line.split(separator: " ")
            return (parts[0], Int(parts[1]) ?? 0)
        })

    public var languageConstraints: [NLLanguage] = []
    private var english = 0

    public init() {}

    public func processString(_ text: String) {
        english = 0
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }) {
            let padded = Array("_\(word)_")
            if word.count <= 8 { english += Self.weights["_\(word)_"] ?? 0 }
            for size in 2 ... 4 where size < padded.count {
                for start in 0 ... padded.count - size {
                    english += Self.weights[Substring(String(padded[start ..< start + size]))] ?? 0
                }
            }
        }
    }

    public func languageHypotheses(withMaximum count: Int) -> [NLLanguage: Double] {
        let share = 1 / (1 + exp(-Double(english) / 10))
        return Dictionary(uniqueKeysWithValues: languageConstraints.map {
            ($0, $0 == .english ? share : $0 == .french ? 1 - share : 0)
        })
    }
}
