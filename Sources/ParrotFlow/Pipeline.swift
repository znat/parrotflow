import Foundation

/// What happens to a transcript between the model finishing and the text
/// landing in your editor.
///
/// It was always a pipeline — exact replacements, then fuzzy ones, then spoken
/// numbers — but the order lived in one function and each step was switched by
/// a boolean of its own. That works until you want a fourth step, or one step
/// gated on something a flag cannot express.
///
/// So the order becomes data: one list of stages, read from the config. This
/// type is the list and the running of it, and nothing else. Every stage is
/// `String -> String` and already had its own validation set before it was a
/// stage; what is new here is only that they are named, ordered and selected
/// from outside the code.
///
/// The language a transcript is in is seeded into the scope here, so a step
/// can say `when: language == "fr"`. It is what a `command:` transform reads
/// as `ctx.language`, and a step is free to ignore it: the numbers scripts all
/// run on every transcript, because the language of a sentence does not decide
/// which numbers are in it.
struct Pipeline: Equatable, Codable {

    /// One step. Deliberately not a closure: a stage has to be nameable in a
    /// config file, comparable in a test, and printable in a log, and a
    /// function value is none of those.
    /// The raw value is the name written in the config, so the two cannot
    /// drift apart — a stage that cannot be spelled is a stage nobody can ask
    /// for.
    enum Stage: String, Equatable, Codable, CaseIterable {
        /// What is on screen around the field, published as `context.*` and
        /// never written into the transcript. Terminals and Slack, and every
        /// app with `transcription.context.every_app` — see `Context`.
        case context
        /// What is already *in* the field, and where the caret is, published as
        /// `input.*` and never written into the transcript. Works in every
        /// surface, which is why it is not part of `context` — see `InputBox`.
        case input
        /// Every substitution the vocabulary pass made, settled against the
        /// sentence it stands in — see `VocabularyPass` and `SentenceGate`.
        /// The pipeline entry is `- vocabulary`. It calls no model.
        case vocabulary
        /// A span respelled the way the screen writes it — see
        /// `ContextSpelling`. Switched by `transcription.context_spelling`,
        /// and last, after every listed step.
        case contextSpelling = "context_spelling"
        /// One of the entries in `transforms:`, run over the whole
        /// transcript. The only stage that names something outside itself, and
        /// the only one that might call a model — see `Step.transform`.
        case transform

        var name: String { rawValue }
    }

    /// The app a transcript is on its way into, for `Step.app`.
    ///
    /// Captured when the hotkey goes down, never read at stage time. Between
    /// the two there is a transcription and possibly a model call, and the
    /// window you were dictating into is not reliably the one still in front
    /// when the text comes back. `SelectionReader.snapshot()` takes the owner
    /// at press for the same reason, and this rides along with it.
    ///
    /// Name and bundle identifier are matched as **one string**, not either-or.
    /// The name is what you know an app by and the identifier is what stays
    /// put, so both have to be reachable — but two haystacks and a negative
    /// pattern do not mix: `/^(?!.*microsoft)/` matches "Code" while failing
    /// `com.microsoft.VSCode`, and "one of the two matched" would then run the
    /// stage in the app it was written to exclude. Joined, the question has one
    /// answer.
    struct App: Equatable {
        let name: String
        let bundleID: String

        /// What a pattern is matched against.
        var searchable: String { "\(name) \(bundleID)" }

        /// How it reads in a log line.
        var described: String { name.isEmpty ? bundleID : name }
    }

    /// The vocabulary pass's options. The `transcription.vocabulary:` block, a
    /// `- stage: vocabulary` line and the step each hold one.
    ///
    /// Nil is "not written", so a line can set some options and leave the rest
    /// to the block — see `over(_:)`. Read a switch through `isOn(_:)`.
    struct VocabularyOptions: Equatable, Codable {
        /// Written `near_misses:`. Whether a `heard:` rendering also matches one
        /// edit away.
        ///
        /// It was `fuzzy:`, beside a *stage* also called `fuzzy` that did
        /// something else entirely — that one matched the text against the rule
        /// table and rewrote it, and never saw a vocabulary rendering at all.
        /// One word, two mechanisms, and the stage is gone now.
        var nearMisses: Bool?
        /// Written `by_sound:`. Whether words that *sound* like a term are
        /// offered as well as words spelled like one — see
        /// `VocabularyPass.phonemeParts`.
        ///
        /// Its own switch rather than part of `near_misses:`. The two reach
        /// different words (`pressed` by sound, `Praise's` by spelling), they
        /// have separate floors, and this one needs espeak-ng on the machine
        /// while the other needs nothing. Turning one off to measure the other
        /// is the first thing anybody will want.
        var bySound: Bool?
        /// Written `gate:`. Whether the two word lists and the slot's part of
        /// speech may settle a proposal — see `VocabularyPass.settle`.
        ///
        /// `gate: false` leaves every proposal to the sentence gate and to
        /// whatever arrived, which is what the gate was measured against and
        /// the only way to measure it again.
        var gate: Bool?
        /// Written `slot_gate:`. Whether anything reads the mmBERT slot — the
        /// part of speech the spot wants, in `SlotGate`, and the ten words it
        /// expects there, in `SlotReference`.
        ///
        /// One switch for both because they are one model, and the promise the
        /// switch makes is that `false` downloads nothing. Each half takes the
        /// path it already has on a machine the 283 MB is not on: the lexical
        /// gate settles what the word lists settle and asks nothing more, and
        /// the sentence gate is left to the portrait alone.
        var slotGate: Bool?
        /// Written `portrait:`. Whether a term's own sentences and its
        /// counter-examples may settle a proposal — see `TermPortrait`.
        ///
        /// `false` takes the path a term with too few uses already has: the
        /// portrait says nothing, and the slot's refusal is all that can speak.
        var portrait: Bool?
        /// Written `lowercase_refused:`. Whether a glued span the sentence
        /// refuses is written back in lowercase instead of as heard.
        ///
        /// `false` puts the span back exactly as the decoder wrote it, which
        /// is what every other refusal in this stage does.
        var lowercaseRefused: Bool?
        /// Written `slot_floor:`. How far the heard word must win by before
        /// `SlotReference` refuses the rewrite. A language it does not name
        /// keeps the built-in value for that language — see
        /// `Transcription.slotFloor(for:on:)`.
        var slotFloor: SlotFloor?
        /// How many places one sentence may offer — see `VocabularyPass.Caps`.
        var caps: VocabularyPass.Caps?
        /// Written `term_judge:`. On until written false: the term adapter
        /// decides the places the word lists leave open — see `TermJudge`.
        var termJudge: Bool?
        /// Written `term_judge_write:` and `term_judge_leave:`. Read the pair
        /// through `judgeCutoffs`.
        var judgeWrite: Double?
        var judgeLeave: Double?
        /// Written `term_judge_wordlist_write:` and `term_judge_wordlist_leave:`,
        /// the pair for a place the word lists would write. Read it through
        /// `wordListCutoffs`.
        var judgeWordListWrite: Double?
        var judgeWordListLeave: Double?
        /// Written `term_judge_prompt:`. Read it through `prompt`.
        var judgePrompt: TermJudge.Format?
        /// Written `term_judge_rivals:`. Off until written true, and read only
        /// with `v2`: a heard word that is one listed term opens a place when
        /// it sounds like another — see `VocabularyPass.rivalSlots`.
        var judgeRivals: Bool?
        /// Written `refuse_small_words:`. Off until written true: a sound
        /// place whose heard word syrinx tags as a function word is refused —
        /// see `VocabularyPass.SmallWords`.
        var refuseSmallWords: Bool?
        /// Written `term_judge_adapter:`, a local adapter folder in place of
        /// the download, `~` expanded.
        var judgeAdapter: String?

        var prompt: TermJudge.Format { judgePrompt ?? .v2 }

        /// The judge is on and has an adapter for its prompt: a local folder,
        /// or the download when it was trained on that prompt. Nothing else is
        /// fetched or loaded for it.
        var judgeHasAdapter: Bool {
            isOn(\.termJudge) && (judgeAdapter != nil || prompt == SentenceReadings.judgeFormat)
        }

        /// The written cut-offs, and the step's prompt defaults for the rest.
        private var effectiveCutoffs: (write: Double, leave: Double) {
            let base = TermJudge.Cutoffs.defaults(for: prompt)
            return (judgeWrite ?? base.write, judgeLeave ?? base.leave)
        }

        /// What is written for a place the word lists would write, the unwritten
        /// one from the usual pair. Nil when neither is written.
        private var effectiveWordListCutoffs: (write: Double, leave: Double)? {
            guard judgeWordListWrite != nil || judgeWordListLeave != nil else { return nil }
            let base = judgeCutoffs
            return (judgeWordListWrite ?? base.write, judgeWordListLeave ?? base.leave)
        }

        /// What `Pipeline.validate()` says when a pair crosses, nil when neither does.
        var crossedCutoffs: String? {
            var crossed: [String] = []
            let (write, leave) = effectiveCutoffs
            if leave > write {
                crossed.append("term_judge_leave \(leave) is above term_judge_write \(write)"
                    + " (prompt \(prompt.rawValue)). The leave cut-off must be at or"
                    + " below the write one. Until it is, the judge uses the prompt's defaults")
            }
            if let band = effectiveWordListCutoffs, band.leave > band.write {
                crossed.append("term_judge_wordlist_leave \(band.leave) is above"
                    + " term_judge_wordlist_write \(band.write). The leave cut-off must be at or below"
                    + " the write one. Until it is, the word lists write without asking the judge")
            }
            return crossed.isEmpty ? nil : crossed.joined(separator: ". ")
        }

        /// The pair the judge uses. A crossed pair is refused and not used:
        /// a config with problems still loads, so this cannot crash on it.
        var judgeCutoffs: TermJudge.Cutoffs {
            let (write, leave) = effectiveCutoffs
            guard leave <= write else { return .defaults(for: prompt) }
            return TermJudge.Cutoffs(write: write, leave: leave)
        }

        /// The pair for a place the word lists would write. Nil, the default, writes
        /// it without asking, and so does a crossed pair.
        var wordListCutoffs: TermJudge.Cutoffs? {
            guard let band = effectiveWordListCutoffs, band.leave <= band.write else { return nil }
            return TermJudge.Cutoffs(write: band.write, leave: band.leave)
        }

        /// What `slot_floor:` said, in either spelling.
        ///
        ///     slot_floor: 0.20                 every language
        ///     slot_floor: {en: 0.20, fr: 0.30} one at a time
        ///
        /// A language the map does not name keeps its built-in floor.
        struct SlotFloor: Equatable, Codable {
            var everyLanguage: Double?
            var byLanguage: [String: Double] = [:]

            func value(for language: String) -> Double? {
                byLanguage[language] ?? everyLanguage
            }
        }

        /// Every switch is on until it is written false.
        func isOn(_ option: KeyPath<VocabularyOptions, Bool?>) -> Bool {
            self[keyPath: option] ?? true
        }

        /// These options, with `base` filling each one not written here.
        func over(_ base: VocabularyOptions) -> VocabularyOptions {
            VocabularyOptions(
                nearMisses: nearMisses ?? base.nearMisses,
                bySound: bySound ?? base.bySound,
                gate: gate ?? base.gate,
                slotGate: slotGate ?? base.slotGate,
                portrait: portrait ?? base.portrait,
                lowercaseRefused: lowercaseRefused ?? base.lowercaseRefused,
                slotFloor: slotFloor ?? base.slotFloor,
                caps: caps ?? base.caps,
                termJudge: termJudge ?? base.termJudge,
                judgeWrite: judgeWrite ?? base.judgeWrite,
                judgeLeave: judgeLeave ?? base.judgeLeave,
                judgeWordListWrite: judgeWordListWrite ?? base.judgeWordListWrite,
                judgeWordListLeave: judgeWordListLeave ?? base.judgeWordListLeave,
                judgePrompt: judgePrompt ?? base.judgePrompt,
                judgeRivals: judgeRivals ?? base.judgeRivals,
                refuseSmallWords: refuseSmallWords ?? base.refuseSmallWords,
                judgeAdapter: judgeAdapter ?? base.judgeAdapter
            )
        }
    }

    /// A stage plus when it runs. The condition is the whole reason a pipeline
    /// beats a list: a stage that costs a second is affordable exactly when it
    /// can be skipped on the transcripts that do not need it.
    struct Step: Equatable, Codable {
        let stage: Stage
        /// Which entry of `transforms:`, for a `transform` stage. Meaningless
        /// on any other, and required on that one — a transform stage with
        /// nothing to run is a config error rather than a stage that quietly
        /// does nothing.
        var transform: String?
        /// The prompt file a `vocabulary` stage used to ask with.
        ///
        /// Read only so `validate` can refuse it by name. There is no prompt
        /// and no model in that stage, and nothing else looks at this.
        var prompt: String?
        /// Read on a `vocabulary` step only.
        var vocabulary = VocabularyOptions()
        /// Run only when this matches the text as it stands *at this point* —
        /// after the stages before it, not on the original. That ordering is
        /// what lets a cheap deterministic stage make an expensive one
        /// unnecessary rather than merely earlier.
        var when: String?
        /// Skip when this matches. Both may be set; `unless` wins, because a
        /// reason not to run is a stronger statement than a reason to.
        var unless: String?
        /// Run only in apps this matches — see `App`.
        ///
        /// There is no `not_app`, deliberately: the pattern is a regular
        /// expression like every other one here, so exclusion is a negative
        /// lookahead, `/^(?!.*term)/`. That keeps one key instead of two, at
        /// the cost of an anchor people forget — which `validate` refuses
        /// rather than leaving to run everywhere in silence.
        var app: String?

        /// Whether a condition is a pattern rather than an expression.
        ///
        /// Between slashes it is a regular expression — the form every condition
        /// in this app has ever been written in. Anything else is now read as an
        /// expression over the pipeline's variables, which is the only way
        /// `code_identifiers.count == 0` could be spelled at all.
        ///
        /// That does take a form away. A bare word used to mean "this word
        /// appears, on word boundaries", and now parses as a variable nobody
        /// defined. It was documented and never used — not in the default
        /// config, not in an example, not in a fixture — and the alternative was
        /// two condition languages in one key forever. `validate` refuses the
        /// old form by name and says what to write instead, so a config that
        /// used it fails at `--check-config` rather than at the moment a stage
        /// quietly stops running.
        static func isPattern(_ condition: String) -> Bool {
            let trimmed = condition.trimmingCharacters(in: .whitespaces)
            return trimmed.count >= 2 && trimmed.hasPrefix("/") && trimmed.hasSuffix("/")
        }

        /// The regular expression inside the slashes. A condition that is not a
        /// pattern has none, and asking is a programming error rather than a
        /// config one — `isPattern` decides first, everywhere.
        static func pattern(for condition: String) -> String {
            let trimmed = condition.trimmingCharacters(in: .whitespaces)
            guard isPattern(trimmed) else { return trimmed }
            return String(trimmed.dropFirst().dropLast())
        }

        func matches(_ text: String, _ condition: String) -> Bool {
            guard let expression = Step.expression(for: condition) else { return false }
            return expression.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)
            ) != nil
        }

        /// Whether a condition holds, whichever of the two forms it is in.
        ///
        /// `subject` is what a *pattern* is matched against — the text for
        /// `when:` and `unless:`, the app for `app:`. An expression ignores it
        /// and reads the scope, where the same things are available by name.
        ///
        /// Throws only for an expression, and only for the mistakes that have no
        /// sensible false: a name nothing defines, a comparison between a string
        /// and a number. Returning false for those is the silent failure this
        /// design exists to remove — a stage that never runs looks exactly like
        /// a stage that is broken, and only one of them is answerable by editing
        /// a line.
        func holds(_ condition: String, subject: String, scope: Scope) throws -> Bool {
            guard !Step.isPattern(condition) else { return matches(subject, condition) }
            return try Condition.evaluate(condition, in: scope)
        }

        /// Compiled once per pattern. A pipeline runs on every transcript, and
        /// rebuilding the same expression each time is work nobody asked for.
        /// Locked, like `Replacements.wordCache` and for the same reason:
        /// `Pipeline.run` is nonisolated and suspends inside a prompt stage for
        /// seconds, so actor reentrancy lets a second transcript's pipeline
        /// reach this while the first is still waiting. A Swift Dictionary
        /// mutated from two threads corrupts or crashes, and the transcript in
        /// flight goes with it.
        private static var cache: [String: NSRegularExpression] = [:]
        private static let cacheLock = NSLock()

        static func expression(for condition: String) -> NSRegularExpression? {
            cacheLock.lock()
            if let cached = cache[condition] { cacheLock.unlock(); return cached }
            cacheLock.unlock()

            guard let built = try? NSRegularExpression(
                pattern: pattern(for: condition), options: [.caseInsensitive]
            ) else { return nil }

            cacheLock.lock()
            cache[condition] = built
            cacheLock.unlock()
            return built
        }

    }

    let steps: [Step]

    var stages: [Stage] { steps.map(\.stage) }

    /// What actually runs: `vocabulary`, then the list, then
    /// `context_spelling`.
    ///
    /// `vocabulary` is handed spans measured before any of this started, so it
    /// is wrong anywhere but the front. It is not a line in `pipeline:` — it
    /// has a settings block, and `enabled: false` is the only way off.
    ///
    /// A `pipeline:` that still names it is honoured as an on switch and
    /// nothing else: the step is dropped here and rebuilt at the head from the
    /// block, so an old config keeps working and cannot reintroduce the order
    /// bug it used to be warned about. `Transcription.retiredStages` is the
    /// notice that says so.
    ///
    /// Only the first such line's options come across, and each one it writes
    /// wins over the block: a config that writes `slot_floor:` on the line has
    /// said the number exactly once, and moving the key should not silently
    /// drop it. The position does not come across, which is the whole point.
    static func resolved(config: Config) -> Pipeline {
        let carried = config.transcription.pipeline?.steps ?? []
        func line(_ stage: Stage) -> Step? { carried.first { $0.stage == stage } }
        let blocks = config.transcription
        var steps: [Step] = []
        if blocks.vocabulary.enabled {
            let written = line(.vocabulary)?.vocabulary ?? VocabularyOptions()
            steps.append(Step(
                stage: .vocabulary, vocabulary: written.over(blocks.vocabulary.options)))
        }
        steps += carried.filter {
            $0.stage != .vocabulary && $0.stage != .contextSpelling
        }
        if blocks.contextSpelling.enabled {
            steps.append(Step(stage: .contextSpelling))
        }
        return Pipeline(steps: steps)
    }

    /// The language this text was judged to be in.
    ///
    /// Skipped entirely when there is nothing to choose between, which is the
    /// common case and saves the recogniser a call.
    static func language(of text: String, config: Config) -> String {
        let languages = config.transcription.languages
        guard languages.count > 1 else { return languages.first ?? "en" }
        return DictationLanguage.detect(
            text, allowed: languages, fallback: languages.first ?? "en"
        )
    }

    /// The stage a config line names, or nil if it names nothing.
    ///
    /// "prompt" still resolves, because `- prompt: grammar` is what every
    /// pipeline written before `transforms:` says and there is no reading of it
    /// that has become ambiguous — a prompt is a transform with a prompt body.
    static func stage(named name: String) -> Stage? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        if key == "prompt" { return .transform }
        return Stage(rawValue: key)
    }

    static var stageNames: [String] { Stage.allCases.map(\.rawValue) }

    /// Crossed term judge cut-offs, on steps whose options are final: the
    /// resolved pipeline, or a fixture's. A line is not checked alone, because
    /// the block it merges over can supply the other cut-off or the prompt.
    func crossedCutoffs() -> [String] {
        steps.compactMap { $0.stage == .vocabulary ? $0.vocabulary.crossedCutoffs : nil }
    }

    /// Complaints about a pipeline that would run but not do what it looks
    /// like it does. Returned rather than thrown: one bad line should be
    /// reported, not cost you the other stages.
    func validate() -> [String] {
        var problems: [String] = []
        for step in steps where step.stage == .transform && (step.transform ?? "").isEmpty {
            problems.append("a prompt stage names no prompt — write `- prompt: <name>`")
        }
        for step in steps where step.stage == .vocabulary {
            // The prompt is compiled in. A config still naming a file is
            // refused rather than warned about: a warning leaves a filename in
            // a config doing nothing, and the person who edits that file and
            // sees the pass behave exactly as before has no way to find out
            // why. Refusing says it once, at load, where they typed it.
            if let named = step.prompt, !named.isEmpty {
                problems.append("`- vocabulary: \(named)` names a prompt file."
                    + " The prompt is part of the app now — a wording is right or wrong"
                    + " against a measurement, not a matter of taste. Delete the line:"
                    + " the pass is `transcription.vocabulary:` and runs either way")
            }
            problems += step.vocabulary.caps?.problems ?? []
        }
        // Which namespaces a condition on this step is allowed to read: the
        // seeds, plus every stage *above* it. Built as the list is walked, which
        // is what makes the ordering check possible at all — a condition reading
        // a stage declared below it has no value to read, and at run time that
        // is indistinguishable from the stage having reported nothing.
        var available = Scope.reserved
        for step in steps {
            if step.stage == .transform, let name = step.transform,
               Scope.reserved.contains(name) {
                problems.append(
                    "a transform called \"\(name)\" would file its variables where"
                        + " \(name) already is — rename it"
                )
            }
            for (label, condition) in [
                ("when", step.when), ("unless", step.unless), ("app", step.app)
            ] {
                guard let condition else { continue }
                guard Step.isPattern(condition) else {
                    problems += expressionProblems(
                        condition, label: label, step: step, available: available
                    )
                    continue
                }
                if Step.expression(for: condition) == nil {
                    // Otherwise the stage simply never runs, which looks
                    // exactly like the stage being broken.
                    problems.append("\(step.stage.name): \(label) \"\(condition)\" is not a valid pattern")
                    continue
                }
                // A negative lookahead is how exclusion is written here, and
                // unanchored it is a lie: patterns are matched with
                // `firstMatch`, so `/(?!.*term)/` succeeds one character into
                // "Terminal" and the stage runs everywhere it was meant to be
                // kept out of. Nothing about that failure is visible — the
                // stage does not error, it just runs — so it is refused here.
                //
                // An expression does not need this and does not get it: `!` is
                // a real negation, so exclusion is `!app.matches("term")` and
                // the anchor nobody remembers stops existing.
                if Step.pattern(for: condition).hasPrefix("(?!") {
                    problems.append(
                        "\(step.stage.name): \(label) \"\(condition)\" is an unanchored negative"
                            + " lookahead — it matches almost anything. Anchor it: /^(?!.*…)/"
                    )
                }
            }
            available.insert(Pipeline.namespace(of: step))
        }
        return problems
    }

    /// What is wrong with an expression, before a transcript ever reaches it.
    ///
    /// Two kinds of thing, and the second is the one worth having. A parse error
    /// would surface on the first dictation anyway; **reading a stage that runs
    /// later** would not, because at run time "the stage below has not published
    /// anything yet" and "the stage published nothing" are the same absence.
    /// Only the pipeline as a whole knows the order, so only here can the
    /// difference be seen.
    private func expressionProblems(
        _ condition: String, label: String, step: Step, available: Set<String>
    ) -> [String] {
        let named = step.transform.map { "\(step.stage.name) \($0)" } ?? step.stage.name
        do {
            _ = try Condition.parse(condition)
        } catch {
            let message = (error as? Condition.Failure)?.message ?? error.localizedDescription
            return ["\(named): \(label) \"\(condition)\" — \(message)"]
        }

        var problems: [String] = []
        for path in Condition.roots(of: condition).sorted() {
            // A bare name is either a seed or the old word-boundary form. The
            // second is why this branch says what to write instead: `when: genre`
            // meant something for as long as this app has had conditions, and a
            // config carrying one should be told, not silently re-read.
            guard path.contains(".") else {
                if !Scope.reserved.contains(path) {
                    problems.append(
                        "\(named): \(label) \"\(condition)\" reads \"\(path)\", which is not a"
                            + " variable. If you meant the word \"\(path)\" in the text, write it"
                            + " as a pattern: /\(path)/"
                    )
                }
                continue
            }
            let namespace = String(path.prefix(while: { $0 != "." }))
            guard available.contains(namespace) else {
                let later = steps.contains { Pipeline.namespace(of: $0) == namespace }
                problems.append(
                    "\(named): \(label) \"\(condition)\" reads \"\(path)\", but "
                        + (later
                            ? "\"\(namespace)\" runs *after* this stage — a condition can only"
                                + " read a stage above it"
                            : "nothing in this pipeline is called \"\(namespace)\"")
                )
                continue
            }
            // `text.matches(…)` and friends: `text` is a seed and a namespace
            // prefix is not, so a path under a stage is only ever a variable.
            // `asr`, `vad` and `vocabulary` are seeded as groups by the
            // transcriber; the rest of the reserved names are bare strings, so
            // a dotted path under one of those is a mistake.
            if Scope.reserved.contains(namespace),
               !["asr", "vad", "vocabulary"].contains(namespace) {
                problems.append(
                    "\(named): \(label) \"\(condition)\" reads \"\(path)\", but \"\(namespace)\""
                        + " is text rather than a group of variables"
                )
            }
        }
        return problems
    }

    /// Why a stage did not run, in both registers.
    ///
    /// `described` names the actual pattern, which is what you need to fix a
    /// condition. `code` is the category, which is what you need to count —
    /// and the prose cannot be counted, because every branch below phrases it
    /// differently and two of them interpolate a regex.
    struct Skip {
        let code: String
        let described: String
    }

    /// Why a step would not run, or nil if it would.
    static func skipReason(
        for step: Step, text: String, config: Config, allowPrompts: Bool, app: App? = nil,
        scope: Scope = Scope()
    ) -> Skip? {
        if step.stage == .vocabulary || step.stage == .transform {
            // `allowPrompts` keeps `--replace` off the network. The vocabulary
            // pass answers to it whole. A transform answers only when its body
            // is a prompt: a `replace:` table is not a network call. A name that
            // resolves to nothing counts as a prompt, so an unresolved name never
            // becomes a way onto the network.
            let needsPrompts = step.stage == .vocabulary
                || (step.transform.flatMap { config.transform(named: $0) }?.isPrompt ?? true)
            if !allowPrompts, needsPrompts {
                return Skip(code: "prompts_off", described: "prompts are off on this path")
            }
            // Either position. A phrase at the front means the whole utterance
            // is an instruction; one in the middle means the instruction is
            // about the words before it. Both are read after this runs, and a
            // stage that rewrote the sentence first could eat the phrase and
            // leave a command to be typed into the document.
            let phrases = config.transcription.activationPhrases
            if VoiceCommand.commandAfterWakePhrase(text, phrases: phrases) != nil {
                return Skip(code: "spoken_command", described: "this is a spoken command")
            }
            if VoiceCommand.inlineInstruction(text, phrases: phrases) != nil {
                return Skip(code: "inline_instruction", described: "this carries an instruction of its own")
            }
        }
        if let wanted = step.app {
            // Fails closed. Without Accessibility, or on a path that never had
            // a window to read, there is no app — and "run it anyway" would run
            // a terminal-only stage in your editor, which is the one outcome
            // asking for `app:` was meant to prevent.
            guard let app else {
                return Skip(
                    code: "app_unknown",
                    described: "app \(wanted) cannot be checked — nothing was in front"
                )
            }
            do {
                if try !step.holds(wanted, subject: app.searchable, scope: scope) {
                    return Skip(
                        code: "app_mismatch",
                        described: "app \(wanted) did not match \(app.described)"
                    )
                }
            } catch {
                return broken("app", wanted, error, scope)
            }
        }
        do {
            if let unless = step.unless,
               try step.holds(unless, subject: text, scope: scope) {
                return Skip(
                    code: "unless_matched",
                    described: "unless \(unless) matched\(evidence(unless, scope))"
                )
            }
        } catch {
            return broken("unless", step.unless ?? "", error, scope)
        }
        do {
            if let when = step.when,
               try !step.holds(when, subject: text, scope: scope) {
                return Skip(
                    code: "when_unmatched",
                    described: "when \(when) did not match\(evidence(when, scope))"
                )
            }
        } catch {
            return broken("when", step.when ?? "", error, scope)
        }
        return nil
    }

    /// A condition that could not be answered at all.
    ///
    /// Skipping is the safe direction and the only one available: the question
    /// "should this stage run" has no answer, and running a stage on a condition
    /// nobody could evaluate is how a terminal-only rewrite ends up in an email.
    /// The transcript passes through untouched, which is what every other
    /// failure in this file does too.
    private static func broken(
        _ label: String, _ condition: String, _ error: Error, _ scope: Scope
    ) -> Skip {
        Skip(
            code: "condition_error",
            described: "\(label) \(condition) could not be answered — "
                + ((error as? Condition.Failure)?.message ?? error.localizedDescription)
        )
    }

    /// The values that decided an expression, appended to the reason it gives.
    ///
    /// Naming the condition was enough while a condition was a regex and the
    /// text was right there on the line above. An expression is not: "when
    /// code_identifiers.count == 0 did not match" leaves the one question you
    /// actually have unanswered, and the answer is already in the scope.
    private static func evidence(_ condition: String, _ scope: Scope) -> String {
        guard !Step.isPattern(condition) else { return "" }
        let read = Condition.roots(of: condition)
            .sorted()
            .compactMap { path in scope[path].map { "\(path) = \($0.described)" } }
        return read.isEmpty ? "" : " (\(read.joined(separator: ", ")))"
    }

    /// - Parameter progress: Called with a stage's `display:` as that stage
    ///   starts, for whatever is showing the wait. Only stages that wrote one
    ///   report, so the caller's own message stands through the rest: the
    ///   tables finish in microseconds, and a label that changed six times on
    ///   the way to a transcript would say less than one that never moved.
    func run(
        _ text: String, config: Config, allowPrompts: Bool = true, app: App? = nil,
        seed: Scope = Scope(),
        progress: (@Sendable (String) -> Void)? = nil
    ) async -> String {
        await runCollectingScope(
            text, config: config, allowPrompts: allowPrompts, app: app,
            seed: seed, progress: progress
        ).text
    }

    /// The same run, handing back the variables as well as the sentence.
    ///
    /// Separate from `run` because almost nothing wants the scope — the app
    /// wants a string to type — and a caller that only needs the text should not
    /// have to say `.text` to get it. `--pipeline` and the case sets want both,
    /// and they are the reason the scope is reachable at all: a variable nothing
    /// can print is a variable nobody can debug.
    func runCollectingScope(
        _ text: String, config: Config, allowPrompts: Bool = true, app: App? = nil,
        seed: Scope = Scope(),
        progress: (@Sendable (String) -> Void)? = nil
    ) async -> (text: String, scope: Scope) {
        var output = text
        var scope = seed
        // Seeded here rather than by the caller so that every path through the
        // app agrees about what a condition can read. `--pipeline` and a live
        // dictation differ only in what they know, never in what they call it.
        scope.set("text", .string(output))
        if let app {
            scope.set("app", .string(app.name))
            scope.set("bundle_id", .string(app.bundleID))
        }
        // Only when the caller did not already resolve it. `Replacements.apply`
        // detects the language to choose the pipeline and seeds it on the way
        // in, so the live path costs nothing here; a caller that reaches this
        // type directly — `--eval` does — would otherwise leave `language`
        // absent from a condition and from a script's context. Absent is better
        // than wrong, and present-and-right is better than either.
        if scope["language"] == nil {
            scope.set("language", .string(Pipeline.language(of: output, config: config)))
        }
        // Same reason, for the acoustic pass. It runs inside transcription and
        // seeds these itself; every other way in — `--replace`, `--pipeline`,
        // a case set — has no audio and so seeds nothing, and a condition
        // reading `vocabulary.count` then fails the *whole* expression rather
        // than resolving to zero. `a || b` is not a rescue when `a` throws.
        if scope["vocabulary.count"] == nil {
            scope.set("vocabulary.count", .int(0))
            scope.set("vocabulary.changes", .string(""))
        }
        // The named lists, so a transform that is a program reads the same
        // words a `replace:` pattern writes as `{{determiners}}`. Under one
        // namespace, so a script asks `ctx["vars"]["lists"]["determiners"]`.
        for (name, value) in config.listVariables {
            scope.set("lists.\(name)", value)
        }

        let parses = ParseCache()
        for step in steps {
            let named = step.transform.map { "\(step.stage.name) \($0)" } ?? step.stage.name
            let namespace = Pipeline.namespace(of: step)

            if let reason = Pipeline.skipReason(
                for: step, text: output, config: config,
                allowPrompts: allowPrompts, app: app, scope: scope
            ) {
                // Said out loud: a stage that silently does not run is
                // indistinguishable from one that ran and found nothing, and
                // only one of those is answerable by editing a condition.
                Log.write("pipeline: skipped \(named) — \(reason.described)")
                Trace.current?.recordSkip(named, code: reason.code, reason: reason.described)
                // `ran` and nothing else. A stage that did not run has no `ok`
                // and no `changed` to report, and inventing them would let
                // `grammar.ok` read true for a stage that never happened. The
                // way to ask is `grammar.ran && grammar.ok`, which is what `&&`
                // short-circuits for.
                scope.merge(["ran": .bool(false)], under: namespace)
                continue
            }
            // After the skip check, not before: a stage that is about to
            // decline should not put its name on screen first.
            if let label = step.transform
                .flatMap({ config.transform(named: $0) })?.displayLabel {
                progress?(label)
            }
            // Timed here rather than inside each kind of stage, so the number
            // covers the same span for a table, a script and a model call —
            // the three costs `AGENTS.md` asks you to choose between, finally
            // measured on your own sentences instead of quoted from a README.
            let before = output
            let started = CFAbsoluteTimeGetCurrent()
            // `nests`, so the sub-steps a stage opens are filed under it.
            let span = Trace.current?.open(named, kind: .stage, nests: true)
            let result = await apply(
                step, to: output, config: config, app: app, scope: scope, parses: parses
            )
            let seconds = CFAbsoluteTimeGetCurrent() - started
            span?.close(Trace.changeSummary(from: before, to: result.text))
            output = result.text

            // Derived, never claimed. `changed` is the comparison this loop just
            // made, and a stage cannot get it wrong by forgetting to report it
            // or by reporting it about the wrong string. Written *before* the
            // stage's own contribution so that a stage which insists on
            // publishing `ms` is allowed to — nothing here is worth overruling a
            // script that knows better about itself.
            scope.merge([
                "ran": .bool(true),
                "ok": .bool(result.vars["ok"] != .bool(false)),
                "changed": .bool(output != before),
                "ms": .double((seconds * 1000).rounded()),
            ], under: namespace)
            scope.merge(result.vars, under: namespace)

            // The one bare name that moves. A condition reads the text as it
            // stands at that point in the pipeline — that has always been true
            // of a `when:` pattern, and an expression asking `text.matches(…)`
            // has to mean the same thing.
            scope.set("text", .string(output))

            Trace.current?.recordStage(
                named, before: before, after: output, seconds: seconds,
                vars: scope.namespace(namespace)
            )
        }
        return (output, scope)
    }

    /// Which name a stage's facts are filed under.
    ///
    /// The transform's name for a `transform` stage, the stage's own name for
    /// everything else — so a condition says `code_identifiers.count` rather
    /// than `transform.count`, and two transforms in one pipeline do not share
    /// a namespace. Two steps naming the *same* transform do share one, and the
    /// later run wins; that is the reading a list executed top to bottom
    /// invites, and refusing it would rule out running `replacements` both
    /// before and after a rewrite.
    static func namespace(of step: Step) -> String {
        step.transform ?? step.stage.name
    }

    private func apply(
        _ step: Step, to text: String, config: Config, app: App?, scope: Scope, parses: ParseCache
    ) async -> StageResult {
        switch step.stage {
        case .context:
            return await readContext(on: text, scope: scope)
        case .input:
            return readInputBox(on: text, scope: scope)
        case .vocabulary:
            return await settleVocabulary(step, on: text, config: config, scope: scope, parses: parses)
        case .contextSpelling:
            return await ContextSpelling.apply(to: text, scope: scope)
        case .transform:
            return await runTransform(step, on: text, config: config, scope: scope, parses: parses)
        }
    }

    /// The screen behind the field, as variables. Never as text.
    ///
    /// This is the one stage that returns its input untouched by construction
    /// rather than by outcome, so `context.changed` is false on every run and
    /// means it. A stage that could put the screen into the transcript would be
    /// a stage that could paste somebody's terminal into their chat message.
    ///
    /// The screen is not read here. It was read when the hotkey went down, and
    /// this hands on what `Context.capturePress` stored. A read still running
    /// is waited for, up to its deadline.
    ///
    /// That is the whole point of the stage's shape. By the time this runs there
    /// has been a transcription and possibly a model call, and focus may be in
    /// another pane — so a read here answers "what is on screen now" when the
    /// question is "what were you looking at when you decided to say this".
    /// Those are the same screen most of the time and the wrong one exactly when
    /// it matters.
    ///
    /// It also means this stage does no accessibility work at all, which is why
    /// there is no thread argument to have. An earlier version read here and hopped
    /// to the main actor to do it; that deadlocked, because `--pipeline` drives
    /// this with a semaphore the main thread is sitting in.
    ///
    /// Declining is normal and is not an error: no permission, the wrong app in
    /// front, a surface that is not a terminal, or no press at all — which is
    /// every run under `--pipeline`, and every entry point that is not the
    /// hotkey. Each publishes `ok: false` and the reason, because "read nothing"
    /// and "was not allowed to look" are different answers and a condition
    /// should be able to tell them apart.
    private func readContext(on text: String, scope: Scope) async -> StageResult {
        var run: Int?
        if case .int(let pressed)? = scope["press.run"] { run = pressed }
        let (press, late) = await Context.settledPress(run: run)
        switch late ? .failure(.late) : press?.outcome ?? .failure(.noPress) {
        case .failure(let why):
            Log.write("pipeline: context declined — \(why.rawValue)")
            // The same keys a successful read publishes, emptied, plus the
            // reason. Not fewer: a condition is written once and has to hold on
            // the runs where nothing could be read, which are most of them — and
            // `context.text` that is absent throws where `context.text` that is
            // empty is simply true. Empty is also the honest answer. Nothing was
            // on screen as far as this stage is concerned, and `ok` and
            // `declined` are there to say whether that was a screen or a refusal.
            return StageResult(text: text, vars: [
                "ok": .bool(false),
                "declined": .string(why.rawValue),
                "text": .string(""),
                "chars": .int(0),
                "lines": .int(0),
                "truncated": .bool(false),
                // Emptied like the rest: a condition on `context.place` is
                // written once and has to hold on the runs that read nothing.
                "place": .string(""),
                "people": .string(""),
                "code": .string(""),
                "roster": .string(""),
                "source": .string(""),
            ])
        case .success(let capture):
            // The whole capture goes to the log, not a count of it. The point of
            // this stage is to find out what is worth reading off a screen, and
            // that judgement cannot be made from "1840 chars". Worth knowing
            // before turning it on: while it is on, the log holds what was on
            // screen when you dictated.
            Log.write("pipeline: context read \(capture.chars) chars, \(capture.lines) line(s)"
                + (capture.truncated ? " (truncated to the last \(Context.maxChars))" : "")
                + (capture.place.isEmpty ? "" : " in \(capture.place)")
                + (capture.people.isEmpty ? "" : ", \(capture.people.count) name(s)")
                + (capture.roster.isEmpty ? "" : ", \(capture.roster.count) in the sidebar"))
            for row in capture.text.components(separatedBy: "\n") {
                Log.write("    | \(row)")
            }
            return StageResult(text: text, vars: [
                "text": .string(capture.text),
                "chars": .int(capture.chars),
                "lines": .int(capture.lines),
                "truncated": .bool(capture.truncated),
                "place": .string(capture.place),
                // One scalar, joined on `; `, the way `protected` is: a
                // variable holds a value and a list of names is still a value.
                "people": .string(capture.people.joined(separator: "; ")),
                // What was backticked, so a later stage can tell a name
                // somebody typed as code from a word they merely capitalised.
                "code": .string(capture.code.joined(separator: "; ")),
                // Who and what the window offers, which is not the same as who
                // is in this conversation: a sidebar names every channel you
                // are in and everyone you message.
                "roster": .string(capture.roster.joined(separator: "; ")),
                // Which reader read it: "terminal", "slack" or "generic".
                "source": .string(capture.source),
            ])
        }
    }

    /// The field's own contents and the caret, as variables. Never as text.
    ///
    /// Like `context` this returns its input untouched, and for the same
    /// reason: a stage that could put the field into the transcript could paste
    /// what you already typed back on top of itself.
    ///
    /// The box is not read here. It was read when the hotkey went down — see
    /// `InputBox.capturePress` — because by then focus may have moved.
    ///
    /// The capture is fetched by press run, seeded as `press.run`. Dictations
    /// overlap, and "the box you were typing in" is a question about one press.
    /// No run in scope means no press at all, which is every entry point that
    /// is not the hotkey — `--pipeline` above all.
    ///
    /// `before`, `selection`, `after` and `appending` are absent rather than
    /// empty where the surface publishes no caret, which is every terminal.
    /// Absent throws in a condition and that is the point: `when: input.appending`
    /// should fail loudly on a surface that cannot answer it, not read as "no".
    private func readInputBox(on text: String, scope: Scope) -> StageResult {
        let capture: Result<InputBox.Capture, InputBox.Declined> = {
            guard case .int(let run)? = scope["press.run"],
                  let press = InputBox.capture(for: run) else { return .failure(.noPress) }
            return press.outcome
        }()
        switch capture {
        case .failure(let why):
            Log.write("pipeline: input declined — \(why.rawValue)")
            // The same keys a successful read publishes, emptied, plus the
            // reason. A condition is written once and has to hold on the runs
            // where nothing could be read.
            return StageResult(text: text, vars: [
                "ok": .bool(false),
                "declined": .string(why.rawValue),
                "text": .string(""),
                "chars": .int(0),
                "total": .int(0),
                "truncated": .bool(false),
            ])
        case .success(let capture):
            let placement = capture.before == nil ? "caret unknown"
                : (capture.appending == true ? "appending" : "inserting")
            Log.write("pipeline: input read \(capture.chars) of \(capture.total) chars, "
                + placement + (capture.truncated ? ", truncated" : ""))
            // Directly above whatever `join` then logs, because the two lines
            // only answer the question together: which rule fired, and what it
            // read to pick that one.
            if let neighbourhood = capture.neighbourhood {
                Log.write("    caret: \(neighbourhood)")
            }
            var vars: [String: Scope.Value] = [
                "chars": .int(capture.chars),
                "total": .int(capture.total),
                "truncated": .bool(capture.truncated),
            ]
            if let before = capture.before { vars["before"] = .string(before) }
            if let selection = capture.selection { vars["selection"] = .string(selection) }
            if let after = capture.after { vars["after"] = .string(after) }
            if let whole = capture.text { vars["text"] = .string(whole) }
            if let appending = capture.appending { vars["appending"] = .bool(appending) }
            return StageResult(text: text, vars: vars)
        }
    }

    /// `priced.. The` -> `priced. The`.
    ///
    /// The decoder writes two full stops now and then, and the second one
    /// hides the boundary: `SentenceJoin.boundaries` refuses a mark inside a
    /// run of marks, and refuses a mark that has no letter in front of it, so
    /// neither stop is a boundary and the cut sentence is never read.
    ///
    /// Exactly two, and full stops only. Three or more is an ellipsis — 23
    /// clips of the archive, mostly French — and only the full stop was ever
    /// seen doubled: 7 clips against 0 for `??`, `!!` and `,,` over 24837.
    ///
    /// For each Character of the result, the offset of the one it came from.
    /// A collapsed `..` maps to its first stop.
    static func collapsingDoubledStopMapped(_ text: String) -> (text: String, from: [Int]) {
        var out = ""
        var from: [Int] = []
        var run = 0
        func flush(_ end: Int) {
            let kept = run == 2 ? 1 : run
            out += String(repeating: ".", count: kept)
            from += (0 ..< kept).map { end - run + $0 }
            run = 0
        }
        for (offset, character) in text.enumerated() {
            if character == "." { run += 1; continue }
            flush(offset)
            out.append(character)
            from.append(offset)
        }
        flush(text.count)
        return (out, from)
    }

    /// Every substitution the vocabulary pass made, settled where it stands.
    ///
    /// Fails closed at every step. The transcript that arrives here is what
    /// ships if anything at all goes wrong — no proposals, a word list that is
    /// not loaded, a sentence model that is not on disk. Losing a gate costs a
    /// name; losing the sentence costs the sentence.
    ///
    /// What decides is the two word lists, the slot's part of speech, the term
    /// judge, and the two tests that read the sentence — see
    /// `VocabularyPass.settle`, `TermJudge` and `SentenceGate`. Every place they
    /// leave open keeps what arrived.
    ///
    /// The mechanics are in `VocabularyPass`. This is the wiring: which
    /// substitutions are gathered, which gates run, and which variables come
    /// back.
    private func settleVocabulary(
        _ step: Step, on text: String, config: Config, scope: Scope, parses: ParseCache,
        judge: Bool = true
    ) async -> StageResult {
        // While the judge can answer, a learned spelling opens a place and
        // writes nothing. On 584 labelled places in real dictations, the exact
        // write was 458 right and 83 wrong; the judge, also asked about the
        // word-list places, wrote 264 right and 2 wrong and asked about 69. A
        // case-only spelling and a pattern still write.
        let handed = text
        let rules = config.vocabularyRules
        let proposable = { (rule: Config.Transcription.Rule) in
            !rule.isRegex && rule.source.caseInsensitiveCompare(rule.replacement) != .orderedSame
        }
        // An `expect:` spelling opens a place too, and only while the judge
        // answers: it never writes.
        let spoken = Pipeline.language(of: text, config: config)
        let expected = config.expectedSpellings(in: spoken)
        func proposals(
            in text: String, claimed: [VocabularyPass.Part]
        ) -> (heard: [VocabularyPass.Part], expected: [VocabularyPass.Part]) {
            let heard = VocabularyPass.heardParts(
                in: text, rules: rules.filter(proposable), expand: config.expanded, claimed: claimed)
            return (heard, VocabularyPass.expectedParts(
                in: text, spellings: expected, language: spoken, claimed: claimed + heard,
                terms: config.vocabulary.terms.keys))
        }
        // Asked only when there is something to judge: it waits on the
        // sentence model's actor.
        var answers: Bool?
        if judge, case let probe = proposals(in: text, claimed: []),
           !probe.heard.isEmpty || !probe.expected.isEmpty {
            answers = await judgeAnswers(step)
        }
        let proposing = answers == true
        let exact = Replacements.exact(
            to: text, rules: proposing ? rules.filter { !proposable($0) } : rules, expand: config.expanded
        )
        let text = exact.text

        // What the exact pass did, published whatever the gates decide
        // afterwards. These were `replacements.*` while that was a stage of its
        // own; a later stage reading them cares that a term was written, not
        // which half of this stage wrote it.
        // Raised by the near-miss pass below, which reaches terms an exact
        // rule cannot. `when: vocabulary.count > 0` is what keeps a later stage
        // off a dictation with no name in it, so a term that arrives only by a
        // near miss has to raise this or that stage never runs.
        var nearMisses = 0
        var bySound = 0
        var rivals = 0
        // Where this stage's time goes, split at its two model calls. The
        // stage's own `ms` is one number for all of it, so it cannot tell a
        // pronunciation the model has never been asked for from a term
        // portrait being rebuilt. Those are the two things that put a
        // dictation past a second here.
        var soundSeconds = 0.0
        var ears = VocabularyPass.Ears()
        var gateSeconds = 0.0
        var learned: [VocabularyPass.Part] = []
        var expectedCount = 0
        // The learned-spelling places the judge path wrote, as `was -> term`.
        var learnedWritten: [(was: String, now: String)] = []
        func result(_ text: String, _ vars: [String: Scope.Value]) -> StageResult {
            let changes = [exact.changes].filter { !$0.isEmpty }
                + learnedWritten.map { "\($0.was) -> \($0.now)" }
            let protected = [exact.protected].filter { !$0.isEmpty }
                + learnedWritten.map(\.now).filter { !exact.protected.components(separatedBy: "; ").contains($0) }
            let wrote: [String: Scope.Value] = [
                "count": .int(exact.count + learned.count + nearMisses + bySound + rivals),
                "changes": .string(changes.joined(separator: "; ")),
                "before": .string(handed),
                "protected": .string(NSOrderedSet(array: protected).array
                    .compactMap { $0 as? String }.joined(separator: "; ")),
                "sound_ms": .int(Int((soundSeconds * 1000).rounded())),
                "gate_ms": .int(Int((gateSeconds * 1000).rounded())),
            ]
            return StageResult(text: text, vars: wrote.merging(vars) { _, new in new })
        }

        let caps = step.vocabulary.caps ?? VocabularyPass.Caps.standard
        // Both sources. The acoustic pass proposes with positions; a
        // `replacements` rule publishes none, so its substitutions are found by
        // searching for the term and told apart from the terms the decoder
        // already had by comparing against the text that stage was handed.
        //
        // From `replacements`, which is the only stage that may edit text
        // above `vocabulary`, so the text a rule was measured against is the
        // text this stage was handed.
        var parts = VocabularyPass.ruleParts(exact.changes, in: text, before: handed)
        if proposing {
            let found = proposals(in: text, claimed: parts)
            learned = found.heard + found.expected
            expectedCount = found.expected.count
            parts += learned
        }

        // The near misses an exact rule cannot reach. On by default: an exact
        // rule is the narrowest route to a term, and `Praisy`'s list holding
        // `Praises` while the decoder wrote `Praise's` is a name lost for one
        // apostrophe. `fuzzy: false` on the stage turns it off and leaves
        // matching exact.
        //
        // Nothing is written here. A near miss becomes one more place for the
        // gates to settle, and a place none of them settles keeps the word
        // that was heard — see `VocabularyPass.fuzzyEdits` for what it fires
        // on and what that cost over this speaker's archive.
        if step.vocabulary.isOn(\.nearMisses) {
            let reached = VocabularyPass.fuzzyParts(
                in: text, rules: config.vocabularyRules, claimed: parts
            )
            nearMisses = reached.count
            parts += reached
        }

        // The words no spelling reaches. `geler` is 0.60 from `Gelar` by
        // letters and identical to it by sound, and so are `Ghost E`,
        // `cloth code` and `eye brands`.
        //
        // Both sides are read in the language that was dictated. This used to
        // run on English only, and the reason given was that espeak's `en-us`
        // letter-to-sound over French is noise — which was true of the voice
        // this line passed, not of espeak. It reads French, and what stopped
        // French working was the renderings rather than the ear: see
        // `Config.Vocabulary.Pronunciation.lang`.
        //
        // Nothing is written here either. The floor is 0.85 and it was
        // measured over 20891 dictations — see `phonemeParts` for what fires
        // and what it costs.
        if step.vocabulary.isOn(\.bySound) {
            let spoken = Pipeline.language(of: text, config: config)
            let sounds = config.vocabularySounds(in: spoken)
            let askedAt = Date()
            let sound = Trace.current?.open("sound", kind: .part)
            let (heard, read) = await VocabularyPass.phonemeParts(
                in: text, sounds: sounds, voice: Phonemes.voice(for: spoken),
                language: spoken, floor: config.soundBelow, claimed: parts
            )
            ears = read
            soundSeconds = Date().timeIntervalSince(askedAt)
            sound?.close(sounds.isEmpty
                ? "no terms with a sound"
                : "\(heard.count) of \(sounds.count) over the floor")
            bySound = heard.count
            parts += heard
        }

        // The places where several terms share the word that was heard. Built
        // before the others and not from parts: a group place carries every
        // member as a reading, where a part carries one alternative. A part
        // that lands on the same span is dropped — the group's reading of it
        // is the wider question, and a second slot over the same words would
        // be a question nobody can answer twice.
        let groups = SoundGroup.groups(terms: config.vocabulary.terms, uses: TermUses.load())
        var opened = VocabularyPass.groupSlots(in: text, groups: groups)
        if !opened.isEmpty {
            parts = parts.filter { part in
                !opened.contains { $0.range.overlaps(part.range) }
            }
        }
        let ordinary = VocabularyPass.slots(in: text, from: parts, caps: caps)
        // v1 skips a group place and leaves it to the portraits, so only v2 opens these.
        if step.vocabulary.prompt == .v2, step.vocabulary.judgeRivals == true,
           step.vocabulary.isOn(\.bySound) {
            let spoken = Pipeline.language(of: text, config: config)
            let rival = await VocabularyPass.rivalSlots(
                in: text, sounds: config.vocabularySounds(in: spoken), ears: ears,
                voice: Phonemes.voice(for: spoken), language: spoken, floor: config.soundBelow,
                claimed: parts.map(\.range) + opened.map(\.range), perTerm: caps.perTerm,
                spent: ordinary)
            rivals = rival.count
            opened += rival
        }
        let slots = (opened + ordinary)
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
        // Two numbers on every run. How many places one sentence offers is the
        // measure of how much this stage is being asked to decide, so it has
        // to be readable before a change that widens what fires, not inferred
        // afterwards from the clips that broke.
        //
        // Counts only. **Which words** is behind `PARROTFLOW_JUDGE_DUMP`, the
        // switch that already means "write this dictation's places down for a
        // harness to read". The log is a plain file under `Library/Logs` and
        // it outlives the dictation, so a diagnostic that is on for everybody
        // spells names into it on runs where nothing was even offered.
        var census = "vocabulary: \(slots.count) slot(s) from \(parts.count) proposal(s)"
        if !learned.isEmpty {
            census += " (\(learned.count - expectedCount) learned spelling(s)"
                + (expectedCount > 0 ? ", \(expectedCount) expected" : "") + ", not written)"
        }
        if bySound > 0 { census += " (\(bySound) by sound)" }
        if rivals > 0 { census += " + \(rivals) between listed terms" }
        // Which of the two halves is on, not just that the gate is: a place
        // decided by the portrait alone reads nothing like one both tests saw.
        let reading = [
            step.vocabulary.isOn(\.slotGate) ? "slot" : nil, step.vocabulary.isOn(\.portrait) ? "portrait" : nil,
        ].compactMap { $0 }
        if config.gatesSentence, !reading.isEmpty {
            census += ", sentence gate on (\(reading.joined(separator: " + ")))"
        }
        if !slots.isEmpty, ProcessInfo.processInfo.environment["PARROTFLOW_JUDGE_DUMP"] != nil {
            census += " — " + slots.map {
                "\"\(text[$0.range])\" (\($0.terms.joined(separator: "/")))"
            }.joined(separator: ", ")
        }
        Log.write(census)
        guard !slots.isEmpty else {
            return result(text, ["slots": .int(0)])
        }
        var changes = VocabularyPass.changes(in: text, from: slots)
        guard !changes.isEmpty else {
            return result(text, ["slots": .int(slots.count)])
        }
        let taught = VocabularyPass.teaching(in: text, changes: changes)

        // The free gates. A sound proposal gets both rules; a rule
        // substitution gets the two word lists only, and only in the direction
        // that keeps what the rule already wrote — see `settle`.
        //
        // `taught` wins over the gate, because a spelling lesson is settled by
        // a rule that is 4/4 where the models measured were 0/4.
        let language = Pipeline.language(of: text, config: config)
        let gatedAt = Date()
        let judging: Bool
        if let answers { judging = answers } else { judging = judge ? await judgeAnswers(step) : false }
        let judgesUnseen = judging && step.vocabulary.wordListCutoffs != nil
        let settled: [VocabularyPass.Settled]
        if step.vocabulary.isOn(\.gate) {
            // `slot_gate: false` passes no gate at all, which is the path a
            // machine without the 283 MB model already takes: the word lists
            // settle what they settle and the slot is never asked. Read inside
            // the branch so `gate: false` does not load it either.
            let span = Trace.current?.open("slot_gate", kind: .part)
            // Loaded beside the slot model: one after the other, a fresh process missed the 2 s wait.
            let readsSmall = step.vocabulary.refuseSmallWords == true && changes.contains { $0.standing == .sound }
            async let parsed = readsSmall
                ? parses.field(for: text, language: language, stage: "vocabulary", vectors: false) : nil
            let slot = step.vocabulary.isOn(\.slotGate) ? await Vocabulary.shared.slotGate() : nil
            let small = await parsed.map { VocabularyPass.SmallWords(parse: $0, terms: config.vocabulary.terms.keys) }
            settled = VocabularyPass.settle(
                changes, in: text, by: [.sound: .full, .rule: .lists], gate: slot,
                language: language, judgesUnseen: judgesUnseen, smallWords: small)
            span?.close("\(changes.count) change(s)")
        } else {
            settled = [VocabularyPass.Settled](repeating: .open, count: changes.count)
        }
        var decided: [Bool?] = changes.indices.map { index in
            index < taught.count && taught[index] ? false : settled[index].decided
        }
        // The term judge, on the places the free gates left open, and on the
        // places the word lists wrote when `term_judge_wordlist_*` is written.
        // A word-list write stands unless the judge answers. Whatever it does
        // not judge goes on to the sentence gate as before.
        var judged = [TermJudge.Judgement?](repeating: nil, count: changes.count)
        var judgeSeconds = 0.0
        if judging, #available(macOS 14, *) {
            let judgedAt = Date()
            let span = Trace.current?.open("term_judge", kind: .part)
            let cutoffs: [TermJudge.Cutoffs?] = changes.indices.map { index in
                if decided[index] == nil { return step.vocabulary.judgeCutoffs }
                if settled[index] == .unseen, decided[index] == true { return step.vocabulary.wordListCutoffs }
                return nil
            }
            let asking: TermJudge.Asking
            if step.vocabulary.prompt == .v2 {
                // The rivals of each place asked outside a group, by spelling and by sound.
                let asked = changes.indices.filter { cutoffs[$0] != nil && changes[$0].group.count <= 1 }
                let spans = asked.map { TermJudge.marked(changes[$0], in: text)?.span ?? "" }
                let alike = step.vocabulary.isOn(\.bySound)
                    ? await VocabularyPass.alike(
                        spans, sounds: config.vocabularySounds(in: language), ears: ears,
                        voice: Phonemes.voice(for: language), language: language, floor: config.soundBelow)
                    : spans.map { _ in [:] }
                var rivals = [[String]](repeating: [], count: changes.count)
                for (at, index) in asked.enumerated() {
                    rivals[index] = TermJudge.rivals(
                        of: spans[at], candidate: TermJudge.term(of: changes[index]),
                        terms: config.vocabulary.terms.keys, alike: Set(alike[at].keys))
                }
                asking = .v2(definitions: config.vocabulary.terms.compactMapValues(\.definition), rivals: rivals)
            } else {
                asking = .v1(vocabulary: Array(config.vocabulary.terms.keys))
            }
            let result = await TermJudge.judge(
                changes, cutoffs: cutoffs, in: text, asking: asking, by: SentenceReadings.shared
            )
            judged = result.judged
            judgeSeconds = Date().timeIntervalSince(judgedAt)
            if let failure = result.failure {
                Log.write("term judge: not asked — \(failure.localizedDescription);"
                    + " the old gates decide every place")
                if !learned.isEmpty {
                    span?.close("failed; the stage runs again, learned spellings written as before")
                    return await settleVocabulary(
                        step, on: handed, config: config, scope: scope, parses: parses, judge: false)
                }
            }
            let dumps = ProcessInfo.processInfo.environment["PARROTFLOW_JUDGE_DUMP"] != nil
            for (index, judgement) in judged.enumerated() {
                guard let judgement else { continue }
                decided[index] = judgement.verdict.decided
                if let member = judgement.member { changes[index] = changes[index].writing(member) }
                for asked in judgement.asked {
                    Log.write(String(format: "term judge: \"%@\" -> %@ P(yes) %.4f — %@", changes[index].was,
                                     asked.term, asked.yes, judgement.said))
                    if dumps, let data = try? JSONEncoder().encode(["prompt": asked.prompt]),
                       let line = String(bytes: data, encoding: .utf8) {
                        Log.write("term judge prompt: \(line)")
                    }
                }
            }
            span?.close("\(judged.compactMap { $0 }.count) of \(changes.count) judged")
        }
        // Matched by the same prefix as the line `settle` logs when nothing asks.
        for index in changes.indices where judgesUnseen && settled[index] == .unseen {
            guard let judgement = judged[index], let asked = judgement.asked.first else {
                VocabularyPass.logUnseen(changes[index])
                continue
            }
            Log.write(String(format: "vocabulary gate: \"%@\" -> \"%@\" is in neither word list"
                + " — asked, P(yes) %.4f, %@", changes[index].was, changes[index].now, asked.yes, judgement.said))
        }
        // The two tests that read the sentence, on whatever the judge left.
        if config.gatesSentence, #available(macOS 14, *) {
            let span = Trace.current?.open("sentence_gate", kind: .part)
            defer { span?.close("\(decided.filter { $0 == nil }.count) still open") }
            let left = changes.indices.filter { judged[$0] == nil }
            let settledBySentence = await SentenceGate.settle(
                left.map { changes[$0] }, in: text, given: left.map { decided[$0] },
                floor: config.transcription.slotFloor(for: language, on: step), language: language,
                slot: step.vocabulary.isOn(\.slotGate), portrait: step.vocabulary.isOn(\.portrait),
                terms: config.vocabulary.terms
            )
            // A group place comes back proposing the member that won, or
            // carrying the ones still standing. Nothing else in a change moves.
            for (at, index) in left.enumerated() {
                decided[index] = settledBySentence.decided[at]
                changes[index] = settledBySentence.changes[at]
            }
        }
        gateSeconds = Date().timeIntervalSince(gatedAt)

        let gated = decided.enumerated().filter { $0.element != nil && !taught[$0.offset] }.count
        if gated > 0 {
            Log.write("vocabulary gate: \(gated) of \(changes.count) settled")
        }
        let open = decided.filter { $0 == nil }.count
        if open > 0 {
            Log.write("vocabulary: \(open) of \(changes.count) place(s) left open —"
                + " each keeps what is already there")
        }
        // Handed to whoever can ask about them. Only off the hotkey: a run
        // with no press has nobody to put a question to, and `--pipeline`
        // filling a dictionary that nothing empties is a leak with a name.
        //
        // "Keeps what is already there" is still this stage's contract.
        // Nothing below changes, and a dictation whose pill is never answered
        // writes exactly the text this returns.
        // Written on every run, empty included: a config may list `vocabulary`
        // twice, and the last stage is the one whose places are still open.
        // Recording only a non-empty list would leave an earlier stage's
        // question standing after a later one had settled it.
        if case .int(let run)? = scope["press.run"] {
            OpenPlaces.record(run: run, changes.indices.compactMap { index in
                // The term that offered the reading, not the first of the
                // set: several terms can overlap one span and only one of them
                // wins the place, and an answer recorded against the other
                // would teach the wrong name.
                guard decided[index] == nil, !(index < taught.count && taught[index]),
                      let term = changes[index].owner ?? changes[index].terms.first
                else { return nil }
                let change = changes[index]
                return OpenPlaces.Open(
                    was: change.was, now: change.now,
                    // What `settling` is about to copy: the exact pass has
                    // already written its term over the span, a proposal has not.
                    wrote: String(text[change.range]) == change.now,
                    term: term,
                    word: text[..<change.range.lowerBound]
                        .split(separator: " ").count,
                    // The members still standing, when several terms share the
                    // word that was heard. The pill offers one row each.
                    group: change.group
                )
            })
        }

        // A spelling lesson is reverted by the rule and nothing else looks at
        // it. Both models measured answered all four of the archive's cases
        // the wrong way, and the prompt paragraph that described the pattern
        // did not move them.
        let lessons = zip(changes, taught).filter { $0.1 }.map { "\($0.0.now) -> \($0.0.was)" }
        if !lessons.isEmpty {
            Log.write("vocabulary: spelling lesson, reverted — "
                + lessons.joined(separator: "; "))
        }

        // A refused span that glues to the term is the ordinary phrase, so its
        // capitals go with it — see `VocabularyPass.lowercased`. A spelling
        // lesson is exempt: it writes back exactly what was typed.
        var writing = changes
        if step.vocabulary.isOn(\.lowercaseRefused) {
            let terms = Array(config.vocabulary.terms.keys)
            for index in changes.indices where decided[index] == false {
                guard !(index < taught.count && taught[index]) else { continue }
                let change = changes[index]
                guard Vocabulary.glues(heard: change.was, term: change.now) else { continue }
                // The span as heard, because a rule has written its term over
                // it and the term is a different length.
                let heard = text.replacingCharacters(in: change.range, with: change.was)
                let at = text.distance(from: text.startIndex, to: change.range.lowerBound)
                guard let lower = VocabularyPass.lowercased(
                    change.was, in: heard, at: at, terms: terms
                ) else { continue }
                writing[index] = VocabularyPass.Change(
                    range: change.range, was: lower, now: change.now,
                    terms: change.terms, owner: change.owner, standing: change.standing,
                    group: change.group
                )
                Log.write("vocabulary: \"\(change.was)\" refused as \(change.now)"
                    + " — written in lowercase")
            }
        }

        // Each place written the way it was settled, and a place nothing
        // settled left exactly as it already stands: a rule substitution keeps
        // the term it wrote, a sound proposal keeps the word that was heard.
        let chosen = VocabularyPass.settling(decided, in: text, changes: writing)
        learnedWritten = writing.indices.filter { index in
            decided[index] == true && writing[index].standing == .rule
                && String(text[writing[index].range]) != writing[index].now
        }.map { (writing[$0].was, writing[$0].now) }
        // What the stage undid, in the words it put back. Named `reverted`
        // rather than `kept_as_decoded`: every place on this list is a
        // substitution somebody has to answer for.
        let reverted = zip(writing, decided).filter { $0.1 == false }.map {
            "\($0.0.now) -> \($0.0.was)"
        }
        Pipeline.logRewrite(by: "vocabulary", from: text, to: chosen)
        var vars: [String: Scope.Value] = [
            "slots": .int(slots.count),
            "reverted": .string(reverted.joined(separator: "; ")),
            "judged": .string(chosen),
        ]
        if step.vocabulary.isOn(\.termJudge) {
            // `was -> term P(yes) verdict`, one per question.
            vars["term_judge"] = .string(zip(changes, judged).flatMap { change, judgement -> [String] in
                guard let judgement else { return [] }
                return judgement.asked.map {
                    String(format: "%@ -> %@ %.4f %@", change.was, $0.term, $0.yes, judgement.said)
                }
            }.joined(separator: "; "))
            vars["term_judge_ms"] = .int(Int((judgeSeconds * 1000).rounded()))
        }
        return result(chosen, vars)
    }

    /// Whether the term judge answers this step. When it is on and cannot,
    /// the log says why.
    private func judgeAnswers(_ step: Step) async -> Bool {
        guard step.vocabulary.isOn(\.termJudge) else { return false }
        guard let refusal = await SentenceReadings.shared.judgeRefusal(for: step.vocabulary.prompt)
        else { return true }
        Log.write("term judge: not asked — \(refusal); the old gates decide every place,"
            + " and a learned spelling is written as before")
        return false
    }

    /// Whichever kind of transform the step named.
    ///
    /// A missing one returns the transcript rather than emptying it, same as
    /// every other way this stage declines — the name may be a typo, and
    /// `--check-config` is where that gets said.
    private func runTransform(
        _ step: Step, on text: String, config: Config, scope: Scope, parses: ParseCache
    ) async -> StageResult {
        guard let name = step.transform else {
            Log.write("pipeline: a transform stage names no transform; skipped")
            return StageResult(text: text, vars: ["ok": .bool(false)])
        }
        guard let transform = config.transform(named: name) else {
            Log.write("pipeline: no transform named \"\(name)\"; skipped")
            return StageResult(text: text, vars: ["ok": .bool(false)])
        }
        switch transform.body {
        case .prompt:
            return await runPrompt(transform, named: name, on: text, config: config, scope: scope)
        case .replace:
            // Exact and free, so there is nothing to guard — the log line is
            // the same one `replacements` writes, with the name that asked for
            // it. `protected` is the exception to "nothing to report": a table
            // has no code of its own to publish from, and what it wrote is
            // exactly what a later stage must not undo. `dotted` writes the dot
            // in `user.name` and `join` would otherwise read it as one the
            // decoder invented.
            let done = Replacements.exact(to: text, rules: transform.rules,
                                          expand: config.expanded)
            Pipeline.logRewrite(by: "transform \(name)", from: text, to: done.text)
            return StageResult(text: done.text, vars: [
                "count": .int(done.count),
                "protected": .string(done.protected),
            ])
        case .command(let command):
            // Someone else's program, so this is the second stage that can
            // fail and the second that must not fail loudly. `run` returns nil
            // for every way it can go wrong, and nil means keep the
            // transcript. Logged either way: a stage you wrote yourself is
            // exactly the one whose before and after you want on the record.
            var parse: ParseField?
            if transform.parse != .off, transform.returnsJSON, #available(macOS 14, *) {
                var language = ""
                if case .string(let value)? = scope["language"] { language = value }
                parse = await parses.field(for: text, language: language, stage: name,
                                           vectors: transform.parse == .vectors)
            }
            var readings: ReadingsField?
            if transform.readings, transform.returnsJSON, #available(macOS 14, *) {
                let language: String
                if case .string(let value)? = scope["language"] { language = value } else {
                    language = Pipeline.language(of: text, config: config)
                }
                readings = await ReadingsField.of(text, language: language, config: config, stage: name)
            }
            let outcome = CommandRunner.run(
                command, on: text, in: transform.folder, seconds: transform.timeout,
                structured: transform.returnsJSON,
                context: transform.returnsJSON ? CommandRunner.Context(scope: scope) : nil,
                parse: parse, readings: readings, runner: transform.runner
            )
            guard let result = outcome else {
                return StageResult(text: text, vars: ["ok": .bool(false)])
            }
            // A structured body that returned no `text` key has said "I did not
            // touch the sentence", which is not the same as returning the same
            // string — but it lands in the same place, and `changed` is derived
            // from the comparison either way.
            let after = result.text ?? text
            Pipeline.logRewrite(by: "transform \(name)", from: text, to: after)
            return StageResult(text: after, vars: result.vars)
        }
    }

    /// The only stage that can fail, and the only one that must not fail loudly.
    ///
    /// Ollama not running is an ordinary state for this app, and a transcript is
    /// the one thing a dictation tool cannot afford to drop: every way this goes
    /// wrong returns the text exactly as it arrived. What it does not do is go
    /// quiet — a model rewriting your words is the one stage whose before and
    /// after belong in the log whether or not anything went wrong, because
    /// nothing on screen will ever show you it happened.
    private func runPrompt(
        _ transform: Config.Transform, named name: String, on text: String, config: Config,
        scope: Scope
    ) async -> StageResult {
        guard config.llmEnabled else {
            Log.write("pipeline: skipped prompt \(name) — `models:` defines no model")
            return StageResult(text: text, vars: ["ok": .bool(false)])
        }
        guard let prompt = transform.asPrompt else {
            Log.write("pipeline: no prompt named \"\(name)\"; skipped")
            return StageResult(text: text, vars: ["ok": .bool(false)])
        }
        let model = config.model(for: transform)

        do {
            let result = try await PromptRunner.run(
                prompt: prompt,
                // No spoken instruction exists on this path — a pipeline prompt
                // is not something anybody asked for out loud. `{{instruction}}`
                // in a pipeline prompt therefore resolves to nothing, and takes
                // its paragraph with it.
                instruction: "",
                text: text,
                // What every stage before this one published. A prompt reads it
                // by the same names a condition does.
                scope: scope,
                config: model
            )
            guard !result.isEmpty else {
                Log.write("pipeline: prompt \(name) returned nothing; kept the transcript")
                return StageResult(text: text, vars: ["ok": .bool(false)])
            }
            Pipeline.logRewrite(by: "prompt \(name)", from: text, to: result)
            // Which model wrote this. A prompt stage is the one whose output
            // nobody sees happen, and "was that the model I think it was" is
            // the first question when its answers change shape between two
            // runs — the same question `Trace` logs `asr.model` to answer.
            return StageResult(text: result, vars: ["model": .string(model.model)])
        } catch {
            Log.write("pipeline: prompt \(name) failed (\(error.localizedDescription));"
                + " kept the transcript")
            return StageResult(text: text, vars: ["ok": .bool(false)])
        }
    }

    /// One record per stage that changed the words, with both versions.
    static func logRewrite(by stage: String, from before: String, to after: String) {
        guard after != before else { return }
        Log.write("pipeline: \(stage) rewrote the transcript")
        Log.write("    before: \(before)")
        Log.write("    after:  \(after)")
    }
}

extension Pipeline.Step {
    /// The step a `pipeline:` line asks for, once its name has resolved to `stage`.
    init(stage: Pipeline.Stage, entry: Config.Transcription.PipelineEntry) {
        self.init(
            stage: stage, transform: entry.transform, prompt: entry.prompt,
            vocabulary: entry.vocabulary,
            when: entry.when, unless: entry.unless, app: entry.app
        )
    }
}
