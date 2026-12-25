import FluidAudio
import Foundation

// Every model answers as it does before it is downloaded.

struct NoModel: LocalizedError {
    var errorDescription: String? { "no model in this build" }
}

actor SentenceReadings: JudgeScoring {
    static let shared = SentenceReadings()
    var isLoaded: Bool { false }
    func prepare(progress: (@Sendable (String) -> Void)? = nil) async throws { throw NoModel() }
    func warm() {}
    func warmJudge(from local: URL? = nil) async {}
    func loadJudge() async throws { throw NoModel() }
    func loadJudge(from directory: URL) async throws { throw NoModel() }
    func pooled(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> Pooled { throw NoModel() }
    func meanState(of sentences: [String]) async throws -> [Float] { throw NoModel() }
    func judgeYes(_ prompt: String) async throws -> Double { throw NoModel() }
    func judgeRefusal(for format: TermJudge.Format) -> String? { nil }
    func read(left: String, right: String, found: String, marks: [String]) async throws -> [Score] { throw NoModel() }
    func totals(prefix: String, continuations: [String], budget: TimeInterval) async throws -> [Double] {
        throw NoModel()
    }
    func vector(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> [Float] { throw NoModel() }
}

actor SlotModel {
    static let shared = SlotModel()
    static var isCached: Bool { false }
}

struct SlotProbe {
    static let radius = 12
    struct Slot { func top(_ k: Int) -> [String] { [] } }
    static func load(progress: (@Sendable (String) -> Void)? = nil) async throws -> SlotProbe { throw NoModel() }
    func at(left: String, right: String) throws -> Slot { throw NoModel() }
}

final class Parser: @unchecked Sendable {
    let tagNames: [String] = []
    func fits(_ words: [String]) -> Bool { false }
    func analyse(_ words: [String], vectors: Bool = false) throws -> Window? { nil }
}

actor SyrinxParser {
    static let shared = SyrinxParser()
    static let dictationWait: Double = 2.0
    struct Ready { let parser: Parser?; let reason: String }
    func warm() {}
    func ready(within seconds: Double) async -> Ready { Ready(parser: nil, reason: "no model in this build") }
    func prepare(progress: (@Sendable (String) -> Void)? = nil) async throws -> Parser { throw NoModel() }
    static func field(for text: String, language: String, stage: String, vectors: Bool) async -> ParseField? { nil }
}

enum NeuralPhonemes {
    static func language(_ code: String) -> MultilingualG2PLanguage? { nil }
    static func of(_ words: [String], language: MultilingualG2PLanguage) async -> [String: String] { [:] }
}

enum JudgeCheckCommand {
    static func loadForVocabulary(_ directory: String?, if wanted: Bool) {}
}
