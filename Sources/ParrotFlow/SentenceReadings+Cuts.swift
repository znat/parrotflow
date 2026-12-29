import Foundation
import MLX
import MLXLLM

/// Whether a text reads better without the words a `WordTagger` cuts.
///
/// Each cut is scored on the summed log-probability of the next 8 kept words,
/// against the cut words followed by those same 8. 74 ms median per text with a
/// cut, 1.7B 4-bit on an M-series Mac.
@available(macOS 14, *)
extension SentenceReadings {

    static let cutTail = 8

    /// Words read before a cut. The measurement never went past 57.
    static let cutHead = 60

    /// The same cut scored up to 0.6 apart, one row against a padded batch.
    static let cutMargin: Float = 1

    /// The runs whose removal is clearly likelier than the words staying.
    /// Throws when the model is not in memory.
    func keeping(_ cuts: WordTagger.Cuts, lead: String) async throws -> [Range<Int>] {
        guard isLoaded else {
            warm()
            throw Failure.notLoaded
        }
        let context = try await context()
        guard let model = context.model as? Qwen3Model else {
            throw Failure.notQwen(String(describing: type(of: context.model)))
        }
        func ids(_ words: [String]) -> [Int] {
            words.isEmpty ? []
                : context.tokenizer.encode(text: words.map { " " + $0 }.joined(), addSpecialTokens: false)
        }
        func passing(_ runs: [Range<Int>]) -> [Range<Int>] {
            let gone = Set(runs.joined())
            return runs.filter { run in
                let head = (0 ..< run.lowerBound).filter { !gone.contains($0) }.suffix(Self.cutHead)
                let tail = (run.upperBound ..< cuts.words.count).filter { !gone.contains($0) }.prefix(Self.cutTail)
                let prefix = context.tokenizer.encode(
                    text: lead + head.map { " " + cuts.words[$0] }.joined(), addSpecialTokens: false)
                let after = tail.map { cuts.words[$0] }
                let without = Self.sum(ids(after), after: prefix, model: model)
                let with = Self.sum(ids(cuts.words[run] + after), after: prefix, model: model)
                return without >= with + Self.cutMargin
            }
        }
        // A refused cut stays in the text, so the others are scored again with it.
        var runs = cuts.runs
        while true {
            let kept = passing(runs)
            if kept.count == runs.count || kept.isEmpty { return kept }
            runs = kept
        }
    }

    private static func sum(_ ids: [Int], after prefix: [Int], model: Qwen3Model) -> Float {
        guard !ids.isEmpty, !prefix.isEmpty else { return 0 }
        let all = prefix + ids
        let logits = model(MLXArray(all.map { Int32($0) }, [1, all.count]), cache: nil)
        let slice = logits[0, (prefix.count - 1) ..< (all.count - 1)].asType(.float32)
        let targets = MLXArray(ids.map { Int32($0) }, [ids.count, 1])
        return (takeAlong(slice, targets, axis: 1) - logSumExp(slice, axis: 1, keepDims: true)).sum().item(Float.self)
    }
}
