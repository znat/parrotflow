import Foundation
import MLX
import MLXLLM
import MLXLMCommon

protocol JudgeScoring: Sendable {
    func judgeYes(_ prompt: String) async throws -> Double
}

/// The term judge: a LoRA adapter on the sentence model, so one base sits in
/// memory. The adapter is on only inside `judgeYes`. Off, boundary readings and
/// context spelling score bit-identical to a model that never loaded it.
extension SentenceReadings: JudgeScoring {

    struct Judge {
        let adapter: LoRAContainer
        let yes: Int
        let no: Int
    }

    enum JudgeFailure: LocalizedError {
        case notLoaded
        case notOneToken(String)
        case emptyPrompt

        var errorDescription: String? {
            switch self {
            case .notLoaded:
                return "term judge: no adapter loaded"
            case .notOneToken(let word):
                return "term judge: \"\(word)\" is not one token in this tokenizer"
            case .emptyPrompt:
                return "term judge: the prompt is empty"
            }
        }
    }

    /// Loads `adapter_config.json` and `adapters.safetensors` from `directory`,
    /// as mlx-lm writes them, in place of any adapter loaded before.
    func loadJudge(from directory: URL) async throws {
        let file = try LoRAContainer.from(directory: directory)
        // mlx-swift-lm's QLoRALinear adds the LoRA output without casting it
        // back to bf16 as mlx-lm does, so fp32 weights would run every layer
        // above the first adapted one in fp32.
        let adapter = LoRAContainer(
            configuration: file.configuration,
            parameters: file.parameters.mapValues { $0.asType(.bfloat16) }
        )
        let context = try await context()
        let yes = context.tokenizer.encode(text: " yes", addSpecialTokens: false)
        let no = context.tokenizer.encode(text: " no", addSpecialTokens: false)
        guard yes.count == 1 else { throw JudgeFailure.notOneToken(" yes") }
        guard no.count == 1 else { throw JudgeFailure.notOneToken(" no") }

        judge?.adapter.unload(from: context.model)
        judge = nil
        do {
            try adapter.load(into: context.model)
        } catch {
            adapter.unload(from: context.model)
            throw error
        }
        context.model.setLoRAEnabled(false)
        judge = Judge(adapter: adapter, yes: yes[0], no: no[0])
    }

    /// P(" yes") against P(" no") at the last position of `prompt`, the way
    /// the pilot's `eval.py` reads it.
    ///
    /// Nothing awaits between switching the adapter on and off, so no other
    /// call on this actor can run while it is on.
    func judgeYes(_ prompt: String) async throws -> Double {
        guard judge != nil else { throw JudgeFailure.notLoaded }
        let context = try await context()
        guard let judge else { throw JudgeFailure.notLoaded }
        guard let model = context.model as? Qwen3Model else {
            throw Failure.notQwen(String(describing: type(of: context.model)))
        }
        let ids = context.tokenizer.encode(text: prompt, addSpecialTokens: false)
        guard !ids.isEmpty else { throw JudgeFailure.emptyPrompt }

        model.setLoRAEnabled(true)
        defer { model.setLoRAEnabled(false) }
        let logits = model(MLXArray(ids.map { Int32($0) }, [1, ids.count]), cache: nil)
        let last = logits[0, ids.count - 1].asType(.float32)
        let pair = softmax(stacked([last[judge.yes], last[judge.no]]))
        return Double(pair[0].item(Float.self))
    }
}
