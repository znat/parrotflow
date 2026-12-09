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
