import CLlama
import Foundation

/// One GGUF model under llama.cpp. Not safe to call from two threads at once.
public final class Llama: @unchecked Sendable {
    public struct Failure: LocalizedError { public let errorDescription: String? }

    public init(_ model: URL) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["PARROTFLOW_LLAMA"] else {
            throw Failure(errorDescription: "PARROTFLOW_LLAMA does not name the llama.cpp folder")
        }
        let threads = Int32(environment["PARROTFLOW_THREADS"] ?? "") ?? 0
        let gpu: Int32 = environment["PARROTFLOW_GPU"] == "1" ? 1 : 0
        try Self.attempt { llm_shim_open(folder, model.path, threads, gpu, $0, $1) }
    }

    private static func attempt(_ call: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        var why = [CChar](repeating: 0, count: 1024)
        if why.withUnsafeMutableBufferPointer({ call($0.baseAddress!, $0.count) }) != 0 {
            throw Failure(errorDescription: "llama.cpp: " + String(cString: why))
        }
    }

    /// Qwen's tokenizer reads composed characters. llama.cpp does not compose them.
    public func tokens(_ text: String) throws -> [Int32] {
        let text = text.precomposedStringWithCanonicalMapping
        var out = [Int32](repeating: 0, count: text.utf8.count + 8)
        let count = llm_shim_tokens(text, &out, Int32(out.count))
        guard count >= 0 else { throw Failure(errorDescription: "llama.cpp could not read the text") }
        return Array(out.prefix(Int(count)))
    }

    public func adapter(_ file: URL) throws {
        try Self.attempt { llm_shim_adapter(file.path, $0, $1) }
    }

    /// P(yes) against P(no) after the prompt, with the adapter on.
    public func judge(_ prompt: [Int32], yes: Int32, no: Int32) throws -> Double {
        var chance = 0.0
        try Self.attempt { llm_shim_judge(prompt, Int32(prompt.count), yes, no, &chance, $0, $1) }
        return chance
    }

    /// log P of each text's tokens from `from` on, summed.
    public func score(_ texts: [[Int32]], from: [Int]) throws -> [Double] {
        guard let first = texts.first else { return [] }
        let shortest = texts.map(\.count).min() ?? 0
        let same = (0 ..< shortest).prefix { at in texts.allSatisfy { $0[at] == first[at] } }.count
        var sums = [Double](repeating: 0, count: texts.count)
        try Self.attempt {
            llm_shim_score(
                texts.flatMap { $0 }, texts.map { Int32($0.count) }, from.map(Int32.init), Int32(texts.count),
                Int32(same), &sums, $0, $1)
        }
        return sums
    }
}
