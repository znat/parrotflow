import FluidAudio
import Foundation
import Yams

enum ConfigError: LocalizedError {
    case invalidValue(key: String, value: String, expected: String)

    var errorDescription: String? {
        switch self {
        case .invalidValue(let key, let value, let expected):
            return "\(key): \"\(value)\" is not valid — expected \(expected)."
        }
    }
}

/// Everything the app reads from `~/.config/parrotflow/config.yaml`.
///
/// The file is written from `Config.defaultYAML` on first launch and re-read
/// whenever it changes on disk, so iterating on a hotkey is edit-and-save.
/// Decodable and not Encodable: nothing has ever written a Config back out —
/// `defaultYAML` is what a file is created from — and `prompts` is now a view
/// over `transforms` rather than storage, which there is no honest way to
/// encode.
struct Config: Decodable, Equatable {
    /// Which `ConfigMigration` step the file was written for. Absent is 0.
    var version = 0
    var hotkey: Hotkey = Hotkey()
    var audio: Audio = Audio()
    var feedback: Feedback = Feedback()
    var transcription: Transcription = Transcription()
    /// Whether there is a model to call at all.
    ///
    /// `llm.enabled` used to say this, from a time when the model was implicit
    /// and there was no other way to mean "I have none". A config that defines
    /// no model says the same thing and cannot fall out of step with itself.
    var llmEnabled: Bool { !models.isEmpty }
    /// Every model this config can reach, by the name it was given.
    ///
    /// A name is all a transform ever mentions — never a vendor, never an
    /// endpoint. Empty means the one implied by `llm:`, which is what every
    /// config written before this said and still says.
    var models: [String: ModelSpec] = [:]
    var commands = Commands()
    /// Top-level keys that were read purely so they can be refused, with the
    /// line that replaces them. See `problems`.
    var retiredKeys: [String] = []
    var updates: UpdatePolicy = UpdatePolicy()
    var logging: Logging = Logging()
    var meetings = Meetings()
    /// Speaking what coding agents do and answer. See `ClaudeVoice`.
    var voice = Voice()
    /// Everything nameable: `transforms:`, plus anything still written under
    /// the older `prompts:`.
    var transforms: [Transform] = []
    /// The entries dropped because a `path:` named a file that could not be
    /// read — see `assembled`. Reported by `problems()`, because a transform
    /// that is not there is not the same as one that does nothing.
    var unreadableTransforms: [String] = []

    /// The prompt-bodied transforms, in order.
    ///
    /// Computed rather than stored so there is one list to keep straight. Every
    /// existing caller — the catalogue, the router, `PromptRunner`, the panels
    /// — asks for prompts and still gets exactly what it used to; a `replace:`
    /// transform is simply not one of them.
    var prompts: [Prompt] { transforms.compactMap(\.asPrompt) }

    func transform(named name: String) -> Transform? {
        transforms.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Do what was asked even when no prompt matches — see `FreeForm`.
    ///
    /// On by default. It is the difference between a fixed menu of commands
    /// and being able to say what you want, and the measurements behind that
    /// default are in scripts/validate-generic.py.
    ///
    /// The flag exists because it moves where the app fails. With it off, an
    /// instruction nothing handles is refused and you lose nothing. With it on,
    /// a sentence that was never an instruction can reach a prompt whose job is
    /// to rewrite your selection. The router is what stops that — it answers
    /// NONE for "not an edit" and ANY for "an edit with no tool", measured at
    /// 18/19 — and `confirm` is what makes the residue survivable.
    /// Whether an instruction no capability covers is attempted or refused.
    ///
    /// A view over `commands.catch_all`, kept because a dozen call sites ask
    /// this question and none of them care where the answer is written.
    var freeForm: Bool { commands.catchAllEnabled }

    /// Read from `vocabulary.yaml` beside the config, not from `config.yaml`.
    /// It is maintained by the app rather than by hand — see `Vocabulary`.
    var vocabulary: Vocabulary = Vocabulary()

    /// Named word lists, written once and referred to by name.
    ///
    /// The same list — "the determiners, so this is prose and not a name" —
    /// was pasted into nine regexes across two config files and one Python set,
    /// and the copies had already drifted: one said `the|a|an`, another held
    /// forty French words. A `replace:` pattern now writes `{{determiners}}`
    /// and a transform script reads the same list out of the scope, so there
    /// is one definition and adding a language is adding words to it.
    ///
    /// Deliberately not per language. `dotted` has always merged English and
    /// French into one alternation and it measures clean, because the words do
    /// not collide.
    var lists: [String: [String]] = [:]

    /// Words that end in a full stop without ending a sentence.
    ///
    /// `SentenceJoin` reads a full stop in front of a lowercase word, so
    /// "approx. ten euros" is a boundary it can vote to join. The readings do
    /// not know what an abbreviation is: over twelve written by hand it joined
    /// five, `approx. ten`, `vs. the`, `no. four`, `cf. the` and `env. dix`.
    /// The words the decoder puts a stop after are a short list, so the list is
    /// the guard.
    ///
    /// `lists: abbreviations:` replaces this one. Not per language, like every
    /// other list here — the English and the French words do not collide.
    static let defaultAbbreviations = [
        "etc", "vs", "approx", "cf", "no", "inc", "ltd", "fig", "st", "ave",
        "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "vol", "pp",
        "env", "art", "réf", "ex", "mme", "fig", "p",
    ]

    /// The abbreviations, lowercased, as `SentenceJoin` asks for them.
    var abbreviations: Set<String> {
        Set((lists["abbreviations"] ?? Self.defaultAbbreviations).map { $0.lowercased() })
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, hotkey, audio, feedback, transcription, llm, models, commands
        case transforms, prompts, updates, logging
        case freeForm = "free_form"
        case lists, voice, claude, meetings
    }

    private static let listReference = try? NSRegularExpression(pattern: #"\{\{(\w+)\}\}"#)

    /// Every `{{name}}` a pattern refers to, in the order written.
    static func listNames(in pattern: String) -> [String] {
        guard pattern.contains("{{"), let expression = listReference else { return [] }
        return expression
            .matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern))
            .compactMap { Range($0.range(at: 1), in: pattern).map { String(pattern[$0]) } }
    }

    /// `{{name}}` replaced by the list, as a regex alternation.
    ///
    /// Longest first, so `semi colon` cannot be eaten by `colon` sitting
    /// earlier in the same alternation.
    ///
    /// Nil when a name is unknown or names an empty list. The rule is then
    /// skipped, the way one with an invalid pattern is.
    ///
    /// Skipped rather than expanded to something, because no expansion is safe
    /// both ways. Emptied, `(?:)` matches everywhere: a positive rule fires on
    /// every word. Left literal it matches nothing, so
    /// `(?!(?:{{determiners}})\b)` always succeeds and `dotted` rewrites prose.
    /// A guard and a plain match want opposite fallbacks, so not running is the
    /// only answer that is right for both. `replacementProblems` refuses the
    /// config first; this is what happens if one is loaded anyway.
    func expanded(_ pattern: String) -> String? {
        guard pattern.contains("{{") else { return pattern }
        var out = pattern
        for name in Config.listNames(in: pattern) {
            guard let words = lists[name], !words.isEmpty else { return nil }
            let alternation = words
                .sorted { $0.count > $1.count }
                .map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: "|")
            out = out.replacingOccurrences(of: "{{\(name)}}", with: alternation)
        }
        return out
    }

    /// The lists as scope values, for a transform that is a program rather than
    /// a table. Joined on `; ` because a `Scope.Value` is a scalar.
    ///
    /// `abbreviations` is always there, the built-in list when none is written,
    /// so `sentence_repair.py` reads the list the readings were scanned with.
    var listVariables: [String: Scope.Value] {
        lists.merging(["abbreviations": Self.defaultAbbreviations]) { written, _ in written }
            .reduce(into: [:]) { out, entry in
                out[entry.key] = .string(entry.value.joined(separator: "; "))
            }
    }

    /// The words you dictate that the recogniser gets wrong, and what the app
    /// has learnt about each one.
    ///
    /// Not only names. A colleague's surname, a drug brand, an internal
    /// project, a library, an acronym, or any word a non-native speaker says in
    /// a way the model was not trained on — the common property is that it
    /// sounds like something else, not that it is a proper noun.
    ///
    /// Its own file because the two halves have different owners. `config.yaml`
    /// is written by a person and read by the app; `vocabulary.yaml` is written
    /// by the app — the correction panel, `--learn`, the calibrate skill — and
    /// only read by a person. Mixing them means a hand edit and a learnt entry
    /// land in the same file, and one of them eventually loses.
    struct Vocabulary: Decodable, Equatable {

        /// Read and ignored.
        ///
        /// It used to turn on a search of the audio itself — a CTC keyword
        /// spotter and a rescorer, on a ~98 MB model. That pass is gone: it
        /// never worked well enough to switch on, and everything it was meant
        /// to do is now done on the text, by sound, with no audio at all.
        ///
        /// Kept because it is written in files nobody edits by hand, and a
        /// vocabulary that stops loading over a retired key is a vocabulary
        /// that stops working. `notices()` names it once.
        var acoustic: Bool = false

        /// How far a decoded word's spelling may sit from a term and still be
        /// worth a line among the readings. FluidAudio's similarity, where
        /// 1.0 is the term written out exactly.
        ///
        /// One of the two numbers that replaced the single floor (F1). That
        /// floor decided both what to look at and what to write, and no value
        /// did both jobs: at 0.75 only 2 of 20 misheard names were caught, and
        /// low enough to catch them "in general" became "in Redcrawl". This
        /// one only decides what to look at. Being offered costs a menu line;
        /// being missed cannot be recovered downstream at any price.
        ///
        /// Shipped untuned. F5's sentences suggest 0.50 is still permissive
        /// even for a proposal, and measuring that is PR 7's job.
        var offerBelow: Float = 0.50

        /// How far the audio may argue against a proposal, in nats of raw CTC
        /// score, before the proposal is dropped instead of offered.
        ///
        /// Read and ignored, with `acoustic:`. It was a margin in nats against
        /// the audio, and there is no audio to weigh a reading against any
        /// more.
        ///
        /// Generous. `versal` -> `Vercel` is 0.82 against and correct, so the
        /// gate has to sit well clear of an ordinary near-tie. Also shipped
        /// untuned.
        var decideAbove: Float = 3.0

        /// How close a run of words must *sound* to a term before it is worth
        /// a line among the readings.
        ///
        /// The sound twin of `offerBelow`, on the same metric, and a much
        /// tighter number because it buys much more. Measured over 20891 real
        /// dictations — see `VocabularyPass.phonemeParts` for the table.
        /// 0.85 fires 147 times in that whole archive, 33 of them a name this
        /// speaker lost; 0.80 fires 826 times and most of the extra is
        /// `and me` reaching `Andrey`.
        var soundBelow: Float = 0.85

        /// Whether a place none of the gates settles is put to you on the pill.
        ///
        /// The words wait for the answer, and that is the whole of what this
        /// costs: a pill you do not notice holds the dictation for thirty
        /// seconds and then types what it would have typed anyway. Off, the
        /// stage keeps what arrived and says nothing, the way it did before
        /// there was a surface to ask on.
        ///
        /// On. An open place is the one case in the whole pass where the app
        /// knows that it does not know. It is also the only place a term's
        /// counter-examples come from without waiting for somebody to correct
        /// the text by hand, and a portrait needs three of those before it
        /// stops reading the term against a fixed floor.
        var asks: Bool = true

        /// Which of the three moved keys this file still writes, so
        /// `notices()` can name them and say where they go now. Their home is
        /// `transcription.vocabulary:`; this file is written by the app.
        var movedKeys: [String] = []

        /// One way this speaker's mouth turns a term into something else, and
        /// what is known about that.
        ///
        /// A rendering used to be a bare string in a `heard:` list, which said
        /// only that somebody once saw it. That is not enough to decide
        /// anything with. A rendering seen once and never again is noise; one
        /// seen nine times is how this person says the word. `seen` makes that
        /// difference decidable, and `from` says who put it there, so an entry
        /// mined from the archive can be told from one a person confirmed by
        /// correcting a transcript.
        ///
        /// Nothing mechanical reads `seen` or `from` yet. They are recorded
        /// here so PR 8 has something to cap and prune on; a count that starts
        /// being kept the day it is first used starts at zero for every entry
        /// that already existed.
        struct Pronunciation: Decodable, Equatable {
            /// Where an entry came from. `legacy` is not a source, it is the
            /// absence of one: a bare `heard:` list, or a `pronunciations:`
            /// entry written without `from:`, records nothing about its own
            /// provenance and says so rather than guessing.
            enum Source: String, Decodable, Equatable {
                case correction
                case mined
                case calibration
                case legacy
            }

            /// The spelling the decoder produced where the term was said.
            var heard: String
            /// How that rendering sounds, as IPA. Optional: when it is absent
            /// the sound is worked out from `heard` at load, and the entry
            /// behaves the same.
            ///
            /// Written down, a rendering stops being one spelling and becomes
            /// a class of sounds. `Silverstein` as a string reaches only
            /// `Silverstein`; as /sɪlvɚstaɪn/ it also reaches `Silberstein`,
            /// which the decoder writes and nobody wrote down. That is the
            /// only reason this field exists — see
            /// `VocabularyPass.phonemeParts`.
            ///
            /// Write it when the spelling misleads: espeak reads `Preci` as
            /// /pɹɛsaɪ/, "pre-sigh", and no floor rescues that.
            var phonemes: String?
            /// The dictation language this rendering came out of, or nil for
            /// one written before the key existed.
            ///
            /// **A rendering belongs to a language.** It is what a decoder
            /// working in that language wrote where the term was said, and the
            /// sound pass reads it back with that language's voice. `Quen` is
            /// what the English decoder writes for `Qwen`; read with the French
            /// voice it is /kɑ̃/, which is `quand`, the commonest word in
            /// French. Over the 1,421 French dictations in this speaker's
            /// archive that one rendering was 79 of 100 proposals. `Couenne` is
            /// the French rendering of the same term — /kwɛn/ under both ears —
            /// and it is useless in an English dictation.
            ///
            /// The term itself carries no language: `Qwen` reads /kwɛn/ in
            /// either voice. Only renderings are artefacts of one decoder.
            ///
            /// Nil reads as `transcription.languages.first`, so for the one
            /// language most people dictate in every entry already written
            /// means what it always meant.
            var lang: String?
            /// How many times it has been seen. Zero means never counted,
            /// which is every entry written before this key existed.
            var seen: Int = 0
            var from: Source = .legacy
            /// A free line for a person: why this entry is here, or what it
            /// costs. Never parsed.
            var note: String?
            /// What `from:` said, when it said something this does not know.
            /// Kept rather than dropped so `notices()` can name it — a label
            /// nobody can read is worth one line, once, rather than silence.
            var unreadableFrom: String?

            init(
                heard: String, phonemes: String? = nil, lang: String? = nil,
                seen: Int = 0, from: Source = .legacy,
                note: String? = nil, unreadableFrom: String? = nil
            ) {
                self.heard = heard
                self.phonemes = phonemes
                self.lang = lang
                self.seen = seen
                self.from = from
                self.note = note
                self.unreadableFrom = unreadableFrom
            }

            enum CodingKeys: String, CodingKey {
                case heard, phonemes, lang, seen, from, note
            }

            /// Two shapes. The mapping is what the app writes; the bare string
            /// is what a person types when they have nothing else to say:
            ///
            ///     - heard: Versailles
            ///       phonemes: vɚsaɪ
            ///       seen: 3
            ///       from: mined
            ///     - Versal
            init(from decoder: Decoder) throws {
                if let single = try? decoder.singleValueContainer(),
                   let word = try? single.decode(String.self) {
                    self.init(heard: word)
                    return
                }
                let c = try decoder.container(keyedBy: CodingKeys.self)
                let word = try c.decode(String.self, forKey: .heard)
                // An unreadable `from:` is read as `legacy` rather than
                // refused. It is a label on a rendering, and losing the
                // rendering over a typo in its label would cost the thing that
                // works to protect the thing that does not do anything yet.
                let source = (try? c.decodeIfPresent(String.self, forKey: .from))
                    .flatMap { $0 }
                let read = source.flatMap(Source.init(rawValue:))
                self.init(
                    heard: word,
                    phonemes: try c.decodeIfPresent(String.self, forKey: .phonemes),
                    lang: (try? c.decodeIfPresent(String.self, forKey: .lang))?
                        .flatMap { $0 }?.lowercased(),
                    seen: (try? c.decodeIfPresent(Int.self, forKey: .seen)).flatMap { $0 } ?? 0,
                    from: read ?? .legacy,
                    note: try c.decodeIfPresent(String.self, forKey: .note),
                    unreadableFrom: read == nil ? source : nil
                )
            }
        }

        /// One term, and what is known about it.
        ///
        /// `floor: off` means never match by sound at all — the honest setting
        /// when the decoder writes the term and an ordinary word identically.
        /// Measured here: "Claude" and "cloud" both come back as "cloud", so
        /// no threshold can separate them. That is a switch, not a threshold,
        /// so the two file-level numbers do not replace it.
        ///
        /// A *number* under `floor:` is legacy. It is still honoured, as this
        /// term's `offer_below`, and `--check-config` says so.
        ///
        /// `pronunciations` is for renderings no number can reach. "Prezi" is
        /// 0.33 from "Praisy" and would need a floor that swallowed every
        /// "praise". As an exact rule it costs nothing and cannot misfire, and
        /// `Vocabulary.prepare` also hands its sound to the CTC spotter.
        struct Term: Decodable, Equatable {
            /// A legacy per-term `floor:` number, read as this term's
            /// `offer_below`. Nil means the file-level one applies.
            var offerBelow: Float?
            /// `floor: off` — never matched by sound at all, by its own
            /// spelling or through its pronunciations. Its renderings are
            /// exact rules and nothing else, because a rendering is registered
            /// under the term's name and a term with `floor: off` has no entry
            /// for the spotter to report. That is the intended reading:
            /// "Claude" and "cloud" come back identical because they *sound*
            /// identical, so the audio separates them no better than the
            /// spelling does.
            var never = false
            var pronunciations: [Pronunciation] = []
            /// What kind of thing the term names, written by the correction
            /// panel. Nil means nobody said, which is every term written before
            /// the key existed. Nothing mechanical reads it yet — see
            /// `WordKind`.
            var kind: WordKind?
            /// What `kind:` said, when it said something this does not know.
            /// Kept rather than dropped so `notices()` can name it.
            var unreadableKind: String?
            /// True when the list arrived under the old `heard:` key, so
            /// `notices()` can name the key and say what to write instead.
            var wroteHeard = false
            /// What the term is, in a few words, for the term judge's `v2`
            /// prompt. Nil when none was written, or when it was refused.
            var definition: String?
            /// A `definition:` the prompt cannot carry: it holds " — ", a
            /// newline or a square bracket. Kept so `notices()` can name it.
            var unreadableDefinition: String?
            /// Written `expect:` — see `ExpectedSpelling`. Never written by the app.
            var expect: [Expect] = []
            /// `expect:` was neither a list nor a map of lists.
            var unreadableExpect = false
            /// What the term means as an ordinary word, by language. Checked
            /// at load and read by nothing yet: a judge line with it did not
            /// rank better than the definition alone.
            var alsoAWord: [String: String] = [:]
            /// Why `also_a_word:` entries were ignored, for `notices()`.
            var unreadableAlsoAWord: [String] = []

            struct Expect: Equatable {
                var spelling: String
                /// Nil: every language.
                var lang: String?
            }

            /// Just the renderings, for the callers that only want the
            /// spellings — the exact rules, and the "can anything reach this
            /// term at all" check in `notices()`.
            var heard: [String] { pronunciations.map(\.heard) }

            init(
                offerBelow: Float? = nil, never: Bool = false,
                pronunciations: [Pronunciation] = [], kind: WordKind? = nil,
                unreadableKind: String? = nil, wroteHeard: Bool = false,
                definition: String? = nil, unreadableDefinition: String? = nil
            ) {
                self.offerBelow = offerBelow
                self.never = never
                self.pronunciations = pronunciations
                self.kind = kind
                self.unreadableKind = unreadableKind
                self.wroteHeard = wroteHeard
                let written = definition?.trimmingCharacters(in: .whitespaces)
                if let written, written.contains(" \u{2014} ")
                    || written.contains(where: { $0.isNewline || $0 == "[" || $0 == "]" }) {
                    self.unreadableDefinition = written
                } else if let written, !written.isEmpty {
                    self.definition = written
                }
                if let unreadableDefinition { self.unreadableDefinition = unreadableDefinition }
            }

            enum CodingKeys: String, CodingKey {
                case floor, heard, pronunciations, kind, definition, expect
                case alsoAWord = "also_a_word"
            }

            /// Five shapes, because most terms need none of this:
            ///
            ///     Tasmeen:                              nothing to say
            ///     Mirza: 0.85                           a legacy floor
            ///     Praisy: [Prissy, Pressy]              renderings, legacy
            ///     Claude: {floor: off, heard: [cloud]}  renderings, legacy
            ///     Vercel: {pronunciations: [...]}       renderings, with counts
            ///
            /// `expect:` is a list for every language, or a map from a
            /// language to a list: `{en: [clawed code], fr: [clos de]}`.
            init(from decoder: Decoder) throws {
                if let single = try? decoder.singleValueContainer() {
                    if single.decodeNil() { self.init(); return }
                    if let number = try? single.decode(Float.self) {
                        self.init(offerBelow: number); return
                    }
                    if let listed = try? single.decode([String].self) {
                        self.init(
                            pronunciations: listed.map { Pronunciation(heard: $0) },
                            wroteHeard: true
                        )
                        return
                    }
                }
                let c = try decoder.container(keyedBy: CodingKeys.self)
                // An unreadable `kind:` is dropped rather than refused, for the
                // same reason `from:` is on a pronunciation: it is a label, and
                // nothing reads it yet.
                let labelled = (try? c.decodeIfPresent(String.self, forKey: .kind))
                    .flatMap { $0 }
                let kind = labelled.flatMap(WordKind.init(rawValue:))
                let unreadableKind = kind == nil ? labelled : nil
                let old = try c.decodeIfPresent([String].self, forKey: .heard) ?? []
                let listed = try c.decodeIfPresent([Pronunciation].self, forKey: .pronunciations) ?? []
                // Both keys, joined. They are the same list with different
                // amounts known about each entry, and dropping one because the
                // other exists is how a migration eats data.
                //
                // The new key first, so a rendering written both ways keeps the
                // entry that knows something about itself. Registered twice it
                // would be two search targets for one sound, and a term's
                // spotter score is the best of its targets — a duplicate is a
                // free extra draw.
                let said = Self.distinct(listed + old.map { Pronunciation(heard: $0) })
                let wroteHeard = !old.isEmpty
                // A list or a map is not refused: the term and the file still load.
                let definition = try? c.decodeIfPresent(String.self, forKey: .definition)
                let notText = definition == nil && c.contains(.definition)
                    && !((try? c.decodeNil(forKey: .definition)) ?? false) ? "not text" : nil
                // Number first. Yams answers `Bool.self` for `0.85` quite
                // happily — anything that is not `true`/`yes`/`on` decodes as
                // `false` — so asking about `off` before asking about the
                // number read every measured floor as `floor: off` and dropped
                // the term from sound matching entirely. Silently: a term that
                // is merely never matched still loads.
                //
                // The reverse trap does not exist. `off` is not a number, so
                // asking for a Float first throws and falls through.
                var offerBelow: Float?
                var never = false
                if let number = (try? c.decodeIfPresent(Float.self, forKey: .floor)) ?? nil {
                    offerBelow = number
                } else if let flag = (try? c.decodeIfPresent(Bool.self, forKey: .floor)) ?? nil {
                    // `off` rather than a magic number. The previous spelling was
                    // `1.0`, which reads as maximum strictness and meant the
                    // opposite — never fire at all.
                    // `off` is a YAML 1.1 boolean, not a string — as are `on`,
                    // `yes` and `no`. Written as `floor: off` it arrives here as
                    // `false`, and reading it only as a string threw, which took
                    // the whole file down silently.
                    never = flag == false
                } else if let word = (try? c.decodeIfPresent(String.self, forKey: .floor)) ?? nil {
                    never = word.lowercased() == "off"
                }
                self.init(offerBelow: offerBelow, never: never, pronunciations: said, kind: kind,
                          unreadableKind: unreadableKind, wroteHeard: wroteHeard,
                          definition: definition, unreadableDefinition: notText)
                (expect, unreadableExpect) = Self.expected(in: c)
                (alsoAWord, unreadableAlsoAWord) = Self.glosses(in: c)
            }

            private static func glosses(in c: KeyedDecodingContainer<CodingKeys>) -> ([String: String], [String]) {
                guard c.contains(.alsoAWord), (try? c.decodeNil(forKey: .alsoAWord)) != true else { return ([:], []) }
                guard let byLanguage = try? c.decode([String: String].self, forKey: .alsoAWord) else {
                    return ([:], ["not a map from a language to one line of text"])
                }
                var kept: [String: String] = [:]
                var refused: [String] = []
                for (lang, gloss) in byLanguage.sorted(by: { $0.key < $1.key }) {
                    let gloss = gloss.trimmingCharacters(in: .whitespaces)
                    if !DictationLanguage.supported.contains(lang.lowercased()) {
                        refused.append("\(lang) is not a language the app dictates in")
                    } else if gloss.isEmpty || gloss.contains(where: \.isNewline) {
                        refused.append("\(lang) is not one line of text")
                    } else {
                        kept[lang.lowercased()] = gloss
                    }
                }
                return (kept, refused)
            }

            private static func expected(in c: KeyedDecodingContainer<CodingKeys>) -> ([Expect], Bool) {
                guard c.contains(.expect), (try? c.decodeNil(forKey: .expect)) != true else { return ([], false) }
                if let all = try? c.decode([String].self, forKey: .expect) {
                    return (all.map { Expect(spelling: $0) }, false)
                }
                if let byLanguage = try? c.decode([String: [String]].self, forKey: .expect) {
                    return (byLanguage.sorted { $0.key < $1.key }.flatMap { lang, said in
                        said.map { Expect(spelling: $0, lang: lang.lowercased()) }
                    }, false)
                }
                return ([], true)
            }

            /// One entry per spelling, first kept. Exact rather than
            /// case-insensitive: "Versal" and "versal" tokenise differently and
            /// are two renderings, not one written twice.
            private static func distinct(_ said: [Pronunciation]) -> [Pronunciation] {
                var seen: Set<String> = []
                return said.filter { seen.insert($0.heard).inserted }
            }
        }

        var terms: [String: Term] = [:]

        /// Every term's `expect:` spellings that are not refused.
        var expected: [ExpectedSpelling] = []

        /// `transcription.vocabulary.packs`, and what each one added.
        var packs: [VocabularyPacks.Loaded] = []

        /// Lowercase names of the terms only a built-in pack lists: not in
        /// `vocabulary.yaml` and not in a pack listed by path.
        var builtInOnly: Set<String> = []

        /// Legacy keys this file was read with, in words, for `notices()`.
        ///
        /// Migration is done here rather than reported here: the file loads
        /// and behaves, and the sentence explaining what to write instead is
        /// printed by whoever prints notices. A file nobody edits by hand
        /// should not fail to load because a key was renamed.
        var legacy: [String] = []

        /// Numbers the file asked for and did not get, in words, for
        /// `problems()`.
        ///
        /// Refused here rather than reported and used. Nothing downstream
        /// re-checks them, so a similarity of 85 would silence the whole
        /// vocabulary on every dictation until somebody happened to run
        /// `--check-config`. The default is kept instead, and the complaint
        /// says which number is actually running.
        var refused: [String] = []

        enum CodingKeys: String, CodingKey {
            case acoustic, terms, asks
            case minSimilarity = "min_similarity"
            case offerBelow = "offer_below"
            case decideAbove = "decide_above"
            case soundBelow = "sound_below"
            case gateRank = "gate_rank"
            case gateSentence = "gate_sentence"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let on = try c.decodeIfPresent(Bool.self, forKey: .acoustic) {
                acoustic = on
                if on {
                    legacy.append("`acoustic: true` searched the audio for a term"
                        + " with a second model. That pass is gone — names are"
                        + " matched by how they sound, on the text, with no audio."
                        + " The key is read and does nothing")
                }
            }
            // `min_similarity` was the file-level floor that did both jobs. It
            // now does one, so it is read as `offer_below` — the number is
            // kept, the meaning narrows.
            var asked: (key: String, value: Float)?
            if let old = try c.decodeIfPresent(Float.self, forKey: .minSimilarity) {
                asked = ("min_similarity", old)
                legacy.append("`min_similarity: \(old)` is the old name for"
                    + " `offer_below:`, and both are read and do nothing now."
                    + " `sound_below:` is the floor a reading has to clear")
            }
            // Written explicitly it wins, whatever the old key said. A file
            // carrying both is mid-migration and the new key is the intent.
            if let offered = try c.decodeIfPresent(Float.self, forKey: .offerBelow) {
                asked = ("offer_below", offered)
            }
            // A similarity is 0 to 1 and nothing else can be one. Above 1 no
            // reading ever reaches the menu; below 0 every span does. Both are
            // a number in the wrong units, and both look like the vocabulary
            // being broken rather than like a setting.
            if let asked {
                if Self.similarities.contains(asked.value) {
                    offerBelow = asked.value
                } else {
                    refused.append("`\(asked.key): \(asked.value)` is outside 0 to 1 —"
                        + " it is a similarity, where 1.0 is the term spelled exactly."
                        + " Running at \(offerBelow)")
                }
            }
            // Same range as `offer_below`, same reason, and refused the same
            // way: a sound floor outside 0 to 1 silences the whole sound path
            // on every dictation and looks like the feature not working.
            if let sounded = try c.decodeIfPresent(Float.self, forKey: .soundBelow) {
                movedKeys.append("sound_below")
                if Self.similarities.contains(sounded) {
                    soundBelow = sounded
                } else {
                    refused.append("`sound_below: \(sounded)` is outside 0 to 1 —"
                        + " it is a similarity, where 1.0 is the term said exactly."
                        + " Running at \(soundBelow)")
                }
            }
            if c.contains(.gateSentence) {
                legacy.append(Pipeline.RetiredVocabularyKey.gateSentence.said)
            }
            if let on = try c.decodeIfPresent(Bool.self, forKey: .asks) {
                movedKeys.append("asks")
                asks = on
            }
            // `gate_rank` switched a rule that wrote a name when its span read
            // worst in the sentence. The rule is gone — see `SlotGate` — so the
            // key is read and says so rather than being ignored in silence.
            if try c.decodeIfPresent(Bool.self, forKey: .gateRank) != nil {
                legacy.append("`gate_rank:` switched a rule that wrote a name"
                    + " because its span read worst in its sentence. That rule is"
                    + " gone: over 150 real decisions it wrote 27 names and 17"
                    + " were wrong. The key is read and does nothing")
            }
            // Nats, and the audio arguing against a reading by a negative
            // amount is the audio agreeing with it. At or below 0 every
            // proposal the decoder does not already prefer is dropped before
            // anyone sees it.
            if let decided = try c.decodeIfPresent(Float.self, forKey: .decideAbove) {
                legacy.append("`decide_above:` weighed a reading against the audio,"
                    + " and there is no audio to weigh it against any more."
                    + " The key is read and does nothing")
                if decided > 0 {
                    decideAbove = decided
                } else {
                    refused.append("`decide_above: \(decided)` would drop every reading"
                        + " the audio does not already prefer — it is a margin in nats,"
                        + " and it has to be above 0. Running at \(decideAbove)")
                }
            }
            terms = try c.decodeIfPresent([String: Term].self, forKey: .terms) ?? [:]

            // The same range, one level down. A legacy per-term floor is still
            // a similarity, and one in the wrong units takes only its own term
            // out of reach — which is worse than the file-level case, because
            // the rest of the vocabulary goes on working and hides it.
            let wrong = terms
                .filter { _, entry in entry.offerBelow.map { !Self.similarities.contains($0) } ?? false }
                .keys.sorted()
            for name in wrong { terms[name]?.offerBelow = nil }
            if !wrong.isEmpty {
                refused.append("`floor:` on \(wrong.joined(separator: ", ")) is outside"
                    + " 0 to 1 — it is a similarity, where 1.0 is the term spelled"
                    + " exactly. Running those at \(offerBelow)")
            }

            let floored = terms.filter { $0.value.offerBelow != nil }.keys.sorted()
            if !floored.isEmpty {
                legacy.append("a per-term `floor:` number on"
                    + " \(floored.joined(separator: ", ")) is read and does"
                    + " nothing now — `sound_below:` at the top of the file is"
                    + " the one floor. `floor: off` is unaffected and still"
                    + " means never matched by sound")
            }

            // `heard:` is the old key for the same list, and so is a bare list
            // written under the term. Both still load and every rendering still
            // works. What they cannot do is say anything about an entry: a bare
            // string records no count and no provenance, so a file made only of
            // those cannot decide which entries are worth keeping. The line
            // above already says how many are searched for by sound, so this one
            // does not repeat it.
            let wroteHeard = terms.filter { $0.value.wroteHeard }.keys.sorted()
            if !wroteHeard.isEmpty {
                legacy.append("renderings on \(wroteHeard.joined(separator: ", "))"
                    + " are written the old way — a `heard:` list, or a bare list"
                    + " under the term. They still work. The setting is"
                    + " `pronunciations:`, a list of `- heard:` entries each with"
                    + " `seen:` and `from:` (correction, mined or calibration)")
            }

            // A `from:` nobody can read. Not refused — it labels a rendering
            // rather than doing anything, and dropping the rendering over its
            // label would cost the part that works.
            let mislabelled = terms
                .flatMap { name, entry in
                    entry.pronunciations.compactMap { said in
                        said.unreadableFrom.map { "\(name)/\(said.heard): `from: \($0)`" }
                    }
                }
                .sorted()
            if !mislabelled.isEmpty {
                legacy.append("\(mislabelled.joined(separator: ", ")) — not one of"
                    + " correction, mined, calibration, so it is read as legacy")
            }

            // The same for `kind:`, which nothing reads yet — so a typo in it
            // is silent in every other way.
            let miskinded = terms
                .compactMap { name, entry in
                    entry.unreadableKind.map { "\(name): `kind: \($0)`" }
                }
                .sorted()
            if !miskinded.isEmpty {
                legacy.append("\(miskinded.joined(separator: ", ")) — not one of"
                    + " person, place, organization, word, so it is not recorded")
            }

            let undefined = terms.filter { $0.value.unreadableDefinition != nil }.keys.sorted()
            if !undefined.isEmpty {
                legacy.append("`definition:` on \(undefined.joined(separator: ", ")) is not one line of text,"
                    + " or holds \" \u{2014} \", a newline or a square bracket, which the term judge's"
                    + " prompt cannot carry. It is ignored; the term still loads")
            }

            let unglossed = terms.filter { !$0.value.unreadableAlsoAWord.isEmpty }.sorted { $0.key < $1.key }
                .map { "\($0.key) (\($0.value.unreadableAlsoAWord.joined(separator: "; ")))" }
            if !unglossed.isEmpty {
                legacy.append("`also_a_word:` on \(unglossed.joined(separator: ", ")) is ignored there;"
                    + " the term still loads")
            }

            let read = ExpectedSpelling.read(terms)
            expected = read.kept
            legacy += read.notices
        }

        /// What a similarity may be. FluidAudio's metric is normalised, so
        /// anything outside this is a number in the wrong units.
        private static let similarities: ClosedRange<Float> = 0...1
    }

    /// The terms given to the decoder as acoustic context, each with the
    /// spelling distance at which it is worth offering.
    ///
    /// The file-level `offer_below` unless the term carries a legacy `floor:`
    /// number of its own, which FluidAudio already treats as an override of the
    /// value passed alongside it.
    ///
    /// Short and non-alphabetic terms are dropped. A four-character term
    /// free-start aligns to almost any run of frames, which is what makes short
    /// terms the over-firing ones, and a name carrying a dot or a digit is not
    /// something the decoder could have produced.
    var vocabularyTerms: [(text: String, offerBelow: Float)] {
        vocabulary.terms
            .filter { term, entry in
                !entry.never && term.count >= 5 && term.allSatisfy(\.isLetter)
            }
            .map { ($0.key, $0.value.offerBelow ?? vocabulary.offerBelow) }
            .sorted { $0.0 < $1.0 }
    }

    /// The exact rules the vocabulary file contributes. Flattened the same way
    /// `transcription.replacements` is, so the substitution pass takes both and
    /// never needs to know which file a rule came from.
    ///
    /// Every pronunciation is still a rule as well as a sound. The two catch
    /// different things — a rule fires on a spelling wherever it appears, the
    /// spotter fires where the audio agrees — and dropping the rules would
    /// change what the pipeline sees on every clip. It is a measurement of its
    /// own, not a side effect of adding the sound.
    ///
    /// **A rendering that opens a sound group is not a rule.** `Mik` writing
    /// down `heard: Mick` while `Mick` is a term of its own does not mean
    /// every "Mick" is Mik — it means the two share a sound. A rule there
    /// rewrites the sentence before anything can read it. The same holds for a
    /// rendering two terms both claim: one of them would win by sort order.
    /// Those words open the group instead, and `SoundGroup` decides. See
    /// `docs/proposals/sound-groups.md`.
    ///
    /// One rule per source. Two rules with the same left side are a rewrite
    /// that depends on which one the pass reads first.
    var vocabularyRules: [Transcription.Rule] {
        let opens = SoundGroup.openings(in: vocabulary.terms)
        var written = Set<String>()
        return vocabulary.terms
            .flatMap { term, entry in
                entry.heard.map { (source: $0, term: term) }
            }
            .sorted { ($0.source, $0.term) < ($1.source, $1.term) }
            .compactMap { pair in
                guard !opens.contains(pair.source.lowercased()) else { return nil }
                guard written.insert(pair.source).inserted else { return nil }
                return Transcription.Rule(source: pair.source, replacement: pair.term)
            }
    }

    /// The `expect:` spellings that apply to a dictation in `language`.
    func expectedSpellings(in language: String) -> [ExpectedSpelling] {
        vocabulary.expected.filter { $0.lang == nil || $0.lang == language }
    }

    /// The pronunciations that will be searched for in the audio, with the
    /// term each one reports.
    ///
    /// Only for terms the pass already searches for. A pronunciation is
    /// registered under its *term's* name, so one attached to a term that has
    /// no entry of its own would make the spotter report a term with no token
    /// count, no floor and no place in `vocabularyTerms` — a finding nothing
    /// downstream can price. That is the real rule behind the prototype's
    /// silent `name.count >= 5` skip, which was the same test written as a
    /// number.
    var vocabularyPronunciations: [(term: String, heard: String)] {
        let searched = Set(vocabularyTerms.map(\.text))
        return vocabulary.terms
            .filter { searched.contains($0.key) }
            .flatMap { name, entry in entry.pronunciations.map { (term: name, heard: $0.heard) } }
            .sorted { ($0.term, $0.heard) < ($1.term, $1.heard) }
    }

    /// The language a dictation is assumed to be in before anything reads it:
    /// the first of `transcription.languages`, which is the only one for most
    /// configs. What an untagged rendering belongs to.
    var primaryLanguage: String { transcription.languages.first ?? "en" }

    /// Every spelling that stands for a term by ear, with its sound where the
    /// file writes one down.
    ///
    /// The term itself first, then each of its renderings. A rendering is a
    /// sound the speaker's mouth actually produces, so it reaches words the
    /// term's own spelling cannot: `Silberstein` is 0.90 from the rendering
    /// `Silverstein` and 0.56 from `Zylbersztejn`.
    ///
    /// **`floor: off` is honoured and every other filter is not.**
    /// `vocabularyTerms` also drops short terms and terms with a space in
    /// them, because the spotter needs CTC tokens for each and reports a term
    /// nothing downstream can price otherwise. Nothing here goes near the
    /// spotter, and the terms those rules drop are exactly the ones this
    /// catches: `Claude Code` from "cloth code", `red rock` from "bedrock".
    ///
    /// **Renderings are scoped to the dictation's language and the term is
    /// not.** See `Pronunciation.lang` for why, and what `Quen` does to a
    /// French transcript when it is not. A rendering with no `lang:` is read as
    /// belonging to `primaryLanguage`, which for a one-language config is every
    /// rendering there is.
    func vocabularySounds(
        in language: String
    ) -> [(term: String, form: String, phonemes: String?)] {
        let fallback = primaryLanguage
        return vocabulary.terms
            .filter { !$0.value.never }
            .flatMap { name, entry -> [(term: String, form: String, phonemes: String?)] in
                [(name, name, nil)]
                    + entry.pronunciations
                        .filter { ($0.lang ?? fallback) == language }
                        .map { (name, $0.heard, $0.phonemes) }
            }
            .sorted { ($0.term, $0.form) < ($1.term, $1.form) }
    }

    /// One entry of `transforms:` as it is written, before it is known to be
    /// valid. `content:` is accepted alongside `prompt:` because that is what
    /// `prompts:` has always called it, and moving a section should not mean
    /// renaming a key inside every entry of it.
    private struct TransformEntry: Decodable {
        var name = ""
        var description = ""
        var display = ""
        var confirm = true
        var written = Transform.Needs()
        var declared = Transform.Needs()
        /// `tagger:`, a folder, or `DisfluencyTaggers.directory` for `built-in`.
        var tagger: URL?
        /// `tagger: false`, which turns off the one the script declares.
        var taggerOff = false
        var body: Transform.Body?
        var folder: TransformFolder?
        var timeout: Double?
        /// Where the body was read from, for a `prompt:` or `replace:` written
        /// as `{ path: … }`. Nil for an inline one.
        var source: TransformFolder.Resolved?
        /// More than one of `prompt:`, `replace:` and `command:` on one entry.
        var namesBoth = false
        /// A `path:` that named a file this could not read, in words.
        var unreadable: String?
        /// `tests: { path: heldout.yaml }` — the set `--eval` scores by default.
        var tests: String?
        /// `offer: true` — put this on the pill after a dictation.
        var offer = false
        /// `key: f` — the letter shown on its chip.
        var offerKey = ""
        /// `done: Trace opened` — what the pill says when this transform
        /// returns the text unchanged.
        ///
        /// For a transform that acts instead of rewriting. One that opens a
        /// trace leaves the sentence alone by design, and the pill's honest
        /// "nothing to change" then reads as a failure.
        var done = ""
        /// `failed: |` — what the pill says when this transform could not run.
        /// Markdown, several lines.
        var failed = ""
        /// `say: [slack mentions, mentions]` — what to call it out loud.
        var say: [String] = []
        /// `model: gpt`, or `model: { use: gpt, reasoning: low }`.
        var model: ModelRef?

        enum CodingKeys: String, CodingKey, CaseIterable {
            case name, description, display, confirm, prompt, content, replace, command
            case tests, returns, offer, model, say, done, failed, parse, readings, runner, tagger
            case offerKey = "key"
            case timeout = "timeout_seconds"
        }

        /// The mapping form of a body: `prompt: { path: slack.md }`.
        ///
        /// A scalar stays a scalar — an inline `prompt: |` is unchanged, and a
        /// three-line prompt is worse in a file than in the config it belongs
        /// to. This is for the ones long enough to want an editor of their own.
        private struct BodyFile: Decodable {
            var path: String

            enum CodingKeys: String, CodingKey, CaseIterable { case path }
        }

        static var schemaKeys: [String] { CodingKeys.allCases.map(\.stringValue) }
        static var bodyFileKeys: [String] { BodyFile.CodingKeys.allCases.map(\.stringValue) }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func trimmed(_ key: CodingKeys) throws -> String {
                (try c.decodeIfPresent(String.self, forKey: key) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            /// The `path:` of a body written as a mapping, or nil when the key
            /// is absent or holds a scalar.
            func path(_ key: CodingKeys) -> String? {
                guard let file = try? c.decodeIfPresent(BodyFile.self, forKey: key) else {
                    return nil
                }
                let written = file.path.trimmingCharacters(in: .whitespacesAndNewlines)
                return written.isEmpty ? nil : written
            }
            name = try trimmed(.name)
            description = try trimmed(.description)
            display = try trimmed(.display)
            if let directory = decoder.userInfo[.configDirectory] as? URL {
                folder = TransformFolder(configDirectory: directory, name: name)
            }
            confirm = try c.decodeIfPresent(Bool.self, forKey: .confirm) ?? true
            timeout = try c.decodeIfPresent(Double.self, forKey: .timeout)
            do {
                written = try Transform.Needs(from: decoder)
            } catch let refused as Transform.Needs.Refused {
                unreadable = refused.why
            }
            // Written either way — `tests: heldout.yaml` and
            // `tests: { path: heldout.yaml }` mean the same thing — and
            // refused when it is neither. A mapping
            // that is not `{ path: … }` — `tests: { file: heldout.yaml }` —
            // used to decode as nothing at all, and the transform then scored
            // `cases.yaml` while the config said otherwise. A key that does
            // not do what it says is worse than one that fails.
            if let written = path(.tests) {
                tests = written
            } else if let scalar = try? trimmed(.tests) {
                tests = scalar.isEmpty ? nil : scalar
            } else {
                unreadable = "`tests:` is neither a filename nor `{ path: <filename> }`"
            }

            // `try?` because a `model:` this cannot read is one setting gone
            // wrong, not a transform worth dropping: it then runs on the
            // default model, which is what it did before the key existed.
            // `--check-config` names anything the mapping got wrong.
            model = (try? c.decodeIfPresent(ModelRef.self, forKey: .model)) ?? nil

            offer = try c.decodeIfPresent(Bool.self, forKey: .offer) ?? false
            // One letter, upper case. The chip draws it as a keycap and a
            // keycap holds one character; a key is printed in capitals whatever
            // the config wrote it as.
            offerKey = String(try trimmed(.offerKey).prefix(1)).uppercased()
            done = try trimmed(.done)
            // Ends only: the inner newlines are the paragraphs and the fence.
            failed = try trimmed(.failed)
            // One string or a list, because most transforms want one alias and
            // writing `say: bullets` should not be an error.
            //
            // Absent and unreadable are told apart. Both used to answer with an
            // empty list, so `say: 42` left the transform in the catalogue with
            // no alias — and the only symptom was that the words you had put
            // there stopped reaching it, which is a routing bug to chase rather
            // than a config line to fix. `--check-config` names it now.
            if c.contains(.say) {
                if let one = try? c.decode(String.self, forKey: .say) {
                    say = [one]
                } else if let listed = try? c.decode([String].self, forKey: .say) {
                    say = listed
                } else {
                    unreadable = "has a `say:` that is neither a word nor a list of words"
                }
            }
            say = say.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            // A body written either way. The mapping is tried first and only
            // succeeds on `{ path: <string> }`, so nothing that decoded before
            // decodes differently now: a table whose one entry happens to be
            // `path: [chemin]` is an array and falls through to the table, and
            // a malformed table still throws where it always did rather than
            // quietly arriving as an entry with no body.
            let promptPath = path(.prompt) ?? path(.content)
            let instructions = promptPath == nil
                ? (try trimmed(.prompt).isEmpty ? trimmed(.content) : trimmed(.prompt))
                : ""
            let tablePath = path(.replace)
            let table = tablePath == nil
                ? try c.decodeIfPresent([String: [String]].self, forKey: .replace)
                : nil
            let command = try trimmed(.command)

            namesBoth = [
                !instructions.isEmpty || promptPath != nil,
                table != nil || tablePath != nil,
                !command.isEmpty
            ].filter { $0 }.count > 1

            // Assigned through a local rather than into `unreadable` directly.
            // The tuple form overwrote whatever was already there, so a
            // malformed `tests:` was erased the moment the body happened to
            // read successfully — and the entry was then kept, scoring
            // `cases.yaml` while the config said otherwise. The first reason
            // an entry cannot be used is the one worth reporting; a body that
            // is fine has nothing to say about a key that is not.
            var bodyProblem: String?
            if !command.isEmpty {
                body = .command(command)
            } else if let table {
                body = .replace(table)
            } else if !instructions.isEmpty {
                body = .prompt(instructions)
            } else if let promptPath {
                (body, source, bodyProblem) = readPrompt(promptPath)
            } else if let tablePath {
                (body, source, bodyProblem) = readTable(tablePath)
            }
            unreadable = unreadable ?? bodyProblem

            if !command.isEmpty, let folder,
               let script = CommandRunner.parts(of: command, in: folder).resolved {
                do {
                    declared = try Transform.Needs.declared(in: script.url)
                } catch let refused as Transform.Needs.Refused {
                    unreadable = unreadable ?? "has a script whose `parrotflow:` line \(refused.why)"
                } catch {}
            }
            let json = !command.isEmpty && (written.returnsJSON ?? declared.returnsJSON ?? false)
            if let parse = written.parse, parse != .off, !json {
                unreadable = unreadable
                    ?? "has `parse: \(parse.spelled)`, which only a `command:` with `returns: json` can read"
            }
            if written.readings == true, !json {
                unreadable = unreadable
                    ?? "has `readings: true`, which only a `command:` with `returns: json` can read"
            }
            taggerOff = (try? c.decode(Bool.self, forKey: .tagger)) == false
            let folderWritten = taggerOff ? "" : try trimmed(.tagger)
            if !folderWritten.isEmpty {
                let builtIn = folderWritten == "built-in"
                tagger = builtIn ? DisfluencyTaggers.directory
                    : URL(fileURLWithPath: (folderWritten as NSString).expandingTildeInPath, isDirectory: true)
                if !json {
                    unreadable = unreadable
                        ?? "has `tagger:`, which only a `command:` with `returns: json` can read"
                } else if !builtIn, !folderWritten.hasPrefix("/"), !folderWritten.hasPrefix("~") {
                    unreadable = unreadable ?? "has a `tagger:` that is not `built-in`, `false` or a full path"
                }
            }
            if written.runner == .python, !json {
                unreadable = unreadable
                    ?? "has `runner: python`, which only a `command:` with `returns: json` can use"
            }
        }

        /// A prompt file, read verbatim. No front matter, no templating: what is
        /// in the file is what the model is told, and a format to learn between
        /// the two is a format to get wrong.
        private func readPrompt(_ path: String)
            -> (Transform.Body?, TransformFolder.Resolved?, String?) {
            guard let found = folder?.resolve(path) else {
                return (nil, nil, "prompt: no file at \(path)")
            }
            guard let text = try? String(contentsOf: found.url, encoding: .utf8) else {
                return (nil, nil, "prompt: could not read \(found.path)")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return (nil, nil, "prompt: \(found.path) is empty")
            }
            return (.prompt(trimmed), found, nil)
        }

        /// A `replace:` file holds the same mapping the inline table would.
        private func readTable(_ path: String)
            -> (Transform.Body?, TransformFolder.Resolved?, String?) {
            guard let found = folder?.resolve(path) else {
                return (nil, nil, "replace: no file at \(path)")
            }
            guard let text = try? String(contentsOf: found.url, encoding: .utf8) else {
                return (nil, nil, "replace: could not read \(found.path)")
            }
            guard let table = try? YAMLDecoder().decode([String: [String]].self, from: text) else {
                return (nil, nil, "replace: \(found.path) is not a table of"
                    + " `wanted: [heard, heard]`")
            }
            return (.replace(table), found, nil)
        }
    }

    /// A `transforms:` section, wherever it is written.
    ///
    /// Exposed so a `--pipeline` fixture can carry one and have it read by the
    /// type that reads the real thing, rather than by a second parser that
    /// would be free to disagree about what a transform is.
    static func transforms(from decoder: Decoder) throws -> [Transform] {
        assembled(try [TransformEntry](from: decoder)).kept
    }

    /// The keys a `transforms:` entry and a `{ path: }` body are read with.
    static var transformKeys: [String] { TransformEntry.schemaKeys }
    static var bodyFileKeys: [String] { TransformEntry.bodyFileKeys }

    /// The entries worth keeping, with a line in the log for each that is not.
    ///
    /// An entry with no name, or with no body to run, cannot be routed to or
    /// run, and dropping it silently is how a typo becomes an evening. Reported
    /// rather than thrown, so one bad entry does not cost you the rest.
    ///
    /// `unreadable` comes back separately because one of these reasons is not
    /// like the others. An entry naming no body is a half-written config; an
    /// entry whose `path:` points at a file that is not there is a config that
    /// says exactly what it wants and cannot have it, and a log line is not
    /// enough for the difference between "the stage does nothing" and "the
    /// stage is not there" — so `--check-config` gets to say it too.
    private static func assembled(
        _ entries: [TransformEntry]
    ) -> (kept: [Transform], unreadable: [String]) {
        var kept: [Transform] = []
        var unreadable: [String] = []
        for entry in entries {
            guard !entry.name.isEmpty else {
                Log.write("transforms: skipped an entry with no name")
                continue
            }
            if entry.namesBoth {
                // Preferring one would run something the config did not ask
                // for, on text nobody sees beforehand.
                Log.write(
                    "transforms: \"\(entry.name)\" names more than one of "
                    + "`prompt:`, `replace:` and `command:`; skipped"
                )
                continue
            }
            if let why = entry.unreadable {
                let said = "transforms: \"\(entry.name)\" \(why); skipped"
                Log.write(said)
                unreadable.append(said)
                continue
            }
            // A name the scope already uses. Dropped rather than reported and
            // kept, because a stage files its variables under its own name and
            // this one would write over `lists.determiners` or `asr.confidence`.
            //
            // Asked here, where the name is declared, because `Pipeline
            // .validate` asks it of the spelling a *step* wrote and the two are
            // not the same question. And asked case-insensitively, because
            // `transform(named:)` is: a step spelled `lists` reaches a transform
            // declared `Lists`, and `Pipeline.namespace` then files it under the
            // step's spelling. Either casing is a way into the same namespace,
            // so neither may be declared.
            if let taken = Scope.reserved.first(where: {
                $0.caseInsensitiveCompare(entry.name) == .orderedSame
            }) {
                let said = "transforms: \"\(entry.name)\" would file its variables where"
                    + " \(taken) already is; skipped — rename it"
                Log.write(said)
                unreadable.append(said)
                continue
            }
            guard let body = entry.body else {
                Log.write(
                    "transforms: \"\(entry.name)\" has none of "
                    + "`prompt:`, `replace:` or `command:`; skipped"
                )
                continue
            }
            guard !kept.contains(where: {
                $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
            }) else {
                // First wins, which puts `transforms:` ahead of the older
                // `prompts:` — a config carrying both has moved an entry and
                // not yet deleted the old one.
                Log.write("transforms: \"\(entry.name)\" is defined twice; kept the first")
                continue
            }
            if entry.description.isEmpty {
                Log.write("transforms: \"\(entry.name)\" has no description; the router cannot pick it")
            }
            kept.append(Transform(
                name: entry.name, description: entry.description,
                display: entry.display,
                folder: entry.folder, timeout: entry.timeout,
                confirm: entry.confirm, written: entry.written, declared: entry.declared, writtenTagger: entry.tagger, taggerOff: entry.taggerOff,
                offer: entry.offer, offerKey: entry.offerKey, done: entry.done,
                failed: entry.failed,
                say: entry.say,
                body: body, source: entry.source,
                tests: entry.tests, model: entry.model
            ))
        }
        return (kept, unreadable)
    }

    /// A named thing that takes text and gives text back.
    ///
    /// Two bodies, because the two ways to rewrite a transcript have nothing in
    /// common but their shape. A `prompt:` asks the local model, costs about a
    /// second and can do what no table expresses. A `replace:` is a
    /// substitution table of its own, costs nothing, and is exact.
    ///
    /// They live in one list because everything downstream wants them in one
    /// list: a pipeline step names either with `transform:`, and the voice
    /// router reads the same `description` off both. Two sections would have
    /// meant two namespaces for one question — "what can this app do to my
    /// text" — and a pipeline key per kind.
    ///
    /// `replace:` exists because `transcription.replacements` is a single table
    /// applied by a single stage: it cannot be two tables running in two places
    /// under two conditions. Wanting "user dot name" to become `user.name` in a
    /// terminal and `` `user.name` `` in chat is what a named table is for.
    struct Transform: Equatable {
        var name: String
        var description: String
        /// What goes on screen while this runs — "Formatting functions…",
        /// "Fixing grammar…".
        ///
        /// Not the description. The description is written for the router, in
        /// the words you would say to ask for this; a display is written for
        /// you, in the words that make a paused menu bar legible. A pipeline
        /// stage is the case that needs it: nothing on screen ever said which
        /// of them the second you are waiting on belongs to.
        ///
        /// Empty means say nothing, which is right for a table — it finishes
        /// before the label could be read, and a flash nobody can read is
        /// worse than no flash at all.
        var display: String = ""
        /// The folder this transform owns — `transforms/<name>/` beside the
        /// config that declared it — which is what a relative path is resolved
        /// against and the working directory a `command:` runs in. Nil when it
        /// was not decoded from a file: a default, or a test.
        var folder: TransformFolder?
        /// How long a `command:` may take before the transcript is let through
        /// untouched. Nil means `CommandRunner.timeout`, which is two seconds.
        ///
        /// Two seconds is right for a script and wrong for one that asks a
        /// model: Ollama takes 7–10s when the weights have to come back off
        /// disk, so the first correction after a pause silently did nothing.
        /// Per transform rather than global, because the two live in the same
        /// pipeline and want different answers.
        var timeout: Double?
        /// Show the result and wait before replacing anything. Only consulted
        /// when a transform is run over your selection — a pipeline stage runs
        /// on a transcript nobody has seen yet, so there is nothing to confirm.
        var confirm: Bool = true
        /// `returns:`, `parse:`, `readings:` and `runner:` as the config entry wrote
        /// them. A key written here wins over the script's line.
        var written = Needs()
        /// The same keys from the script's `parrotflow:` line, read at load.
        var declared = Needs()
        /// Whether a `command:` speaks the structured protocol — `{text, ctx}`
        /// in, `{text?, vars?}` out — rather than plain text on stdin and stdout.
        ///
        /// Declared rather than detected. Reading the output to decide would
        /// break on the one transcript most likely to arrive in a folder with a
        /// `code_identifiers` stage in it: a sentence that *is* a JSON object.
        /// It would also make a script's protocol depend on its answer, so a
        /// stage would change contract on one sentence in a thousand and nowhere
        /// else.
        ///
        /// Off by default, and off is the whole of the old contract: stdout is
        /// the transcript, `sed` is still a transform, and nothing anybody has
        /// already written has to change.
        var returnsJSON: Bool { written.returnsJSON ?? declared.returnsJSON ?? false }
        /// The syrinx parse of the text in the envelope. Only on a
        /// `returns: json` command; anything else is refused.
        /// What the script declares beyond the protocol is dropped when the
        /// config turns the protocol off.
        var parse: Needs.Parse {
            written.parse ?? (returnsJSON ? declared.parse : nil) ?? .off
        }
        /// Qwen's readings of each sentence boundary in the envelope. Only on
        /// a `returns: json` command.
        var readings: Bool { written.readings ?? (returnsJSON ? declared.readings : nil) ?? false }
        /// The config's `tagger:`, and whether it said `false`.
        var writtenTagger: URL?
        var taggerOff = false
        /// A folder holding a word tagger, whose cuts go in the envelope as
        /// `removals`. Nil loads nothing. See `WordTagger`.
        var tagger: URL? {
            guard returnsJSON, !taggerOff else { return nil }
            return writtenTagger ?? (declared.tagger == true ? DisfluencyTaggers.directory : nil)
        }
        /// `python`: the warm worker runs the script's `run(envelope)`. See
        /// `PythonRunner`. Only on a `returns: json` command.
        var runner: Needs.Runner {
            returnsJSON ? written.runner ?? declared.runner ?? .process : .process
        }
        /// Whether this gets a chip on the pill after a dictation, next to
        /// Correct.
        ///
        /// Off by default. The offer is on screen for a few seconds and every
        /// entry costs the others room, so a transform joins it only by asking
        /// — it holds what you reach for without thinking, not every transform
        /// a config happens to define.
        var offer: Bool = false
        /// The letter shown on that chip. Empty when the config named none; the
        /// chip is still there and still clickable.
        var offerKey: String = ""
        /// `done:` — what the pill says when this transform leaves the text
        /// alone on purpose. Empty for one that rewrites, which is all of them
        /// but the ones that act.
        var done: String = ""
        /// `failed:` — what the pill says when this transform could not run at
        /// all, as markdown. Empty for one with nothing to add to the error.
        var failed: String = ""
        /// What to call this out loud, besides its name.
        ///
        /// A name is written for a config file — `slack_mentions`, `code_identifiers` — and nobody says an underscore. An alias is what you would actually
        /// ask for, and it is the difference between a script the keyed path
        /// can reach without a model and one it cannot reach at all.
        ///
        /// Only the keyed path reads these. `"hey parrot"` goes to the router,
        /// where a `description` is the thing written to be matched against.
        var say: [String] = []
        var body: Body
        /// Where the body was read from, when it was read from a file at all —
        /// `prompt: { path: slack.md }`. Nil for an inline body, and nil for a
        /// `command:`, whose file is resolved at the moment it runs because
        /// where the arguments begin is a question only the file system can
        /// answer. `--check-config` prints it: a prompt present both in the
        /// folder and beside the config is otherwise invisible, and "which one
        /// is running" is the first question when something is wrong.
        var source: TransformFolder.Resolved?
        /// The case set `--eval <name>` scores this against, when it is not the
        /// `cases.yaml` every folder has by convention. Relative to the folder,
        /// like everything else a transform names.
        var tests: String?
        /// Which model this prompt runs on, and what it changes about it.
        ///
        /// Nil is `llm.default`, which is what nearly every transform wants.
        /// A `replace:` or `command:` transform asks no model anything, so it
        /// is meaningless there and `--check-config` says so.
        var model: ModelRef?

        enum Body: Equatable {
            /// Instructions for the local model.
            case prompt(String)
            /// A table of its own, in the shape of `transcription.replacements`
            /// — the spelling you want, and the ways it comes out wrong.
            case replace([String: [String]])
            /// A program to pipe the transcript through: it arrives on stdin
            /// and comes back on stdout.
            ///
            /// The other two bodies can only do what this app already knows
            /// how to do, and every new kind of rewrite meant a new primitive.
            /// Spoken identifiers were going to need case conversion in the
            /// substitution engine; the next thing would need something else.
            /// A command needs nothing: whatever you can write, you can run.
            ///
            /// The cost is that config.yaml now executes code, which
            /// `--check-config` says out loud.
            case command(String)
        }

        var isPrompt: Bool {
            if case .prompt = body { return true }
            return false
        }

        var isTable: Bool {
            if case .replace = body { return true }
            return false
        }

        /// The display as it goes on screen, or nil when none was written.
        ///
        /// The ellipsis is added rather than asked for. Every other waiting
        /// message in the app ends in one — "Transcribing…", "Thinking…" —
        /// and a config that has to remember the punctuation is one where
        /// half the entries eventually do not.
        var displayLabel: String? { Self.label(display) }

        static func label(_ display: String) -> String? {
            let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return trimmed.hasSuffix("…") || trimmed.hasSuffix("...")
                ? trimmed : trimmed + "…"
        }

        /// What the menu bar says while this runs, or the transform's own name
        /// when nothing was written — see `Prompt.progressLabel`.
        var progressLabel: String {
            Self.label(display) ?? "\(name)…"
        }

        /// The prompt-shaped view of this transform, for everything that
        /// already speaks `Prompt` — the router, `PromptRunner`, the panels.
        var asPrompt: Prompt? {
            guard case .prompt(let content) = body else { return nil }
            return Prompt(
                name: name, description: description, content: content,
                display: display, confirm: confirm
            )
        }

        /// Where this transform's body came from on disk, resolved absolute, or
        /// nil when it is written inline — or is a bare `sed` for the shell to
        /// find on PATH, which is a command that runs and has no file.
        ///
        /// A `command:` is resolved here and now rather than at decode time.
        /// Where the program ends and its arguments begin is a question only
        /// the file system can answer, and the answer changes the moment a
        /// script is created: a config loaded before you wrote the file must
        /// not go on insisting it is missing.
        var resolvedSource: TransformFolder.Resolved? {
            if case .command(let command) = body {
                return CommandRunner.parts(of: command, in: folder).resolved
            }
            return source
        }

        /// The rules a `replace:` body applies, flattened.
        var rules: [Transcription.Rule] {
            guard case .replace(let table) = body else { return [] }
            return Transcription.rules(from: table)
        }
    }

    /// An instruction you can reach by voice: "hey parrot, make that a list".
    ///
    /// The description is not documentation — it is the only thing the router
    /// sees when deciding where a spoken instruction goes, so it is doing real
    /// work and wants to read like the thing you would say.
    ///
    /// `content` is the standing rule. What you actually said arrives
    /// separately, because the same prompt has to serve "format those dates
    /// ISO" and "format those dates with slashes" — see `Router`.
    struct Prompt: Codable, Equatable {
        var name: String
        var description: String
        var content: String
        /// What goes on screen while this runs — see `Transform.display`.
        var display: String = ""
        /// Show the result and wait for you before replacing anything.
        ///
        /// On by default: a transform overwrites text you selected, triggered
        /// by voice, with no dialog in the way. Turn it off per prompt once
        /// that prompt has earned it.
        var confirm: Bool = true

        enum CodingKeys: String, CodingKey {
            case name, description, content, display, confirm
        }

        init(
            name: String, description: String, content: String,
            display: String = "", confirm: Bool = true
        ) {
            self.name = name
            self.description = description
            self.content = content
            self.display = display
            self.confirm = confirm
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try c.decodeIfPresent(String.self, forKey: .name) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            description = (try c.decodeIfPresent(String.self, forKey: .description) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            content = (try c.decodeIfPresent(String.self, forKey: .content) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            display = (try c.decodeIfPresent(String.self, forKey: .display) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            confirm = try c.decodeIfPresent(Bool.self, forKey: .confirm) ?? true
        }

        /// The display as it goes on screen, or the prompt's own name when
        /// nothing was written — which is what this path showed before
        /// `display:` existed, so a config that says nothing loses nothing.
        var progressLabel: String {
            Transform.label(display) ?? "\(name)…"
        }

        /// The transform-shaped view, for the catalogue — which now holds
        /// transforms rather than prompts, and has to be able to hold the
        /// free-form one too. It is a prompt that no config declares.
        ///
        /// `model:` is what `commands.catch_all` binds. A prompt no config
        /// declares can carry no `model:` of its own, so the caller passes the
        /// one the config named for it.
        func asTransform(model: ModelRef? = nil) -> Transform {
            var made = Transform(
                name: name, description: description, display: display,
                confirm: confirm, body: .prompt(content)
            )
            made.model = model
            return made
        }

        /// Where the spoken instruction goes if the prompt asks for it inline.
        static let instructionPlaceholder = "{{instruction}}"

        var wantsInstructionInline: Bool {
            content.contains(Self.instructionPlaceholder)
        }
    }

    /// A local Ollama model, used to interpret spoken commands.
    /// How long a release has to have existed before this Mac will take it.
    ///
    /// Not a polling interval — the check itself is hourly. This is a waiting
    /// period, and it is the only defence a one-person project has against its
    /// own release pipeline being taken: a bad release that is noticed and
    /// pulled inside the window is one nobody's app ever offered. See
    /// `Updates` for why that is worth a setting.
    struct UpdatePolicy: Codable, Equatable {
        /// Negative never asks GitHub at all. Zero takes a release the day it
        /// is published. Anything else waits that many days.
        ///
        /// Zero by default, which is what `built-in/config.example.yaml` has
        /// always shipped — the two disagreed, so a config with no `updates:`
        /// block waited a week and a config seeded from the example did not.
        /// Anyone who wants the waiting period sets it; see the note above for
        /// what it is for.
        var afterDays: Int = 0

        enum CodingKeys: String, CodingKey, CaseIterable {
            case afterDays = "after_days"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let v = try c.decodeIfPresent(Int.self, forKey: .afterDays) { afterDays = v }
        }
    }

    /// Which model runs what, and the Ollama one this key used to be.
    ///
    /// `model:`, `endpoint:`, `timeout_seconds:` and `keep_loaded:` are the
    /// whole of the old key and still read exactly as they did: together they
    /// define a model named `local`, which is what everything points at when
    /// nothing says otherwise. A config written before `models:` existed is
    /// unchanged by all of this.
    ///
    /// `router` and `vocabulary` are named separately because they are not
    /// like the others: they run on every dictation, they are what you wait
    /// on with the pill on screen, and they carry your transcript. Local is
    /// the right answer for both far longer than it is for a rewrite.
    /// Retired. Decoded only to notice that a config still carries `llm:`, so
    /// `problems` can refuse it and name what replaced each key. Nothing reads
    /// a value out of it.
    struct LLM: Codable, Equatable {
        var enabled: Bool = true
        var model: String = "gemma4:e4b-mlx"
        var endpoint: String = "http://localhost:11434"
        var timeoutSeconds: Double = 20
        /// Load the model at launch and pin it in Ollama's memory. Trades a few
        /// GB of RAM for corrections that answer in 1–2s instead of 7–10s.
        var keepLoaded: Bool = true
        /// The model a transform runs on when it names none. Empty means
        /// `local` — the one `model:` above describes.
        var defaultModel: String = ""
        /// The model behind "hey parrot, …". Empty means `default`.
        var router: String = ""
        /// The model behind the vocabulary stage. That stage calls no model
        /// now — read, like the rest of `llm:`, only so `problems` can say so.
        var vocabulary: String = ""

        enum CodingKeys: String, CodingKey, CaseIterable {
            case enabled, model, endpoint, router, vocabulary
            case defaultModel = "default"
            case timeoutSeconds = "timeout_seconds"
            case keepLoaded = "keep_loaded"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let v = try c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .model) { model = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .endpoint) { endpoint = v }
            if let v = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) { timeoutSeconds = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .keepLoaded) { keepLoaded = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .defaultModel) { defaultModel = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .router) { router = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .vocabulary) { vocabulary = v }
        }
    }

    /// Which job a call belongs to, for `model(for:)`.
    enum ModelJob: Equatable {
        /// A transform, the free-form prompt, a correction — anything the
        /// speaker asked for by name.
        case general
        /// "hey parrot, …", said before anything else and waited on.
        case router
        /// Reading a rule out of a spoken spelling.
        case spelling
    }

    /// What the activation phrase can reach, and which model does each part.
    ///
    /// The router picks a capability; `spelling` and `catch_all` are two of the
    /// things it can pick. All three are the spoken-command path, so they bind
    /// here rather than under a key named after the technology.
    ///
    /// A model named nowhere runs on the default — the one entry in `models:`
    /// carrying `default: true`.
    struct Commands: Decodable, Equatable {
        /// Matching what you said to a capability. Runs on every "hey parrot",
        /// and it is what you wait on with the pill on screen.
        var router: String = ""
        /// Reading a rule out of "Tasmin spells T A S M E E N". A built-in, so
        /// it can carry no `model:` of its own the way a transform can.
        var spelling: String = ""
        /// The instruction no capability covers — "use the 24 hour clock".
        ///
        /// `false` refuses them instead. It was `free_form:` at the top level,
        /// and it is here because it is one of the router's answers rather than
        /// a setting of its own.
        var catchAll: ModelRef? = ModelRef()
        /// Whether the catch-all is allowed at all.
        var catchAllEnabled = true

        enum CodingKeys: String, CodingKey, CaseIterable {
            case router, spelling
            case catchAll = "catch_all"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let v = try c.decodeIfPresent(String.self, forKey: .router) { router = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .spelling) { spelling = v }
            // Three spellings, because the key answers two questions at once:
            // whether the catch-all runs, and what it runs on. `false` is the
            // only one that turns it off.
            if let on = ((try? c.decodeIfPresent(Bool.self, forKey: .catchAll)) ?? nil) {
                catchAllEnabled = on
                catchAll = on ? ModelRef() : nil
            } else if let ref = try c.decodeIfPresent(ModelRef.self, forKey: .catchAll) {
                catchAll = ref
                catchAllEnabled = true
            }
        }
    }

    /// Every model this config can reach, by name.
    ///
    /// Only what `models:` defines. There is no implicit entry.
    ///
    /// `llm:` used to describe one Ollama model called `local`, and everything
    /// fell back to it. A model you cannot see in the file is a model nobody
    /// can reason about — it read as the app's own rather than as yours, and
    /// it was built from this struct's defaults on a config that named no
    /// Ollama model at all. `llm:` is refused now; see `Config.problems`.
    var modelsByName: [String: ModelSpec] { models }

    func model(named name: String) -> ModelSpec? {
        modelsByName[name.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    /// The name everything falls back to: the entry carrying `default: true`,
    /// or the only entry there is.
    ///
    /// One model needs no flag — there is nothing to choose between. Several
    /// with none marked is refused rather than guessed at, so this returning
    /// the first sorted name is a value for the error path to print, not a
    /// choice anybody relies on.
    var defaultModelName: String {
        let all = modelsByName
        if let claimed = all.values.filter(\.isDefault).map(\.name).sorted().first {
            return claimed
        }
        if all.count == 1, let only = all.keys.first { return only }
        return all.keys.sorted().first ?? ""
    }

    /// The name a job runs under when nothing overrides it.
    func modelName(for job: ModelJob) -> String {
        func written(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let fallback = defaultModelName
        switch job {
        case .general: return fallback
        case .router: return written(commands.router).isEmpty ? fallback : written(commands.router)
        case .spelling:
            return written(commands.spelling).isEmpty ? fallback : written(commands.spelling)
        }
    }

    /// The model a call runs on: what the call site named, else what the job
    /// is bound to, else `local`.
    ///
    /// A name nothing defines falls back rather than failing. `--check-config`
    /// refuses it by name, and a typo costing you the default model is better
    /// than a typo costing you the sentence.
    func model(for job: ModelJob = .general, override: ModelRef? = nil) -> ModelSpec {
        let all = modelsByName
        let asked = (override?.use).flatMap { $0.isEmpty ? nil : all[$0] }
        let base = asked ?? all[modelName(for: job)] ?? all["local"] ?? ModelSpec()
        return base.applying(override)
    }

    /// The model a transform's prompt runs on.
    func model(for transform: Transform) -> ModelSpec {
        model(for: .general, override: transform.model)
    }

    /// Everything `models:` and the keys pointing into it get wrong.
    func modelProblems() -> [String] {
        var found: [String] = []
        let all = modelsByName
        for name in all.keys.sorted() {
            guard let spec = all[name] else { continue }
            found += spec.refused.map { "models.\(name): \($0)" }
            if spec.model.isEmpty {
                found.append("models.\(name): no `model:` — nothing says what to ask for")
            }
            guard !spec.api.isLocal else { continue }
            if !spec.key.isSet {
                found.append("models.\(name): `api: \(spec.api.rawValue)` needs an `api_key:`")
            } else if spec.key.resolve() == nil {
                let fix = spec.key.kind == .keychain
                    ? " — add one with `--set-key \(name)`" : ""
                found.append("models.\(name): no key at \(spec.key.described)\(fix)")
            }
        }
        let names = all.keys.sorted().joined(separator: ", ")
        for (key, written) in [
            ("commands.router", commands.router), ("commands.spelling", commands.spelling),
        ] {
            let name = written.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, all[name] == nil else { continue }
            found.append("\(key): no model named \"\(name)\" — have: \(names)")
        }
        // The third binding, and the only one that is a `ModelRef` rather than
        // a bare name, so it can also carry what only a `models:` entry may
        // say. Unchecked, a typo here costs the model you chose the catch-all
        // for — the one case that most wants a model of its own.
        if let ref = commands.catchAll {
            found += ref.rejected.map { "commands.catch_all: \($0)" }
            let name = ref.use.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, all[name] == nil {
                found.append("commands.catch_all: no model named \"\(name)\" — have: \(names)")
            }
        }

        // Which model everything falls back to. One entry needs no flag —
        // there is nothing to choose between — so this only speaks up when
        // there is a choice and the file does not make it, or makes it twice.
        let claimed = all.values.filter(\.isDefault).map(\.name).sorted()
        if claimed.count > 1 {
            found.append("models: \(claimed.joined(separator: " and ")) both say"
                + " `default: true` — exactly one may")
        } else if claimed.isEmpty, all.count > 1 {
            found.append("models: none says `default: true`, and there are"
                + " \(all.count) to choose from — put it on the one that should"
                + " run what names no model: \(names)")
        }
        for transform in transforms {
            guard let ref = transform.model else { continue }
            found += ref.rejected.map { "transforms.\(transform.name).model: \($0)" }
            let name = ref.use.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, all[name] == nil {
                found.append("transforms: \"\(transform.name)\" names model \"\(name)\","
                    + " which `models:` does not define — have: \(names)")
            }
            if !transform.isPrompt {
                found.append("transforms: \"\(transform.name)\" has a `model:` and never"
                    + " asks a model anything — only a `prompt:` does")
            }
        }
        return found
    }

    /// Decodable and not Encodable, like `Config` itself and for the same
    /// reason: nothing writes a config back out, and `activationPhrase` is a
    /// view over the list rather than storage.
    struct Transcription: Decodable, Equatable {
        var enabled: Bool = true
        /// `paste` types the transcript into the frontmost app (needs
        /// Accessibility). `clipboard` just copies it and lets you paste.
        var insertMode: InsertMode = .paste
        /// Say this instead of dictating, and what follows is an instruction
        /// rather than text. Empty disables it.
        ///
        /// Called `correction_phrase` when the only instruction was fixing a
        /// spelling, and `activation_phrase` when there was only ever one.
        /// Both still read, and either may be written as a single phrase or as
        /// a list — a config in any of the three shapes decodes the same way.
        ///
        /// Several because one phrase cannot be said in every position. "hey
        /// parrot" opens an utterance and reads as nonsense inside one; "by the
        /// way parrot" is the reverse. Empty disables the whole thing.
        var activationPhrases: [String] = ["hey parrot"]

        /// The one to show when a single phrase has to be named — a menu
        /// label, a first-run message. The first is the one to teach.
        var activationPhrase: String { activationPhrases.first ?? "" }
        /// Last-resort in-place correction for surfaces the accessibility API
        /// cannot write, such as terminals: clear the input line with readline
        /// keys and retype it.
        ///
        /// On by default, because a terminal is where a developer dictates and
        /// without this a correction there does nothing. It clears the line to
        /// do it, so it only fires when the line is recognisably one we wrote —
        /// that guard is what makes the default defensible.
        var rewriteLine: Bool = true
        /// Languages you dictate in, most common first.
        ///
        /// Not passed to Parakeet — it transcribes multilingually on its own
        /// and reports no language. The list is what constrains ParrotFlow's
        /// own language detection, which is why naming only the languages you
        /// actually use makes it more accurate, and it selects the correction
        /// prompt written for that language. One entry means no detection runs
        /// at all.
        var languages: [String] = ["en"]

        /// The pass that reads the decoder's output. Fixed, not ordered —
        /// see `Pipeline.resolved(config:)`.
        var vocabulary = Vocabulary()
        /// A span respelled the way the screen writes it, after the last step
        /// — see `ContextSpelling`.
        var contextSpelling = ContextSpelling()
        /// How the screen is read at the press, for `context` and
        /// `context_spelling` alike — see `Context`.
        var context = ContextRead()

        /// The marks a boundary is read with — see `ReadingsField`.
        func marks(for language: String) -> [String] {
            Language.builtIn[language]?.marks ?? Language.defaultMarks
        }

        /// How far the heard word must win by before `SlotReference` refuses
        /// a rewrite. Read by `--slot-gap` only.
        func slotFloor(for language: String) -> Double {
            Language.builtIn[language]?.slotFloor ?? Language.defaultSlotFloor
        }

        /// What one language gets. Nothing in the file decodes into it.
        struct Language: Equatable {
            var marks: [String]?
            var slotFloor: Double?

            static let defaultMarks = [".", ",", "?"]
            /// English's floor. Ordinary words sit at -0.30 to -0.43 and
            /// correct rewrites at -0.02 to -0.18, and nothing lands between.
            static let defaultSlotFloor = 0.20

            /// What each language gets with nothing in the file.
            ///
            /// French gaps are compressed by about a third. On a 201-case
            /// French bench the English floor wrongly refuses 7 correct
            /// rewrites of 84 and 0.30 refuses 2. No single value serves both:
            /// 0.40 is free in both and costs the English gate 35 of the 55
            /// wrong rewrites it catches.
            static let builtIn: [String: Language] = [
                "en": Language(marks: defaultMarks, slotFloor: defaultSlotFloor),
                // French writes a colon where English writes a full stop, so
                // it is a reading here and not an ender.
                "fr": Language(marks: [".", ",", "?", ":"], slotFloor: 0.30),
            ]

            init(marks: [String]? = nil, slotFloor: Double? = nil) {
                self.marks = marks
                self.slotFloor = slotFloor
            }
        }

        enum InsertMode: String, Codable, Equatable {
            case paste
            case clipboard
        }

        /// On unless turned off. It reads the screen and the field at every
        /// press.
        struct ContextSpelling: Decodable, Equatable {
            var enabled = true

            enum CodingKeys: String, CodingKey, CaseIterable {
                case enabled
            }

            init() {}

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let v = try c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = v }
            }
        }

        /// On by default. With `every_app: false`, only terminals and Slack are
        /// read.
        struct ContextRead: Decodable, Equatable {
            var everyApp = true
            /// How long the press read may run on after the key comes up. 0
            /// stops it at the release.
            var afterReleaseSeconds: Double = 0.5

            enum CodingKeys: String, CodingKey, CaseIterable {
                case everyApp = "every_app"
                case afterReleaseSeconds = "after_release_seconds"
            }

            init() {}

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let v = try c.decodeIfPresent(Bool.self, forKey: .everyApp) { everyApp = v }
                if let v = try c.decodeIfPresent(Double.self, forKey: .afterReleaseSeconds) {
                    guard v >= 0, v <= 5 else {
                        throw ConfigError.invalidValue(
                            key: "transcription.context.after_release_seconds",
                            value: String(v),
                            expected: "a delay between 0 and 5 seconds"
                        )
                    }
                    afterReleaseSeconds = v
                }
            }
        }

        /// Names from `vocabulary.yaml`, matched and then settled against the
        /// sentence they stand in.
        ///
        /// A settings block for the same reason as `Interpret`: it is handed
        /// spans measured on the transcript as the decoder wrote it, and any
        /// edit above it moves them (F10). It runs second, always.
        ///
        /// The switches in `options` are not everyday settings. They exist so
        /// a bench can turn off one half of the pass and score the other, which
        /// is why `built-in/config.example.yaml` does not write them out.
        struct Vocabulary: Decodable, Equatable {
            var enabled: Bool = true
            var options = Pipeline.VocabularyOptions()

            /// How close a run of words must sound to a term to be worth a
            /// reading. Moved here from `vocabulary.yaml`, which the app writes
            /// and a person is told not to edit.
            ///
            /// These are optional so that "not written here" and "written
            /// here as the default" are different answers. The old home still
            /// wins when this one is silent — see `Config.soundBelow`.
            var soundBelow: Float?
            /// Whether an unsettled name is asked before it is typed. Moved
            /// from `vocabulary.yaml`.
            var asks: Bool?
            /// Keys of gates the term judge replaced, for `notices()`.
            var retiredKeys: [Pipeline.RetiredVocabularyKey] = []
            /// Vocabulary files read beside `vocabulary.yaml` — see `VocabularyPacks`.
            var packs: [String] = []

            enum CodingKeys: String, CodingKey, CaseIterable {
                case enabled, caps, asks, packs
                case nearMisses = "near_misses"
                case bySound = "by_sound"
                case soundBelow = "sound_below"
                case termJudge = "term_judge"
                case termJudgeWrite = "term_judge_write"
                case termJudgeLeave = "term_judge_leave"
                case termJudgeTaughtWrite = "term_judge_taught_write"
                case termJudgePrompt = "term_judge_prompt"
                case termJudgeRivals = "term_judge_rivals"
                case termJudgeClauseCut = "term_judge_clause_cut"
                case termJudgeMemory = "term_judge_memory"
                case termJudgeOrdinaryLeave = "term_judge_ordinary_leave"
                case termJudgeAdapter = "term_judge_adapter"
                case topkPlaces = "topk_places"
            }

            static var schemaKeys: [String] {
                CodingKeys.allCases.map(\.stringValue) + Pipeline.RetiredVocabularyKey.allCases.map(\.rawValue)
            }

            init() {}

            /// Every key optional, for the reason `Interpret` gives.
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let v = try c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = v }
                options.nearMisses = try c.decodeIfPresent(Bool.self, forKey: .nearMisses)
                options.bySound = try c.decodeIfPresent(Bool.self, forKey: .bySound)
                options.caps = try c.decodeIfPresent(VocabularyPass.Caps.self, forKey: .caps)
                options.termJudge = try c.decodeIfPresent(Bool.self, forKey: .termJudge)
                options.judgeWrite = try PipelineEntry.judgeCutoff(
                    from: c, at: .termJudgeWrite, named: "transcription.vocabulary.term_judge_write"
                )
                options.judgeLeave = try PipelineEntry.judgeCutoff(
                    from: c, at: .termJudgeLeave, named: "transcription.vocabulary.term_judge_leave"
                )
                options.judgeTaughtWrite = try PipelineEntry.judgeCutoff(
                    from: c, at: .termJudgeTaughtWrite, named: "transcription.vocabulary.term_judge_taught_write"
                )
                options.judgePrompt = try PipelineEntry.judgePrompt(
                    from: c, at: .termJudgePrompt, named: "transcription.vocabulary.term_judge_prompt"
                )
                options.judgeRivals = try c.decodeIfPresent(Bool.self, forKey: .termJudgeRivals)
                options.judgeClauseCut = try c.decodeIfPresent(Bool.self, forKey: .termJudgeClauseCut)
                options.judgeMemory = try c.decodeIfPresent(Bool.self, forKey: .termJudgeMemory)
                options.judgeOrdinaryLeave = try c.decodeIfPresent(Bool.self, forKey: .termJudgeOrdinaryLeave)
                options.judgeAdapter = try PipelineEntry.judgeAdapter(from: c, at: .termJudgeAdapter)
                options.topkPlaces = try c.decodeIfPresent(Bool.self, forKey: .topkPlaces)
                // Same range and the same refusal as the old home: a sound
                // floor outside 0 to 1 silences the sound path on every
                // dictation and looks like the feature not working.
                if let written = try c.decodeIfPresent(Float.self, forKey: .soundBelow) {
                    guard (0...1).contains(written) else {
                        throw ConfigError.invalidValue(
                            key: "transcription.vocabulary.sound_below",
                            value: "\(written)",
                            expected: "a similarity from 0 to 1, where 1.0 is the term"
                                + " said exactly"
                        )
                    }
                    soundBelow = written
                }
                asks = try c.decodeIfPresent(Bool.self, forKey: .asks)
                packs = try c.decodeIfPresent([String].self, forKey: .packs) ?? []
                retiredKeys = Pipeline.RetiredVocabularyKey.written(
                    in: try decoder.container(keyedBy: Pipeline.RetiredVocabularyKey.self))
            }
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case enabled, replacements, pipeline, languages, vocabulary, context
            case contextSpelling = "context_spelling"
            case insertMode = "insert_mode"
            case activationPhrases = "activation_phrases"
            case activationPhrase = "activation_phrase"
            case rewriteLine = "rewrite_line"
        }

        /// Keys that are read but never written. Kept out of `CodingKeys` so
        /// the synthesised encoder doesn't need a property for a name we no
        /// longer use.
        private enum LegacyKeys: String, CodingKey, CaseIterable {
            case correctionPhrase = "correction_phrase"
            // Retired into the pipeline. Still read, only so that a config
            // carrying them can be told so — see `retired`.
            case numbers
            case fuzzyMatching = "fuzzy_matching"
            // The map keyed by language that `pipeline:` replaced.
            case pipelines
            // The Swift boundary pass, retired for the `sentence_repair`
            // transform, under both of its names.
            case sentenceRepair = "sentence_repair"
            case interpret
        }

        static var legacyKeys: [String] { LegacyKeys.allCases.map(\.stringValue) }
        /// What a finished transcript goes through, in order — see `Pipeline`.
        ///
        /// Nil here means the config said nothing, not that nothing should
        /// run: `Pipeline.resolved(config:)` decides that. A new install is
        /// written with every stage listed, so the answer to "what else could
        /// go here" is in the file rather than in the documentation.
        ///
        /// A per-language difference is a condition on the step that differs —
        /// `when: language == "fr"`.
        var pipeline: Pipeline?

        /// Keys this config still carries that no longer do anything.
        ///
        /// `fuzzy_matching` became a stage and `numbers` became a shipped
        /// transform. The decoder ignores keys it does not know, so a config
        /// still setting them would lose two passes without a word — which is
        /// the one outcome a rename must not have. They are read here purely
        /// so `--check-config` can refuse them and say what to write instead.
        var retired: [String] = []

        /// Stage names in the pipeline that are not stages. Dropped from the
        /// pipeline, kept here: a line silently doing nothing is the same
        /// failure as a retired key, and the log is not where anyone looks.
        var unknownStages: [String] = []

        /// Whether the config still carries `pipelines:`, the map keyed by
        /// language. Nothing under it is read — see `problems()`.
        var legacyPipelines = false

        /// Entries naming both `stage:` and `prompt:`. Their own list, because
        /// "grammar is not a stage" is not what went wrong.
        var contradictoryEntries: [String] = []

        /// An option written on a stage that does not read it — `slot_gate:`
        /// on `context`. Each entry is already a
        /// sentence, because the key and the stage it belongs to are both known
        /// where it is found and neither is known here.
        ///
        /// Refused rather than ignored: a switch that loads and does nothing is
        /// somebody believing a gate is off while it runs.
        var misplacedOptions: [String] = []

        /// `review:` on a `vocabulary` step, which named the model that read
        /// each substitution. There is no model in that stage now, so the key
        /// is read and does nothing — announced through `notices()` the way
        /// `acoustic:` and `gate_rank:` are, not refused, because a config
        /// that still carries it is not broken.
        var retiredReview: [String] = []

        /// Keys of gates the term judge replaced, written on a `vocabulary` step.
        var retiredStepKeys: [Pipeline.RetiredVocabularyKey] = []

        /// One rule per mishearing, flattened for the substitution pass.
        static func rules(from table: [String: [String]]) -> [Rule] {
            table.flatMap { target, sources in
                sources.map { Rule(source: $0, replacement: target) }
            }
        }

        /// A single substitution.
        ///
        /// A source wrapped in slashes is a regular expression, which is how
        /// filler words are removed — they need alternation and have to take
        /// their surrounding punctuation with them. Everything else is matched
        /// literally on word boundaries.
        /// One line of a pipeline. Written either way:
        ///
        ///     - vocabulary
        ///     - stage: vocabulary
        ///       when: /\\d/
        ///     - prompt: hesitation
        ///       when: /genre/
        ///
        /// A transform names itself with `transform:` rather than
        /// `stage: transform` plus a second key, because every one of them
        /// would need both and a form that repeats itself is a form people
        /// mistype. `prompt:` is the older spelling of the same thing and still
        /// reads, since a prompt is a transform with a prompt body.
        ///
        /// The short form is the one almost every line wants, and a format that
        /// makes the common case verbose is a format people work around.
        ///
        /// `vocabulary:` names a prompt file rather than a transform, for the
        /// same reason `transform:` names a transform: every entry of that kind
        /// needs the second key, and a form that repeats itself is a form
        /// people mistype.
        ///
        ///     - vocabulary
        ///     - stage: vocabulary
        ///       when: vocabulary.count > 0
        ///       near_misses: false
        ///       by_sound: false
        ///       slot_gate: false
        ///       portrait: false
        ///       lowercase_refused: false
        ///       slot_floor: {en: 0.20, fr: 0.30}
        ///       review: gpt
        ///       max_slots: 4
        struct PipelineEntry: Decodable {
            let name: String
            var transform: String?
            var prompt: String?
            var vocabulary = Pipeline.VocabularyOptions()
            /// What `review:` said, for `Transcription.retiredReview`. Read so
            /// it can be reported, never used.
            var review: String?
            /// Keys of gates the term judge replaced, for `notices()`.
            var retiredKeys: [Pipeline.RetiredVocabularyKey] = []
            var when: String?
            var unless: String?
            var app: String?
            /// `stage:` and `transform:`/`prompt:`/`vocabulary:` on one entry.
            var namesBoth = false
            /// Options this stage does not read — see
            /// `Transcription.misplacedOptions`.
            var misplaced: [String] = []

            private enum CodingKeys: String, CodingKey, CaseIterable {
                case stage, transform, prompt, vocabulary, when, unless, app
                case nearMisses = "near_misses"
                case bySound = "by_sound"
                case review
                case maxSlots = "max_slots"
                case maxReadings = "max_readings"
                case maxPerSlot = "max_per_slot"
                case maxPerTerm = "max_per_term"
                case termJudge = "term_judge"
                case termJudgeWrite = "term_judge_write"
                case termJudgeLeave = "term_judge_leave"
                case termJudgeTaughtWrite = "term_judge_taught_write"
                case termJudgePrompt = "term_judge_prompt"
                case termJudgeRivals = "term_judge_rivals"
                case termJudgeClauseCut = "term_judge_clause_cut"
                case termJudgeMemory = "term_judge_memory"
                case termJudgeOrdinaryLeave = "term_judge_ordinary_leave"
                case termJudgeAdapter = "term_judge_adapter"
                case topkPlaces = "topk_places"
            }

            static var schemaKeys: [String] {
                CodingKeys.allCases.map(\.stringValue) + Pipeline.RetiredVocabularyKey.allCases.map(\.rawValue)
            }

            init(from decoder: Decoder) throws {
                if let bare = try? decoder.singleValueContainer().decode(String.self) {
                    name = bare
                    return
                }
                let c = try decoder.container(keyedBy: CodingKeys.self)
                let stage = try c.decodeIfPresent(String.self, forKey: .stage)
                let judged = try c.decodeIfPresent(String.self, forKey: .vocabulary)
                let named = try c.decodeIfPresent(String.self, forKey: .transform)
                    ?? c.decodeIfPresent(String.self, forKey: .prompt)
                if let judged {
                    name = "vocabulary"
                    prompt = judged
                    namesBoth = stage != nil || named != nil
                } else if let named {
                    name = "transform"
                    transform = named
                    // Both keys on one entry is a contradiction, not a
                    // preference to resolve — recorded so the caller refuses it
                    // rather than dropping whichever it liked less.
                    namesBoth = stage != nil
                } else {
                    name = stage ?? ""
                }
                // Read off the resolved name rather than off the `vocabulary:`
                // key, because the key is how the stage used to be spelled and
                // `- stage: vocabulary` is how it is spelled now that there is
                // no file to name.
                if Pipeline.stage(named: name) == .vocabulary {
                    var caps = VocabularyPass.Caps.standard
                    // Each optional and each on its own: a person raising one
                    // ceiling should not have to restate the rest.
                    if let perSlot = try c.decodeIfPresent(Int.self, forKey: .maxPerSlot) {
                        caps.perSlot = perSlot
                    }
                    if let perTerm = try c.decodeIfPresent(Int.self, forKey: .maxPerTerm) {
                        caps.perTerm = perTerm
                    }
                    // Read only so `Caps.problems` can refuse them by name.
                    caps.readings = try c.decodeIfPresent(Int.self, forKey: .maxReadings)
                    caps.slots = try c.decodeIfPresent(Int.self, forKey: .maxSlots)
                    vocabulary.caps = caps
                    vocabulary.nearMisses = try c.decodeIfPresent(Bool.self, forKey: .nearMisses)
                    vocabulary.bySound = try c.decodeIfPresent(Bool.self, forKey: .bySound)
                    vocabulary.termJudge = try c.decodeIfPresent(Bool.self, forKey: .termJudge)
                    vocabulary.judgeWrite = try Self.judgeCutoff(
                        from: c, at: .termJudgeWrite, named: "pipeline.vocabulary.term_judge_write"
                    )
                    vocabulary.judgeLeave = try Self.judgeCutoff(
                        from: c, at: .termJudgeLeave, named: "pipeline.vocabulary.term_judge_leave"
                    )
                    vocabulary.judgeTaughtWrite = try Self.judgeCutoff(
                        from: c, at: .termJudgeTaughtWrite, named: "pipeline.vocabulary.term_judge_taught_write"
                    )
                    vocabulary.judgePrompt = try Self.judgePrompt(
                        from: c, at: .termJudgePrompt, named: "pipeline.vocabulary.term_judge_prompt"
                    )
                    vocabulary.judgeRivals = try c.decodeIfPresent(Bool.self, forKey: .termJudgeRivals)
                    vocabulary.judgeClauseCut = try c.decodeIfPresent(Bool.self, forKey: .termJudgeClauseCut)
                    vocabulary.judgeMemory = try c.decodeIfPresent(Bool.self, forKey: .termJudgeMemory)
                    vocabulary.judgeOrdinaryLeave = try c.decodeIfPresent(Bool.self, forKey: .termJudgeOrdinaryLeave)
                    vocabulary.judgeAdapter = try Self.judgeAdapter(from: c, at: .termJudgeAdapter)
                    vocabulary.topkPlaces = try c.decodeIfPresent(Bool.self, forKey: .topkPlaces)
                    // Two spellings, `review: false` and `review: <model>`,
                    // and neither reaches anything now. Read in both shapes so
                    // the message names what was written.
                    if let on = ((try? c.decodeIfPresent(Bool.self, forKey: .review)) ?? nil) {
                        review = on ? "true" : "false"
                    } else {
                        review = try c.decodeIfPresent(String.self, forKey: .review)
                    }
                }
                let mine = Pipeline.stage(named: name)
                for (owner, keys) in Self.stageKeys
                where Pipeline.stage(named: owner) != mine {
                    misplaced += keys.filter { c.contains($0) }.map {
                        "`\($0.stringValue):` is an option on the `\(owner)` stage."
                            + " It does nothing here"
                    }
                }
                when = try c.decodeIfPresent(String.self, forKey: .when)
                unless = try c.decodeIfPresent(String.self, forKey: .unless)
                app = try c.decodeIfPresent(String.self, forKey: .app)
                retiredKeys = Pipeline.RetiredVocabularyKey.written(
                    in: try decoder.container(keyedBy: Pipeline.RetiredVocabularyKey.self))
            }

            /// Which stage reads which option. Only this stage has any:
            /// `stage:`, `when:`, `unless:` and `app:` are read on every line.
            private static let stageKeys: [(String, [CodingKeys])] = [
                ("vocabulary", [
                    .nearMisses, .bySound, .termJudge, .termJudgeWrite, .termJudgeLeave,
                    .termJudgeTaughtWrite, .termJudgePrompt, .termJudgeRivals, .termJudgeClauseCut, .termJudgeMemory,
                    .termJudgeOrdinaryLeave, .termJudgeAdapter,
                    .topkPlaces, .review, .maxSlots, .maxReadings, .maxPerSlot, .maxPerTerm,
                ]),
            ]

            /// One `term_judge_*` cut-off, nil when not written.
            /// Only its range is checked here. The cut-offs are checked once the
            /// step's prompt is known, by `Pipeline.validate()`.
            static func judgeCutoff<K: CodingKey>(
                from c: KeyedDecodingContainer<K>, at coded: K, named key: String
            ) throws -> Double? {
                guard let written = try c.decodeIfPresent(Double.self, forKey: coded) else { return nil }
                guard (0...1).contains(written) else {
                    throw ConfigError.invalidValue(
                        key: key, value: "\(written)", expected: "a P(yes) from 0 to 1"
                    )
                }
                return written
            }

            /// `term_judge_adapter:`, `~` expanded. Nil when not written or blank.
            static func judgeAdapter<K: CodingKey>(
                from c: KeyedDecodingContainer<K>, at coded: K
            ) throws -> String? {
                guard let written = try c.decodeIfPresent(String.self, forKey: coded)?
                    .trimmingCharacters(in: .whitespaces), !written.isEmpty else { return nil }
                return NSString(string: written).expandingTildeInPath
            }

            /// `term_judge_prompt:`, nil when not written.
            static func judgePrompt<K: CodingKey>(
                from c: KeyedDecodingContainer<K>, at coded: K, named key: String
            ) throws -> TermJudge.Format? {
                guard let written = try c.decodeIfPresent(String.self, forKey: coded) else { return nil }
                guard let format = TermJudge.Format(rawValue: written.lowercased()) else {
                    throw ConfigError.invalidValue(
                        key: key, value: written,
                        expected: TermJudge.Format.allCases.map(\.rawValue).joined(separator: " or ")
                    )
                }
                return format
            }
        }

        struct Rule {
            let source: String
            let replacement: String

            var isRegex: Bool {
                source.count >= 2 && source.hasPrefix("/") && source.hasSuffix("/")
            }

            /// Deleting rather than substituting. Written as an empty target.
            var isDeletion: Bool { replacement.isEmpty }

            /// The pattern to match, already anchored if it is a literal.
            var pattern: String {
                guard isRegex else {
                    return "\\b\(NSRegularExpression.escapedPattern(for: source))\\b"
                }
                return String(source.dropFirst().dropLast())
            }

            /// What gets written, as the replacement API wants it.
            ///
            /// A literal source keeps a literal target: a name is a word you
            /// want written exactly, and `$` in one has to survive — escaping
            /// is what stops "AT&T" or a price from being read as a group
            /// reference nobody wrote.
            ///
            /// A source in slashes has already said it is a pattern, so its
            /// target is a template and `$1` refers back to what the pattern
            /// captured. That is the only way to write a rule whose output
            /// depends on its input:
            ///
            ///     $1.$2: ['/(\\w+) dot (\\w+)/']    # "user dot name" -> user.name
            ///
            /// Without it a rule can only map a fixed phrase to a fixed one,
            /// and "spoken dotted path" is not a fixed set.
            var template: String {
                isRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
            }

            /// Groups the template refers to. `$1` and `${1}`, not `\$1`.
            var referencedGroups: [Int] {
                guard isRegex else { return [] }
                let expression = try? NSRegularExpression(
                    pattern: "(?<!\\\\)\\$\\{?(\\d+)\\}?"
                )
                let range = NSRange(replacement.startIndex..., in: replacement)
                return (expression?.matches(in: replacement, range: range) ?? []).compactMap {
                    guard let group = Range($0.range(at: 1), in: replacement) else { return nil }
                    return Int(replacement[group])
                }
            }

        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) { self.enabled = enabled }
            if let raw = try c.decodeIfPresent(String.self, forKey: .insertMode) {
                guard let mode = InsertMode(rawValue: raw.lowercased()) else {
                    throw ConfigError.invalidValue(
                        key: "transcription.insert_mode",
                        value: raw,
                        expected: "paste or clipboard"
                    )
                }
                self.insertMode = mode
            }
            // Three spellings, oldest first, so the newest present wins — which
            // is what someone mid-rename would expect. Each accepts a phrase or
            // a list: the shape is not what the rename was about, and refusing
            // `activation_phrase: [a, b]` would be a rule with no reason.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            func phrases<K: CodingKey>(
                _ container: KeyedDecodingContainer<K>, _ key: K
            ) throws -> [String]? {
                if let one = try? container.decodeIfPresent(String.self, forKey: key) {
                    return [one]
                }
                return try container.decodeIfPresent([String].self, forKey: key)
            }
            for found in [
                try phrases(legacy, LegacyKeys.correctionPhrase),
                try phrases(c, CodingKeys.activationPhrase),
                try phrases(c, CodingKeys.activationPhrases),
            ] {
                guard let found else { continue }
                // Blanks would match nothing and cost a comparison per
                // transcript; an all-blank list is how you turn this off.
                activationPhrases = found
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .rewriteLine) { rewriteLine = v }
            if let v = try c.decodeIfPresent(Vocabulary.self, forKey: .vocabulary) { vocabulary = v }
            if let v = try c.decodeIfPresent(ContextSpelling.self, forKey: .contextSpelling) {
                contextSpelling = v
            }
            if let v = try c.decodeIfPresent(ContextRead.self, forKey: .context) { context = v }
            if let v = try c.decodeIfPresent([String].self, forKey: .languages) {
                let known = v.map { $0.lowercased() }
                    .filter { DictationLanguage.supported.contains($0) }
                // An empty or wholly unrecognised list means English rather
                // than no language at all, so a typo degrades instead of
                // leaving the correction prompt undefined.
                languages = known.isEmpty ? ["en"] : known
            }
            // Wrapped, as `replacements:` is below and for the same reason.
            // Anything thrown here leaves `ConfigStore.load()` entirely, and at
            // launch `loadConfig(announceErrors: false)` swallows it — so one
            // mis-shaped key would drop the whole config back to stock defaults:
            // no replacements, the built-in wake phrase, the default hotkey, in
            // silence.
            do {
                if let entries = try c.decodeIfPresent(
                    [PipelineEntry].self, forKey: .pipeline
                ) {
                    let steps = entries.compactMap { entry -> Pipeline.Step? in
                        guard let stage = Pipeline.stage(named: entry.name) else {
                            unknownStages.append(entry.name)
                            return nil
                        }
                        if entry.namesBoth {
                            // Silently preferring one would delete a stage the
                            // config asked for.
                            contradictoryEntries.append(
                                entry.transform ?? entry.prompt ?? "transform"
                            )
                            return nil
                        }
                        if let named = entry.review?
                            .trimmingCharacters(in: .whitespacesAndNewlines), !named.isEmpty {
                            retiredReview.append(named)
                        }
                        retiredStepKeys += entry.retiredKeys
                        misplacedOptions += entry.misplaced.map { "`\(entry.name)`: \($0)" }
                        return Pipeline.Step(stage: stage, entry: entry)
                    }
                    pipeline = Pipeline(steps: steps)
                }
            } catch let bad as ConfigError {
                // A step's own key — `pipeline.vocabulary.slot_floor` — already says
                // what is wrong and where. Rewriting it as "not a list of
                // steps" would send the reader to the wrong line.
                throw bad
            } catch {
                throw ConfigError.invalidValue(
                    key: "transcription.pipeline",
                    value: "not a list of steps",
                    expected: "a list of stages — `pipeline: [fillers, disfluency]`, or one"
                        + " `- ` per line"
                )
            }
            // Detected, never decoded: a value nothing reads cannot be
            // mis-read, whatever shape it is in.
            legacyPipelines = legacy.contains(.pipelines)
            // `try?` on an optional decode gives Bool??, and both layers mean
            // "absent" — flattened here so the condition reads as the question
            // being asked: is the key in the file at all.
            func present(_ key: LegacyKeys) -> Bool {
                ((try? legacy.decodeIfPresent(Bool.self, forKey: key)) ?? nil) != nil
            }
            for key in [LegacyKeys.numbers, .fuzzyMatching] where present(key) {
                retired.append(key.stringValue)
            }
            for key in [LegacyKeys.sentenceRepair, .interpret] where legacy.contains(key) {
                retired.append(key.stringValue)
            }
            // Retired, and read only so it can be refused. It held two kinds
            // of rule and neither belongs here any more: a name the recogniser
            // mangles goes in vocabulary.yaml, where it is reviewed in context,
            // and a mechanical rule goes in a transform's `replace:`, which
            // needs no review and already takes regexes, deletions, `{{lists}}`
            // and `when:`/`app:` conditions. Nothing was left in the middle.
            if let container = try? c.decodeIfPresent(
                [String: [String]].self, forKey: .replacements
            ), container != nil {
                retired.append("replacements")
            } else if (try? c.decodeIfPresent([String: String].self, forKey: .replacements))
                ?? nil != nil {
                retired.append("replacements")
            }
        }
    }

    struct Hotkey: Codable, Equatable {
        /// Key name understood by `KeyCodes.code(for:)`, e.g. "space", "d", "f13".
        /// Differs between the dev and released builds so both can run at once.
        var key: String = AppVariant.defaultHotkey
        /// Any of: command, control, option, shift (aliases: cmd, ctrl, alt, opt).
        var modifiers: [String] = []
        /// `toggle` — press once to start, once to stop.
        /// `push_to_talk` — record only while held down.
        var mode: Mode = .pushToTalk
        /// How long the mic stays open after the key comes up, in push-to-talk.
        /// The hand beats the mouth: the last syllable lands after the release.
        var releaseTailSeconds: Double = 0.3
        /// How long a bare modifier must be held *alone* before it starts a
        /// dictation. ⌘ is half of every shortcut and ⌥ types `#` on a French
        /// layout, so the down edge alone does not mean dictation. Bare
        /// modifiers only; 0 fires on the down edge as before.
        var pressDelaySeconds: Double = 0.18

        enum CodingKeys: String, CodingKey, CaseIterable {
            case key, modifiers, mode
            case releaseTailSeconds = "release_tail_seconds"
            case pressDelaySeconds = "press_delay_seconds"
        }

        enum Mode: String, Codable, Equatable {
            case toggle
            case pushToTalk = "push_to_talk"

            init(parsing raw: String) throws {
                switch raw.lowercased().replacingOccurrences(of: "-", with: "_") {
                case "toggle": self = .toggle
                case "push_to_talk", "pushtotalk", "ptt", "hold": self = .pushToTalk
                default:
                    throw ConfigError.invalidValue(
                        key: "hotkey.mode",
                        value: raw,
                        expected: "toggle or push_to_talk"
                    )
                }
            }
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let key = try c.decodeIfPresent(String.self, forKey: .key) { self.key = key }
            if let mods = try c.decodeIfPresent([String].self, forKey: .modifiers) { self.modifiers = mods }
            if let mode = try c.decodeIfPresent(String.self, forKey: .mode) {
                self.mode = try Mode(parsing: mode)
            }
            if let tail = try c.decodeIfPresent(Double.self, forKey: .releaseTailSeconds) {
                guard tail >= 0, tail <= 5 else {
                    throw ConfigError.invalidValue(
                        key: "hotkey.release_tail_seconds",
                        value: String(tail),
                        expected: "a delay between 0 and 5 seconds"
                    )
                }
                self.releaseTailSeconds = tail
            }
            if let delay = try c.decodeIfPresent(Double.self, forKey: .pressDelaySeconds) {
                guard delay >= 0, delay <= 1 else {
                    throw ConfigError.invalidValue(
                        key: "hotkey.press_delay_seconds",
                        value: String(delay),
                        expected: "a delay between 0 and 1 second"
                    )
                }
                self.pressDelaySeconds = delay
            }
        }
    }

    struct Audio: Codable, Equatable {
        /// Parakeet expects 16 kHz mono. Changing this is almost never what you want.
        var sampleRate: Double = 16000
        /// Unset means `ConfigStore.recordingsDirectory`.
        var outputDir: String?
        /// Recordings shorter than this are discarded (guards against fumbled hotkeys).
        var minDurationSeconds: Double = 0.3
        /// Run voice-activity detection before transcribing, and skip clips
        /// with no speech in them. On by default; turn it off if it ever
        /// swallows something real.
        var speechGate: Bool = true
        /// Decode the clip a second time beside the first, with silence at
        /// both ends, and keep that decode when it reaches further. On by
        /// default: the arms decode beside the first pass rather than after
        /// it, so the dictation waits on the slowest one, not on all three.
        ///
        /// The failure is Parakeet skipping frames it never looks at. It
        /// predicts a token and a skip of up to 4 frames of 80ms together, so
        /// one prediction can pass over 320ms of audio. Nothing in the output
        /// says so: timing gap, speech coverage, tokens per second, decoder
        /// confidence and the longest unclaimed stretch of speech were all
        /// measured, and all five put the broken clips inside the healthy
        /// distribution. Padding moves the speech against the frame grid,
        /// which is the only thing that finds it.
        ///
        /// Needs `speech_gate`, which is what reads the clip as samples.
        var secondOpinion: Bool = true

        /// Which microphone to record through, best first.
        ///
        /// An entry is what System Settings calls the device, or CoreAudio's
        /// UID for it, or a fragment of the name — "AirPods" reaches "Nathan's
        /// AirPods Pro". The first entry that is attached wins, and the app
        /// opens that device whatever System Settings has the default set to.
        ///
        /// Empty by default, and empty means the system's choice: the input
        /// device every other app on this Mac is using. That is what this app
        /// did before the list existed, so an untouched config records through
        /// the same microphone it always did.
        var microphones: [String] = []

        enum CodingKeys: String, CodingKey, CaseIterable {
            case sampleRate = "sample_rate"
            case outputDir = "output_dir"
            case minDurationSeconds = "min_duration_seconds"
            case speechGate = "speech_gate"
            case secondOpinion = "second_opinion"
            case microphones
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let rate = try c.decodeIfPresent(Double.self, forKey: .sampleRate) {
                guard rate >= 8000, rate <= 192_000 else {
                    throw ConfigError.invalidValue(
                        key: "audio.sample_rate",
                        value: String(Int(rate)),
                        expected: "a rate between 8000 and 192000"
                    )
                }
                self.sampleRate = rate
            }
            if let dir = try c.decodeIfPresent(String.self, forKey: .outputDir) { self.outputDir = dir }
            if let min = try c.decodeIfPresent(Double.self, forKey: .minDurationSeconds) {
                self.minDurationSeconds = max(0, min)
            }
            if let gate = try c.decodeIfPresent(Bool.self, forKey: .speechGate) {
                self.speechGate = gate
            }
            if let mics = try c.decodeIfPresent([String].self, forKey: .microphones) {
                // Trimmed but not lowercased: these are shown back in the menu
                // bar, and the device is called "MacBook Pro Microphone".
                // Matching is what ignores case — see `Recorder.device(named:)`.
                self.microphones = mics
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            if let second = try c.decodeIfPresent(Bool.self, forKey: .secondOpinion) {
                self.secondOpinion = second
            }
        }
    }

    struct Feedback: Codable, Equatable {
        /// Play a short system sound on start/stop.
        var sound: Bool = true
        /// How loud those sounds are, from 0 to 1, relative to system volume.
        ///
        /// The system sounds are mixed loud for alerts. Dictation plays them
        /// several times a sentence, so full volume reads as shouting — hence
        /// the low default. Values outside the range are clamped.
        var soundVolume: Float = 0.3
        /// Show the recording pill while the microphone is open.
        var overlay: Bool = true
        /// After a dictation lands, offer to correct it for a few seconds.
        ///
        /// The pill stays where it is and says which key opens the correction
        /// panel over what was just written. It is the only moment correcting
        /// is cheap — the words are on screen, you are looking at them, and you
        /// have not started typing over them yet. Every other way in costs a
        /// sentence said out loud or a trip to the menu bar.
        ///
        /// Separate from `overlay` on purpose. That one is about watching a
        /// recording happen and some people turn it off as noise; this is about
        /// what to do after one, and wanting one is no reason to want the other.
        var correctOffer: Bool = true
        /// Colour the dictated sentence on the offer, word by word, by how sure
        /// the decoder was of each one.
        ///
        /// Off by default, and it is the one thing on the pill that is about the
        /// app rather than about your words: it puts the whole sentence back on
        /// screen for the length of the offer, which is a lot of pill for something you can
        /// already read where it landed. Worth turning on while you are learning
        /// what your own dictation is weak at — see `Confidence` for what the
        /// colours are anchored to, and why they cannot be anchored to anything
        /// the model documents.
        ///
        /// Needs `correct_offer`. There is no offer to draw it on without one.
        var confidence: Bool = false

        /// Appearance of the floating Context surfaces.
        ///
        /// Explicit dark/light are literal. System follows macOS. An invalid
        /// value is retained for `problems()` while the safe system default is
        /// used.
        var theme: ContextAppearance = .system
        var refusedTheme: String?

        /// The Context UI's primary colour, written as `#RRGGBB`.
        ///
        /// This is the light-appearance colour. Dark appearance lifts the same
        /// hue only as far as needed to stay visible on graphite. An invalid
        /// value is remembered for `problems()` and the safe Context indigo is
        /// used instead, so a typo cannot make the controls disappear.
        var primaryColor: String = ContextIdentity.defaultPrimary
        var refusedPrimaryColor: String?

        /// When the offer says a dictation is worth a second look.
        ///
        /// On by default, unlike `confidence`, and for the opposite reason: it
        /// costs one line and only on the dictations that earned it, so it is
        /// not a surface you have to want. It needs `correct_offer` for the
        /// same reason the colours do.
        var lowConfidence = LowConfidence()

        /// Whether the warning is armed. Both thresholds have to trip, so
        /// either one at zero turns it off and nothing has to be collected for
        /// it.
        var warnsOnLowConfidence: Bool { lowConfidence.sentence > 0 && lowConfidence.word > 0 }

        /// The two thresholds a dictation is measured against. Both have to
        /// trip — see `Confidence.warning` for why either alone is noise.
        struct LowConfidence: Codable, Equatable {
            /// The decode has to be poor overall: `asr.confidence` below this.
            var sentence: Double = 0.80
            /// And it has to hold a word this bad, ignoring the ones the
            /// vocabulary pass wrote.
            var word: Double = 0.50
            /// How long after a warned dictation a bare Return is taken
            /// instead of typed. Seconds. Zero lets every Return through.
            ///
            /// What this catches is the reflex press — the Return already on
            /// its way down as the words land, before anything has been read.
            /// Past this the press is a decision, and the key goes through even
            /// though the warning is still on screen.
            ///
            /// One key, once, and only on the dictations that raised the
            /// warning. The next Return goes through whatever happens — the tap
            /// disarms itself as it takes the first, so nothing downstream can
            /// hold a keyboard. Bare Return only: ⌘↩ is somebody who knows the
            /// shortcut, and is left alone.
            var holdReturn: Double = 1.5

            /// Zero for either threshold turns the warning off, and the hold
            /// with it — there is nothing to hold a key over.
            init() {}

            enum CodingKeys: String, CodingKey, CaseIterable {
                case sentence
                case word
                case holdReturn = "hold_return"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.init()
                if let s = try c.decodeIfPresent(Double.self, forKey: .sentence) {
                    self.sentence = min(max(0, s), 1)
                }
                if let w = try c.decodeIfPresent(Double.self, forKey: .word) {
                    self.word = min(max(0, w), 1)
                }
                if let hold = try c.decodeIfPresent(Double.self, forKey: .holdReturn) {
                    self.holdReturn = max(0, hold)
                }
            }
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case sound
            case soundVolume = "sound_volume"
            case overlay
            case correctOffer = "correct_offer"
            case confidence
            case theme
            case primaryColor = "primary_color"
            case lowConfidence = "low_confidence"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let sound = try c.decodeIfPresent(Bool.self, forKey: .sound) { self.sound = sound }
            if let volume = try c.decodeIfPresent(Float.self, forKey: .soundVolume) {
                self.soundVolume = min(max(volume, 0), 1)
            }
            if let overlay = try c.decodeIfPresent(Bool.self, forKey: .overlay) { self.overlay = overlay }
            if let offer = try c.decodeIfPresent(Bool.self, forKey: .correctOffer) {
                self.correctOffer = offer
            }
            if let shown = try c.decodeIfPresent(Bool.self, forKey: .confidence) {
                self.confidence = shown
            }
            if c.contains(.theme) {
                do {
                    let value = try c.decode(String.self, forKey: .theme)
                    let normalised = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased()
                    if let theme = ContextAppearance(rawValue: normalised) {
                        self.theme = theme
                    } else {
                        self.refusedTheme = "\"\(value)\""
                    }
                } catch {
                    self.refusedTheme = "a non-string value"
                }
            }
            if c.contains(.primaryColor) {
                do {
                    let value = try c.decode(String.self, forKey: .primaryColor)
                    if let normalised = ContextIdentity.normalised(value) {
                        self.primaryColor = normalised
                    } else {
                        self.refusedPrimaryColor = "\"\(value)\""
                    }
                } catch {
                    self.refusedPrimaryColor = "a non-string value"
                }
            }
            if let low = try c.decodeIfPresent(LowConfidence.self, forKey: .lowConfidence) {
                self.lowConfidence = low
            }
        }
    }

    struct Voice: Decodable, Equatable {
        var enabled = false
        /// Each agent the app speaks for, with the config folders that get its
        /// hooks. No folders: the agent's default. No `agents:` key: Claude
        /// Code alone, as before agents had a choice.
        var agents: [CodingAgent: [String]] = [.claude: []]
        /// Names under `agents:` that are no agent the app speaks for.
        var unknownAgents: [String] = []
        /// Agents with no hooks file that were given a folder anyway.
        var folderless: [String] = []
        /// What `problems()` says about an `agents:` it could not read.
        var refusedAgents: String?
        /// Short lines while the session in focus works.
        var progress = true
        /// Progress lines in the model's words, with the reason when there is one.
        var explain = true
        /// A glow around the window of the session that is speaking, or a mark on its Claude app row.
        var frame = true
        /// A name under `models:`. Empty means the default model.
        var model = ""
        /// The remote voice's speed. PocketTTS has none.
        var speed: Float = 1.0
        /// A `speed` of 0 or below, kept for `problems()`; `speed` stays 1.
        var refusedSpeed: Float?
        /// `voice` and `local` chose Kokoro and its voice. Read only so
        /// `notices()` can say they do nothing.
        var retired: [String] = []
        static let retiredAdvice = "no longer does anything — it chose Kokoro, and the voice on this Mac"
            + " is PocketTTS, set by `local_voice`. Delete the line"
        /// A PocketTTS voice: the first session's, and the one warmed at launch.
        var localVoice = "alba"
        /// One per session on the local voice, like `speech_voices`. Empty: `local_voice` for all.
        var localVoices = Self.pocketVoices
        static let pocketVoices = ["alba", "george", "jane", "michael", "eve", "paul"]
        /// Progress lines on the local voice even when `speech` names a remote
        /// one: they are short and should come at once.
        var progressLocal = false
        /// Where PocketTTS runs: `gpu`, `ane` or `ane-state` (the Neural Engine).
        var localPlacement = "gpu"
        /// A name under `models:` that speaks OpenAI's `/audio/speech`, such
        /// as OpenRouter. Empty means PocketTTS, on this Mac.
        var speech = ""
        /// One per session, in order. A session keeps its voice while it is active.
        /// Empty: `remoteVoices(model:)` picks.
        var speechVoices: [String] = []
        /// Gemini's conversational voices: friendly, warm, casual, easy-going, breezy.
        /// Kore and Charon, firm and informative, sounded like announcements.
        static let geminiVoices = ["Achird", "Sulafat", "Zubenelgenubi", "Callirrhoe", "Umbriel", "Aoede"]
        /// Pauses the voice, or resumes it. Nil: no shortcut.
        var pauseKey: Shortcut? = Shortcut(key: "p", modifiers: ["control", "option"])
        /// What `problems()` says about a `pause_key` it could not read.
        var refusedPauseKey: String?
        /// Skips the answer playing. Nil: no shortcut.
        var skipKey: Shortcut? = Shortcut(key: "s", modifiers: ["control", "option"])
        var refusedSkipKey: String?
        /// Holds the voice while another app uses the mic.
        var pauseDuringCalls = true
        /// After a pause or a call, a session's missed answers are said as one summary.
        var catchUp = true

        struct Shortcut: Decodable, Equatable {
            var key: String
            var modifiers: [String]
            var display: String { KeyCodes.displayString(key: key, modifiers: modifiers) }

            enum CodingKeys: String, CodingKey, CaseIterable { case key, modifiers }

            init(key: String, modifiers: [String]) {
                self.key = key
                self.modifiers = modifiers
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                key = try c.decode(String.self, forKey: .key)
                modifiers = try c.decodeIfPresent([String].self, forKey: .modifiers) ?? []
            }
        }
        /// Always in the voice. The model adds a shift for what happened.
        var speechTone = "Speak in a relaxed, friendly, natural tone, like a software engineer colleague "
            + "collaborating with a teammate, speaking face to face. Clear and conversational, not performative."

        /// Never empty. Gemini's names mean nothing to another provider, so it
        /// gets "": no voice in the request. Only some providers accept that.
        func remoteVoices(model: String) -> [String] {
            if !speechVoices.isEmpty { return speechVoices }
            return model.localizedCaseInsensitiveContains("gemini") ? Self.geminiVoices : [""]
        }

        enum CodingKeys: String, CodingKey, CaseIterable {
            case enabled, agents, progress, explain, frame, model, voice, speed, speech
            case speechVoice = "speech_voice"
            case local
            case localVoice = "local_voice"
            case localVoices = "local_voices"
            case progressLocal = "progress_local"
            case localPlacement = "local_placement"
            case speechVoices = "speech_voices"
            case speechTone = "speech_tone"
            case pauseKey = "pause_key"
            case skipKey = "skip_key"
            case pauseDuringCalls = "pause_during_calls"
            case catchUp = "catch_up"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let v = try c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = v }
            if c.contains(.agents), try !c.decodeNil(forKey: .agents) {
                readAgents(c)
            }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .progress) { progress = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .explain) { explain = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .frame) { frame = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .model) { model = v }
            retired = [CodingKeys.voice, .local].filter { c.contains($0) }.map(\.stringValue)
            if let v = try c.decodeIfPresent(Float.self, forKey: .speed) {
                if v > 0 { speed = v } else { refusedSpeed = v }
            }
            if let v = try c.decodeIfPresent(String.self, forKey: .speech) { speech = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .speechVoice), !v.isEmpty { speechVoices = [v] }
            if let v = try c.decodeIfPresent([String].self, forKey: .speechVoices), !v.isEmpty { speechVoices = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .speechTone) { speechTone = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .localVoice), !v.isEmpty {
                localVoice = v
                localVoices = [v] + Self.pocketVoices.filter { $0 != v }
            }
            if let v = try c.decodeIfPresent([String].self, forKey: .localVoices) { localVoices = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .progressLocal) { progressLocal = v }
            if let v = try c.decodeIfPresent(String.self, forKey: .localPlacement) { localPlacement = v }
            if c.contains(.pauseKey) { (pauseKey, refusedPauseKey) = Self.readShortcut(c, .pauseKey, example: "p") }
            if c.contains(.skipKey) { (skipKey, refusedSkipKey) = Self.readShortcut(c, .skipKey, example: "s") }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .pauseDuringCalls) { pauseDuringCalls = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .catchUp) { catchUp = v }
        }

        /// The shortcut, or nil and what `problems()` says about it.
        private static func readShortcut(
            _ c: KeyedDecodingContainer<CodingKeys>, _ field: CodingKeys, example: String
        ) -> (Shortcut?, String?) {
            let expected = "{ key: \(example), modifiers: [control, option] }"
            if (try? c.decodeNil(forKey: field)) == true { return (nil, nil) }
            if let word = try? c.decode(String.self, forKey: field) {
                guard !["", "none", "off", "false"].contains(word.lowercased()) else { return (nil, nil) }
                return (nil, "\"\(word)\" is not a shortcut — expected \(expected) or none; the shortcut is off")
            }
            guard let written = try? c.decode(Shortcut.self, forKey: field) else {
                return (nil, "expected \(expected) or none; the shortcut is off")
            }
            let unknown = written.modifiers.filter { KeyCodes.carbonModifiers([$0]) == 0 }
            if ModifierKey(name: written.key) != nil {
                return (nil, "\"\(written.key)\" is a modifier alone — it needs a key; the shortcut is off")
            } else if KeyCodes.code(for: written.key) == nil {
                return (nil, "\"\(written.key)\" is not a known key name; the shortcut is off")
            } else if written.modifiers.isEmpty || !unknown.isEmpty {
                return (nil, (unknown.isEmpty ? "" : "\(unknown.joined(separator: ", ")) is not a modifier — ")
                    + "it needs one or more of command, control, option, shift; the shortcut is off")
            }
            return (written, nil)
        }

        /// A value it cannot read is said by `problems()`, and the rest of the
        /// config still loads.
        private mutating func readAgents(_ c: KeyedDecodingContainer<CodingKeys>) {
            guard let written = try? c.nestedContainer(keyedBy: AgentKey.self, forKey: .agents) else {
                refusedAgents = "not a map of agents to folders — using claude alone"
                return
            }
            agents = [:]
            var refused: [String] = []
            for key in written.allKeys {
                guard let agent = CodingAgent(rawValue: key.stringValue) else {
                    unknownAgents.append(key.stringValue)
                    continue
                }
                let folders = (try? written.decodeNil(forKey: key)) == true ? []
                    : (try? written.decode(String.self, forKey: key)).map { [$0] }
                    ?? (try? written.decode([String].self, forKey: key))
                let kept = (folders ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if agent.hookEvents.isEmpty {
                    if folders == nil || !kept.isEmpty { folderless.append(key.stringValue) }
                    agents[agent] = []
                    continue
                }
                if folders == nil { refused.append(key.stringValue) }
                agents[agent] = kept
            }
            unknownAgents.sort()
            if !refused.isEmpty {
                refusedAgents = refused.sorted().joined(separator: ", ")
                    + (refused.count == 1 ? " takes" : " take") + " a folder or a list of folders — using the default folder"
            }
        }

        private struct AgentKey: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        /// Where the agent's hooks go, or nil when it is off.
        func folders(of agent: CodingAgent) -> [URL]? {
            agents[agent].map { Self.urls($0.isEmpty ? agent.defaultFolders : $0) }
        }

        static func urls(_ folders: [String]) -> [URL] {
            folders.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        }
    }

    /// What gets written to disk about a dictation, apart from the transcript
    /// itself.
    ///
    /// Two switches because the two artifacts have nothing in common but
    /// where they end up. The text log is prose, rotates itself, and is how
    /// every problem in this app gets diagnosed — it stays on. A clip is a
    /// recording of your voice, keeps growing forever, and nothing downstream
    /// needs it once the words have landed — it stays off until you ask for
    /// it, for calibration or for `--transcribe`.
    struct Logging: Codable, Equatable {
        /// The line-by-line log at `Log.fileURL`. On by default.
        var text: Bool = true
        /// Keep each dictation's recording on disk, in `audio.output_dir`.
        /// Off by default: nothing written, nothing left behind.
        var audio: Bool = false
        /// One timeline per dictation in `spans.jsonl`, beside `trace.jsonl` —
        /// see `Trace.Span` and `--trace-view`.
        ///
        /// On, and rotating at 64 MB. It is on for people who will never open
        /// one because a bug report needs a trace that already exists: you
        /// cannot turn a flight recorder on after the thing you are reporting.
        /// `--trace-view --redacted` is what makes one safe to send.
        var spans: Bool = true

        enum CodingKeys: String, CodingKey, CaseIterable { case text, audio, spans }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let v = try c.decodeIfPresent(Bool.self, forKey: .text) { text = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .audio) { audio = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .spans) { spans = v }
        }
    }

    /// Meeting transcripts. See `MeetingTranscript`.
    struct Meetings: Codable, Equatable {
        static let defaultNotesDir = "~/Documents/Meetings"

        /// One folder per meeting goes here.
        var notesDir: String = defaultNotesDir
        /// Keep `audio.m4a` beside the transcript. Off: the audio is only in memory.
        var keepAudio: Bool = false

        enum CodingKeys: String, CodingKey, CaseIterable {
            case notesDir = "notes_dir"
            case keepAudio = "keep_audio"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init()
            if let v = try c.decodeIfPresent(String.self, forKey: .notesDir), !v.isEmpty { notesDir = v }
            if let v = try c.decodeIfPresent(Bool.self, forKey: .keepAudio) { keepAudio = v }
        }

        var resolvedNotesDir: URL {
            URL(fileURLWithPath: (notesDir as NSString).expandingTildeInPath, isDirectory: true)
        }
    }

    init() {}

    /// Hand-rolled so a partial config.yaml is valid: anything you leave out
    /// keeps its default instead of failing the whole file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        if let version = try c.decodeIfPresent(Int.self, forKey: .version) { self.version = version }
        if let hotkey = try c.decodeIfPresent(Hotkey.self, forKey: .hotkey) { self.hotkey = hotkey }
        if let audio = try c.decodeIfPresent(Audio.self, forKey: .audio) { self.audio = audio }
        if let feedback = try c.decodeIfPresent(Feedback.self, forKey: .feedback) { self.feedback = feedback }
        if let transcription = try c.decodeIfPresent(Transcription.self, forKey: .transcription) {
            self.transcription = transcription
        }
        // Named after the key it was written under, because a spec cannot see
        // its own name and every log line and check prints one.
        if let models = try c.decodeIfPresent([String: ModelSpec].self, forKey: .models) {
            self.models = models.reduce(into: [:]) { out, entry in
                var spec = entry.value
                spec.name = entry.key
                // The name is also the keychain account, and this is the first
                // point at which the spec has one.
                spec.key.adopt(account: entry.key, api: spec.api)
                out[entry.key] = spec
            }
        }
        if let commands = try c.decodeIfPresent(Commands.self, forKey: .commands) {
            self.commands = commands
        }
        if let updates = try c.decodeIfPresent(UpdatePolicy.self, forKey: .updates) {
            self.updates = updates
        }
        if let logging = try c.decodeIfPresent(Logging.self, forKey: .logging) { self.logging = logging }
        if let meetings = try c.decodeIfPresent(Meetings.self, forKey: .meetings) { self.meetings = meetings }
        if let voice = try c.decodeIfPresent(Voice.self, forKey: .voice) { self.voice = voice }
        // `transforms:` first, then anything still under `prompts:`. Both are
        // read: `prompts:` is what every config written before this existed
        // says, and a rename that silently empties the section is the one
        // outcome a rename must not have.
        var entries = try c.decodeIfPresent([TransformEntry].self, forKey: .transforms) ?? []
        entries += try c.decodeIfPresent([TransformEntry].self, forKey: .prompts) ?? []
        let assembled = Self.assembled(entries)
        transforms = assembled.kept
        unreadableTransforms = assembled.unreadable
        // Read only so `--check-config` can refuse it and name what replaced
        // it. `commands.catch_all` is the setting now.
        if ((try? c.decodeIfPresent(Bool.self, forKey: .freeForm)) ?? nil) != nil {
            retiredKeys.append("free_form")
        }
        if ((try? c.decodeIfPresent(LLM.self, forKey: .llm)) ?? nil) != nil {
            retiredKeys.append("llm")
        }
        if c.contains(.claude) { retiredKeys.append("claude") }
        // Decoded here because this initialiser is hand-rolled. A property and
        // a CodingKey are not enough: miss this line and the lists work in a
        // `--pipeline` fixture and are empty in the app.
        if let lists = try c.decodeIfPresent([String: [String]].self, forKey: .lists) {
            self.lists = lists
        }
    }

    /// Everything the config says that will not do what it looks like it does.
    ///
    /// One list rather than two, because the version `--check-config` printed
    /// and the version the running app knew about had already drifted: a
    /// mistyped stage name was reported by the command and nowhere else, so an
    /// app running with `replacements` silently missing looked exactly like an
    /// app whose replacement table was empty. The command prints these; the app
    /// logs them at every load.
    ///
    /// Only faults. What is merely worth knowing goes in `notices()` — see
    /// there for why that had to be a second list after all.

    /// What is wrong with the replacement table alone.
    ///
    /// Split out of `problems()` so a pipeline fixture can be checked against
    /// it without dragging in the rest: `--pipeline` fixtures name transforms
    /// that deliberately do not exist, and "no transform named" is a case those
    /// sets test rather than a complaint they want raised.
    ///
    /// Covers every `replace:` transform, because a template is wrong in the
    /// same way wherever it is written.
    func replacementProblems() -> [String] {
        var found: [String] = []
        // A pattern naming a list that is not there, or is there and empty.
        // Both are left literal at runtime — an emptied alternation would match
        // everywhere — so the rule simply never fires, and this is the only
        // place that says so.
        let defined = lists.keys.sorted()
        for rule in transforms.flatMap(\.rules) {
            for name in Config.listNames(in: rule.pattern) {
                guard let words = lists[name] else {
                    found.append("lists: \"\(rule.source)\" names {{\(name)}}, which nothing"
                        + " defines"
                        + (defined.isEmpty ? " — there is no lists: section"
                            : " — have: \(defined.joined(separator: ", "))")
                        + "; the rule never fires")
                    continue
                }
                if words.isEmpty {
                    found.append("lists: \"\(rule.source)\" names {{\(name)}}, which is defined"
                        + " with no words in it; the rule never fires")
                }
            }
        }
        // A template referring to a group the pattern never captures is
        // written as nothing at all — the rule fires, the output is quietly
        // short, and the log shows a substitution that looks like it worked.
        for rule in transforms.flatMap(\.rules) {
            let referenced = Set(rule.referencedGroups).sorted()
            guard !referenced.isEmpty,
                  let expression = try? NSRegularExpression(pattern: rule.pattern)
            else { continue }
            for group in referenced where group > expression.numberOfCaptureGroups {
                found.append("replacements: \"\(rule.source)\" writes $\(group), but the pattern"
                    + " captures \(expression.numberOfCaptureGroups) group(s)"
                    + " — $\(group) comes out as nothing")
            }
        }
        return found
    }

    /// What a config written for the old shape is told, key by key.
    ///
    /// Not read, not honoured, and not quietly ignored. An unknown key is
    /// dropped by `Decodable` without a word, so a config that still says
    /// `llm:` would load, bind nothing, and look fine until a dictation did
    /// nothing — which is the failure this list exists to prevent.
    static let movedKeys = [
        "llm": "`llm.default` is now `default: true` on one entry in `models:`;"
            + " `llm.router` and `llm.spelling` are now `commands.router` and"
            + " `commands.spelling`; `llm.vocabulary` named the model behind the"
            + " `vocabulary` stage and that stage calls no model at all now;"
            + " `llm.enabled` is gone — a config with no"
            + " `models:` calls no model; the four keys that described a model"
            + " are an entry in `models:`",
        "free_form": "now `commands.catch_all`, which also takes the model it"
            + " runs on: `catch_all: gpt`, or `false` to refuse them",
        "claude": "now `voice:`, with `folders` and `codex` under `voice.agents`."
            + " \(ConfigMigration.runIt)",
    ]

    /// What to write instead of a pipeline stage that is no longer built in.
    ///
    /// A stage name that is not a stage is already refused — see
    /// `unknownStages` — but "have: context, input, …" is the wrong
    /// answer for a name that used to work. The stage still exists; it is a
    /// shipped transform now, and the config needs two lines rather than one.
    static let retiredStages = [
        "sentence_repair": sentenceRepairAdvice,
        "interpret": sentenceRepairAdvice,
        "numbers": "is two shipped transforms now, one per language, not a"
            + " built-in stage. Add both to `transforms:` —"
            + " `name: numbers_en`, `command: built-in/numbers/en.py`,"
            + " `returns: json`, and the same with `_fr` and `fr.py` — then"
            + " write `- transform: numbers_en` and `- transform: numbers_fr`"
            + " in the pipeline, in that order. Neither takes a `when:`:"
            + " each grammar declines a number built from words that are not"
            + " its own",
    ]

    static let sentenceRepairAdvice = "is the `sentence_repair` transform now, not a"
        + " built-in stage. \(ConfigMigration.runIt)"

    /// The same sentence, for a `- transform: numbers…` that names nothing.
    /// Half the migration done: the pipeline line was rewritten and the
    /// `transforms:` entry was not. A per-language name is answered by the
    /// entry for the stage it came from.
    static func retiredStageAdvice(_ name: String) -> String? {
        let lowered = name.lowercased()
        if let exact = retiredStages[lowered] { return exact }
        return retiredStages.first { lowered.hasPrefix($0.key + "_") }?.value
    }

    static let retiredReplacementsAdvice = "a name the recogniser mangles goes in"
        + " vocabulary.yaml, where the `vocabulary` stage reviews it in context; a"
        + " mechanical rule goes in a transform's `replace:`, which takes regexes,"
        + " deletions and `{{lists}}` and needs no review"

    func problems() -> [String] {
        var found: [String] = []
        if let refused = feedback.refusedTheme {
            found.append("feedback.theme: \(refused) is not valid — expected dark, light,"
                + " or system; using system")
        }
        if let refused = feedback.refusedPrimaryColor {
            found.append("feedback.primary_color: \(refused) is not valid — expected #RRGGBB;"
                + " using \(ContextIdentity.defaultPrimary)")
        }
        for key in retiredKeys.sorted() {
            found.append("\(key): \(Self.movedKeys[key] ?? "no longer does anything")")
        }
        let voiceModel = voice.model.trimmingCharacters(in: .whitespaces)
        if !voiceModel.isEmpty, model(named: voiceModel) == nil {
            found.append("voice.model: \"\(voiceModel)\" is not under models: — using the default model")
        }
        if PocketTtsModelPlacement(rawValue: voice.localPlacement) == nil {
            found.append("voice.local_placement: \"\(voice.localPlacement)\" is not valid"
                + " — expected gpu, ane or ane-state; using gpu")
        }
        if let refused = voice.refusedSpeed {
            found.append("voice.speed: \(refused) is not valid — expected a number above 0; using 1")
        }
        if !voice.unknownAgents.isEmpty {
            let one = voice.unknownAgents.count == 1
            let names = CodingAgent.allCases.map(\.rawValue)
            found.append("voice.agents: \(voice.unknownAgents.joined(separator: ", "))"
                + (one ? " is not an agent" : " are not agents") + " the app speaks for — expected "
                + names.dropLast().joined(separator: ", ") + " or " + (names.last ?? ""))
        }
        for agent in voice.folderless {
            found.append("voice.agents.\(agent): takes no folder — \(agent) has no hooks file, so the value is ignored")
        }
        if let refused = voice.refusedAgents { found.append("voice.agents: \(refused)") }
        if let refused = voice.refusedPauseKey { found.append("voice.pause_key: \(refused)") }
        if let refused = voice.refusedSkipKey { found.append("voice.skip_key: \(refused)") }
        let speech = voice.speech.trimmingCharacters(in: .whitespaces)
        if !speech.isEmpty {
            if let spec = model(named: speech) {
                if spec.api != .openai {
                    found.append("voice.speech: \"\(speech)\" needs api: openai — using PocketTTS")
                }
            } else {
                found.append("voice.speech: \"\(speech)\" is not under models: — using PocketTTS")
            }
        }
        for key in transcription.retired {
            let said = key == "replacements"
                ? Self.retiredReplacementsAdvice
                : Self.retiredStageAdvice(key).map { "it \($0)" } ?? "it is a pipeline stage now"
            found.append("transcription.\(key) no longer does anything — \(said)")
        }
        for name in Set(transcription.unknownStages).sorted() {
            if let advice = Self.retiredStageAdvice(name) {
                found.append("pipeline: \"\(name)\" \(advice)")
                continue
            }
            found.append("pipeline: \"\(name)\" is not a stage — have: "
                + Pipeline.stageNames.joined(separator: ", "))
        }
        for said in Set(transcription.misplacedOptions).sorted() {
            found.append("pipeline: \(said)")
        }
        for name in Set(transcription.contradictoryEntries).sorted() {
            found.append("pipeline: an entry names both `stage:` and `prompt: \(name)`"
                + " — it can be one or the other")
        }
        if transcription.legacyPipelines {
            let running = transcription.pipeline == nil
                ? "no pipeline of yours is running — the built-in default is"
                : "the `pipeline:` list is what runs"
            found.append("transcription.pipelines: is retired and nothing under it is read."
                + " Write one `pipeline:` list, with `when: language == \"fr\"` on a step"
                + " that belongs to one language. Until then \(running)")
        }
        // Numbers `vocabulary.yaml` asked for and did not get. Refused where
        // they were read, so what runs is the default; said here, because a
        // setting that does nothing is exactly what this list is for.
        found += vocabulary.refused.map { "vocabulary: \($0)" }
        for pack in vocabulary.packs {
            if let why = pack.refusal {
                found.append("transcription.vocabulary.packs: `\(pack.name)` is not loaded: \(why)")
            }
        }
        found += modelProblems()
        found += replacementProblems()
        // A `path:` that named nothing readable. The entry is gone rather than
        // idle — the pipeline step that names it will say so too — and a
        // spelling mistake in a filename is worth more than a log line.
        found += unreadableTransforms
        // A first word that is still relative after resolution is a bare
        // command name for the shell to find on PATH — `python3`, `sed` — and
        // this cannot say whether that will work. What it can say is that a
        // script sitting right there will not run, which is a fault: the stage
        // is in the pipeline and the transcript comes out untouched.
        for transform in transforms {
            guard case .command(let command) = transform.body,
                  let wrong = CommandRunner.complaint(about: command, in: transform.folder)
            else { continue }
            found.append("transforms: \"\(transform.name)\" cannot run \(command) — \(wrong)")
        }
        // A command that named neither a file in the folder nor anything the
        // shell can find. There is one place a transform's program can be now,
        // so a name that is not there and not on PATH is a mistake rather than
        // an ambiguity — and it is the mistake a config written before folders
        // makes, every time. Left to the shell it fails once per transcript,
        // into the log, while the pipeline goes on returning the text
        // unchanged: the loudest this can be said is here.
        for transform in transforms {
            guard case .command(let command) = transform.body,
                  transform.resolvedSource == nil else { continue }
            let program = String(command.split(separator: " ").first ?? "")
            guard !CommandRunner.onPath(program) else { continue }
            found.append("transforms: \"\(transform.name)\" — \(program) is not in"
                + " transforms/\(transform.name)/, and the shell cannot find it either")
        }
        let pipeline = Pipeline.resolved(config: self)
        // Validated as written, not only as it runs. `resolved` drops the two
        // fixed passes out of the list and rebuilds them at the head, so a
        // refusal that belongs to a line — `- vocabulary: judge.md`, the
        // retired prompt-file spelling — would stop firing the moment the step
        // it was written on stopped surviving to here.
        let written = transcription.pipeline ?? pipeline
        for problem in Set(pipeline.validate() + written.validate() + pipeline.crossedCutoffs()).sorted() {
            found.append("pipeline: \(problem)")
        }
        for step in pipeline.steps where step.stage == .transform {
            guard let name = step.transform, !name.isEmpty else { continue }
            if transform(named: name) == nil {
                found.append("pipeline: no transform named \"\(name)\""
                    + (transforms.isEmpty ? " — `transforms:` is empty"
                        : " — have: \(transforms.map(\.name).joined(separator: ", "))")
                    + (Self.retiredStageAdvice(name).map { ". It \($0)" } ?? ""))
            }
        }
        return found
    }

    /// True things about the config that are worth saying and are not faults.
    ///
    /// A `command:` transform is the one thing in this file that runs code
    /// rather than describing a rewrite, and a config that executes something
    /// you have forgotten about — or that arrived in a config you copied —
    /// should not be able to stay quiet about it. So it is announced on every
    /// load, working or not.
    ///
    /// It was announced through `problems()`, which is where the one list above
    /// stopped being right: `--check-config` prints that list with a ✗ and
    /// exits 1, and the app puts it behind "⚠︎ 1 setting in config.yaml does
    /// nothing" and an alert saying that part of your config is ignored. A
    /// working transform was reported as a broken setting on every launch, and
    /// the answer to "why does it say my config is not working" was that it
    /// wasn't. Announcing is not complaining, and the two cannot share a list
    /// that one end of the app treats as failure.
    func notices() -> [String] {
        var said: [String] = transforms.compactMap { transform in
            guard case .command(let command) = transform.body else { return nil }
            return "transforms: \"\(transform.name)\" runs a program — \(command)"
        }
        let speech = voice.speech.trimmingCharacters(in: .whitespaces)
        if !speech.isEmpty, speech == defaultModelName, model(named: speech)?.api == .openai {
            said.append("voice.speech: \"\(speech)\" is also the default model, so jobs that name no"
                + " model send it text. Fine if it writes text too; if not, mark a text model `default: true`")
        }
        // OpenRouter, 2026-11-09: ElevenLabs, Mistral, Deepgram, Microsoft and Gemini
        // refuse a request with no voice: "An explicit voice is required". Fish Audio takes it.
        if !speech.isEmpty, let spec = model(named: speech), spec.api == .openai,
           voice.remoteVoices(model: spec.model) == [""] {
            said.append("voice.speech: \"\(speech)\" (\(spec.model)) has no speech_voices, so no voice"
                + " name is sent. Most providers refuse that, and PocketTTS then says the line."
                + " List that provider's voice names in speech_voices")
        }
        for transform in transforms {
            for short in transform.written.shortfalls(against: transform.declared) {
                said.append("transforms: \"\(transform.name)\" writes `\(short.written)` and its"
                    + " script declares `\(short.declared)`. The config wins; delete the line"
                    + " to give the script what it asks for")
            }
        }

        // A model that is not on this Mac means your dictation is sent to
        // somebody else's server. Announced on every load for the same reason
        // a `command:` transform is: it is one word in a config file, and the
        // config may not be one you wrote.
        let all = modelsByName
        for name in all.keys.sorted() {
            guard let spec = all[name], !spec.api.isLocal else { continue }
            said.append("models: \"\(name)\" sends text off this Mac — \(spec.url),"
                + " \(spec.model), key from \(spec.key.described)")
        }
        for transform in transforms where transform.isPrompt {
            let spec = model(for: transform)
            guard !spec.api.isLocal else { continue }
            said.append("transforms: \"\(transform.name)\" runs on \(spec.described)")
        }

        // The name judge is a stage now. A pipeline that still names it as a
        // transform keeps working — a `command:` transform is a supported
        // escape hatch and this does not rewrite anybody's config — but it is
        // running the old hand-off, where the positions are re-derived from
        // occurrence counts that no longer hold once a stage edits the text
        // (F10).
        let legacyJudge = Pipeline.resolved(config: self).steps.contains {
            $0.stage == .transform
                && $0.transform?.caseInsensitiveCompare("verify_names") == .orderedSame
        }
        if legacyJudge {
            said.append("pipeline: `- transform: verify_names` is the old name judge."
                + " The app does this itself now — delete the line")
        }
        for key in voice.retired {
            said.append("voice.\(key) \(Voice.retiredAdvice)")
        }

        // The pass left the list. A config that still names it is read as
        // "on", which is what it meant, and the step is rebuilt at the head
        // from the block — so this says the line is doing nothing rather than
        // letting it look like it still sets a position.
        if transcription.pipeline?.stages.contains(.vocabulary) == true {
            said.append("pipeline: `- vocabulary` is not a step any more."
                + " It runs first whatever the list says — delete the line, and"
                + " use `transcription.vocabulary: {enabled: false}` to turn"
                + " it off")
        }
        if transcription.pipeline?.stages.contains(.contextSpelling) == true {
            said.append("pipeline: `- context_spelling` is not a step. It runs last"
                + " when `transcription.context_spelling: {enabled: true}` — delete the line")
        }
        // A condition on that line is the one thing that cannot come
        // across: the pass is not a step, so there is no position for a
        // condition to gate. Named, because a `vocabulary` scoped to terminals
        // that quietly starts running everywhere is exactly the silent change
        // the rest of this function exists to prevent.
        for step in transcription.pipeline?.steps ?? []
        where step.stage == .vocabulary {
            let conditions = [
                step.when.map { "`when: \($0)`" },
                step.unless.map { "`unless: \($0)`" },
                step.app.map { "`app: \($0)`" },
            ].compactMap { $0 }
            guard !conditions.isEmpty else { continue }
            said.append("pipeline: \(conditions.joined(separator: ", ")) on"
                + " `- \(step.stage.name)` is not read. It is a fixed pass now, so"
                + " there is no position to gate — it runs on every dictation")
        }

        // Switches a person chooses used to sit in the file the app
        // writes, under a header telling them not to edit it.
        for key in vocabulary.movedKeys {
            said.append("vocabulary.yaml: `\(key):` belongs in config.yaml now,"
                + " under `transcription.vocabulary:`. Still read from here")
        }

        // The vocabulary is learnt rather than written, so it is the part of
        // the configuration nobody remembers the contents of. Printed in full.
        let rules = vocabularyRules.count
        if !vocabulary.terms.isEmpty {
            // Every term that is not `floor: off`, and not the shorter list
            // the audio search could be built for. Nothing tokenises a term
            // any more, so `Claude Code` and `crawl file` are matched by sound
            // like the rest.
            let byEar = Set(vocabularySounds(in: primaryLanguage).map(\.term)).sorted()
            let defined = vocabulary.terms.values.filter { $0.definition != nil }.count
            let words = vocabulary.terms.values.filter { !$0.alsoAWord.isEmpty }.count
            let packs = vocabulary.packs.filter { $0.refusal == nil }.count
            said.append("vocabulary: \(vocabulary.terms.count) terms in"
                + " \(ConfigStore.vocabularyURL.lastPathComponent)"
                + (packs == 0 ? "," : " and \(packs) pack\(packs == 1 ? "" : "s"),")
                + " \(byEar.count) matched by sound, \(rules) by rule"
                + (defined > 0 ? ", \(defined) with a definition" : "")
                + (words > 0 ? ", \(words) also a word" : "")
                + (vocabulary.expected.isEmpty ? "" : ", \(vocabulary.expected.count) expected spelling(s)"))
            // What the sound path can reach, which is every term rather than
            // the ones an audio search could be built for. `offer_below` and
            // `decide_above` are not printed: nothing reads them since the
            // acoustic pass was removed, and `notices()` says so instead.
            if !byEar.isEmpty {
                said.append("vocabulary: matched by sound at similarity"
                    + " \(soundBelow) and up, then decided by the term judge"
                    + " — or left as it was heard")
            }
            if findsTopKPlaces {
                let own = TopKPlaces.ownTerms(vocabulary)
                let named = own.prefix(10).joined(separator: ", ") + (own.count > 10 ? ", …" : "")
                said.append("vocabulary: top-64 places score \(own.count) term(s) of yours"
                    + (own.isEmpty ? "" : ": \(named)"))
            }
            let silent = vocabulary.terms
                .filter { $0.value.never && $0.value.pronunciations.isEmpty }
                .keys.sorted()
            if !silent.isEmpty {
                said.append("vocabulary: \(silent.joined(separator: ", ")) —"
                    + " `floor: off` and no pronunciations, so nothing can match them")
            }
        }
        for written in Set(transcription.retiredReview).sorted() {
            let did = ["true", "false"].contains(written)
                ? "switched the model that kept or reverted each substitution"
                : "named the model that kept or reverted each substitution"
            said.append("pipeline: `review: \(written)` on the `vocabulary` stage \(did)."
                + " The term judge decides every place now, and a place it does not"
                + " answer keeps what arrived. The key is read and does nothing")
        }
        let retired = Pipeline.RetiredVocabularyKey.allCases
        for key in retired where transcription.retiredStepKeys.contains(key) {
            said.append("pipeline: \(key.said)")
        }
        for key in retired where transcription.vocabulary.retiredKeys.contains(key) {
            said.append("transcription.vocabulary: \(key.said)")
        }
        for pack in vocabulary.packs {
            if case .added(let terms, let overridden) = pack.outcome {
                said.append("vocabulary: pack \(pack.name): \(terms) terms, \(overridden) of them"
                    + " also in \(ConfigStore.vocabularyURL.lastPathComponent), where your entry wins key by key")
            }
        }
        // Said whether or not there are terms: a file can carry the old
        // file-level key and nothing else.
        said += vocabulary.legacy.map { "vocabulary: \($0)" }
        return said
    }

    /// `sound_below`, from its home or from the file it used to live in.
    ///
    /// Three keys moved out of `vocabulary.yaml` into
    /// `transcription.vocabulary:`, because the app writes that file and its
    /// header tells people not to edit it — three person-chosen switches had no
    /// business in it. The old spelling is still read, so an install that has
    /// one keeps its value; `notices()` says where to write it now.
    var soundBelow: Float {
        transcription.vocabulary.soundBelow ?? vocabulary.soundBelow
    }

    var asksBeforeTyping: Bool {
        transcription.vocabulary.asks ?? vocabulary.asks
    }

    /// Whether anything will read the sentence model: `context_spelling`,
    /// or a transform that asks for the readings.
    ///
    /// One predicate, because several places warm the 935 MB model and a
    /// warm that disagrees with the config fetches weights nothing will read.
    var readsSentenceModel: Bool {
        transcription.contextSpelling.enabled || readsReadings || judgesTerms
            || taggers.contains(where: WordTagger.isChecked)
    }

    /// Whether a `vocabulary` step asks the term judge and has an adapter for
    /// its prompt — see `TermJudge`.
    var judgesTerms: Bool {
        vocabularySteps.contains { $0.vocabulary.judgeHasAdapter }
    }

    /// Whether the term judge is fetched, so whether it has a download row.
    /// A local `term_judge_adapter:` folder is loaded, never fetched.
    var downloadsJudge: Bool {
        judgesTerms && judgeAdapter == nil
    }

    /// Whether a `vocabulary` step opens top-64 places — see `TopKPlaces`.
    var findsTopKPlaces: Bool {
        vocabularySteps.contains { $0.vocabulary.isOn(\.topkPlaces) }
    }

    /// The local adapter the first judging step names, else the first step
    /// that names one, judging or not.
    var judgeAdapter: URL? {
        (vocabularySteps.first { $0.vocabulary.judgeHasAdapter }?.vocabulary.judgeAdapter
            ?? vocabularySteps.lazy.compactMap(\.vocabulary.judgeAdapter).first)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Whether some transform asks for the sentence readings.
    var readsReadings: Bool {
        transforms.contains { $0.readings }
    }

    /// The `vocabulary` steps in the pipeline. More than one is legal, so
    /// every predicate above asks whether *any* of them wants the model.
    private var vocabularySteps: [Pipeline.Step] {
        Pipeline.resolved(config: self).steps.filter { $0.stage == .vocabulary }
    }

    /// The word tagger folders the pipeline's transforms name. A transform run
    /// only by voice loads its own on first use.
    var taggers: [URL] { taggers(of: Pipeline.resolved(config: self).steps) }

    func taggers(of steps: [Pipeline.Step]) -> [URL] {
        let names = Set(steps.compactMap { $0.transform?.lowercased() })
        return transforms.filter { names.contains($0.name.lowercased()) }
            .compactMap(\.tagger).flatMap { taggers(in: $0) }
    }

    /// Of the built-in ones, only those for a language in `languages:`.
    func taggers(in folder: URL, and language: String? = nil) -> [URL] {
        guard DisfluencyTaggers.isBuiltIn(folder) else { return WordTagger.folders(in: folder) }
        return DisfluencyTaggers.languages
            .filter { transcription.languages.contains($0) || $0 == language }.map(DisfluencyTaggers.folder)
    }

    /// Whether some transform or the judge memory asks for the syrinx parse,
    /// and so whether the parser is loaded at all.
    var readsParse: Bool {
        transforms.contains { $0.parse != .off }
            || vocabularySteps.contains { $0.vocabulary.isOn(\.termJudge) && $0.vocabulary.isOn(\.judgeMemory) }
    }

    var resolvedOutputDir: URL {
        guard let written = audio.outputDir else { return ConfigStore.recordingsDirectory }
        return URL(fileURLWithPath: (written as NSString).expandingTildeInPath)
    }
}

// MARK: - Loading

extension CodingUserInfoKey {
    // The directory of the file being decoded — see `Transform.directory`.
    // The initialiser only fails on an empty raw value.
    // swiftlint:disable:next force_unwrapping
    static let configDirectory = CodingUserInfoKey(rawValue: "parrotflow.configDirectory")!
}

enum ConfigStore {
    /// `PARROTFLOW_CONFIG_DIR=<path>` — read the config from somewhere else.
    ///
    /// A testing seam, and the only one there is. Everything about a transform
    /// is resolved relative to the config that declared it, so a check script
    /// scoring `--eval` or reading `--check-config` would otherwise be scoring
    /// whatever this machine happens to have configured — which is how
    /// tests/routing-cases.yaml once ended up meaning something on exactly one
    /// laptop. With this, a script can build a whole config directory in /tmp
    /// and run the real binary against it.
    ///
    /// Not a feature for switching profiles: the app reads it too, so a shell
    /// that exports it permanently is a shell that quietly moves your config.
    static let overrideVariable = "PARROTFLOW_CONFIG_DIR"

    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment[overrideVariable] ?? "")
            .trimmingCharacters(in: .whitespaces).isEmpty
    }

    static var directory: URL {
        if isOverridden, let overridden = ProcessInfo.processInfo.environment[overrideVariable] {
            return URL(
                fileURLWithPath: (overridden as NSString).expandingTildeInPath,
                isDirectory: true
            ).standardizedFileURL
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(AppVariant.configDirectory, isDirectory: true)
    }

    static var fileURL: URL {
        directory.appendingPathComponent("config.yaml")
    }

    /// For caches built from dictated words. Beside the config when
    /// `overrideVariable` is set, so a check script never writes the app's own.
    static var textCacheDirectory: URL {
        isOverridden ? directory : AppVariant.supportDirectory
    }

    /// Recordings and `trace.jsonl`, unless `audio.output_dir` says otherwise.
    ///
    /// Under `directory` and not under the home directory, so `overrideVariable`
    /// carries it too — a check script pointing the binary at a config in /tmp
    /// would otherwise write its traces into the real one.
    static var recordingsDirectory: URL {
        directory.appendingPathComponent("recordings", isDirectory: true)
    }

    /// The learnt half. Missing is normal and means an empty vocabulary — it
    /// is written the first time something is learnt, not at install.
    static var vocabularyURL: URL {
        directory.appendingPathComponent("vocabulary.yaml")
    }

    /// Where every transform's folder sits — `TransformFolder` resolves the
    /// same path per transform, from the directory of whichever config
    /// declared it.
    static var transformsDirectory: URL {
        directory.appendingPathComponent("transforms", isDirectory: true)
    }

    /// `<config>/transforms/built-in/` — every shipped example, in one
    /// folder, refreshed from `builtInTransformsDirectory` on every launch.
    ///
    /// This folder is the app's, not yours: unlike `transforms/<name>/`,
    /// which is written once and never touched again, this one is
    /// overwritten every time `createIfMissing()` runs, so the shipped
    /// examples never go stale. That is what buys one copy of a script
    /// instead of a copy per transform that uses it —
    /// `command: built-in/punctuation/punctuation.py` reads the file here,
    /// and every config that points a `command:` at it shares the same one.
    /// Edit a file in here and the edit is gone at the next launch; copy it
    /// into `transforms/<name>/` first if you want to keep changes to it.
    /// A file a later version stops shipping is removed from here too, so a
    /// deleted or renamed example does not go on resolving through an
    /// `built-in/...` path after the app that shipped it is gone.
    static var installedBuiltInDirectory: URL {
        transformsDirectory.appendingPathComponent("built-in", isDirectory: true)
    }

    /// Every file under `builtInTransformsDirectory`, as paths relative to
    /// it — `code_identifiers/code_identifiers.py`,
    /// `punctuation/cases.yaml`, and so on.
    ///
    /// Walked rather than named one by one, so a folder that gains a file,
    /// or the tree that gains a folder, is picked up without a list here to
    /// keep in sync with `built-in/transforms/`.
    static func builtInTransformFiles() -> [String] {
        filesUnder(builtInTransformsDirectory)
    }

    /// The same walk, over what is actually installed at
    /// `installedBuiltInDirectory` — which, right before a refresh, may
    /// still include files an older version shipped and this one does not.
    static func installedBuiltInFiles() -> [String] {
        filesUnder(installedBuiltInDirectory)
    }

    private static func filesUnder(_ root: URL) -> [String] {
        // `enumerator(atPath:)`, not `enumerator(at:)` — it hands back paths
        // already relative to `root`, so there is no absolute prefix to
        // strip. Stripping one was fragile: under `/tmp` or `/var/folders`,
        // the enumerator resolves the ancestor symlink and reports
        // `/private/…`, while `root` does not, and the two disagreed on
        // length.
        guard let enumerator = FileManager.default.enumerator(atPath: root.path)
        else { return [] }
        var files: [String] = []
        for case let relative as String in enumerator {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(
                atPath: root.appendingPathComponent(relative).path, isDirectory: &isDirectory)
            guard exists, !isDirectory.boolValue,
                  !(relative as NSString).lastPathComponent.hasPrefix(".")
            else { continue }
            files.append(relative)
        }
        return files.sorted()
    }

    /// `built-in/transforms/` — the one copy of every shipped example, seeded
    /// from here instead of a string in the binary.
    ///
    /// SwiftPM's `resources:` only copies paths inside the target's own
    /// directory: a symlink out to `built-in/` gets copied as a symlink, and
    /// it breaks once relocated into the bundle — tried, confirmed broken.
    /// `Bundle.main` after `scripts/build-app.sh` has assembled the .app is
    /// the one place this already works, because that script puts real files
    /// there, the same way it does for the icons.
    ///
    /// Running the raw `swift build`/`swift run` binary has no such bundle —
    /// `isRunningFromBuildDirectory` catches that, and the source tree this
    /// file compiled from is right there to read instead.
    static var builtInTransformsDirectory: URL {
        if !Permissions.isRunningFromBuildDirectory,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent("built-in/transforms"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Config.swift -> Sources/ParrotFlow/
            .deletingLastPathComponent()  // -> Sources/
            .deletingLastPathComponent()  // -> repo root
            .appendingPathComponent("built-in/transforms", isDirectory: true)
    }

    /// Creates the config file, and refreshes the built-in transforms, if they
    /// are not there yet — or, for the built-in transforms, whether they are or not.
    ///
    /// **`transforms/built-in/` is the app's**, refreshed from
    /// `builtInTransformsDirectory` on every call — every launch, and every
    /// `--seed-config`. That is the point: an improvement to
    /// `code_identifiers.py` reaches every config that points a `command:`
    /// at it, from one copy, instead of a copy per transform that a person
    /// has to notice is stale and re-seed by hand.
    ///
    /// **`transforms/<name>/` is still yours**, and this never writes it. An
    /// install from before this folder existed already has its own
    /// `transforms/punctuation/punctuation.py`, and `command: punctuation.py`
    /// still finds it by the bare-name rule — nothing here moves it, reads
    /// it, or copies over it.
    ///
    /// **A file this version no longer ships is removed from
    /// `transforms/built-in/`.** Without that, an example an earlier version
    /// installed but this one dropped or renamed would keep sitting there,
    /// still resolvable through its old `built-in/...` path, working when it
    /// should instead be reported as missing.
    static func createIfMissing() throws {
        let fm = FileManager.default
        moveRenamedBuiltInDirectory()
        try refresh(installedBuiltInDirectory, from: builtInTransformsDirectory, shown: "transforms/built-in")
        do {
            try refresh(VoicePrompt.installedDirectory, from: VoicePrompt.builtInDirectory, shown: "voice/built-in")
        } catch {
            Log.write("config: could not refresh voice/built-in: \(error.localizedDescription)")
        }
        // The vocabulary, empty but explained. Written so the file exists to
        // be found and read — a person who never dictates a mangled word
        // should still be able to see what the app would learn about them, and
        // an empty file with a header does that better than a missing one.
        if !fm.fileExists(atPath: vocabularyURL.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try defaultVocabularyYAML.write(
                to: vocabularyURL, atomically: true, encoding: .utf8
            )
            Log.write("config: wrote vocabulary.yaml")
        }

        for seeded in seededTransformFiles {
            let destination = directory.appendingPathComponent(seeded.relative)
            guard !fm.fileExists(atPath: destination.path) else { continue }
            do {
                try fm.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try fm.copyItem(at: seeded.source, to: destination)
                try fm.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: destination.path)
                Log.write("config: wrote \(seeded.relative)")
            } catch {
                Log.write("config: could not write \(seeded.relative):"
                    + " \(error.localizedDescription)")
            }
        }

        if let original = try? String(contentsOf: fileURL, encoding: .utf8) {
            let updated = ConfigWriter.renamingBuiltInPaths(in: original) { rest in
                fm.fileExists(atPath: installedBuiltInDirectory.appendingPathComponent(rest).path)
            }
            if updated != original {
                do {
                    try updated.write(to: fileURL, atomically: true, encoding: .utf8)
                    Log.write("config: rewrote examples/ paths in config.yaml to built-in/")
                } catch {
                    Log.write("config: could not rewrite examples/ paths in config.yaml:"
                        + " \(error.localizedDescription)")
                }
            }
        }

        guard !fm.fileExists(atPath: fileURL.path) else { return }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try defaultYAML.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Makes `destination` a copy of `source`: every file replaced, and a
    /// file `source` no longer has removed. Logged as `shown/<file>`.
    private static func refresh(_ destination: URL, from source: URL, shown: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            Log.write("config: \(source.path) is missing; \(shown) is left as it is")
            return
        }
        let shipped = filesUnder(source)
        for relative in shipped {
            let shippedFile = source.appendingPathComponent(relative)
            let copy = destination.appendingPathComponent(relative)
            let isNew = !fm.fileExists(atPath: copy.path)
            try fm.createDirectory(
                at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !isNew { try fm.removeItem(at: copy) }
            try fm.copyItem(at: shippedFile, to: copy)
            if copy.pathExtension == "py" {
                // A shebang does nothing without this.
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
            }
            if isNew { Log.write("config: wrote \(shown)/\(relative)") }
        }
        let stillShipped = Set(shipped)
        for relative in filesUnder(destination) where !stillShipped.contains(relative) {
            var url = destination.appendingPathComponent(relative)
            do {
                try fm.removeItem(at: url)
            } catch {
                // Said out loud, because the whole point of the prune is that a
                // dropped example stops resolving. A failure that logged
                // "removed" would report the opposite of what happened, and the
                // stale `built-in/...` path would go on working.
                Log.write("config: could not remove \(shown)/\(relative):"
                    + " \(error.localizedDescription); it is stale and still resolves")
                continue
            }
            Log.write("config: removed \(shown)/\(relative) (no longer shipped)")
            // A folder a removed example leaves empty — `retired/` once
            // `retired/retired.py` is gone — is cleaned up too, stopping at
            // the first one that still has something else in it, and never
            // above `destination` itself.
            url.deleteLastPathComponent()
            while url.path != destination.path,
                  (try? fm.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                try? fm.removeItem(at: url)
                url.deleteLastPathComponent()
            }
        }
    }

    /// `transforms/examples/`, the folder's name before it was `built-in/`.
    static var renamedBuiltInDirectory: URL {
        transformsDirectory.appendingPathComponent("examples", isDirectory: true)
    }

    /// Moves an install's `transforms/examples/` to `transforms/built-in/`.
    /// If both exist, the old one is deleted: the refresh rewrites the new one
    /// whole anyway.
    private static func moveRenamedBuiltInDirectory() {
        let fm = FileManager.default
        let old = renamedBuiltInDirectory
        guard fm.fileExists(atPath: old.path) else { return }
        do {
            if fm.fileExists(atPath: installedBuiltInDirectory.path) {
                try fm.removeItem(at: old)
                Log.write("config: removed transforms/examples/ (now transforms/built-in/)")
            } else {
                try fm.moveItem(at: old, to: installedBuiltInDirectory)
                Log.write("config: moved transforms/examples/ to transforms/built-in/")
            }
        } catch {
            Log.write("config: could not move transforms/examples/ to transforms/built-in/:"
                + " \(error.localizedDescription)")
        }
    }

    /// Scripts written once into `transforms/<name>/` and never touched
    /// again. They are yours to edit, unlike `transforms/built-in/`.
    ///
    /// `slack_mentions.py` holds the roster of names and handles, so the
    /// shipped copy cannot be the running one.
    static var seededTransformFiles: [(relative: String, source: URL)] {
        [("transforms/slack_mentions/slack_mentions.py",
          builtInDirectory.appendingPathComponent("slack_mentions/slack_mentions.py"))]
    }

    /// `built-in/` in the bundle, or in the source tree when run from the
    /// build directory. Same rule as `builtInTransformsDirectory`.
    static var builtInDirectory: URL {
        if !Permissions.isRunningFromBuildDirectory,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent("built-in"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Config.swift -> Sources/ParrotFlow/
            .deletingLastPathComponent()  // -> Sources/
            .deletingLastPathComponent()  // -> repo root
            .appendingPathComponent("built-in", isDirectory: true)
    }

    /// What `vocabulary.yaml` says before anything has been learnt.
    ///
    /// Every term is commented out. A vocabulary that arrives with entries in
    /// it is a vocabulary tuned for somebody else's voice.
    static let defaultVocabularyYAML = """
    # ParrotFlow vocabulary — words you say that the recogniser gets wrong.
    #
    # Not only names. A colleague's surname, a drug brand, an internal project,
    # a library, an acronym, or any word you pronounce in a way the model was
    # not trained on. What they have in common is that they sound like
    # something else.
    #
    # DO NOT EDIT UNLESS YOU REALLY KNOW WHAT YOU ARE DOING.
    #
    # This file is learnt while you use the app. Entries arrive when you correct
    # a term. If you want to change something, the safe move is to let the app
    # measure again rather than to pick a number.
    #
    # Two numbers, and they do different jobs. What a spelling makes worth
    # looking at and what the audio can veto are different questions, and one
    # threshold answering both was safe or useful and never both: strict enough
    # to be safe it caught 2 of 20 misheard names, loose enough to catch them
    # "in general" became "in Redcrawl".
    #
    #   offer_below    how far a word's spelling may sit from the term and
    #                  still reach the menu, from 0 to 1, where 1.0 is the term
    #                  spelled exactly. Being offered costs a line the model
    #                  reads; being missed cannot be undone.
    #   decide_above   how hard the audio has to argue against a reading, in
    #                  nats, before it is dropped instead of offered.
    #
    # Per term:
    #
    #   pronunciations  the ways this term actually comes out of the recogniser.
    #                   Each is matched exactly as a rule, and its sound is
    #                   searched for in the audio — which is how a rendering no
    #                   number can reach still finds its term. `seen:` counts
    #                   how often it has turned up, `from:` says who put it
    #                   there: correction, mined or calibration.
    #   floor           `off` — never match this term by its spelling, only by
    #                   its pronunciations. For a term the recogniser writes
    #                   identically to an ordinary word, where no number helps.

    # Matching by sound needs a ~98 MB model, pulled on first use.
    acoustic: false
    offer_below: 0.50
    decide_above: 3.0

    terms: {}
    #  Tasmeen:                     # nothing close in your speech
    #  Praisy:
    #    pronunciations:            # "Prezi" is 0.33 away — no number reaches it
    #      - heard: Prissy
    #        seen: 6
    #        from: mined
    #      - heard: Pressy
    #        seen: 4
    #        from: mined
    #  Claude:
    #    floor: off                 # "cloud" both ways — no number works
    #    pronunciations:
    #      - heard: cloud
    #        from: correction

    """

    /// The config this text would load as, without the vocabulary. The
    /// settings window checks an edit with it before writing.
    static func decode(_ text: String) throws -> Config {
        try YAMLDecoder().decode(Config.self, from: text, userInfo: [.configDirectory: directory])
    }

    /// Reads and decodes the config. Missing keys fall back to the struct defaults.
    static func load() throws -> Config {
        try createIfMissing()
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        let config: Config
        // An empty config.yaml is a supported state — it means "defaults for
        // everything" — and it must not take the vocabulary down with it. The
        // two files are independent, and one of them being blank says nothing
        // about the other.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var bare = Config()
            bare.vocabulary = loadVocabulary()
            config = bare
        } else {
            // A relative `command:` is relative to the file that declared it,
            // so a config carries its scripts beside it and a `--pipeline`
            // fixture carries its own.
            var decoded = try decode(text)
            decoded.vocabulary = loadVocabulary(packs: decoded.transcription.vocabulary.packs)
            config = decoded
        }
        // Every caller reads the config through here — the app at launch and
        // on every save, and each CLI command once — so this is the one place
        // that has to set it.
        Log.textEnabled = config.logging.text
        Trace.spansEnabled = config.logging.spans
        return config
    }

    /// `vocabulary.yaml`, or an empty one. A vocabulary that will not parse is
    /// reported and skipped rather than thrown: it is learnt state, and losing
    /// dictation entirely because one line of it is malformed would be the
    /// wrong trade.
    static func loadVocabulary(packs: [String] = []) -> Config.Vocabulary {
        var own: Node?
        if let text = try? String(contentsOf: vocabularyURL, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do {
                let root = try VocabularyPacks.node(of: text)
                let alone = try YAMLDecoder().decode(Config.Vocabulary.self, from: root)
                guard !packs.isEmpty else { return alone }
                own = root
            } catch {
                Log.write("vocabulary.yaml could not be read (\(error)); ignoring it")
            }
        }
        return packs.isEmpty ? Config.Vocabulary() : VocabularyPacks.vocabulary(own: own, packs: packs)
    }

    /// `built-in/config.example.yaml` — the one copy of the default config's
    /// content, same reasoning as `builtInTransformsDirectory` above: seeded
    /// from the real file instead of a second, hand-synced copy in the binary.
    /// It was a string here for a while, and it drifted —
    /// built-in/config.example.yaml gained the vocabulary judge stage and
    /// app-scoped transforms that this string never did, silently, because
    /// nothing compared the two beyond a key-name check that could not see into
    /// a pipeline's steps.
    static var configTemplateURL: URL {
        if !Permissions.isRunningFromBuildDirectory,
           let bundled = Bundle.main.resourceURL?.appendingPathComponent("config.example.yaml"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Config.swift -> Sources/ParrotFlow/
            .deletingLastPathComponent()  // -> Sources/
            .deletingLastPathComponent()  // -> repo root
            .appendingPathComponent("built-in/config.example.yaml")
    }

    /// What a new install's config.yaml is written with.
    ///
    /// built-in/config.example.yaml itself, with the two lines that differ per
    /// variant swapped in. The release build needs no substitution at all —
    /// the file already reads as its own defaults — which is the point: a
    /// release config.yaml and built-in/config.example.yaml can now be compared
    /// for equality instead of trusted to have been kept in sync by hand.
    static var defaultYAML: String {
        guard let text = try? String(contentsOf: configTemplateURL, encoding: .utf8) else {
            Log.write("config: could not read \(configTemplateURL.path); writing nothing")
            return ""
        }
        guard AppVariant.isDev else { return text }
        return text
            .replacingOccurrences(
                of: "# ParrotFlow configuration",
                with: "# \(AppVariant.displayName) configuration")
            .replacingOccurrences(
                of: "  key: right_command",
                with: "  key: \(AppVariant.defaultHotkey)")
    }
}

// MARK: - Live reload

/// Watches a single file and fires `onChange` when it is written to.
///
/// Re-arms itself after each event because editors typically replace the file
/// (atomic save) rather than writing in place, which invalidates the descriptor.
final class FileWatcher {
    private let url: URL
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: CInt = -1

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        start()
    }

    deinit { stop() }

    private func start(retried: Bool = false) {
        descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Not there yet: look again until something creates it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start(retried: true) }
            return
        }
        if retried { onChange() }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                // Atomic save: the inode we were watching is gone. Re-open shortly.
                self.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self.start()
                    self.onChange()
                }
            } else {
                self.onChange()
            }
        }
        source.setCancelHandler { [descriptor] in
            if descriptor >= 0 { close(descriptor) }
        }
        self.source = source
        source.resume()
    }

    private func stop() {
        source?.cancel()
        source = nil
        descriptor = -1
    }
}
