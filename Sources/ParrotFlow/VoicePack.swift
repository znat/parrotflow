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

    /// The voices in v2.1's `constants_bin/`: the same 26 names in every pack, and `daan` in English.
    static let shipped = [
        "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "estelle", "eve",
        "fantine", "george", "giovanni", "jane", "javert", "jean", "juergen", "lola", "marius", "mary", "michael",
        "paul", "peter_yearsley", "rafael", "stuart_bell", "vera",
    ]

    /// English keeps any name, as before: a voice cloned into its folder loads.
    /// Another pack would fetch a name it lacks and fail, so the line would be lost.
    static func ships(_ voice: String, _ pack: PocketTtsLanguage) -> Bool {
        pack == .english || shipped.contains(voice)
    }

    /// The configured voices this language's pack has. Empty when `local_voices` is.
    static func pool(_ voices: [String], language: String) -> [String] {
        let pack = pack(for: language) ?? .english
        let kept = voices.filter { ships($0, pack) }
        return kept.isEmpty && !voices.isEmpty ? [shipped[0]] : kept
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

    /// The files FluidAudio loads are already in its cache, so loading downloads nothing.
    static func onDisk(_ pack: PocketTtsLanguage, configured: PocketTtsModelPlacement) -> Bool {
        guard let cache = try? TtsCacheDirectory.ensure() else { return false }
        let root = cache.appendingPathComponent(PocketTtsConstants.defaultModelsSubdirectory)
            .appendingPathComponent(Repo.pocketTts.folderName)
            .appendingPathComponent(pack.repoSubdirectory)
        let placement = placement(configured, for: pack)
        return ModelNames.PocketTTS.requiredModels(precision: precision(pack), placement: placement)
            .allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }
}
