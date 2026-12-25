import Foundation

// The part of Apple's NaturalLanguage the text code calls. The tagger has no
// answer. The language guess counts common words: a stand-in, not a proposal.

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
    private static let common: [NLLanguage: Set<String>] = [
        .english: ["the", "a", "an", "and", "is", "are", "to", "of", "in", "it", "that", "this", "we", "you", "i",
                   "for", "on", "with", "was", "be", "have", "not", "at", "my", "can", "do", "from", "will"],
        .french: ["le", "la", "les", "un", "une", "des", "et", "est", "de", "du", "que", "qui", "je", "tu", "il",
                  "nous", "vous", "pour", "dans", "sur", "avec", "pas", "ne", "ce", "se", "en", "au", "mais", "on"],
    ]
    public var languageConstraints: [NLLanguage] = []
    private var words: [String] = []
    public init() {}
    public func processString(_ text: String) {
        words = text.lowercased().split { !$0.isLetter }.map(String.init)
    }
    public func languageHypotheses(withMaximum count: Int) -> [NLLanguage: Double] {
        Dictionary(uniqueKeysWithValues: languageConstraints.map { language in
            (language, Double(words.filter { Self.common[language]?.contains($0) ?? false }.count))
        })
    }
}
