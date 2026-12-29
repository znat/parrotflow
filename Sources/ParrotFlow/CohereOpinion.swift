import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 Nano, a second model on the same clip.
///
/// A dictation never waits for it to download or load: until it is in memory,
/// the clip is Parakeet's alone. See `TranscriptFusion` for what it changes.
@available(macOS 14, *)
actor CohereOpinion {

    static let shared = CohereOpinion()

    static let download = ModelDownload(
        id: "cohere", name: "Cohere Transcribe 2.0 Nano", megabytes: 585, peak: 585,
        group: .sound, blocking: false,
        costOfFailure: "dictation uses Parakeet alone until it arrives"
    )

    private static let repo = Repo.cohereTranscribe2NanoCoreml

    private var models: CoherePipeline.LoadedModels?
    private var loading: Task<CoherePipeline.LoadedModels?, Never>?

    /// What `transcribe` returns, on the clip's clock.
    struct Reading: Sendable {
        let text: String
        let words: [TranscriptFusion.Word]
        let seconds: Double
    }

    /// The loaded models, or nil and a load started in the background.
    func ready() -> CoherePipeline.LoadedModels? {
        if models == nil, loading == nil { loading = startLoad() }
        return models
    }

    /// Downloads and loads, for launch. Returns once it is in memory or failed.
    func warm() async {
        if models != nil { return }
        if loading == nil { loading = startLoad() }
        _ = await loading?.value
    }

    private static func load(from directory: URL) async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(
            encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano
        )
    }

    private func startLoad() -> Task<CoherePipeline.LoadedModels?, Never> {
        Task {
            let row = Self.download
            let directory = MLModelConfigurationUtils.defaultModelsDirectory(for: Self.repo)
            do {
                let started = Date()
                // Files on disk load with no network: listing them on Hugging Face
                // each launch ran into HTTP 429 after ~250 launches.
                if FileManager.default.fileExists(atPath: directory.path) { ModelDownloads.report(row.id, .loading) }
                let loaded: CoherePipeline.LoadedModels
                // A cache without the alignment files loads, but with no word
                // timings, and the fusion needs them.
                if let local = try? await Self.load(from: directory), local.alignment != nil {
                    loaded = local
                } else {
                    ModelDownloads.report(row.id, .downloading(percent: nil))
                    try await ModelHub.download(
                        Self.repo, to: MLModelConfigurationUtils.defaultModelsDirectory()
                    ) { progress in
                        ModelDownloads.report(
                            row.id, .downloading(percent: Int((progress.fractionCompleted * 100).rounded()))
                        )
                    }
                    ModelDownloads.report(row.id, .loading)
                    loaded = try await Self.load(from: directory)
                    guard loaded.alignment != nil else { throw NoWordTimings() }
                }
                Log.write(String(format: "cohere: loaded in %.1fs", Date().timeIntervalSince(started)))
                ModelDownloads.report(row.id, .installed)
                self.finish(loaded)
                return loaded
            } catch {
                Log.write("cohere: \(error.localizedDescription); dictation uses Parakeet alone")
                ModelDownloads.report(row.id, .failed(ModelDownloads.failure(error, needs: row.peakLabel)))
                self.finish(nil)
                return nil
            }
        }
    }

    private func finish(_ loaded: CoherePipeline.LoadedModels?) {
        models = loaded
        loading = nil
    }

    /// `language` nil lets the model detect it. Verbatim, as measured.
    ///
    /// Clips over 35s are cut at pauses. The default sliding windows overlap
    /// 5s and wrote the words there twice in 10 of 31 long dictations.
    /// A named Japanese or Chinese keeps FluidAudio's 20s pause chunks,
    /// measured for those languages upstream.
    static func transcribe(
        _ samples: [Float], models: CoherePipeline.LoadedModels, language: String?
    ) async throws -> Reading {
        let named = language.flatMap(CohereAsrConfig.Language.init(rawValue:))
        let result = try await CoherePipeline().transcribeLong(
            audio: samples, models: models,
            language: named,
            transcriptMode: .verbatim,
            chunking: named?.writesWithoutSpaces == true ? .automatic : .pauseAligned(maxSeconds: 35)
        )
        let words = (result.wordTimings ?? []).map {
            TranscriptFusion.Word(text: $0.word, start: $0.startTime, end: $0.endTime, confidence: nil)
        }
        if let error = result.alignmentError { Log.write("cohere: alignment: \(error)") }
        return Reading(text: result.text, words: words, seconds: result.totalSeconds)
    }
}

private struct NoWordTimings: LocalizedError {
    var errorDescription: String? { "the model loaded with no word timings" }
}
