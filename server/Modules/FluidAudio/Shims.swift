@preconcurrency import CoreML
import Foundation
import OnnxRuntime

// What stands in for the parts of FluidAudio that are Apple only.

public enum Repo: String, Sendable { case parakeetV3 = "FluidInference/parakeet-tdt-0.6b-v3-coreml" }

/// Named by `ASRResult`; the app never fills it.
public enum VocabularyRescorer { public struct RescoringResult: Codable, Sendable {} }

struct AppLogger: Sendable {
    init(category: String) {}
    func debug(_ message: @autoclosure () -> String) {}
    func info(_ message: @autoclosure () -> String) {}
    func notice(_ message: @autoclosure () -> String) {}
    func warning(_ message: @autoclosure () -> String) {}
    func error(_ message: @autoclosure () -> String) {}
}

enum ANEMemoryUtils {
    static func createAlignedArray(
        shape: [NSNumber], dataType: MLMultiArrayDataType, zeroClear: Bool = true
    ) throws -> MLMultiArray { try MLMultiArray(shape: shape, dataType: dataType) }
    static func getElementSize(for type: MLMultiArrayDataType) -> Int { type == .float64 ? 8 : type == .float16 ? 2 : 4 }
}

extension MLMultiArray { func prefetchToNeuralEngine() {} }

extension MLModel {
    func compatPrediction(from input: MLFeatureProvider, options: MLPredictionOptions) async throws -> MLFeatureProvider {
        try prediction(from: input, options: options)
    }
}

public enum MultilingualG2PLanguage: String, CaseIterable, Sendable {
    case americanEnglish = "eng-us"
    case french = "fra"
}

public enum PocketTtsModelPlacement: String, Sendable, Hashable {
    case gpu, ane
    case aneState = "ane-state"
}

extension AsrModels {
    static func optimizedPredictionOptions() -> MLPredictionOptions { MLPredictionOptions() }

    /// `folder` holds nemo128, encoder, decoder and joint `.onnx`, and `vocab.txt`.
    public static func load(_ folder: URL) throws -> AsrModels {
        let nets = try MLModel.parakeet(folder)
        let lines = try String(contentsOf: folder.appendingPathComponent("vocab.txt"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
        let pieces = lines.enumerated().map { at, line in
            (at, line[..<(line.lastIndex(of: " ") ?? line.endIndex)].replacingOccurrences(of: "\u{2581}", with: " "))
        }
        return AsrModels(
            encoder: nets.encoder, preprocessor: nets.mel, decoder: nets.decoder, joint: nets.joint,
            configuration: MLModelConfiguration(),
            vocabulary: Dictionary(uniqueKeysWithValues: pieces.filter { $0.1 != "<blk>" }), version: .v3)
    }
}

/// Silero v6 as FluidAudio's Core ML package runs it: one answer per 256 ms, the
/// noisy-or of eight 32 ms steps.
public actor VadManager {
    static let chunkSize = 4096, sampleRate = 16_000
    private static let step = 512, context = 64
    let config: VadConfig
    private let model: OnnxSession

    public init(_ file: URL) throws {
        model = try OnnxSession(file)
        config = .default
    }

    public func processAudioSamples(_ samples: [Float]) throws -> [VadResult] {
        var state = [Float](repeating: 0, count: 256), before = [Float](repeating: 0, count: Self.context)
        var out: [VadResult] = []
        for start in stride(from: 0, to: samples.count, by: Self.chunkSize) {
            var piece = Array(samples[start ..< min(start + Self.chunkSize, samples.count)])
            if let end = piece.last, piece.count < Self.chunkSize {
                piece += [Float](repeating: end, count: Self.chunkSize - piece.count)
            }
            let began = Date()
            var none: Float = 1
            for at in stride(from: 0, to: Self.chunkSize, by: Self.step) {
                let part = Array(piece[at ..< at + Self.step])
                let made = try model.run([
                    ("input", .floats(before + part, [1, Self.context + Self.step])),
                    ("state", .floats(state, [2, 1, 128])), ("sr", .ints([16_000], [])),
                ], wanting: ["output", "stateN"])
                none *= 1 - made[0].floats[0]
                state = Array(made[1].floats)
                before = Array(part.suffix(Self.context))
            }
            out.append(VadResult(
                probability: 1 - none, isVoiceActive: 1 - none >= config.defaultThreshold,
                processingTime: Date().timeIntervalSince(began), outputState: .initial()))
        }
        return out
    }
}
