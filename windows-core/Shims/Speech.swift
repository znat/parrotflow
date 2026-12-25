import Foundation
import OnnxRuntime

/// Parakeet v3 over ONNX Runtime: the greedy decode, one clip under 15 s.
final class Speech {
    struct Token { let piece: String; let at: Int; let score: Float }
    struct Heard { let tokens: [Token]; let ms: [Double] }

    private static let blank = 8192, maxSymbols = 10, stateSize = 2 * 640
    private let mel: OnnxSession, encoder: OnnxSession, joint: OnnxSession
    private let pieces: [String]

    init(_ folder: URL) throws {
        mel = try OnnxSession(folder.appendingPathComponent("nemo128.onnx"))
        encoder = try OnnxSession(folder.appendingPathComponent("encoder-model.int8.onnx"))
        joint = try OnnxSession(folder.appendingPathComponent("decoder_joint-model.int8.onnx"))
        pieces = try String(contentsOf: folder.appendingPathComponent("vocab.txt"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map { line in String(line[..<(line.lastIndex(of: " ") ?? line.endIndex)]) }
    }

    func hear(_ samples: [Float]) throws -> Heard {
        var marks = [DispatchTime.now().uptimeNanoseconds]
        let sound = try mel.run([
            ("waveforms", .floats(samples, [1, samples.count])),
            ("waveforms_lens", .ints([Int64(samples.count)], [1])),
        ], wanting: ["features", "features_lens"])
        marks.append(DispatchTime.now().uptimeNanoseconds)

        let encoded = try encoder.run([
            (encoder.inputs[0], .floats(Array(sound[0].floats), sound[0].shape)),
            (encoder.inputs[1], .ints(sound[1].ints.map(Int64.init), [1])),
        ])
        marks.append(DispatchTime.now().uptimeNanoseconds)

        let frames = encoded[0].floats, width = encoded[0].shape[1], steps = encoded[0].shape[2]
        let count = encoded[1].ints[0]
        var state = [[Float]](repeating: [Float](repeating: 0, count: Self.stateSize), count: 2)
        var last = Int32(Self.blank), at = 0, here = 0
        var tokens: [Token] = []
        while at < count {
            let frame = (0 ..< width).map { frames[$0 * steps + at] }
            let out = try joint.run([
                ("encoder_outputs", .floats(frame, [1, width, 1])),
                ("targets", .shorts([last], [1, 1])), ("target_length", .shorts([1], [1])),
                ("input_states_1", .floats(state[0], [2, 1, 640])),
                ("input_states_2", .floats(state[1], [2, 1, 640])),
            ], wanting: ["outputs", "output_states_1", "output_states_2"])
            let scores = out[0].floats
            var token = 0
            for k in 0 ... Self.blank where scores[k] > scores[token] { token = k }
            var skip = 0
            let jumps = Self.blank + 1
            for k in 0 ..< scores.count - jumps where scores[jumps + k] > scores[jumps + skip] { skip = k }
            if token != Self.blank {
                let sum = (0 ... Self.blank).reduce(Float(0)) { $0 + expf(scores[$1] - scores[token]) }
                tokens.append(Token(piece: pieces[token], at: at, score: 1 / sum))
                last = Int32(token)
                state = [Array(out[1].floats), Array(out[2].floats)]
                here += 1
            }
            if skip == 0, token == Self.blank || here >= Self.maxSymbols { skip = 1 }
            if skip > 0 {
                at += skip
                here = 0
            }
        }
        marks.append(DispatchTime.now().uptimeNanoseconds)
        return Heard(tokens: tokens, ms: zip(marks, marks.dropFirst()).map { Double($1 - $0) / 1e6 })
    }

    static func text(_ tokens: [Token]) -> String {
        tokens.map(\.piece).joined().replacingOccurrences(of: "\u{2581}", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 16 kHz, mono, 16-bit.
    static func samples(_ url: URL) throws -> [Float] {
        struct Unreadable: LocalizedError { let errorDescription: String? }
        let bytes = [UInt8](try Data(contentsOf: url))
        func number(_ at: Int, _ size: Int) -> Int { (0 ..< size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        var at = 12, format = false
        while at + 8 <= bytes.count {
            let name = String(decoding: bytes[at ..< at + 4], as: UTF8.self), size = number(at + 4, 4)
            if name == "fmt " {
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
        throw Unreadable(errorDescription: "\(url.lastPathComponent) is not 16 kHz mono 16-bit WAV")
    }
}

/// `--dictate <items.json>`: `[{"id", "wav" | "text"}]` to the text the app would
/// paste, one JSON line each. The config is the one in PARROTFLOW_CONFIG_DIR.
enum DictateCommand {
    struct Item: Decodable { let id: String; let wav: String?; let text: String? }
    struct Line: Encodable {
        let id: String, heard: String, final: String
        let low: Float?
        let speechMs: [Double], textMs: Double
    }

    static func run(_ path: String) -> Int32 {
        do {
            let list = URL(fileURLWithPath: path)
            let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: list))
            let config = try ConfigStore.load()
            let started = Date()
            var speech: Speech?
            if items.contains(where: { $0.wav != nil }) {
                speech = try Speech(SlotModel.models.appendingPathComponent("parakeet", isDirectory: true))
            }
            let speechSeconds = Date().timeIntervalSince(started)
            let reason = Blocking.run { () async -> String in
                do {
                    _ = try await SyrinxParser.shared.prepare()
                    return ""
                } catch { return error.localizedDescription }
            }
            let summary: [String: Any] = [
                "onnxruntime": OnnxSession.isLoaded ? OnnxSession.version : "none", "speech_load_s": speechSeconds,
                "load_s": Date().timeIntervalSince(started), "syrinx": reason.isEmpty ? "loaded" : reason,
            ]
            print(String(decoding: try JSONSerialization.data(withJSONObject: summary, options: .sortedKeys), as: UTF8.self))
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            for item in items {
                var heard = Speech.Heard(tokens: [], ms: [])
                if let wav = item.wav, let speech {
                    let url = URL(fileURLWithPath: wav, relativeTo: list.deletingLastPathComponent())
                    heard = try speech.hear(Speech.samples(url))
                }
                let raw = item.text ?? Speech.text(heard.tokens)
                let began = Date()
                let final = Blocking.run { await Replacements.apply(to: raw, config: config, app: nil) }
                print(String(decoding: try encoder.encode(Line(
                    id: item.id, heard: raw, final: final, low: heard.tokens.map(\.score).min(),
                    speechMs: heard.ms, textMs: Date().timeIntervalSince(began) * 1000)), as: UTF8.self))
            }
            return 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }
}
