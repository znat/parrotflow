import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

/// The sentence model's states after `WordVectors.layer` blocks, for the
/// vocabulary step's vectors. See `WordVectors`.
extension SentenceReadings {

    /// One vector, with the tokens it was pooled from for `--word-vector`.
    struct Pooled {
        let vector: [Float]
        /// Indices into the sentence's own tokens, the sink not counted.
        let picked: [Int]
        let tokens: Int
    }

    /// `language` picks the centre. See `WordVectors.language(of:)`.
    func vector(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> [Float] {
        try await pooled(side, of: word, in: sentence, language: language).vector
    }

    func pooled(
        _ side: WordVectors.Side, of word: String, in sentence: String, language: String
    ) async throws -> Pooled {
        let context = try await context()
        guard let states else { throw WordVectors.Failure.noStates }
        let centre = try WordVectors.centre(for: language)
        let ids = context.tokenizer.encode(text: sentence, addSpecialTokens: false)
        guard let span = WordVectors.span(of: word, in: sentence, using: context.tokenizer, ids: ids)
        else { throw WordVectors.Failure.spanNotFound(word: word, in: sentence) }

        let picked: [Int]
        switch side {
        case .word:   picked = Array(span)
        case .around: picked = (0 ..< ids.count).filter { !span.contains($0) }
        }
        guard !picked.isEmpty else { throw WordVectors.Failure.spanNotFound(word: word, in: sentence) }

        let fed = [WordVectors.sink] + ids
        let hidden = states(MLXArray(fed.map { Int32($0) }, [1, fed.count]))
        let mean = hidden[0, MLXArray(picked.map { Int32($0 + 1) })].mean(axis: 0) - MLXArray(centre)
        let unit = mean / MLX.sqrt((mean * mean).sum())
        unit.eval()
        return Pooled(vector: unit.asType(.float32).asArray(Float.self), picked: picked, tokens: ids.count)
    }

    /// The mean over `sentences` of each one's mean token state, sink left
    /// out and nothing subtracted. What `WordVectors.centre(for:)` was made with.
    func meanState(of sentences: [String]) async throws -> [Float] {
        let context = try await context()
        guard let states else { throw WordVectors.Failure.noStates }
        var total: MLXArray?
        for sentence in sentences {
            let fed = [WordVectors.sink] + context.tokenizer.encode(text: sentence, addSpecialTokens: false)
            let hidden = states(MLXArray(fed.map { Int32($0) }, [1, fed.count]))
            let mean = hidden[0, 1...].mean(axis: 0).asType(.float32)
            total = total.map { $0 + mean } ?? mean
            total?.eval()
        }
        guard let total else { return [] }
        return (total / Float(sentences.count)).asArray(Float.self)
    }
}

/// The first `layers` blocks of a Qwen3, over the arrays of a loaded one.
///
/// MLXLLM keeps `Qwen3ModelInner.layers` fileprivate, so this is a copy of its
/// block that stops early. No KV cache, causal mask only. Built before any
/// adapter loads and from plain `Linear`s, so the term judge's LoRA never
/// reaches it.
final class Qwen3States: Module {

    final class Attention: Module {
        let heads: Int
        let kvHeads: Int
        let scale: Float
        @ModuleInfo(key: "q_proj") var wq: Linear
        @ModuleInfo(key: "k_proj") var wk: Linear
        @ModuleInfo(key: "v_proj") var wv: Linear
        @ModuleInfo(key: "o_proj") var wo: Linear
        @ModuleInfo(key: "q_norm") var qNorm: RMSNorm
        @ModuleInfo(key: "k_norm") var kNorm: RMSNorm
        let rope: RoPE

        init(_ c: Shape) {
            heads = c.heads
            kvHeads = c.kvHeads
            scale = pow(Float(c.headDim), -0.5)
            _wq.wrappedValue = Linear(c.hidden, c.heads * c.headDim, bias: false)
            _wk.wrappedValue = Linear(c.hidden, c.kvHeads * c.headDim, bias: false)
            _wv.wrappedValue = Linear(c.hidden, c.kvHeads * c.headDim, bias: false)
            _wo.wrappedValue = Linear(c.heads * c.headDim, c.hidden, bias: false)
            _qNorm.wrappedValue = RMSNorm(dimensions: c.headDim, eps: c.eps)
            _kNorm.wrappedValue = RMSNorm(dimensions: c.headDim, eps: c.eps)
            rope = RoPE(dimensions: c.headDim, traditional: false, base: c.ropeTheta)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            let (batch, length) = (x.dim(0), x.dim(1))
            var q = qNorm(wq(x).reshaped(batch, length, heads, -1)).transposed(0, 2, 1, 3)
            var k = kNorm(wk(x).reshaped(batch, length, kvHeads, -1)).transposed(0, 2, 1, 3)
            let v = wv(x).reshaped(batch, length, kvHeads, -1).transposed(0, 2, 1, 3)
            q = rope(q)
            k = rope(k)
            let out = MLXFast.scaledDotProductAttention(
                queries: q, keys: k, values: v, scale: scale, mask: .causal)
            return wo(out.transposed(0, 2, 1, 3).reshaped(batch, length, -1))
        }
    }

    final class MLP: Module {
        @ModuleInfo(key: "gate_proj") var gate: Linear
        @ModuleInfo(key: "down_proj") var down: Linear
        @ModuleInfo(key: "up_proj") var up: Linear

        init(_ c: Shape) {
            _gate.wrappedValue = Linear(c.hidden, c.intermediate, bias: false)
            _down.wrappedValue = Linear(c.intermediate, c.hidden, bias: false)
            _up.wrappedValue = Linear(c.hidden, c.intermediate, bias: false)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray { down(silu(gate(x)) * up(x)) }
    }

    final class Block: Module {
        @ModuleInfo(key: "self_attn") var attention: Attention
        let mlp: MLP
        @ModuleInfo(key: "input_layernorm") var inputNorm: RMSNorm
        @ModuleInfo(key: "post_attention_layernorm") var postNorm: RMSNorm

        init(_ c: Shape) {
            _attention.wrappedValue = Attention(c)
            mlp = MLP(c)
            _inputNorm.wrappedValue = RMSNorm(dimensions: c.hidden, eps: c.eps)
            _postNorm.wrappedValue = RMSNorm(dimensions: c.hidden, eps: c.eps)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            let h = x + attention(inputNorm(x))
            return h + mlp(postNorm(h))
        }
    }

    final class Inner: Module {
        @ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
        let layers: [Block]

        init(_ c: Shape, layers count: Int) {
            _embedTokens.wrappedValue = Embedding(embeddingCount: c.vocab, dimensions: c.hidden)
            layers = (0 ..< count).map { _ in Block(c) }
        }
    }

    struct Shape: Decodable {
        let hidden: Int
        let layers: Int
        let intermediate: Int
        let heads: Int
        let kvHeads: Int
        let headDim: Int
        let eps: Float
        let vocab: Int
        let ropeTheta: Float
        let groupSize: Int
        let bits: Int

        enum Keys: String, CodingKey {
            case hidden = "hidden_size", layers = "num_hidden_layers"
            case intermediate = "intermediate_size", heads = "num_attention_heads"
            case kvHeads = "num_key_value_heads", headDim = "head_dim", eps = "rms_norm_eps"
            case vocab = "vocab_size", ropeTheta = "rope_theta", quantization
        }

        struct Quantization: Decodable {
            let groupSize: Int
            let bits: Int

            enum CodingKeys: String, CodingKey {
                case groupSize = "group_size", bits
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            hidden = try c.decode(Int.self, forKey: .hidden)
            layers = try c.decode(Int.self, forKey: .layers)
            intermediate = try c.decode(Int.self, forKey: .intermediate)
            heads = try c.decode(Int.self, forKey: .heads)
            kvHeads = try c.decode(Int.self, forKey: .kvHeads)
            headDim = try c.decode(Int.self, forKey: .headDim)
            eps = try c.decode(Float.self, forKey: .eps)
            vocab = try c.decode(Int.self, forKey: .vocab)
            ropeTheta = try c.decodeIfPresent(Float.self, forKey: .ropeTheta) ?? 1_000_000
            let q = try c.decode(Quantization.self, forKey: .quantization)
            groupSize = q.groupSize
            bits = q.bits
        }
    }

    @ModuleInfo(key: "model") var model: Inner

    init(directory: URL, sharing stock: Module, layers: Int) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent("config.json"))
        let shape = try JSONDecoder().decode(Shape.self, from: data)
        guard layers <= shape.layers else { throw WordVectors.Failure.noStates }
        _model.wrappedValue = Inner(shape, layers: layers)
        super.init()
        let stockParameters = stock.parameters().flattened()
        let stockKeys = Set(stockParameters.map(\.0))
        quantize(model: self) { path, _ in
            stockKeys.contains("\(path).scales") ? (shape.groupSize, shape.bits, .affine) : nil
        }
        let own = Set(parameters().flattened().map(\.0))
        try update(
            parameters: ModuleParameters.unflattened(stockParameters.filter { own.contains($0.0) }),
            verify: [.all])
    }

    func callAsFunction(_ ids: MLXArray) -> MLXArray {
        var h = model.embedTokens(ids)
        for block in model.layers { h = block(h) }
        return h
    }
}
