import CoreML
import FluidAudio
import Foundation
import Llama

// Where the app would fetch a Core ML or MLX package, the server reads a folder
// that PARROTFLOW_MODELS names: `parakeet/`, `syrinx/`, `silero_vad.onnx`, `qwen.gguf`.

/// Named from inside a type that has its own `kill`.
enum PosixKill {
    static func send(_ pid: Int32, _ number: Int32) -> Int32 { kill(pid, number) }
}

enum ServerModels {
    static var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PARROTFLOW_MODELS"] ?? "models", isDirectory: true)
    }
}

struct NoModel: LocalizedError { var errorDescription: String? { "no such model on the server" } }

/// The stored part of `Transcriber` that fetches and loads.
@available(macOS 14, *)
extension Transcriber {
    func loadModels() async throws -> AsrModels {
        try AsrModels.load(ServerModels.folder.appendingPathComponent("parakeet", isDirectory: true))
    }

    func loadVad() async throws -> VadManager? {
        try VadManager(ServerModels.folder.appendingPathComponent("silero_vad.onnx"))
    }

    func warmSoundModel() {}

    static func read(_ url: URL, require16kMono: Bool = false) -> (samples: [Float], is16kMono: Bool)? {
        guard let samples = Wav.samples(url) else { return nil }
        return (samples, true)
    }
}

extension AsrManager {
    func transcribe(_ url: URL, decoderState: inout TdtDecoderState) async throws -> ASRResult {
        try await transcribe(Wav.samples(url) ?? [], decoderState: &decoderState)
    }
}

enum Wav {
    /// 16 kHz, mono, 16-bit. Anything else is nil.
    static func samples(_ url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let bytes = [UInt8](data)
        func number(_ at: Int, _ size: Int) -> Int { (0 ..< size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        var at = 12, format = false
        while at + 8 <= bytes.count {
            let name = String(decoding: bytes[at ..< at + 4], as: UTF8.self), size = number(at + 4, 4)
            if name == "fmt ", at + 24 <= bytes.count {
                format = number(at + 10, 2) == 1 && number(at + 12, 4) == 16_000 && number(at + 22, 2) == 16
            }
            if name == "data", format {
                let end = min(bytes.count, at + 8 + size)
                return stride(from: at + 8, to: end - 1, by: 2).map {
                    Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768
                }
            }
            at += 8 + size + size % 2
        }
        return nil
    }
}

/// The same numbers as the app's Qwen file, under llama.cpp.
actor SentenceReadings: JudgeScoring {
    static let shared = SentenceReadings()
    private var model: Llama?
    private var refused = false

    var isLoaded: Bool { model != nil }
    var vectorsReady: Bool { false }

    func prepare(progress: (@Sendable (String) -> Void)? = nil) async throws {
        guard model == nil else { return }
        model = try Llama(ServerModels.folder.appendingPathComponent("qwen.gguf"))
    }

    func warm() {
        guard model == nil, !refused else { return }
        do { try load() } catch {
            refused = true
            Log.write("sentence readings: \(error.localizedDescription)")
        }
    }

    private func load() throws { model = try Llama(ServerModels.folder.appendingPathComponent("qwen.gguf")) }

    func read(left: String, right: String, found: String, marks: [String]) async throws -> [Score] {
        guard let model else { throw NoModel() }
        guard let built = Self.build(left: left, right: right, found: found, marks: marks) else { throw NoModel() }
        let prefix = try model.tokens(built.prefix)
        let fulls = try built.continuations.map { try model.tokens(built.prefix + $0) }
        let starts = fulls.map { full in max(1, min(zip(full, prefix).prefix { $0.0 == $0.1 }.count, full.count - 1)) }
        let sums = try model.score(fulls, from: starts)
        return Self.readings(found: found, marks: marks).enumerated().map { i, reading in
            let count = fulls[i].count - starts[i]
            return Score(
                key: reading.key, mean: sums[i] / Double(count), tokens: count, retokenised: starts[i] != prefix.count)
        }
    }

    func totals(prefix: String, continuations: [String], budget: TimeInterval) async throws -> [Double] {
        guard let model else { throw NoModel() }
        let deadline = Date().addingTimeInterval(budget)
        let newline = try model.tokens("\n").last ?? 0
        let bare = try model.tokens(prefix)
        let lead = [Int32](repeating: newline, count: (64 - bare.count % 64) % 64)
        var totals: [Double] = []
        for continuation in continuations {
            guard Date() < deadline else { break }
            let full = lead + (try model.tokens(prefix + continuation))
            let from = max(1, zip(full, lead + bare).prefix { $0.0 == $0.1 }.count)
            totals.append(from < full.count ? try model.score([full], from: [from])[0] : 0)
        }
        return totals
    }

    private var answers: (yes: Int32, no: Int32)?

    func warmJudge(from local: URL? = nil) async {
        do { try await loadJudge() } catch { Log.write("term judge: \(error.localizedDescription)") }
    }

    func loadJudge() async throws {
        guard answers == nil else { return }
        try await prepare()
        guard let model else { throw NoModel() }
        try model.adapter(ServerModels.folder.appendingPathComponent("judge.gguf"))
        let yes = try model.tokens(" yes"), no = try model.tokens(" no")
        guard yes.count == 1, no.count == 1 else { throw NoModel() }
        answers = (yes[0], no[0])
    }

    func loadJudge(from directory: URL) async throws { throw NoModel() }

    func judgeYes(_ prompt: String) async throws -> Double {
        guard let model, let answers else { throw NoModel() }
        return try model.judge(model.tokens(prompt), yes: answers.yes, no: answers.no)
    }

    func judgeRefusal(for format: TermJudge.Format) -> String? {
        guard answers != nil else { return "no adapter loaded" }
        return format == Self.judgeFormat ? nil : "the server's adapter answers the \(Self.judgeFormat.rawValue) prompt"
    }

    // The word vectors read layers llama.cpp does not give.
    func pooled(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> Pooled { throw NoModel() }
    func meanState(of sentences: [String]) async throws -> [Float] { throw NoModel() }
    func vector(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> [Float] { throw NoModel() }
}

actor SlotModel {
    static let shared = SlotModel()
    enum Failure: Error { case busy }
    static let download = (id: "slot", peakLabel: "")
    static var compiledURL: URL { ServerModels.folder.appendingPathComponent("syrinx", isDirectory: true) }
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
    enum State { case installed, loading, downloading(percent: Int?), failed(String) }
    static func report(_ id: String, _ state: State) {}
    static func failure(_ error: Error, needs: String) -> String { error.localizedDescription }
}

struct ModelDownload {
    enum Group { case sound, language }
    let id: String, name: String, megabytes: Int, peak: Int, group: Group, blocking: Bool, costOfFailure: String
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
