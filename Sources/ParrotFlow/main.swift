import AppKit

// Terminal entry points, mostly for diagnosing "why isn't it recording":
//
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --check-config
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --record 3
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --transcribe clip.wav
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --meeting-record 60
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --meeting-transcribe meeting.m4a
//   ParrotFlow.app/Contents/MacOS/ParrotFlow --warm-models
//
let arguments = CommandLine.arguments

// A write to a closed pipe or socket must fail with EPIPE, not kill the app:
// a `command:` script that exits before reading its stdin did that, with no
// crash report (launchd: "exited due to SIGPIPE").
signal(SIGPIPE, SIG_IGN)

// Log writes are asynchronous, which is right for a menu bar app and wrong for
// a command that exits the moment it has printed: the process is gone before
// the queue drains and the lines are silently lost. Two commands remembered to
// flush and the rest did not, so `--replace` was dropping the very lines that
// explain what the pipeline did — a stage saying it skipped, and why. Doing it
// here covers every path, including the ones added later.
atexit { Log.flush(); Trace.flush(); NeuralPhonemes.flushCache() }

// First, and above the config: this is the handshake that says which code you
// are running, and it must answer even when the config is broken or missing.
if arguments.contains("--version") {
    print(AppVariant.buildStamp)
    exit(0)
}

// Runs on every Claude Code tool call, so above the log and the config.
if arguments.contains(ClaudeHooksCommand.marker) {
    exit(ClaudeHooksCommand.speakEvent())
}
// Text rules only; no config, so it is safe to run from `make test`.
if let index = arguments.firstIndex(of: "--claude-voice-test") {
    let path = arguments.indices.contains(index + 1) ? arguments[index + 1] : "tests/claude-voice-cases.yaml"
    exit(ClaudeHooksCommand.test(cases: path))
}

// Above the log and the config: it reads only the code, and writes nothing.
if arguments.contains("--schema") {
    exit(SchemaCommand.run())
}

if arguments.contains("--envelope-schema") {
    exit(EnvelopeSchemaCommand.run())
}

// Above the config: it edits the file it is given and prints the result.
if let index = arguments.firstIndex(of: "--config-edit-test") {
    exit(ConfigEditTestCommand.run(Array(arguments[(index + 1)...])))
}

// The first line of every run, app or command, and above the config for the
// same reason: loading the config already logs — a transform it refused, a
// vocabulary.yaml it wrote — and those lines need the stamp above them to say
// which code produced them.
Log.write("build: \(AppVariant.buildStamp)")

// Before anything reads the config, because reading it creates it: `load`
// calls `createIfMissing`, so a line below that merely wants the output
// directory would seed the files this command exists to report on, and every
// run would say they were already there.
if arguments.contains("--seed-config") {
    exit(SeedConfigCommand.run())
}

// Above the config, and not only because they do not read it: these three draw
// surfaces into PNGs and nothing else. The release build's config directory is
// the one somebody works in, and `load` creates what is missing — a command
// that only wants a picture must not seed it, refresh it, or take a shipped
// example out of it.
if let index = arguments.firstIndex(of: "--panel-sheet") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --panel-sheet <out.png>")
        exit(2)
    }
    exit(PanelsCommand.sheet(to: arguments[index + 1]))
}

if let index = arguments.firstIndex(of: "--tutorial-sheet") {
    let usage = "usage: ParrotFlow --tutorial-sheet <out.png>"
        + " [onboarding|names|slack|hack|downloads|ready|walk]"
    guard arguments.indices.contains(index + 1) else {
        print(usage)
        exit(2)
    }
    let stage = arguments.indices.contains(index + 2) ? arguments[index + 2] : "names"
    guard stage == "walk" || stage == "onboarding" || stage.hasPrefix("onboarding:") || TourScreen(rawValue: stage) != nil else {
        print(usage)
        exit(2)
    }
    exit(PanelsCommand.tutorialSheet(to: arguments[index + 1], stage: stage))
}

if let index = arguments.firstIndex(of: "--onboarding-film") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --onboarding-film <empty-directory> [fps] [--highlights]")
        exit(2)
    }
    let fps = arguments.indices.contains(index + 2) ? Double(arguments[index + 2]) ?? 20 : 20
    exit(PanelsCommand.onboardingFilm(to: arguments[index + 1], fps: fps,
                                     highlights: arguments.contains("--highlights")))
}

if let index = arguments.firstIndex(of: "--tour-film") {
    let usage = "usage: ParrotFlow --tour-film <dir> <names,slack,hack[:pages],downloads>"
        + " [fps] [speed]"
    guard arguments.indices.contains(index + 2) else {
        print(usage)
        exit(2)
    }
    let names = arguments[index + 2].split(separator: ",").map(String.init)
    let screens = names.compactMap(PanelsCommand.Reel.init)
    guard screens.count == names.count, !screens.isEmpty else {
        print(usage)
        exit(2)
    }
    let fps = arguments.indices.contains(index + 3)
        ? Double(arguments[index + 3]) ?? 15 : 15
    let speed = arguments.indices.contains(index + 4)
        ? Double(arguments[index + 4]) ?? 1 : 1
    exit(
        PanelsCommand.tourFilm(
            to: arguments[index + 1], screens: screens, fps: fps, speed: speed
        )
    )
}

// Before anything loads the config: a load creates the file when it is missing.
if let at = arguments.firstIndex(of: "--upgrade-config") {
    let path = arguments[(at + 1)...].first { !$0.hasPrefix("--") }
    exit(UpgradeConfigCommand.run(path: path, write: arguments.contains("--write")))
}

// Where `trace.jsonl` goes, for every command below that writes one. The app
// sets this again from `applyConfig`, which is the copy that follows a live
// edit of `output_dir`; this is only so a terminal command has somewhere to
// write before any of that has run. Silent when the config will not load —
// a trace is a debug artefact and must not be the reason a command fails.
Trace.directory = (try? ConfigStore.load())?.resolvedOutputDir

if arguments.contains("--install-claude-hooks") || arguments.contains("--uninstall-claude-hooks") {
    exit(ClaudeHooksCommand.hooks(arguments, config: try? ConfigStore.load()))
}
if let index = arguments.firstIndex(of: "--claude-spoken"), arguments.indices.contains(index + 1) {
    exit(ClaudeHooksCommand.spoken(transcript: arguments[index + 1], config: (try? ConfigStore.load()) ?? Config()))
}
if let index = arguments.firstIndex(of: "--claude-catch-up"), arguments.indices.contains(index + 1) {
    exit(ClaudeHooksCommand.catchUp(arguments[index + 1], config: (try? ConfigStore.load()) ?? Config()))
}
if let index = arguments.firstIndex(of: "--claude-remind"), arguments.indices.contains(index + 1) {
    let runs = arguments.firstIndex(of: "--runs").flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil }
    exit(ClaudeHooksCommand.remind(cases: arguments[index + 1], runs: runs ?? 1, config: (try? ConfigStore.load()) ?? Config()))
}
if let index = arguments.firstIndex(of: "--claude-lines"), arguments.indices.contains(index + 1) {
    let runs = arguments.firstIndex(of: "--runs").flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil }
    let only = arguments.firstIndex(of: "--only").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    exit(ClaudeHooksCommand.lines(cases: arguments[index + 1], runs: runs ?? 1, only: only,
                                  config: (try? ConfigStore.load()) ?? Config()))
}
if let index = arguments.firstIndex(of: "--claude-rows") {
    let seconds = arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) : nil
    _ = NSApplication.shared
    exit(ClaudeRowsCommand.run(seconds: seconds, anyRows: arguments.contains("--any"),
                               config: (try? ConfigStore.load()) ?? Config()))
}
if let index = arguments.firstIndex(of: "--claude-explain"), arguments.indices.contains(index + 1) {
    let context = arguments.firstIndex(of: "--context").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(ClaudeHooksCommand.explain(
        event: arguments[index + 1], context: context, config: (try? ConfigStore.load()) ?? Config()
    ))
}
if let index = arguments.firstIndex(of: "--claude-say"), arguments.indices.contains(index + 1) {
    func value(_ flag: String) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    ClaudeHooksCommand.say(
        arguments[index + 1], config: (try? ConfigStore.load()) ?? Config(),
        tone: value("--tone"), voice: value("--voice"), output: value("--output"), language: value("--language"),
        cache: value("--tts-cache")
    )
}

/// `--lang fr` or `--lang en,fr`. One entry pins a grammar; several stand in
/// for the configured list, so a case file can state the environment it assumes
/// instead of inheriting this machine's.
func languageList(_ arguments: [String]) -> [String]? {
    guard let index = arguments.firstIndex(of: "--lang"),
          arguments.indices.contains(index + 1) else { return nil }
    let listed = arguments[index + 1]
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    return listed.isEmpty ? nil : listed
}

if arguments.contains("--check-config") {
    exit(CheckConfigCommand.run())
}

if arguments.contains("--trace-spans") {
    exit(TraceViewCommand.checkSpans())
}

if arguments.contains("--trace-edits") {
    exit(TraceViewCommand.checkEdits())
}

if arguments.contains("--trace-view") {
    exit(TraceViewCommand.run(arguments))
}

if arguments.contains("--microphones") {
    if let at = arguments.firstIndex(of: "--set") {
        // `--set ""` clears the list, and a missing value must not do the same
        // by accident: a script whose variable came out empty would silently
        // throw away somebody's microphone order and exit 0.
        guard arguments.indices.contains(at + 1), !arguments[at + 1].hasPrefix("--") else {
            print("✗ --set needs a value: a comma-separated list, or \"\" to follow the system")
            exit(1)
        }
        exit(MicrophonesCommand.set(arguments[at + 1]))
    }
    exit(MicrophonesCommand.run())
}

// Everything the bug form asks for, in one paste. `--url` prints the prefilled
// issue URL instead, which is what the menu item opens.
//
// Always 0, config or no config: a report about a broken install is exactly the
// one that has to come out.
if arguments.contains("--bug-report") {
    if arguments.contains("--url") {
        print(BugReport.issueURL()?.absoluteString ?? "\(AppVariant.repository)/issues/new")
    } else {
        print(BugReport.text(fromTerminal: true))
    }
    exit(0)
}

/// `--app <name>`, for the commands that run a pipeline. Shared so the flag
/// means the same thing to each of them.
let appArgument: String? = arguments.firstIndex(of: "--app").flatMap { index in
    arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
}

if let index = arguments.firstIndex(of: "--record") {
    let seconds = arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) : nil
    exit(RecordTestCommand.run(seconds: seconds ?? 3))
}

if arguments.contains("--audio-recovery") {
    let casesPath = arguments.firstIndex(of: "--cases").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(AudioRecoveryCommand.run(casesPath: casesPath))
}

if arguments.contains("--invented-tail") {
    let casesPath = arguments.firstIndex(of: "--cases").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(InventedTailCommand.run(casesPath: casesPath))
}

if arguments.contains("--fuse-test") {
    let casesPath = arguments.firstIndex(of: "--cases").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(FuseTestCommand.run(casesPath: casesPath))
}

if let index = arguments.firstIndex(of: "--set-key") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --set-key <model> [--forget]")
        exit(2)
    }
    exit(SetKeyCommand.run(
        model: arguments[index + 1],
        forget: arguments.contains("--forget")
    ))
}

if let index = arguments.firstIndex(of: "--transcribe") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --transcribe <file.wav> [--no-vocab]")
        exit(2)
    }
    exit(TranscribeCommand.run(
        path: arguments[index + 1],
        withVocabulary: !arguments.contains("--no-vocab")
    ))
}

if let index = arguments.firstIndex(of: "--meeting-transcribe") {
    guard arguments.indices.contains(index + 1) else {
        print(MeetingCommand.usage)
        exit(2)
    }
    exit(MeetingCommand.transcribe(path: arguments[index + 1], options: .init(arguments)))
}

if let index = arguments.firstIndex(of: "--meeting-speakers") {
    guard arguments.indices.contains(index + 1) else {
        print(MeetingPeople.usage)
        exit(2)
    }
    exit(MeetingPeople.speakers(folder: arguments[index + 1]))
}

if let index = arguments.firstIndex(of: "--meeting-name") {
    let operands = arguments.dropFirst(index + 1).prefix(3)
    let emailAt = arguments.firstIndex(of: "--email")
    let email = emailAt.flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    guard operands.count == 3, !operands.contains(where: { $0.hasPrefix("--") }),
          operands.last?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
          emailAt == nil || email.map({ !$0.hasPrefix("--") && !$0.isEmpty }) == true
    else {
        print(MeetingPeople.usage)
        exit(2)
    }
    exit(lockedPeople {
        MeetingPeople.name(folder: arguments[index + 1], label: arguments[index + 2], as: arguments[index + 3], email: email)
    })
}

if let index = arguments.firstIndex(of: "--meeting-match") {
    guard arguments.indices.contains(index + 1) else {
        print(MeetingPeople.usage)
        exit(2)
    }
    exit(lockedPeople { MeetingPeople.match(folder: arguments[index + 1]) })
}

func lockedPeople(_ body: () -> Int32) -> Int32 {
    do {
        return try People.locked(body)
    } catch {
        print("✗ \(ConfigStore.directory.appendingPathComponent(".people.lock").path): \(error.localizedDescription)")
        return 1
    }
}

if let index = arguments.firstIndex(of: "--meeting-record") {
    var seconds: Double?
    if arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") {
        guard let value = Double(arguments[index + 1]), value.isFinite, value > 0, value < Double(Int.max) else {
            print("✗ \(arguments[index + 1]): give the length in seconds, like 60, or leave it out")
            print(MeetingCommand.usage)
            exit(2)
        }
        seconds = value
    }
    exit(MeetingCommand.record(seconds: seconds, options: .init(arguments)))
}

if arguments.contains("--warm-models") {
    exit(WarmModelsCommand.run())
}

if arguments.contains("--sentence-model") {
    guard #available(macOS 14, *) else {
        print("✗ the sentence model needs macOS 14 or later")
        exit(1)
    }
    exit(SentenceModelCommand.run())
}

if arguments.contains("--slot-model") {
    guard #available(macOS 14, *) else {
        print("✗ the slot model needs macOS 14 or later")
        exit(1)
    }
    exit(SlotModelCommand.run())
}

if let at = arguments.firstIndex(of: "--parse") {
    guard #available(macOS 14, *) else {
        print("✗ the parser needs macOS 14 or later")
        exit(1)
    }
    func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    if let path = value(after: "--batch") {
        exit(ParserCommand.batch(path: path, withMask: arguments.contains("--with-mask"),
                                 vectors: arguments.contains("--vectors")))
    }
    if let text = value(after: "--encode") {
        exit(ParserCommand.encode(text))
    }
    guard arguments.indices.contains(at + 1), !arguments[at + 1].hasPrefix("--") else {
        print("usage: ParrotFlow --parse \"<text>\" [--lang xx]")
        print("       ParrotFlow --parse --batch <items.json> [--with-mask] [--vectors]")
        print("       ParrotFlow --parse --encode \"<text>\"")
        exit(2)
    }
    exit(ParserCommand.run(text: arguments[at + 1], language: languageList(arguments)?.first ?? "en"))
}

if let at = arguments.firstIndex(of: "--slot-probe") {
    guard #available(macOS 14, *) else {
        print("✗ the slot probe needs macOS 14 or later")
        exit(1)
    }
    if let encode = arguments.firstIndex(of: "--encode"), arguments.indices.contains(encode + 1) {
        exit(SlotProbeCommand.encode(arguments[encode + 1]))
    }
    guard arguments.indices.contains(at + 2) else {
        print("usage: ParrotFlow --slot-probe \"<left half>\" \"<right half>\"")
        print("       ParrotFlow --slot-probe --encode \"<text>\"")
        exit(2)
    }
    exit(SlotProbeCommand.run(left: arguments[at + 1], right: arguments[at + 2]))
}

let judgeAdapter = arguments.firstIndex(of: "--judge-adapter").flatMap {
    arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
}

if let at = arguments.firstIndex(of: "--judge-model") {
    exit(JudgeCheckCommand.model(arguments.indices.contains(at + 1) ? arguments[at + 1] : nil))
}

if let at = arguments.firstIndex(of: "--judge-check") {
    guard arguments.indices.contains(at + 1) else {
        print("usage: ParrotFlow --judge-check <rows.jsonl> [--judge-adapter <dir>]"
              + " [--windows <cases.json>] [--out <rows.json>]")
        exit(2)
    }
    let option = { (flag: String) in
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    exit(JudgeCheckCommand.run(adapter: judgeAdapter, rows: arguments[at + 1],
                               windows: option("--windows"), out: option("--out")))
}

if let at = arguments.firstIndex(of: "--sentence-probe") {
    guard #available(macOS 14, *) else {
        print("✗ the sentence probe needs macOS 14 or later")
        exit(1)
    }
    if let bench = arguments.firstIndex(of: "--bench"), arguments.indices.contains(bench + 1) {
        let out = arguments.firstIndex(of: "--out").flatMap {
            arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
        }
        guard JudgeCheckCommand.preload(judgeAdapter) else { exit(1) }
        exit(SentenceProbeCommand.bench(cases: arguments[bench + 1], out: out))
    }
    // Only `--window` is taken as an option, and only the first one.
    // Everything else is transcript, including a half that starts with a dash.
    var window = false
    var halves: [String] = []
    var index = at + 1
    while index < arguments.count, halves.count < 2 {
        if arguments[index] == "--window", !window {
            window = true
        } else {
            halves.append(arguments[index])
        }
        index += 1
    }
    guard halves.count == 2 else {
        print("usage: ParrotFlow --sentence-probe [--window] \"<left half>\" \"<right half>\"")
        print("       ParrotFlow --sentence-probe --bench <cases.json>"
              + " [--out <scores.json>]")
        exit(2)
    }
    if window {
        exit(SentenceProbeCommand.window(left: halves[0], right: halves[1]))
    }
    exit(SentenceProbeCommand.run(left: halves[0], right: halves[1]))
}

if let at = arguments.firstIndex(of: "--sentence-case") {
    guard #available(macOS 14, *) else {
        print("✗ --sentence-case needs macOS 14 or later")
        exit(1)
    }
    guard let text = arguments[(at + 1)...].first(where: { !$0.hasPrefix("--") }) else {
        print("usage: ParrotFlow --sentence-case \"<text>\"")
        exit(2)
    }
    exit(SentenceCaseCommand.run(text))
}

if let at = arguments.firstIndex(of: "--context-spelling-test") {
    guard arguments.indices.contains(at + 1) else {
        print("usage: ParrotFlow --context-spelling-test <cases.json> [--reference <reference.json>]")
        exit(2)
    }
    let reference = arguments.firstIndex(of: "--reference")
        .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    guard JudgeCheckCommand.preload(judgeAdapter) else { exit(1) }
    exit(ContextSpellingCommand.run(cases: arguments[at + 1], reference: reference))
}

if let index = arguments.firstIndex(of: "--replace") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --replace \"<text>\" [--app <name>]")
        exit(2)
    }
    exit(ReplaceCommand.run(text: arguments[index + 1], app: appArgument))
}

if let index = arguments.firstIndex(of: "--normalize") {
    let text = arguments.indices.contains(index + 1) && !arguments[index + 1].hasPrefix("--")
        ? arguments[index + 1] : nil
    exit(NormalizeCommand.run(text: text))
}

if let index = arguments.firstIndex(of: "--inflected") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --inflected <term> <heard>")
        exit(2)
    }
    exit(InflectedCommand.run(term: arguments[index + 1], heard: arguments[index + 2]))
}

if let index = arguments.firstIndex(of: "--word-gate") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --word-gate <word> [term]")
        exit(2)
    }
    // The term is optional, and the next argument is only the term when it is
    // not another flag.
    let term = arguments.indices.contains(index + 2)
        && !arguments[index + 2].hasPrefix("--") ? arguments[index + 2] : nil
    let sentence = arguments.firstIndex(of: "--in").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(WordGateCommand.run(word: arguments[index + 1], term: term, sentence: sentence))
}

if let index = arguments.firstIndex(of: "--lowercase-refused") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --lowercase-refused \"<span>\" \"<text>\" [--terms \"a,b\"]")
        exit(2)
    }
    let terms = arguments.firstIndex(of: "--terms").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(LowercaseRefusedCommand.run(
        span: arguments[index + 1], text: arguments[index + 2],
        terms: terms?.split(separator: ",").map(String.init) ?? []
    ))
}

if let index = arguments.firstIndex(of: "--term-judge") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --term-judge <rows.jsonl> [--prompts]")
        exit(2)
    }
    exit(await TermJudgeCommand.run(rows: arguments[index + 1], printPrompts: arguments.contains("--prompts")))
}

if let index = arguments.firstIndex(of: "--judge-memory-replay") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --judge-memory-replay <rows.jsonl> [--verbose] [--jump 3,4,5]")
        exit(2)
    }
    var jumps: [Int] = []
    if let at = arguments.firstIndex(of: "--jump") {
        let given = arguments.indices.contains(at + 1) ? arguments[at + 1] : ""
        let parsed = given.split(separator: ",").compactMap { Int($0) }
        guard !parsed.isEmpty, parsed.count == given.split(separator: ",").count, parsed.allSatisfy({ $0 >= 2 }) else {
            print("--jump needs answer counts of 2 or more, like 3,4,5")
            exit(2)
        }
        jumps = parsed
    }
    exit(await JudgeMemoryReplayCommand.run(
        rows: arguments[index + 1], verbose: arguments.contains("--verbose"), jumps: jumps))
}

if let index = arguments.firstIndex(of: "--ordinary-leave") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --ordinary-leave <rows.jsonl>")
        exit(2)
    }
    exit(OrdinaryLeaveCommand.run(rows: arguments[index + 1]))
}

if let index = arguments.firstIndex(of: "--selector") {
    // The places are counted after the flags are dropped, or
    // `--selector "text" --ranges` reads as a call with a place in it and
    // answers "NOTHING FOUND" — which is the answer for a span that is gone,
    // not for a question nobody asked.
    let places = arguments.indices.contains(index + 2)
        ? Array(arguments[(index + 2)...].prefix { !$0.hasPrefix("--") })
        : []
    guard !places.isEmpty else {
        print("usage: ParrotFlow --selector \"<text>\""
            + " \"<standing>|<other>|<word>|<answer>\"... [--ranges|--taught]")
        exit(2)
    }
    exit(SelectorCommand.run(
        text: arguments[index + 1],
        places: places,
        ranges: arguments.contains("--ranges"),
        taught: arguments.contains("--taught")
    ))
}

if let index = arguments.firstIndex(of: "--suggest") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --suggest \"<sentence>\" [--lang fr]")
        exit(2)
    }
    exit(SuggestCommand.run(text: arguments[index + 1],
                            language: languageList(arguments)?.first))
}

if let index = arguments.firstIndex(of: "--teaching") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --teaching \"<sentence>\" <word>")
        exit(2)
    }
    exit(TeachingCommand.run(text: arguments[index + 1], word: arguments[index + 2]))
}

if let index = arguments.firstIndex(of: "--command") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --command \"hey parrot, Tasmin spells T A S M E E N\""
            + " [--phrases \"a,b\"]")
        exit(2)
    }
    let context = arguments.indices.contains(index + 2) && !arguments[index + 2].hasPrefix("--")
        ? arguments[index + 2] : nil
    // An empty list is a case of its own — spoken commands turned off — so it
    // has to survive as [] rather than collapse back to the configured list.
    let phrases = arguments.firstIndex(of: "--phrases").flatMap { at -> [String]? in
        guard arguments.indices.contains(at + 1) else { return nil }
        return arguments[at + 1]
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    exit(CommandTestCommand.run(
        text: arguments[index + 1], lastTranscript: context, phrases: phrases
    ))
}

if let index = arguments.firstIndex(of: "--route") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --route \"hey parrot, make that a bullet list\" [--quiet] [--keyed]")
        exit(2)
    }
    exit(RouteTestCommand.run(
        text: arguments[index + 1], quiet: arguments.contains("--quiet"),
        keyed: arguments.contains("--keyed")
    ))
}

if let index = arguments.firstIndex(of: "--prompt") {
    guard arguments.indices.contains(index + 3) else {
        print("usage: ParrotFlow --prompt <name> \"<instruction>\" \"<text>\" [--quiet]")
        exit(2)
    }
    exit(PromptRunCommand.run(
        name: arguments[index + 1],
        instruction: arguments[index + 2],
        text: arguments[index + 3],
        quiet: arguments.contains("--quiet")
    ))
}

if let index = arguments.firstIndex(of: "--eval") {
    guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
        print("usage: ParrotFlow --eval <transform|cases.yaml>"
            + " [--cases <file>] [--probe <name>] [--verbose]")
        exit(2)
    }
    func value(_ flag: String) -> String? {
        arguments.firstIndex(of: flag).flatMap { at in
            arguments.indices.contains(at + 1) && !arguments[at + 1].hasPrefix("--")
                ? arguments[at + 1] : nil
        }
    }
    exit(EvalCommand.run(
        target: arguments[index + 1],
        cases: value("--cases"),
        probe: value("--probe"),
        verbose: arguments.contains("--verbose")
    ))
}

if let index = arguments.firstIndex(of: "--pipeline") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --pipeline <file.yaml> [\"<text>\"]"
            + " [--app <name>] [--no-prompts] [--warm] [--quiet]")
        exit(2)
    }
    let text = arguments.indices.contains(index + 2) && !arguments[index + 2].hasPrefix("--")
        ? arguments[index + 2] : nil
    exit(PipelineCommand.run(
        path: arguments[index + 1], text: text,
        quiet: arguments.contains("--quiet"), app: appArgument,
        allowPrompts: !arguments.contains("--no-prompts"),
        showVars: arguments.contains("--vars"),
        warm: arguments.contains("--warm"), judgeAdapter: judgeAdapter
    ))
}

if let index = arguments.firstIndex(of: "--dates") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --dates \"<instruction>\" \"<text>\" [--quiet]")
        exit(2)
    }
    exit(DatesCommand.run(
        instruction: arguments[index + 1],
        text: arguments[index + 2],
        quiet: arguments.contains("--quiet"),
        languages: languageList(arguments),
        region: arguments.firstIndex(of: "--locale").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
    ))
}

if let index = arguments.firstIndex(of: "--learn") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --learn <heard> <corrected> [kind] [--in \"<sentence>\"]")
        exit(2)
    }
    let kind = arguments.indices.contains(index + 3)
        ? WordKind(rawValue: arguments[index + 3]) : nil
    let sentence = arguments.firstIndex(of: "--in").flatMap {
        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
    }
    exit(LearnCommand.run(heard: arguments[index + 1], corrected: arguments[index + 2],
                          kind: kind, sentence: sentence))
}

if arguments.contains("--tidy-uses") {
    exit(LearnCommand.tidy())
}

if let index = arguments.firstIndex(of: "--for") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --for <term> \"<sentence>\" [word]")
        exit(2)
    }
    let span = arguments.indices.contains(index + 3)
        && !arguments[index + 3].hasPrefix("--") ? arguments[index + 3] : nil
    // Which occurrence, counted in words. A field holds every dictation since
    // the last Return, so the same name can stand in it more than once.
    var near: Int?
    if let at = arguments.firstIndex(of: "--near") {
        // Ignored, `--near abc` recorded the first occurrence instead, which
        // can attach the use to the wrong sentence.
        guard arguments.indices.contains(at + 1), let which = Int(arguments[at + 1]) else {
            print("usage: --near <word>, counted in words")
            exit(2)
        }
        near = which
    }
    exit(LearnCommand.supporting(
        term: arguments[index + 1], sentence: arguments[index + 2], span: span, near: near
    ))
}

if let index = arguments.firstIndex(of: "--against") {
    guard arguments.indices.contains(index + 3) else {
        print("usage: ParrotFlow --against <term> \"<sentence>\" <word>")
        exit(2)
    }
    exit(LearnCommand.against(
        term: arguments[index + 1], sentence: arguments[index + 2], span: arguments[index + 3]
    ))
}

if let index = arguments.firstIndex(of: "--forget") {
    guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
        print("usage: ParrotFlow --forget <term>")
        exit(2)
    }
    exit(ForgetCommand.run(term: arguments[index + 1]))
}

if let index = arguments.firstIndex(of: "--profile") {
    guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
        print("usage: ParrotFlow --profile <bundle-id> [name]")
        exit(2)
    }
    let name = arguments.indices.contains(index + 2) && !arguments[index + 2].hasPrefix("--")
        ? arguments[index + 2] : ""
    exit(ProfileCommand.run(bundleID: arguments[index + 1], name: name))
}

if let index = arguments.firstIndex(of: "--peek") {
    let seconds = arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) : nil
    let sentinel = arguments.firstIndex(of: "--find").flatMap { found in
        arguments.indices.contains(found + 1) ? arguments[found + 1] : nil
    }
    exit(PeekCommand.run(
        seconds: seconds ?? 3, expecting: sentinel,
        viaCopy: arguments.contains("--via-copy")
    ))
}

if let index = arguments.firstIndex(of: "--tree-read") {
    guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
        print("usage: ParrotFlow --tree-read <bundle-id> [--runs N] [--window <title>]")
        exit(2)
    }
    var runs = 1
    if let at = arguments.firstIndex(of: "--runs") {
        guard arguments.indices.contains(at + 1), let count = Int(arguments[at + 1]), (1...50).contains(count) else {
            print("usage: --runs takes a whole number from 1 to 50")
            exit(2)
        }
        runs = count
    }
    var titled: String?
    if let at = arguments.firstIndex(of: "--window") {
        guard arguments.indices.contains(at + 1) else {
            print("usage: --window takes part of a window title")
            exit(2)
        }
        titled = arguments[at + 1]
    }
    exit(TreeReadCommand.run(bundleID: arguments[index + 1], runs: runs, titled: titled))
}

if arguments.contains("--tree-test") {
    let labels = SlackLabelTest.run()
    let reader = SlackReaderTest.run()
    let generic = GenericReaderTest.run()
    let press = PressReadTest.run()
    let teams = TeamsReaderTest.run()
    let outlook = OutlookReaderTest.run()
    let input = InputBoxTest.run()
    exit([labels, reader, generic, press, teams, outlook, input].allSatisfy { $0 == 0 } ? 0 : 1)
}

if let index = arguments.firstIndex(of: "--context-test") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --context-test \"<screen>\" [limit]")
        exit(2)
    }
    let limit = arguments.indices.contains(index + 2)
        ? Int(arguments[index + 2]) : nil
    exit(ContextTestCommand.run(
        screen: arguments[index + 1], limit: limit ?? Context.maxChars
    ))
}

if let index = arguments.firstIndex(of: "--field-dump") {
    guard #available(macOS 14, *) else {
        print("✗ reading a field needs macOS 14 or later")
        exit(1)
    }
    let seconds = arguments.indices.contains(index + 1)
        ? Double(arguments[index + 1]) ?? 0 : 0
    exit(FieldDumpCommand.run(after: seconds))
}

if let index = arguments.firstIndex(of: "--edit-diff") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --edit-diff \"<before>\" \"<now>\" [--lang fr] [--no-ear]")
        exit(2)
    }
    let code = await EditDiffCommand.run(
        before: arguments[index + 1], now: arguments[index + 2],
        language: languageList(arguments)?.first ?? "en",
        noEar: arguments.contains("--no-ear")
    )
    exit(code)
}

if let index = arguments.firstIndex(of: "--portrait") {
    guard #available(macOS 14, *) else {
        print("✗ portraits need macOS 14 or later")
        exit(1)
    }
    guard arguments.indices.contains(index + 1) else {
        exit(TermPortraitCommand.all())
    }
    let sentence = arguments.indices.contains(index + 2) ? arguments[index + 2] : nil
    let span = arguments.indices.contains(index + 3) ? arguments[index + 3] : nil
    // A word and a sentence with no span is the group form: the word is what
    // was heard, and every term that shares its sound reads the sentence. It
    // falls back to the term form when the word opens no group.
    if let sentence, span == nil {
        exit(TermPortraitCommand.group(heard: arguments[index + 1], sentence: sentence))
    }
    exit(TermPortraitCommand.run(term: arguments[index + 1], sentence: sentence, span: span))
}

if let index = arguments.firstIndex(of: "--picked") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --picked <word> <term> --in \"<sentence>\" [--dry]")
        exit(2)
    }
    let sentence = arguments.firstIndex(of: "--in").flatMap { at in
        arguments.indices.contains(at + 1) ? arguments[at + 1] : nil
    }
    exit(SoundGroupCommand.picked(
        word: arguments[index + 1], term: arguments[index + 2], sentence: sentence,
        dry: arguments.contains("--dry")
    ))
}

if let index = arguments.firstIndex(of: "--name-place") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --name-place <heard> <term>")
        exit(2)
    }
    exit(SoundGroupCommand.namePlace(heard: arguments[index + 1], term: arguments[index + 2]))
}

if let index = arguments.firstIndex(of: "--sound-group") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --sound-group <word>")
        exit(2)
    }
    exit(SoundGroupCommand.group(arguments[index + 1]))
}

if let index = arguments.firstIndex(of: "--group-decide") {
    var members: [String] = []
    for argument in arguments[(index + 1)...] {
        if argument.hasPrefix("--") { break }
        members.append(argument)
    }
    guard !members.isEmpty else {
        print("usage: ParrotFlow --group-decide <term>:<score>:<floor> … [--plain <score>]")
        exit(2)
    }
    let plain = arguments.firstIndex(of: "--plain").flatMap { at in
        arguments.indices.contains(at + 1) ? Double(arguments[at + 1]) : nil
    }
    exit(SoundGroupCommand.decide(members, plain: plain))
}

if let index = arguments.firstIndex(of: "--correction") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --correction <wrote> <put> --in \"<sentence>\" [--dry]")
        exit(2)
    }
    let sentence = arguments.firstIndex(of: "--in").flatMap { at in
        arguments.indices.contains(at + 1) ? arguments[at + 1] : nil
    }
    exit(SoundGroupCommand.correction(
        wrote: arguments[index + 1], put: arguments[index + 2], sentence: sentence,
        dry: arguments.contains("--dry")
    ))
}

if let index = arguments.firstIndex(of: "--slot-gap") {
    guard #available(macOS 14, *) else {
        print("✗ the slot reference needs macOS 14 or later")
        exit(1)
    }
    guard arguments.indices.contains(index + 3) else {
        print("usage: ParrotFlow --slot-gap \"<sentence>\" <heard> <term> [--lang <code>]")
        exit(2)
    }
    // Refused rather than defaulted, and one code only. The verdict is read at
    // that language's floor, so `--lang eng` or `--lang en,fr` would answer
    // about a language nobody asked about.
    let slotGapLanguage: String
    if arguments.contains("--lang") {
        let listed = languageList(arguments) ?? []
        // `languageList` reads the first `--lang` and ignores a second one, so
        // the count is checked here rather than there.
        guard arguments.filter({ $0 == "--lang" }).count == 1,
              listed.count == 1, let only = listed.first,
              DictationLanguage.supported.contains(only) else {
            print("✗ --lang wants one of"
                + " \(DictationLanguage.supported.joined(separator: ", "))"
                + " — the gate knows a floor for those only")
            exit(2)
        }
        slotGapLanguage = only
    } else {
        slotGapLanguage = "en"
    }
    exit(
        SlotGapCommand.run(
            sentence: arguments[index + 1],
            heard: arguments[index + 2],
            term: arguments[index + 3],
            language: slotGapLanguage
        )
    )
}

if let index = arguments.firstIndex(of: "--word-vector") {
    guard #available(macOS 14, *) else {
        print("✗ word vectors need macOS 14 or later")
        exit(1)
    }
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --word-vector \"<sentence>\" <word> [--around] [--all]")
        exit(2)
    }
    exit(
        WordVectorCommand.run(
            sentence: arguments[index + 1],
            word: arguments[index + 2],
            around: arguments.contains("--around"),
            all: arguments.contains("--all")
        )
    )
}

// For scripts/check-retired-models.sh: the launch prune, on a folder the
// caller names. Never defaults to the app's own. `--sentence-model-loaded`
// adds what the app prunes once the 1.7B has loaded.
if let index = arguments.firstIndex(of: "--prune-retired") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --prune-retired <support directory> [--sentence-model-loaded]")
        exit(2)
    }
    let folder = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    var caches = RetiredModels.atLaunch
    if arguments.contains("--sentence-model-loaded") { caches.append(.qwenBase06) }
    for cache in caches {
        print(RetiredModels.prune(cache, in: folder) ?? "models: no \(cache.name)")
    }
    Log.flush()
    exit(0)
}

if let index = arguments.firstIndex(of: "--vector-centre") {
    guard #available(macOS 14, *) else {
        print("✗ word vectors need macOS 14 or later")
        exit(1)
    }
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --vector-centre <sentences.txt> <out.f32>")
        exit(2)
    }
    exit(WordVectorCommand.centre(from: arguments[index + 1], to: arguments[index + 2]))
}

if let index = arguments.firstIndex(of: "--tag") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --tag \"<text>\" [--lang fr]")
        exit(2)
    }
    exit(TagCommand.run(text: arguments[index + 1], language: languageList(arguments)?.first))
}

if let index = arguments.firstIndex(of: "--input-test") {
    let usage = "usage: ParrotFlow --input-test \"<field>\" <caret> [selected] [limit]"
    guard arguments.indices.contains(index + 2),
          let caret = Int(arguments[index + 2]) else {
        print(usage)
        exit(2)
    }
    let selected = arguments.indices.contains(index + 3)
        ? (Int(arguments[index + 3]) ?? 0) : 0
    let limit = arguments.indices.contains(index + 4)
        ? Int(arguments[index + 4]) : nil
    // All three are offsets or lengths into a string. A negative one traps
    // rather than misbehaving, so it is refused here and not clamped: a
    // clamped caret would print a cut nobody asked for and look right.
    guard caret >= 0, selected >= 0, (limit ?? 0) >= 0 else {
        print(usage)
        print("caret, selected and limit must not be negative")
        exit(2)
    }
    exit(InputTestCommand.run(
        field: arguments[index + 1], caret: caret, selected: selected,
        limit: limit ?? InputBox.maxChars
    ))
}

if let index = arguments.firstIndex(of: "--compose") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --compose \"<template>\" [name=value ...]")
        exit(2)
    }
    exit(ComposeCommand.run(
        template: arguments[index + 1],
        assignments: Array(arguments[(index + 2)...]).filter { $0.contains("=") }
    ))
}

if let index = arguments.firstIndex(of: "--span-test") {
    guard arguments.indices.contains(index + 3),
          let start = Int(arguments[index + 1]), let length = Int(arguments[index + 2]) else {
        print("usage: ParrotFlow --span-test <start> <length> <replacement> --find <sentinel> [--after <seconds>]")
        exit(2)
    }
    guard let found = arguments.firstIndex(of: "--find"),
          arguments.indices.contains(found + 1) else {
        print("✗ --find <sentinel> is required; it is what stops this writing into a real window")
        exit(2)
    }
    let seconds = arguments.firstIndex(of: "--after").flatMap { after in
        arguments.indices.contains(after + 1) ? Double(arguments[after + 1]) : nil
    }
    let dictated = arguments.firstIndex(of: "--dictated").flatMap { said in
        arguments.indices.contains(said + 1) ? arguments[said + 1] : nil
    }
    exit(EditTestCommand.runSpan(
        start: start, length: length,
        replacement: arguments[index + 3],
        sentinel: arguments[found + 1],
        dictated: dictated,
        seconds: seconds ?? 3
    ))
}

if let index = arguments.firstIndex(of: "--edit-test") {
    guard arguments.indices.contains(index + 2) else {
        print("usage: ParrotFlow --edit-test <needle> <replacement> --find <sentinel> [--after <seconds>]")
        exit(2)
    }
    guard let found = arguments.firstIndex(of: "--find"),
          arguments.indices.contains(found + 1) else {
        // Not a defaultable argument. Without it this writes into whatever is
        // frontmost, which during a test run is as likely to be a real window.
        print("✗ --find <sentinel> is required; it is what stops this writing into a real window")
        exit(2)
    }
    let seconds = arguments.firstIndex(of: "--after").flatMap { after in
        arguments.indices.contains(after + 1) ? Double(arguments[after + 1]) : nil
    }
    let dictated = arguments.firstIndex(of: "--dictated").flatMap { said in
        arguments.indices.contains(said + 1) ? arguments[said + 1] : nil
    }
    exit(EditTestCommand.run(
        needle: arguments[index + 1],
        replacement: arguments[index + 2],
        sentinel: arguments[found + 1],
        dictated: dictated,
        literal: arguments.contains("--literal"),
        seconds: seconds ?? 3
    ))
}

if arguments.contains("--clipboard-test") {
    exit(ClipboardTestCommand.run())
}

if arguments.contains("--landing-test") {
    exit(LandingTestCommand.run())
}

if let index = arguments.firstIndex(of: "--paste-probe") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --paste-probe <plain|markdown|html|rtf|all>"
            + " [--file <fixture.md>] [--bare] [--show]")
        exit(2)
    }
    var file: String?
    if let found = arguments.firstIndex(of: "--file") {
        // Not defaulted back to the built-in fixture. You asked to measure your
        // own document; measuring a different one and saying nothing is how a
        // matrix gets filled with the wrong numbers.
        guard arguments.indices.contains(found + 1) else {
            print("✗ --file needs a path; without one this would score the built-in fixture")
            exit(2)
        }
        file = arguments[found + 1]
    }
    exit(PasteProbeCommand.run(
        flavour: arguments[index + 1],
        file: file,
        bare: arguments.contains("--bare"),
        show: arguments.contains("--show")
    ))
}

if arguments.contains("--span-rule") {
    exit(SpanRuleCommand.run())
}

if arguments.contains("--sound") {
    let code = await SoundCommand.run()
    exit(code)
}

if let index = arguments.firstIndex(of: "--phonemes") {
    // Up to the first flag, not "everything that is not a flag" — the second
    // reading keeps `fr` out of `--lang fr` and phonemises it as a word.
    let words = Array(arguments[(index + 1)...].prefix { !$0.hasPrefix("--") })
    guard !words.isEmpty else {
        print("usage: ParrotFlow --phonemes <word> [word …] [--lang fr]")
        exit(2)
    }
    let language = languageList(arguments)?.first ?? "en"
    let code = await SoundBenchCommand.run(words, language: language)
    exit(code)
}

if let index = arguments.firstIndex(of: "--panels") {
    guard arguments.indices.contains(index + 1) else {
        print("usage: ParrotFlow --panels <notice|caution|failure|speaking|paused|alert|thinking|offer|confidence|learn|learn-long|selector|selector-long|selector-two|vocabulary|punctuation|rule|dictation|preview|microphone|keyboard|pill|update|models|setup|launch|sequence|tutorial|names|slack|hack|downloads|ready> [seconds]")
        exit(2)
    }
    let seconds = arguments.indices.contains(index + 2) ? Double(arguments[index + 2]) : nil
    exit(PanelsCommand.run(surface: arguments[index + 1], seconds: seconds ?? 20))
}

if arguments.contains("--update-install") {
    exit(UpdateInstallCommand.run(dryRun: arguments.contains("--dry-run")))
}

if arguments.contains("--update-check") {
    let after = arguments.firstIndex(of: "--after-days").flatMap { index in
        arguments.indices.contains(index + 1) ? Int(arguments[index + 1]) : nil
    }
    exit(UpdateCheckCommand.run(afterDays: after))
}

if let index = arguments.firstIndex(of: "--watch-modifiers") {
    let seconds = arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) : nil
    exit(WatchModifiersCommand.run(seconds: seconds ?? 10))
}

if let index = arguments.firstIndex(of: "--watch-taps") {
    // The configured key and delay by default, since what this answers is
    // whether the gesture works on the hotkey you actually use.
    let loaded = (try? ConfigStore.load()) ?? Config()
    let key = arguments.indices.contains(index + 1) && !arguments[index + 1].hasPrefix("-")
        ? arguments[index + 1]
        : loaded.hotkey.key
    let seconds = arguments.indices.contains(index + 2) ? Double(arguments[index + 2]) : nil
    exit(WatchModifiersCommand.taps(
        key: key, seconds: seconds ?? 10, pressDelay: loaded.hotkey.pressDelaySeconds
    ))
}

// A flag nobody claimed is a mistake, not a request to start the app. Falling
// through launched a second copy of ParrotFlow every time a check script ran an
// older binary that did not know the flag yet — four of them, one afternoon.
// What `AppDelegate` reads for itself once the app is up.
let appFlags: Set<String> = ["--preview-panel", "--preview-transform", "--empty"]
if let unknown = arguments.dropFirst().first(where: {
    $0.hasPrefix("--") && !appFlags.contains($0)
}) {
    print("✗ unknown option \(unknown)")
    print("run ParrotFlow with no arguments to start the app")
    exit(2)
}

// A terminal is not how this app should be started, and the cask now puts
// `parrotflow` on the PATH, so somebody will try.
//
// TCC credits a permission to the *responsible* process, and for a binary
// exec'd from a shell that is the terminal. Measured, and recorded in
// docs/distribution.md: on a Mac where the app held accessibility and was
// using it, launched by macOS it read `Granted` and the same bundle run from a
// terminal read `Not granted`. So a copy started this way is a menu bar app
// that cannot type, with nothing on screen to say why.
//
// All three descriptors, not just stdout. `parrotflow >log` redirects stdout
// and is still a terminal launch — checking that one alone let the case this
// exists to stop straight through. LaunchServices gives the app /dev/null for
// all three, so `open` still falls past this and starts the app.
let attached = [FileHandle.standardInput, FileHandle.standardOutput,
                FileHandle.standardError].contains { isatty($0.fileDescriptor) == 1 }
if arguments.count == 1 && attached {
    print("✗ ParrotFlow does not start from a terminal — it would hold permissions it cannot use.")
    print("  open -a ParrotFlow        start it")
    print("  parrotflow --check-config check the install")
    exit(2)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Menu bar only — no Dock icon, no app switcher entry.
app.setActivationPolicy(.accessory)
app.run()
