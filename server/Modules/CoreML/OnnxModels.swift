import Foundation
import OnnxRuntime

func input(_ name: String, _ from: MLFeatureProvider) throws -> MLMultiArray {
    guard let array = from.featureValue(for: name)?.multiArrayValue else { throw OnnxError.missing(name) }
    return array
}

private func answer(_ arrays: [String: MLMultiArray]) throws -> MLFeatureProvider {
    try MLDictionaryFeatureProvider(dictionary: arrays)
}

/// Rows cut short, or made longer with zeros.
private func rows(_ values: [Float], _ count: Int, from: Int, to: Int) -> [Float] {
    if from == to { return values }
    var out = [Float](repeating: 0, count: count * to)
    for row in 0..<count {
        for k in 0..<min(from, to) { out[row * to + k] = values[row * from + k] }
    }
    return out
}

extension MLModel {
    /// The parser. Its graphs take any length, so the padding stays out and is
    /// put back as zeros. The adapters are already inside `parse.onnx`.
    public convenience init(contentsOf url: URL, configuration: MLModelConfiguration) throws {
        let session = try OnnxSession(url.appendingPathComponent("\(configuration.functionName ?? "parse").onnx"))
        self.init(inputs: ["input_ids", "attention_mask"]) { from in
            let ids = try input("input_ids", from), mask = try input("attention_mask", from)
            let real = mask.ints.reduce(0) { $0 + Int($1) }
            let made = try session.run([
                ("input_ids", .ints(ids.ints.prefix(real).map(Int64.init), [1, real])),
                ("attention_mask", .ints([Int64](repeating: 1, count: real), [1, real])),
            ])
            var arrays: [String: MLMultiArray] = [:]
            for (name, output) in zip(session.outputs, made) {
                let long = ids.shape[1].intValue, width = output.shape[2]
                arrays[name] = try MLMultiArray(
                    Array(output.floats) + [Float](repeating: 0, count: (long - real) * width), shape: [1, long, width])
            }
            return try answer(arrays)
        }
    }

    /// The four models FluidAudio loads for Parakeet v3, from the ONNX export.
    public static func parakeet(_ folder: URL) throws -> (mel: MLModel, encoder: MLModel, decoder: MLModel, joint: MLModel) {
        func open(_ name: String) throws -> OnnxSession { try OnnxSession(folder.appendingPathComponent("\(name).onnx")) }
        let melNet = try open("nemo128"), encoderNet = try open("encoder"), decoderNet = try open("decoder"), jointNet = try open("joint")

        let mel = MLModel(inputs: ["audio_signal", "audio_length"]) { from in
            let sound = try input("audio_signal", from), length = try input("audio_length", from)
            let made = try melNet.run([
                ("waveforms", .floats(sound.floats, [1, sound.count])), ("waveforms_lens", .ints([Int64(length.ints[0])], [1])),
            ], wanting: ["features", "features_lens"])
            return try answer([
                "mel": MLMultiArray(Array(made[0].floats), shape: made[0].shape),
                "mel_length": MLMultiArray([Int32(made[1].ints[0])], shape: [1]),
            ])
        }
        let encoder = MLModel(inputs: ["mel", "mel_length"]) { from in
            // Always a 15 s window. What follows the sound is masked, so leaving it out gives the same frames in less time.
            let mel = try input("mel", from), length = try input("mel_length", from)
            let bands = mel.shape[1].intValue, wide = mel.shape[2].intValue
            let kept = min(wide, (Int(length.ints[0]) + 64) / 8 * 8 + 1)
            let made = try encoderNet.run([
                (encoderNet.inputs[0], .floats(rows(mel.floats, bands, from: wide, to: kept), [1, bands, kept])),
                (encoderNet.inputs[1], .ints([Int64(length.ints[0])], [1])),
            ])
            let size = made[0].shape[1], steps = (wide + 7) / 8
            return try answer([
                "encoder": MLMultiArray(rows(Array(made[0].floats), size, from: made[0].shape[2], to: steps), shape: [1, size, steps]),
                "encoder_length": MLMultiArray([Int32(made[1].ints[0])], shape: [1]),
            ])
        }
        let decoder = MLModel(inputs: ["targets", "target_length", "h_in", "c_in"]) { from in
            let made = try decoderNet.run([
                ("targets", .shorts(try input("targets", from).ints, [1, 1])),
                ("input_states_1", .floats(try input("h_in", from).floats, [2, 1, 640])),
                ("input_states_2", .floats(try input("c_in", from).floats, [2, 1, 640])),
            ], wanting: ["decoder", "output_states_1", "output_states_2"])
            return try answer([
                "decoder": MLMultiArray(Array(made[0].floats), shape: [1, 640, 1]),
                "h_out": MLMultiArray(Array(made[1].floats), shape: [2, 1, 640]),
                "c_out": MLMultiArray(Array(made[2].floats), shape: [2, 1, 640]),
            ])
        }
        let joint = MLModel(inputs: ["encoder_step", "decoder_step"]) { from in
            let made = try jointNet.run([
                ("encoder_outputs", .floats(try input("encoder_step", from).floats, [1, 1024, 1])),
                ("decoder", .floats(try input("decoder_step", from).floats, [1, 1, 640])),
            ], wanting: ["outputs"])
            return Joint(Array(made[0].floats))
        }
        return (mel, encoder, decoder, joint)
    }
}

/// `JointDecisionv3`: 8193 token scores, then one score per jump length.
private struct Joint: MLFeatureProvider {
    static let tokens = 8193, top = 64
    let scores: [Float]
    init(_ scores: [Float]) { self.scores = scores }

    var featureNames: Set<String> { ["token_id", "token_prob", "duration", "top_k_ids", "top_k_logits"] }

    private func best(_ range: Range<Int>) -> Int {
        var at = range.lowerBound
        for k in range where scores[k] > scores[at] { at = k }
        return at - range.lowerBound
    }

    private var ranked: ArraySlice<Int> {
        (0 ..< Self.tokens).sorted { scores[$0] > scores[$1] }.prefix(Self.top)
    }

    func featureValue(for name: String) -> MLFeatureValue? {
        let made: MLMultiArray?
        switch name {
        case "token_id": made = try? MLMultiArray([Int32(best(0 ..< Self.tokens))], shape: [1, 1, 1])
        case "token_prob":
            let highest = scores[best(0 ..< Self.tokens)]
            let sum = scores.prefix(Self.tokens).reduce(Float(0)) { $0 + expf($1 - highest) }
            made = try? MLMultiArray([1 / sum], shape: [1, 1, 1])
        case "duration": made = try? MLMultiArray([Int32(best(Self.tokens ..< scores.count))], shape: [1, 1, 1])
        case "top_k_ids": made = try? MLMultiArray(ranked.map(Int32.init), shape: [1, 1, 1, Self.top])
        case "top_k_logits": made = try? MLMultiArray(ranked.map { scores[$0] }, shape: [1, 1, 1, Self.top])
        default: made = nil
        }
        return made.map(MLFeatureValue.init(multiArray:))
    }
}
