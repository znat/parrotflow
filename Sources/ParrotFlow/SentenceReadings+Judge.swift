import CryptoKit
import Foundation
import MLX
import MLXLLM
import MLXLMCommon

/// The term judge: a LoRA adapter on the sentence model, so one base sits in
/// memory. The adapter is on only inside `judgeYes`. Off, boundary readings and
/// context spelling score bit-identical to a model that never loaded it.
extension SentenceReadings: JudgeScoring {

    struct Judge {
        let adapter: LoRAContainer
        let yes: Int
        let no: Int
        /// The folder it was loaded from, as a standardized path.
        let directory: String
    }

    enum JudgeFailure: LocalizedError {
        case notLoaded
        case notOneToken(String)
        case emptyPrompt
        case otherBase(String)
        case checksum(String)
        case noWeights(String)

        var errorDescription: String? {
            switch self {
            case .notLoaded:
                return "term judge: no adapter loaded"
            case .notOneToken(let word):
                return "term judge: \"\(word)\" is not one token in this tokenizer"
            case .emptyPrompt:
                return "term judge: the prompt is empty"
            case .otherBase(let named):
                return "term judge: the adapter was trained on \(named), but the sentence model is "
                    + "\(SentenceReadings.cache.repository)@\(SentenceReadings.cache.revision)"
            case .checksum(let file):
                return "term judge: \(file) does not match its sha256"
            case .noWeights(let path):
                return "term judge: \(path) is missing or cannot be read"
            }
        }
    }

    /// Trained on exactly `cache`'s repository and revision.
    static let judgeCache = MLXModelCache(
        repository: "znaat/parrotflow-term-judge",
        revision: "ef04c0379b37db81d883dcfc7ad3b744fe64b907",
        files: judgeSums.keys.sorted(),
        directory: AppVariant.supportDirectory
            .appendingPathComponent("models/term-judge", isDirectory: true),
        lockURL: AppVariant.supportDirectory.appendingPathComponent("models/term-judge.lock"),
        label: "term judge",
        downloadID: "term-judge"
    )

    static let judgeSums = [
        "adapter_config.json": "3427bc9856514dbad1569480062fcb2a4936e0d000b00d15bc114b76942c42b0",
        "adapters.safetensors": "31f7d2e1c2c1854910f67f4b951266ec2b5b308465d9b3efc860a75b2331cfbc",
    ]

    /// The prompt the published adapter was trained on. A v2 adapter is only
    /// local for now (`term_judge_adapter:`).
    static let judgeFormat = TermJudge.Format.v1

    /// Why the loaded adapter cannot answer `format`, nil when it can. A local
    /// folder is taken at its word, as `term_judge_adapter:` always was.
    func judgeRefusal(for format: TermJudge.Format) -> String? {
        guard let judge else { return "no adapter loaded" }
        guard judge.directory != Self.judgeCache.directory.standardizedFileURL.path
            || format == Self.judgeFormat
        else {
            return "the downloaded adapter answers the \(Self.judgeFormat.rawValue) prompt,"
                + " and this step asks \(format.rawValue)"
        }
        return nil
    }

    /// The downloaded adapter, fetched on first use and fetched once more if
    /// the copy on disk fails `verifyJudge`.
    static func judgeDirectory() async throws -> URL {
        let directory = judgeCache.directory
        try await judgeCache.ensure()
        if (try? verifyJudge(at: directory)) == nil {
            try? FileManager.default.removeItem(at: directory)
            try await judgeCache.ensure()
            try verifyJudge(at: directory)
        }
        return directory
    }

    /// Checks a folder against the published adapter: its base, then the
    /// sha256 of each file.
    static func verifyJudge(at directory: URL) throws {
        try checkJudgeBase(at: directory)
        for (file, sum) in judgeSums.sorted(by: { $0.key < $1.key }) {
            let data = try Data(
                contentsOf: directory.appendingPathComponent(file), options: .mappedIfSafe
            )
            let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard got == sum else { throw JudgeFailure.checksum(file) }
        }
    }

    /// The adapter's `base_model` and `base_revision` must name `cache`, and
    /// its weights must be there to read.
    static func checkJudgeBase(at directory: URL) throws {
        struct Named: Decodable {
            let model: String?
            let revision: String?

            enum CodingKeys: String, CodingKey {
                case model = "base_model"
                case revision = "base_revision"
            }
        }
        let named = try JSONDecoder().decode(
            Named.self,
            from: Data(contentsOf: directory.appendingPathComponent("adapter_config.json"))
        )
        guard named.model == cache.repository, named.revision == cache.revision else {
            throw JudgeFailure.otherBase(
                "\(named.model ?? "no base_model")@\(named.revision ?? "no base_revision")"
            )
        }
        let weights = directory.appendingPathComponent("adapters.safetensors").path
        guard FileManager.default.isReadableFile(atPath: weights) else { throw JudgeFailure.noWeights(weights) }
    }

    /// Loads the downloaded adapter.
    func loadJudge() async throws {
        try await loadJudge(from: Self.judgeDirectory())
    }

    static let judgeDownload = ModelDownload(
        id: "term-judge", name: "Term judge", megabytes: 20, peak: 20,
        group: .language, blocking: false,
        costOfFailure: "the vocabulary step keeps its old gates"
    )

    /// Loads the adapter once, for `term_judge: true`: the folder
    /// `term_judge_adapter:` names, else the download. A failure is logged:
    /// the vocabulary step then keeps its old gates.
    func warmJudge(from local: URL? = nil) async {
        guard judge?.directory != (local ?? Self.judgeCache.directory).standardizedFileURL.path else { return }
        do {
            if let local {
                try await loadJudge(from: local)
                Log.write("term judge: loaded \(local.path)")
            } else {
                try await loadJudge()
                ModelDownloads.report(Self.judgeDownload.id, .installed)
                Log.write("term judge: loaded")
            }
        } catch {
            if local == nil {
                ModelDownloads.report(
                    Self.judgeDownload.id, .failed(ModelDownloads.failure(error, needs: "20 MB"))
                )
            }
            // The adapter loaded before came from another folder, so it may
            // have been trained for another prompt.
            if let loaded = judge, let context = try? await context() {
                loaded.adapter.unload(from: context.model)
                judge = nil
            }
            Log.write("term judge did not load — \(error.localizedDescription);"
                + " the vocabulary step keeps its old gates")
        }
    }

    /// Loads `adapter_config.json` and `adapters.safetensors` from `directory`,
    /// as mlx-lm writes them, in place of any adapter loaded before.
    func loadJudge(from directory: URL) async throws {
        try Self.checkJudgeBase(at: directory)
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
        judge = Judge(adapter: adapter, yes: yes[0], no: no[0], directory: directory.standardizedFileURL.path)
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
