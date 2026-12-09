import CoreML
import FluidAudio
import Foundation

/// The PocketTTS pack that speaks a language, and how it loads. A pack speaks
/// one language: FluidAudio's `v2.1/<id>/` on `FluidInference/pocket-tts-coreml`.
enum VoicePack {

    /// French has only a 24-layer pack. The others take their 6-layer one.
    static let packs: [String: PocketTtsLanguage] = [
        "en": .english, "fr": .french24L, "de": .german, "it": .italian, "pt": .portuguese, "es": .spanish,
    ]

    static func pack(for language: String) -> PocketTtsLanguage? { packs[language] }

    /// The one native speaker each other pack ships. Every pack has the same 26 voices, but a voice
    /// carries its speaker's accent: alba in the French pack speaks French with an English accent.
    /// From kyutai-labs/pocket-tts's README; the other 21 voices are English.
    static let native: [PocketTtsLanguage: String] = [
        .french24L: "estelle", .german: "juergen", .italian: "giovanni", .spanish: "lola", .portuguese: "rafael",
    ]

    /// The voice a pack falls back to.
    static func voice(of pack: PocketTtsLanguage) -> String { native[pack] ?? "alba" }

    /// English keeps any name but another language's speaker: a voice cloned into its folder loads.
    /// Another pack takes only its own speaker.
    static func speaks(_ voice: String, _ pack: PocketTtsLanguage) -> Bool {
        pack == .english ? !native.values.contains(voice) : native[pack] == voice
    }

    /// The voices that say a line in `language`. English and a language with no pack take
    /// `local_voices` without the other languages' speakers; empty stays empty, so `local_voice` speaks.
    /// Another language has its one speaker, whatever the list says.
    static func pool(_ voices: [String], language: String) -> [String] {
        let pack = pack(for: language) ?? .english
        guard pack == .english else { return [voice(of: pack)] }
        let kept = voices.filter { speaks($0, pack) }
        return kept.isEmpty && !voices.isEmpty ? [voice(of: pack)] : kept
    }

    /// `local_placement` is English's. `pocket_state`, which `ane-state` loads, ships in the English pack only,
    /// and French 24L on `ane` stopped early: 3.8 s of audio for a 119-character line that takes 6.2 s on the GPU.
    static func placement(_ configured: PocketTtsModelPlacement, for pack: PocketTtsLanguage) -> PocketTtsModelPlacement {
        pack == .english ? configured : .gpu
    }

    /// English stays fp16: an installed release loads it from the same cache, and each precision deletes
    /// the other's file.
    static func precision(_ pack: PocketTtsLanguage) -> PocketTtsPrecision { pack == .english ? .fp16 : .int8 }

    /// "french_24l int8 gpu", for the log.
    static func describe(_ pack: PocketTtsLanguage, configured: PocketTtsModelPlacement) -> String {
        let placement = placement(configured, for: pack)
        let precision = precision(pack) == .int8 ? "int8" : "fp16"
        return "\(pack.rawValue) \(precision) \(placement.rawValue)"
    }

    /// The pack's folder in FluidAudio's cache, or under `cache` when given.
    static func folder(_ pack: PocketTtsLanguage, cache: URL? = nil) -> URL? {
        guard let base = cache ?? (try? TtsCacheDirectory.ensure()) else { return nil }
        return base.appendingPathComponent(PocketTtsConstants.defaultModelsSubdirectory)
            .appendingPathComponent(Repo.pocketTts.folderName)
            .appendingPathComponent(pack.repoSubdirectory)
    }

    /// The files FluidAudio loads are already in its cache, so loading downloads nothing.
    static func onDisk(_ pack: PocketTtsLanguage, configured: PocketTtsModelPlacement, cache: URL? = nil) -> Bool {
        guard let root = folder(pack, cache: cache) else { return false }
        let placement = placement(configured, for: pack)
        return ModelNames.PocketTTS.requiredModels(precision: precision(pack), placement: placement)
            .allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    enum Failure: String { case files, network, cancelled, other }

    /// What a failed load says about the pack's files. Only `.files` means they are bad.
    static func failure(of error: Error) -> Failure {
        if error is CancellationError { return .cancelled }
        if error is URLError { return .network }
        if error is PocketTtsConstantsLoader.LoadError { return .files }
        if let error = error as? PocketTTSError {
            switch error {
            case .downloadFailed: return .network
            case .corruptedModel, .modelNotFound: return .files
            case .processingFailed: return .other
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return .network }
        if ns.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoSuchFileError, NSFileReadCorruptFileError].contains(ns.code) {
            return .files
        }
        if ns.domain == MLModelErrorDomain, ns.code == MLModelError.io.rawValue { return .files }
        return .other
    }

    /// A required file that is missing, or shorter than its model reads; nil when all look whole.
    /// Core ML reports a truncated weight file as a generic error (com.apple.CoreML 0, "error code: -14").
    static func damaged(_ pack: PocketTtsLanguage, configured: PocketTtsModelPlacement, cache: URL? = nil) -> String? {
        guard let root = folder(pack, cache: cache) else { return nil }
        let files = FileManager.default
        let blob = try? NSRegularExpression(
            pattern: #"BLOBFILE\(path = tensor<string, \[\]>\("@model_path/([^"]+)"\), offset = tensor<uint64, \[\]>\((\d+)\)"#)
        let required = ModelNames.PocketTTS.requiredModels(precision: precision(pack),
                                                           placement: placement(configured, for: pack))
        for name in required.sorted() {
            let model = root.appendingPathComponent(name)
            guard files.fileExists(atPath: model.path) else { return "\(name) is missing" }
            guard name.hasSuffix(".mlmodelc") else { continue }
            guard files.fileExists(atPath: model.appendingPathComponent("coremldata.bin").path),
                  let mil = try? String(contentsOf: model.appendingPathComponent("model.mil"), encoding: .utf8)
            else { return "\(name) is incomplete" }
            var reach: [String: UInt64] = [:]
            for match in blob?.matches(in: mil, range: NSRange(mil.startIndex..., in: mil)) ?? [] {
                guard let path = Range(match.range(at: 1), in: mil).map({ String(mil[$0]) }),
                      let offset = Range(match.range(at: 2), in: mil).flatMap({ UInt64(mil[$0]) }) else { continue }
                reach[path] = max(reach[path] ?? 0, offset)
            }
            for (path, offset) in reach.sorted(by: { $0.key < $1.key }) {
                let size = (try? files.attributesOfItem(atPath: model.appendingPathComponent(path).path))?[.size]
                    as? UInt64 ?? 0
                if size <= offset { return "\(name)/\(path) is \(size) bytes, its model reads past \(offset)" }
            }
        }
        return nil
    }

    /// Whether a pack that failed to load is deleted so the next line downloads it again, and why not.
    /// English is out: the installed release loads the same folder. Below 5 GB free, a load can fail
    /// because macOS purged Core ML's cache mid-load, so the files may be fine.
    static func refetch(
        _ pack: PocketTtsLanguage, failure: Failure, damaged: String?, freeGB: Double, before: Bool
    ) -> String? {
        if pack == .english { return "English is shared with the installed app" }
        switch failure {
        case .files: break
        case .network: return "a network error, not bad files"
        case .cancelled: return "the load was cancelled"
        case .other where damaged == nil: return "the files look whole"
        case .other: break
        }
        if freeGB < 5 { return String(format: "only %.1f GB free", freeGB) }
        if before { return "it was fetched again once already" }
        return nil
    }
}
