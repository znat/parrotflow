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

/// The app fetches a Core ML package. Here the ONNX graphs are a folder that
/// PARROTFLOW_MODELS names: `syrinx/` and `parakeet/`.
actor SlotModel {
    static let shared = SlotModel()
    enum Failure: Error { case busy }
    static let download = (id: "slot", peakLabel: "")
    static var models: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PARROTFLOW_MODELS"] ?? "no-models", isDirectory: true)
    }
    static var compiledURL: URL { models.appendingPathComponent("syrinx", isDirectory: true) }
    static var tokenizerDirectory: URL { compiledURL }
    static var isCached: Bool {
        ["parse.onnx", "ner.onnx", "weights.bin", "tokenizer.json"].allSatisfy {
            FileManager.default.fileExists(atPath: compiledURL.appendingPathComponent($0).path)
        }
    }
    static func onDisk(progress: (@Sendable (String) -> Void)?) async throws -> Bool {
        guard isCached else { throw NoModel() }
        return false
    }
}

enum ModelDownloads {
    enum State { case installed, failed(String) }
    static func report(_ id: String, _ state: State) {}
    static func failure(_ error: Error, needs: String) -> String { error.localizedDescription }
}

enum RetiredModels {
    enum Name { case syrinx, parrotSyrinx }
    static func prune(_ name: Name, in directory: URL) {}
}

struct SlotProbe {
    static let radius = 12
    struct Slot { func top(_ k: Int) -> [String] { [] } }
    static func load(progress: (@Sendable (String) -> Void)? = nil) async throws -> SlotProbe { throw NoModel() }
    func at(left: String, right: String) throws -> Slot { throw NoModel() }
}

enum NeuralPhonemes {
    static func language(_ code: String) -> MultilingualG2PLanguage? { nil }
    static func of(_ words: [String], language: MultilingualG2PLanguage) async -> [String: String] { [:] }
}

enum JudgeCheckCommand {
    static func loadForVocabulary(_ directory: String?, if wanted: Bool) {}
}
