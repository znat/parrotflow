# Configuration

Make ParrotFlow fit how you work. Start with your hotkey and languages, then
add transforms when you have a specific change in mind. You do not need to
replace the whole configuration to change one behavior.

## Start with one change

The common settings are in **Settings…** (⌘,) in the menu bar: the hotkey,
microphones, chime, theme and accent color, logging, models, commands,
languages and activation phrases. The Transcription page lists every
transform: the pipeline, then those not in it. Drag a row to reorder the
pipeline, or between the two lists to add or remove a step. Removing a step
deletes its `when:` or `app:`; switching it off keeps it as a comment.
**New Transform…** adds a prompt, replace or script transform under
`transforms:`. A script one also gets `transforms/NAME/NAME.py`, which returns
the text unchanged until you edit it. The side panel edits a step's `when:`
and `app:` and a transform's `replace:` table. Each of these is checked before
it is written: a value that would not load, would add a problem
`--check-config` reports, or holds a regular expression that does not compile,
stays in the field with the reason under it, and the file keeps the last good
value. Esc or Restore puts the saved value back. Each
control writes `config.yaml` when it changes, and keeps its comments. A problem in the file shows as a warning at
the top of the window. Everything else is edited in the file:

1. Open **Settings…** from the menu bar and click the `config.yaml` path at the top.
2. Change the relevant setting in your existing file. Keep unrelated settings.
3. Save. The app reloads the file without a restart.
4. Validate what the app actually accepts:

```sh
/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --check-config
```

| Change | Go to |
| --- | --- |
| The key you hold to dictate | [Hotkey](#hotkey) |
| Your dictation languages | [Languages](#transcriptionlanguages) |
| Where your files live | [Files and folders](#where-things-live) |
| A replacement, script, or prompt | [Build a transform](authoring.md) |
| When a transform runs | [Pipelines](pipelines.md) |
| Local or remote prompt models | [Models](#models) |
| Sounds, colors, and the floating pill | [Feedback](#feedback) |
| What is recorded or logged | [Logging](#logging) |

## Configuration reference

`~/.config/parrotflow/config.yaml`, created on first launch. Save the file and
the app picks it up immediately — no restart. `built-in/config.example.yaml` in
the repo is the same file. It carries the keys most people change; every other
key on this page works when written in, and takes the default below when it is
not.

**Validate before you trust it:** `--check-config` prints what the app would
actually use, and names anything it had to ignore. See [cli.md](cli.md).

**An old file is upgraded at launch.** When a setting is renamed or removed,
the app rewrites your file for you, after a backup.
`--upgrade-config` shows the change first. See [`version` and the upgrade at
launch](#version-and-the-upgrade-at-launch).

**A key no setting reads is warned about.** The parser skips a key it does not
know, so a typo used to load in silence. `--check-config` now names each one by
its full path, and suggests the closest key:

```
  ⚠ feedback.sounds: not a setting. Did you mean "sound"?
```

It is a warning, not an error. The config still loads and runs, and the key
does nothing.

**Autocomplete in VS Code.** The `config.yaml` path in the settings window opens VS Code when it is installed.
With Red Hat's YAML extension, VS Code completes and checks keys against a
schema. Write the schema next to the config, and again after an update:

```sh
/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --schema > ~/.config/parrotflow/config.schema.json
```

Then make this the first line of `config.yaml`. The path is relative to the
config:

```yaml
# yaml-language-server: $schema=config.schema.json
```

The app does not write `config.schema.json` for you. The dev build reads
`~/.config/parrotflow-dev/` instead.

The following is a map of the main settings, **not a paste-ready config**:
the `…` entries stand for sections explained in the reference. Start from your
existing file or
[built-in/config.example.yaml](../built-in/config.example.yaml).

```yaml
version: 7              # which upgrade the file was written for; see below

hotkey:
  key: right_command    # a bare modifier, or a character key + modifiers
  modifiers: []         # required for a character key, ignored for a modifier
  mode: push_to_talk    # or toggle
  release_tail_seconds: 0.3   # keep recording this long after you let go
  press_delay_seconds: 0.18   # hold a bare modifier this long before it counts

audio:
  output_dir: ~/.config/parrotflow/recordings
  microphones: []       # which microphone to record through, best first
  speech_gate: true     # skip clips with no speech in them
  second_opinion: true  # decode each clip twice and keep the longer decode

transcription:
  insert_mode: paste    # or clipboard
  activation_phrases: [hey parrot]
  languages: [en]       # en and fr are the supported values; the example file ships [en, fr]
  rewrite_line: true
  vocabulary: {enabled: true}   # a fixed pass, not a step — see pipelines.md
  pipeline: …           # see pipelines.md

transforms: …           # see pipelines.md

models:                 # every model, under names you pick
  gemma:
    api: ollama         # ollama | openai | anthropic — the protocol, not the vendor
    model: gemma4:e4b
    keep_loaded: true
    default: true       # what runs whatever names no model
  gpt:
    api: openai
    model: gpt-5.6-luna
    reasoning: off      # off | minimal | low | medium | high

commands:               # which model does each part of "hey parrot, …"
  router: gemma
  spelling: gpt
  catch_all: gpt        # or false, to refuse what no capability covers

updates:
  after_days: 0

feedback:
  sound: true
  overlay: true
  correct_offer: true
  theme: system          # follows macOS; or force dark / light
  primary_color: "#5F46CA"

logging:
  text: true    # ~/Library/Logs/ParrotFlow.log
  audio: false  # keep each dictation's recording on disk
  spans: true   # one timeline per dictation, rotating at 64 MB
```

## `version` and the upgrade at launch

```yaml
version: 7
```

`version:` says which upgrade the file was written for. A file without it is
version 0. This build writes version 7, and `built-in/config.example.yaml`
starts with it.

**At launch, before it reads the config,** the app applies every upgrade above
the file's version, in order. It edits lines, so your comments and your order
stay. Then it:

1. checks that the upgraded file loads;
2. keeps the old file beside it, as `config.yaml.bak-v<old version>-<yyyy-MM-dd>`,
   for example `config.yaml.bak-v0-2026-11-05`. If that name is taken, it adds
   `-2`, then `-3`;
3. writes the new file, with the new `version:` line;
4. writes the diff to the log and shows one notice: `config.yaml upgraded to
   version 7: … The old file is config.yaml.bak-v6-2026-12-08`.

An empty `config.yaml` is upgraded too.

**A failed upgrade changes nothing.** If the upgraded file would not load, the
file is left untouched and loads as it did before. The notice says
`config.yaml was not upgraded —` and why. `--check-config` lists the upgrades
still pending.

**A newer file is left alone.** A `version:` higher than the app knows is read
as it is and never rewritten. The notice then reads `config.yaml was not
upgraded — config.yaml is version 8, and this app knows up to 7. Read as it
is`.

**See the change first.** `--upgrade-config` prints the version change, what
each upgrade does and a diff, and writes nothing. `--write` makes the change,
after the same backup. See [cli.md](cli.md#--upgrade-config).

```sh
/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --upgrade-config
/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --upgrade-config --write
```

| Version | What the upgrade changes |
|---|---|
| 1 | Sentence repair becomes the `sentence_repair` transform. The `transcription.sentence_repair:` block goes, or `transcription.interpret:`, with its comment paragraph and its commented option lines. So does every step that names either, written `- sentence_repair`, `- stage: sentence_repair` or `- {stage: sentence_repair, …}`. The transform is added to `transforms:` if it is missing, and `- transform: sentence_repair` becomes the first step of `pipeline:`, unless the list already has it. A config with no `pipeline:` gets one with this one step. A block that said `enabled: false` still gets the step: delete the line to turn it off. Two comments the shipped config carried about the old order are reworded, where they still read as shipped. See [pipelines.md](pipelines.md#sentence-marks-a-pause-put-there). |
| 2 | A built-in script declares what its envelope needs on its own `parrotflow:` line. In each transform whose `command:` is a built-in script, a `returns:`, `parse:` or `readings:` line that holds the value an older example wrote for that script goes, and the script's line applies. So `disfluency` moves from `parse: true` to `parse: vectors`, which also runs the tree cutter. Any other value stays, since you chose it. A trailing comment on a removed line stays on its own line. See [pipelines.md](pipelines.md#what-a-script-declares). |
| 3 | `claude:` becomes `voice:`. Its `folders:` become `agents.claude`, and `codex: true` becomes `agents.codex`, holding the old `codex_folder`. `codex:`, `codex_folder:` and the comments above them go. Every other key moves across as it is. A file with both `claude:` and `voice:`, or with `folders` or `codex` in a one-line `{…}`, is not upgraded: rename it by hand. See [`voice`](#voice). |
| 4 | The voice is off by default and the config says so. A file with no `voice:` section gets the example's one, with `enabled: false`, in place of the commented `# voice:` block the example used to carry, or at the end. A `voice:` section without `enabled:` was on, so it gets `enabled: true`. See [`voice`](#voice). |
| 5 | The voice lines the example shipped in version 4 are replaced, where they are unchanged. `local_voice: alba` and `# speech: openrouter-tts` become `local_voices:` with six PocketTTS voices, and commented `speech:` and `speech_voices:` lines. The commented `openrouter-tts` model becomes `remote-voice`, with Gemini 3.8 Flash-Lite. Nothing else changes: a `local_voice` you kept still goes first. See [`voice`](#voice). |
| 6 | The `model_names` transform writes AI model names with their version and size: "Quinn 3.52 billion" becomes `Qwen 3.5 2B`. A pipeline that runs a number stage (`dates_en`, `numbers_en`, `dates_fr` or `numbers_fr`) gets `- transform: model_names` above the first one, with the example's comment, unless the list already has it. A commented `# - transform: model_names` line counts: it stays as it is. The transform is added to `transforms:` if it is missing, above `dates_en`, or at the end. A pipeline with no number stage is not changed, since you chose no digits. |
| 7 | `join` fits the text to what is already in the field: a space after "Done.", no capital and no full stop in the middle of a sentence. A pipeline with steps gets `- input` and `- transform: join` with `when: input.ok` at its end, with the example's comments. An `input` step already listed stays where it is, and only `join` is added. A pipeline that already names `join`, even in a comment, keeps it as it is. The transform is added to `transforms:` if it is missing, below `disfluency`, or at the end. An empty or missing `pipeline:` is not changed. Naming `input` turns the field read on even with `context_spelling.enabled: false`, and the log then holds up to 20 characters either side of the caret. Delete the two steps to keep it off. See [pipelines.md](pipelines.md#join-which-fits-a-clip-to-the-box-it-lands-in). |

## Where things live

| | |
|---|---|
| Config | `~/.config/parrotflow/config.yaml` |
| Transforms | `~/.config/parrotflow/transforms/<name>/` — one folder each |
| Recordings | `~/.config/parrotflow/recordings` — empty unless `logging.audio: true`, and moved by `audio.output_dir` |
| Trace | `~/.config/parrotflow/recordings/trace.jsonl` |
| Timeline | `~/.config/parrotflow/recordings/spans.jsonl` — one per dictation, rotating at 64 MB; off with `logging.spans: false` |
| Log | `~/Library/Logs/ParrotFlow.log` — off with `logging.text: false`; `<dir>/logs/` under `PARROTFLOW_CONFIG_DIR` |
| Meeting transcripts | `~/Documents/Meetings`, one folder per meeting — moved by `meetings.notes_dir` |
| The built-in transforms | `~/.config/parrotflow/transforms/built-in/` — refreshed from the app on every launch, not yours to edit in place |
| Voice prompts | `~/.config/parrotflow/voice/<name>.md` — yours, replacing the built-in; the built-in copies are in `voice/built-in/`. See [Prompts](#prompts) |
| Models | `~/Library/Application Support/ParrotFlow/models/` — `ParrotFlow Dev/models/` for the dev build |
| Term portraits | `~/Library/Application Support/ParrotFlow/portraits-<model>-<layer>-<centre>.json` — a cache, rebuilt from `vocabulary-uses.yaml` |

**A launch removes the models this version no longer reads.** From its own
models folder only, and only these names with their `.lock` files:
`qwen3-embedding-0.6b-4bit` (the old word vectors, 335 MB) and
`modernbert-base-64`. `qwen3-0.6b-base-4bit` (the old sentence model) goes
once the app has loaded the 1.7B sentence model, so a machine always has one
of them. A command-line run never removes it.
Nothing else in the folder is touched. A folder whose lock another process
holds, an older build still downloading into it, is left for the next launch.
The log names each folder removed and its size. A failure is logged and the
launch goes on.

The menu bar item shows the current state and offers *Settings…*, the
settings window, and *Finish Setup…*, which is there while a permission is
missing or eSpeak NG is not installed. The settings window opens the files:
the `config.yaml` path at its top opens the file, and **General → Files** has
the config folder (`vocabulary.yaml`, `transforms/` and `voice/` too), the
recordings (the wavs, if `logging.audio` is on, and `trace.jsonl`) and the log.
The file and the config folder open in VS Code if it is installed, and in
whatever the system would otherwise use if it is not. See [`logging`](#logging).

### A folder per transform

A transform named `X` owns `transforms/X/`. Everything belonging to it lives
inside, so it can be written, scored and handed to someone else as one thing:

```
~/.config/parrotflow/
  config.yaml
  transforms/
    built-in/                # every shipped example — the app's, refreshed
      disfluency/            # on every launch, not yours to edit in place
        disfluency.py
        cases.yaml
      join/
        join.py
        cases.yaml
    slack_mentions/          # yours; slack_mentions.py is written once
      slack_mentions.py      # on first launch and never touched again;
      cases.yaml             # the roster of names and handles is inside it
```

That folder is both where the transform's files are looked for **and the
working directory its command runs in** — which is what pays for the extra
directory. A script can open `roster.json` as a bare relative path, so the
folder is self-contained: copy it to another machine and it works.

A bare name is only ever looked for in that folder. A path with a directory in
it — `command: built-in/join/join.py` — may also name a file
elsewhere under `transforms/`, which is how the config that ships points every
transform that uses a shipped example at the one copy in `transforms/built-in/`
instead of a copy per transform. The working directory still does not move: a
shared script runs in the folder of whichever transform called it, so it reads
its own data files from `__file__` rather than by bare relative name.

`transforms/built-in/` is the app's folder: refreshed from the copy that ships
every time ParrotFlow starts, so an edit made there does not survive the next
launch. The refresh also removes a file this version no longer ships, so an
example a past version installed and this one dropped or renamed stops
resolving through its old `built-in/...` path instead of quietly going stale.
`transforms/<name>/` is yours: nothing here ever writes it, and nothing in it
is ever overwritten. To change a shipped example, copy its folder from
`transforms/built-in/` into `transforms/<name>/` and point `command:` at the
bare name there.

`transforms/built-in/` used to be `transforms/examples/`. On launch, the app
moves the folder and rewrites `examples/...` paths in `config.yaml` to
`built-in/...`. It only rewrites a path that names a shipped file. A path that
still says `examples/...` elsewhere, like in a `--pipeline` fixture, keeps
working.

Beyond that there is no flat alternative to fall back to: a `command:` that
names neither a file under `transforms/` nor anything the shell can find on
`PATH` is reported by `--check-config` as a fault, rather than failing quietly
once per transcript. Writing the path out in full — `transforms/slack/slack.md`
— names the same file, because people write both.

The dev build keeps its own copies of all of these; see
[development.md](development.md).

## `hotkey`

**Bare modifiers**, used alone: `right_option`, `left_option`,
`right_command`, `left_command`, `right_control`, `left_control`,
`right_shift`, `left_shift`, `fn`. `modifiers` is ignored for these.

**Character keys:** `a`–`z`, `0`–`9`, `f1`–`f20`, `space`, `return`, `tab`,
`escape`, `delete`, arrows, `home`, `end`, `pageup`, `pagedown`, and
punctuation (`comma`, `period`, `slash`, `semicolon`, `quote`, `backslash`,
`leftbracket`, `rightbracket`, `minus`, `equal`, `grave`). These need at least
one modifier from `command`, `control`, `option`, `shift` (aliases `cmd`,
`ctrl`, `alt`, `opt`) — macOS won't hand out a bare character key system-wide.

If a combo is already owned by another app, registration fails and the menu bar
item says so. Pick another one.

### `release_tail_seconds`

Keeps the mic open after you let go, because the hand is faster than the mouth
and the last syllable lands after the key is up. Push-to-talk only. Raise it if
endings still get clipped, `0` to stop the moment you release.

### `press_delay_seconds`

A bare modifier is never really bare. ⌘ is the front half of every shortcut in
every app. ⌥ is a live character key on most non-US layouts — on the French
layout it types `#`, `{`, `|` and `~` — and everywhere it is ⌥← to jump a word
and ⌥⌫ to delete one. Taken at face value, every ⌘S opened the mic.

So a bare modifier has to be held **alone** for this long before it starts a
dictation, and anything else arriving while it is still down — a key, a click,
a scroll, a second modifier — drops the dictation it started. That happens
silently: you pressed ⌘S to save, and a notice about a dictation you never
started would be an apology for something you were not supposed to see.

The wait costs nothing. `release_tail_seconds` exists because the hand beats
the mouth on the way *up*; there is no matching problem on the way down, since
nobody starts a word within 180 ms of pressing the key. Raise it if a shortcut
still slips through, `0` to start on the down edge as before.

Bare modifiers only — a `⌃⌥Space`-style combo is unambiguous by construction
and goes through Carbon, which swallows it.

Keys and clicks are seen through a global event monitor, which needs
Accessibility. Without it only the second-modifier check works, and the log
says so at launch.

### Bare modifiers want push-to-talk

On `toggle`, right ⌥ would start recording every time you used it to type an
accented character. Hold-to-talk is the mode that makes sense for these; it's
also why apps in this category gravitate to `fn` or a right-hand modifier.

### Tap it to bring the offer back

One key, three lengths. The tap means "me"; what you do next says what.

| Gesture | What happens |
|---|---|
| **Hold** | Dictate. Unchanged. |
| **Tap** | The pill comes back, with its commands on it |
| **Tap, then hold once the panel is open** | Speak an instruction — any command, not just the chips |

A tap is a press shorter than `press_delay_seconds`. The pill comes 0.4s after
the tap and takes 0.18s to unfold. Hold before it has fully opened and you get
a new dictation, not an edit, so a double press by mistake still dictates.

| What is selected | What the gesture is about |
|---|---|
| A selection, anywhere | Those words, and the pill appears under them |
| Nothing | The last dictation, and the pill stays where it was |

**A hold on the open panel speaks the whole catalogue.** The chips are a short
list; what you say is routed the way `"hey parrot, …"` is routed, so it reaches every
transform and the catch-all besides — with no phrase to remember, because the
key already said it was an instruction. The pill says **editing the selection**
or **say an edit** while you hold, and ⎋ cancels.

**And no router.** A key said this was an instruction, so the question the
router exists to answer — *was that even an edit?* — is already answered.
What is left is which tool, and that is decided without a model:

1. Does the sentence contain the name of one of your transforms, or one of the
   words its `say:` lists? Then run it. No model call at all.
2. Otherwise the catch-all takes the whole sentence as its specification. One
   model call.

Never two waits in a row. Often none. `"hey parrot, …"` keeps the router,
because that one is *found* in a sentence and really does have to guess.

Step 1 is not an optimisation, it is what keeps the rest of your catalogue
reachable. The catch-all is a prompt. A `command:` script and a `replace:`
table are not, so nothing can stand in for them — "flag this" sent to the
catch-all does not file your text, it rewords it. `say:` is how a tool named
`slack_mentions` gets reached by someone saying "use our slack mentions".

`scripts/check-keyed.sh` scores this against `tests/keyed-cases.yaml`, with no
model and in about a second.

**It applies in place**, whatever the transform's `confirm:` says — the same
rule a chip on the pill already follows. The target was named on the pill
before you spoke, ⎋ was live the whole time you were speaking, and
`"hey parrot, undo"` puts the substitution back. A preview after all three is
a question that was answered before it was asked. `"hey parrot, …"` still
previews: that command is *found* in a sentence rather than declared by a key,
so being wrong about it is a real possibility.

A bare tap waits 0.4s before the pill appears, because that is how long it
takes to find out whether a hold is coming. Nothing waits on a pill; the
dictation path is untouched.

The selection wins because it is what you are pointing at now, and it is the
only target the tap can have in an app ParrotFlow has never written into:
select a paragraph in Word, tap, and press a chip's letter.

This is why the offer's six seconds are not a deadline. It is not kept on
screen against the chance that you want it — you ask for it again.

**Over a selection the pill says which words**, in the highlight they wear in
the field, with the chips under them and one line under those:

    Edit  ▏things that turned out not to matter▕
       F Fix grammar    S Terse
        or hold ⌥ and say what to change

Shown rather than described. The doubt is never whether there is a selection —
it is which words are about to change, and no wording is as exact as the words.

**Holding while _that_ pill is up speaks the edit**, with no tap first. There a
hold cannot mean "start a new dictation": the pill is on screen pointing at
words and asking what to do about them, and talking over it would be answering
a question with a different sentence.

Only that pill. The offer after a plain dictation carries no such row and
nothing on screen offers the gesture, so holding there starts the next
sentence, exactly as it always has.

**Select what it just wrote and the pill comes back on its own**, with no key
at all. All or part of it — select three words out of a sentence you dictated
and those three words are the target.

Only for words ParrotFlow wrote, in the field it wrote them into, and only
while they are still the last thing it wrote. Every other selection gets
nothing, because selecting text is mostly how you copy it, delete it or type
over it, and a surface that appeared each time would be wrong far more often
than right. It never appears twice for the same words either: the pill returns
when you *select* something, not while you have something selected.

It costs no polling. A selection is made by a drag, a shift-arrow or ⌘A, so the
question is asked at those three moments and never in between.

**`Vocabulary` is left off the pill for words nothing here dictated.** The
panel behind it maps what was *heard* to what it should be, and there is no
hearing behind a paragraph somebody else typed — a rule taught from their typo
would fire on your own future dictations, correcting a mistake the decoder
never made. Every other chip is a rewrite and applies to any text, so they
stay.

**Bare modifiers only.** A `⌃⌥Space`-style combo goes through Carbon, which
delivers the press on the down edge and swallows the keystroke, so there is no
short press left over to claim: a tap there is a dictation, and a brief one.
At `press_delay_seconds: 0` there is no tap either, for the same reason.

Nothing is summoned while a dictation is recording or still decoding. On
`toggle` the key is what stops a recording, and a stop that came out short is
still a stop.

`--watch-taps` says which edge each press comes out as — see
[cli.md](cli.md). The case worth checking by hand is that ⌘S prints nothing.

## `transcription.insert_mode`

`paste` types the transcript into the app you are in and needs the
Accessibility permission. `clipboard` copies it and needs no permission at all;
you press ⌘V. See [permissions.md](permissions.md).

**With no cursor in a field, neither one types.** A Finder window, a video, a
page you are reading — they are frontmost and they have nowhere to put a
sentence, and a ⌘V sent there does whatever that window makes of it. So the
pill leaves the app icon out while you talk, which is the warning, and when the
transcript arrives it goes to your clipboard with a notice saying where it went.
Terminals are the exception: what they show macOS is a screen rather than a
field, so they are recognised by name and always counted as somewhere to write.

**If you move, it copies rather than pastes.** A transcript arrives seconds
after you stop talking — a decoder, then whatever the pipeline runs — and the
paste goes to whatever is in front by then. Dictate an instruction into one
terminal pane, switch to the next while it works, and it used to land in the
wrong session.

So the field is checked against the one you dictated into, and a transcript that
no longer has a home there goes to the clipboard with a notice instead. It does
not try to put focus back: that would mean asking an app to restore a pane and
trusting it to, which is a guess. The clipboard is not a guess.

This is a comparison of the focused element, so it catches a move between panes
of the same app, which is the case that actually happens.

If the field cannot be read at all — a busy app that does not answer in time —
that counts as moved and the transcript is copied. Not knowing is not the same
as knowing it is fine, and a transcript on your clipboard is recoverable in a
way that one typed into somebody else's window is not.

## Bullets, bold and links

A transcript that carries a Markdown **list, heading, code block or quote**,
over more than one line, reaches an app that takes it as real formatting rather
than as `**stars**`. Inside it, bold, italic, code spans, a real second level of
bullets, numbered lists and links all survive.

A single line qualifies too, but only for a **link written out as
`[words](url)`** or a **code span** — `[the PR](https://…)` and
`` `user.name` ``. Emphasis on a single line does not: `Call **Dana** about it`
is pasted as you said it, markers and all. That is deliberate — see *What counts
as formatting* below.

**Slack only, so far.** It is the one app measured. Every other app gets plain
text, byte for byte as before. There is nothing to configure and nothing to
turn on — the app is either measured or it is not, and an unmeasured one is
never sent markup it might show as tags. Plain text also rides along beside
every rich flavour, so an app that takes neither still gets the sentence.

**Nothing turns speech into Markdown yet.** This is the delivery half. It
carries what a transform already emits, so a prompt of yours that returns a
bullet list lands as a bullet list. Dictating *"bullet point call the client"*
does not, and that is separate work.

### What counts as formatting

Two ways in.

**Block structure** — a list, a heading, a code block, a quote — spread over
more than one line.

**Or a link or a code span, on any number of lines.** Both take characters a
speaker only produces on purpose: brackets, parentheses, backticks. A transform
that emits `[#123](https://…)` means it. Scanned over 1355 lines of the case
files, there were no links at all and the only two code spans were a transform's
own output.

It is the **syntax** that counts, not what the link says. `[https://x](https://x)`
is deliberate even though its words are its address. A bare URL the parser
noticed on its own is not, however it reads — accepting those would send a whole
sentence as markup for mentioning an address.

**Or emphasis you asked for.** Asterisks, and not inside a word — which is what
a transform turning *"start bold … end bold"* into markup produces. Underscores never
count, and neither does an asterisk inside a word. Those are the two ways
ordinary dictation trips over emphasis:

| dictated | would have become |
|---|---|
| `use the __init__ method` | bold "init", underscores gone |
| `we need __slots__ on that class` | bold "slots" |
| `multiply a*b*c and check the result` | an italic *b*, the asterisks gone |
| `rate is 3*4*5` | an italic *4* |
| `1. Draft 2. Review` | a numbered list |

Each loses characters you said, and `__init__` is a word a developer dictates.
All of them stay exactly as you said them. What separates them from `**Dana**`
is the delimiter and the position: underscores, or an asterisk pressed against a
letter. Nothing you dictate produces a word wrapped in loose asterisks unless
you asked for it.

### Measuring your own app

An app of yours that takes formatting and is not on the list can be measured.
Put the fixture on the clipboard and paste it in yourself:

```sh
/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow --paste-probe all
```

Then score seven things: bold, italic, code, bullet, nested bullet, numbered
list, and the link — twice, once for its words and once for the URL behind
them. [cli.md](cli.md) has the flags,
[proposals/formatted-paste.md](proposals/formatted-paste.md) has the table to
fill and what promoting an app costs.

Adding one is a line in `AppProfile.swift` today, so it needs a release. Making
it a config setting is [#197](https://github.com/znat/parrotflow/issues/197).

## Escape stops a dictation

Press ⎋ while recording, or while it is transcribing, and the dictation ends.
Nothing is written.

It works with the hotkey still held, which is the point of it: in push-to-talk
the key is down for the whole sentence, and letting go is what commits the
recording. Say the wrong thing and you can stop before it lands.

With `logging.audio: true`, a recording that is cancelled is still kept in your
recordings folder — it is where you go to hear what the app heard, and the
moment you most want that is the moment you cancelled. It is simply never
transcribed. With `logging.audio` at its default of `false`, the clip is
discarded like any other.

Cancelling during transcription cannot make the decoder stop sooner. The model
call is not interruptible. What it guarantees is that nothing is written when it
finishes.

Escape is not swallowed. The app you are typing into still sees it, which is
usually what you want when you are stopping a dictation into a terminal.

## `transcription.languages`

Not passed to the speech model — Parakeet transcribes multilingually by itself
and reports no language back. The list is what ParrotFlow uses to work out
which language a transcript was in, so naming only what you actually speak
makes that more accurate, and it selects the correction prompt written for that
language. One entry means no detection runs at all.

Most spoken first: the first entry is the fallback for transcripts too short to
judge, under four words. Supported values are `en` and `fr`.

## `transcription.activation_phrases`

Say one of these instead of dictating and what follows is an instruction:
"hey parrot, make that a bullet list". An empty list disables spoken commands.
The default is `[hey parrot]`, and it is not in `built-in/config.example.yaml` —
write the key in to change it.

One **mid-sentence** turns the rest into an instruction about the words before
it, in the same breath. Any phrase in the list does that, so a second one is
worth adding if it is easier to say inside a sentence than at the start of one:
`activation_phrases: [hey parrot, by the way parrot]`. See
[corrections.md](corrections.md).

## `transcription.rewrite_line`

Terminals only. Their accessibility value is a picture of a screen rather than
an editable buffer, so the only thing that writes there is keystrokes: the input
line is cleared with ⌃A ⌃K and retyped corrected. Destructive by nature, which is
why it is a setting — but it is checked rather than hoped, and a clear that
cannot be read back is a refusal rather than a guess.

Everywhere else — a field, a browser, Slack, Outlook — edits a range directly and
never touches this. It used to be the fallback for those too, which is how a
correction ended up appended to the end of a line instead of replacing a word in
it: ⌃K clears nothing in a composer, and the paste that followed landed on the
end of what was still there.

## `transcription.vocabulary`

One pass reads the decoder's own output, so it cannot be reordered. It is a
settings block rather than a `pipeline:` line, it runs before the list, and
`enabled: false` is the only way off.

```yaml
transcription:
  vocabulary:
    enabled: true
    sound_below: 0.85      # how close a run of words must sound to a term
    asks: true             # ask before typing a name the judge is unsure of
    packs: [developer]     # vocabulary files read beside vocabulary.yaml
```

`near_misses` and `by_sound` are also keys here, both on by default. They are
not everyday settings: they exist so a bench can switch off one way of opening
places and score the rest, which is why `built-in/config.example.yaml` does not
write them out.

**The term judge decides every place.** The term judge is a 20 MB adapter on
the sentence model. A place is a span the pass found: a learned `heard:`
spelling, an `expect:` spelling, a near miss, a sound match, or several terms
that share the heard word. At or above `term_judge_write` (0.7) the term is
written. At a place a learned `heard:` spelling opened, the term is written at
or above `term_judge_taught_write` (0.05) instead. Below `term_judge_leave`
(0.02) the heard word stays. Between the two, the pill asks.

Nothing else writes or refuses a place. The word lists, the slot's part of
speech, the two tests that read the sentence, the small-word refusal, the
spelling-lesson rule and the lowercase rewrite of a refused span used to decide
some places before or after the judge. They are gone, because none of them
prevented a wrong write. Measured on one speaker's real dictations with the
v2.1 adapter:

- The word lists wrote a heard word they had never seen, without asking. On
  584 labelled places from learned spellings they wrote 143: 140 meant the term
  and 3 were mixed. The judge at 0.7 writes 93 of them, asks about 38 and
  leaves 12. On 85 labelled places from `expect:` spellings and sound they
  wrote 8: the judge leaves the one wrong write, writes 6 and asks about 1.
- The slot's part of speech refused 14 places on the first set and 4 on the
  second, none of them labelled a wrong write. Of those the judge could be
  matched to, it leaves 15, asks about 1, and writes 1 right term.
- The spelling-lesson rule reverted a word followed by "spells". On the four
  lessons in `tests/judge-cases.yaml`, the judge writes none: two are spoken
  commands, which skip the stage, and it asks about the other two.
- The small-word refusal is off by default and refused nothing at
  `sound_below: 0.85` on either set.
- The two tests that read the sentence did not act in this measurement: the
  test config held no term uses, so the portrait had nothing to read.

**With no judge answer, every place keeps the word that was heard.** It is the
case with `term_judge: false`, before the adapter has loaded, when it
could not be downloaded, when a `v1` step has no `v1` adapter, and when the
judge fails in the middle of a dictation. The judge writes nothing then, and
the pill asks about no place. The log says why. The app does not download an adapter that cannot answer the
step.

**A learned spelling opens a place.** A `heard:` entry under a term's
`pronunciations:` used to write the term wherever that spelling stood, so
`Claude` heard as "cloud" also turned "the cloud bill went up" into "the Claude
bill went up". Now a learned spelling writes nothing by itself. Each place it
matches goes to the judge like any other. Two kinds of rule still write, and
the judge is never asked about them: a spelling that differs from its term only
in capitals, `claude` for `Claude`, and a pattern. They open no place.

**A learned spelling writes at 0.05.** After one correction, the term is right
at most places its learned spelling opens. The judge reads only the sentence and
does not know that. Measured on 544 labelled places from learned spellings in
one speaker's dictations, with the v2.1 adapter:

| write cut-off | right writes | wrong writes | asks |
|---|---|---|---|
| 0.7 | 291 | 2 | 113 |
| 0.05 | 387 | 4 | 15 |

Clear context still wins: a place where the heard word is a plain word scores
near 0, so it stays. Every `heard:` spelling counts, whatever its `from:`. The
measured places came from `from: correction` and from entries with no `from:`.
`expect:` spellings, near misses, sound matches and group places keep
`term_judge_write`. With `v1`, `term_judge_taught_write` is `term_judge_write`
unless written.

**An `expect:` spelling opens a place too.** A term can list the spellings the
recogniser is expected to write for it, for example from text-to-speech tests.
A list is for every language. A map gives a list per language:

```yaml
terms:
  Claude Code:
    expect: [clawed code]
  Gin:
    expect: {en: [jin], fr: [djinn]}
```

Each spelling opens a place exactly like a learned spelling, and never writes
by itself. Matching ignores case, a trailing plural or possessive `s` ("jins", "jin's"), and a French `l'`
or `d'` before the word. A spelling of several words matches across the
spaces between them.

Measured on 85 hand-labelled places in one speaker's dictations (27 meant the
term, 58 the plain word), with spellings that 6 text-to-speech voices gave at
least twice. Measured while the word lists still wrote unseen words, `expect:`
raised the right writes from 14 to 19 and made 1 wrong write. With the judge
deciding every place, those 85 places get 18 right writes, 1 wrong write, and 8
questions (2 term, 6 plain word). It opened 2 places outside the labelled ones, and the
judge asked about both. On 447 other dictations of the same speaker it opened
21 new places: 16 left as heard, 3 asked, 2 written. One write was wrong:
"next" expected for `Nuxt`, over "next JS". A spelling that is an ordinary
word costs places like that one.

Some spellings are refused, and `--check-config` names each one. A spelling of
one letter. A spelling made only of small function words of its language: "est"
expected for `Gin` opened a place in most French sentences. A list for every
language is refused when it is small words in English or in French. A spelling
that is the term itself, or another listed term: the rival places cover that.
A spelling two terms expect. A shape that is not a list or a map of lists is
ignored, and the term still loads. The app never writes `expect:`. Learning a
correction writes `heard:`, as before.

**`also_a_word:` says what the term means as an ordinary word**, one line per
language: `Stripe: {also_a_word: {en: a long narrow band of colour}}`. The app
loads it and checks it, and nothing else reads it yet. A judge prompt line with
it did not rank places better than the definition alone. A language the app
does not dictate in, an empty line or a shape that is not a map is ignored,
and `--check-config` names it. The term still loads.

**`packs:` loads vocabulary files beside `vocabulary.yaml`.** The app reads a
pack and never writes to it. An entry is the name of a built-in pack, or the
path of a pack file of your own, starting with `/` or `~`. A pack file has the
same format as `vocabulary.yaml`, and only its `terms:` are read.

```yaml
transcription:
  vocabulary:
    packs: [developer, ~/team-terms.yaml]
```

`developer` is `built-in/vocabulary/developer.yaml`: about 550 public tech terms
(languages, frameworks, databases, cloud services, AI tools), each with a
`definition:`, `also_a_word:` where the name is also a word, and `expect:`
spellings where text-to-speech showed a mishearing.
`scripts/build-vocabulary-pack.py` built it from data that is not in this
repository.

**Your own entry for a term wins, key by key.** A term in a pack and in
`vocabulary.yaml` is one term, whatever the case of its name, and it is spelled
as `vocabulary.yaml` spells it. A key your entry writes wins. A key it leaves
out or leaves empty comes from the pack. The renderings of both are kept: `pronunciations:` and
`heard:` lists are joined, yours first. So learning keeps working on a pack
term. A correction writes `pronunciations:` into `vocabulary.yaml` as usual,
and the pack's `definition:` and `expect:` still apply. When two packs list a
term, the earlier pack wins the same way.

The result reads exactly as if the pack had been copied into
`vocabulary.yaml`. `--check-config` says how many terms each pack brought, and
how many of them `vocabulary.yaml` also lists. A name that is not a built-in
pack, or a file that cannot be read or does not parse, is named as a problem.
The rest of the vocabulary still loads. The app reads a pack of your own when
`config.yaml` or `vocabulary.yaml` changes, not when the pack file does.

The defaults follow `term_judge_prompt`. With `v1` both are placeholders, 0.9
and 0.1. With `v2` they are 0.7 and 0.02, measured with the v2.1 adapter.
On the 584 labelled places above (461 meant the term, 83 the plain word, 40
mixed):

| how the stage decided | right writes | wrong writes | asked (term / plain word / mixed) | right term left |
|---|---|---|---|---|
| old gates, `term_judge_wordlist_write: 0.10` | 319 | 2 | 80 / 2 / 15 | 59 |
| old gates, defaults | 336 | 2 | 75 / 2 / 13 | 47 |
| the judge alone (now) | 289 | 2 | 111 / 2 / 16 | 59 |

The judge alone writes no new wrong word. Its cost is the right terms the word
lists wrote: 30 of them sat between 0.10 and 0.7, so they are asked now.

A cut-off you write wins over either default. The pair is checked once the
step's prompt is known. A leave above the write is a config problem, and the
judge uses the prompt's defaults until it is fixed.

**`sound_below` gates only the places sound alone opens.** That is a sound
match, a rival place, and the rival `Term:` lines in the `v2` prompt. A
learned `heard:` spelling, an `expect:` spelling or a rule opens a place at any
sound score. The default is 0.85. In tests on invented dictations of a
developer vocabulary, 0.60 caused most of the absurd proposals. At 0.85 they
went to about zero, and `expect:` spellings from text-to-speech kept 71% of the
English mishearings with 97% fewer false places.

**`term_judge_prompt` is `v2` by default.** The downloaded adapter is the
v2.1 adapter, trained on `v2`. A `v1` step needs a `v1` adapter in
`term_judge_adapter:`; without one, every place keeps what was heard. A config that wrote
`term_judge: true` with no prompt asked `v1` before and asks `v2` now, which the
download answers. `v2` writes one line per name the heard word could be, and
marks the place in the sentence:

```
Term: Groq — fast inference provider
Term: Grok — xAI's chatbot model
Sentence: Grok is Elon's model, but we use [Grok] for fast inference.
Change "Grok" to "Groq"?
```

The candidate comes first. The other lines are the listed terms spelled like
the heard word, case ignored, and the listed terms the sound matcher reaches
from it at `sound_below`. A line carries the term's `definition:` from
`vocabulary.yaml` when it has one. With `v2` a group place is judged too: one
question per member not already written there, each listing the other members.
Exactly one member at or above `term_judge_write`, and every other below
`term_judge_leave`, writes that member. Every member below `term_judge_leave`
keeps the heard word. Anything else asks.

`term_judge_rivals` (default `true`, read only with `v2`) also asks
about a heard word that is already one listed term. It opens a group place when
the sound matcher reaches another listed term from it at `sound_below`: "Grok"
with `Groq` also listed asks about `Groq`. The closest-sounding terms are
offered first, and `max_per_term` caps these places too. A listed term no other
term sounds like opens nothing. `v1` ignores the key, because it does not judge a
group place. It has a cost: on 426 dictations of a 518-term developer
vocabulary at `sound_below: 0.60`, it opened 73 places in 66 of them and added
98 questions. It wrote nothing, and 3 of its 4 questions to the person were
about a word that was already right. Write `false` to turn it off.

`term_judge_clause_cut` (default `true`, read only with `v2`) shortens the
sentence the judge reads. The judge reads the one sentence
that holds the place. With this key, that sentence ends at the first clause
joiner after the place: `, and`, `and`, `but`, `so`, `then`, `;` or ` — `,
case ignored. Everything before the place stays. The sentence keeps its own end
mark. So "Deploy on Versal and then tomorrow we'll go hiking." is read as
"Deploy on [Versal]." With the key off, the judge leaves that place at P(yes)
0.0008, because the everyday talk after it reads as plain speech.

The joiners are listed per language, and only English has any. French is not
cut, because no French list has been measured. The language is the one
detected for the dictation, so French that reads as English gets the English
cut. The measured version also cut French at `;` and ` — `. This one does not.

Measured with the v2.1 adapter:

- On 544 labelled places from learned spellings in one speaker's dictations,
  13 more terms were written (95% CI +4 to +22), with no new wrong write.
- On 780 places from public speech, 6 more plain words were written (CI −1 to
  +13, inside the noise), 14 fewer places were asked, and the English AUC fell
  by 0.017 (CI −0.031 to −0.003).
- On 12 invented places with an everyday tail after a joiner, 11 terms were
  written instead of 1.
- It also cuts away an everyday tail that proves a plain word. Of 5 invented
  places like "I picked up the prism and the light made a rainbow", 2 were
  written.

A joiner before the place is not cut, and neither is a tail joined by
"before", "while", "although" or a bare comma. It also goes on a
`- stage: vocabulary` line.

`term_judge_memory` (default `true`) makes the judge remember your answers.
Each time you answer the pill, or correct a term by hand,
`vocabulary-uses.yaml` keeps the sentence: yes when the term belonged there,
no when the plain word did. Typed rows (`from: seeded`) do not count.
With this key, the judge's verdict on a place reads those answers for the
place's term:

- All the term's answers count when they all agree and the heard word is not
  an ordinary word. An ordinary word is one `--word-gate <heard> <term>`
  calls `open`.
- Otherwise only the answers whose sentence shares a neighbour word with the
  place count. The neighbour words are the nearest noun, proper noun, verb,
  adjective or adverb left and right of the place, read in its clause on the
  heard spelling. The term and the heard spelling are never a neighbour.
- At least two counted answers that agree, and none against, move the verdict
  one step. An ask becomes a write or a leave. A write the answers refuse, or
  a leave they confirm, becomes an ask. A verdict is never turned straight to
  its opposite.

An ask leaves the place as it already stands until you answer. With
`asks: false`, or a pill you dismiss, that is what stays: for a learned
spelling, a write the memory turned into an ask keeps the heard word.
A place shared by several terms is left as judged. The log says each move and
its reason, such as `judge memory: "Versal" -> Vercel ask -> write (history 3 yes / 0 no)`.
Measured on 544 corrected places from one speaker, replayed in time order
with the clause cut on: wrong leaves fell from 52 to 30, wrong writes stayed
at 5, and asks rose from 33 to 48. It also goes on a `- stage: vocabulary`
line. `--judge-memory-replay` replays it on labelled places
(see [cli.md](cli.md)).

`term_judge_ordinary_leave` (default `true`) stops the pill from asking about
ordinary words. It runs after the judge and after
`term_judge_memory`, and is independent of it. An ask becomes a leave when all
of these hold:

- Every word heard at the place is an ordinary word of the dictation's
  language, and one of them has two letters or more. "quand" is ordinary in
  French; "T S" is spelled, not said. A word is split at hyphens, and an
  elided prefix of one or two letters is split off, so "qu'en" is "qu" and
  "en". A longer word before the apostrophe stays whole: "cloud's" is not
  ordinary, as wordfreq counts it.
- The heard word is not the term with other capitals or spaces: "stripe" for
  `Stripe` still asks.
- The place is not a learned `heard:` spelling.
- You never confirmed the term at that heard spelling: no row of
  `vocabulary-uses.yaml` for the term, from a correction or a pill answer,
  has that `heard:`. Typed rows (`from: seeded`) and counters do not count.

A write stays a write, and a place shared by several terms is left as judged.
The ordinary words are those wordfreq counts at least once per million words
(Zipf 3.0) in that language, in `built-in/data/ordinary-<lang>.txt`. A
language with no list has no ordinary word. The log says each move, such as
`ordinary word: "quand" -> Qwen ask -> leave (ordinary in fr, never confirmed)`.
Replayed on one speaker's dictations in time order, it removed 8 of 11 French
asks (7 answered with the plain word, 1 never answered) with no term answer
lost, and 23 of 63 English asks (16 plain, 7 never answered) at the cost of 5
of the 25 asks answered with the term. The replay had no learned-spelling
condition: one of the 7 unanswered English asks is a learned spelling today,
which the rule keeps. It also goes on a `- stage: vocabulary` line. `--ordinary-leave` runs it
on invented places (see [cli.md](cli.md)).

`term_judge_adapter: <folder>` loads a local adapter in place of the download.
Its `adapter_config.json` must name the sentence model in `base_model` and
`base_revision`, and `adapters.safetensors` must be there to read; no sha256
is checked. A folder that fails either is refused, `--check-config` fails on
it, and every place keeps what was heard. Both keys also go on a `- stage: vocabulary` line.

```yaml
transcription:
  vocabulary:
    term_judge: true
    term_judge_prompt: v2
    term_judge_adapter: ~/models/term-judge-v2
```

`topk_places` (default `true`) opens one more kind of place. A word is
doubtful when Parakeet gave its least sure letter piece a probability under
0.95. At each doubtful word, every spelling of your terms, cut into
at most eight of Parakeet's word pieces, is scored over that word's audio
frames with Parakeet's own top 64. When the best
term scores within 3 nats of the word that was written, the word becomes a place
for that term, unless another place already covers it. If an earlier stage
changes how often that word appears in the text, the place is dropped. The term judge decides
it like any other place.

Your terms are those in `vocabulary.yaml` and in packs listed by path. A term
that only a built-in pack lists is never scored, and neither is a term with
`floor: off`. On a replay of 8,801
dictations, terms the person lists wrote 45 right and 2 wrong. Built-in pack
terms the person never says wrote 67 right and 64 wrong. `--check-config` says how many terms it scores and names up to ten.

It reads clips of 15 s or less. It skips a decode that a padded retry, a second
opinion or a long-pause splice replaced. The log and the trace say when it
skipped, and why. It costs about 45 ms to read the clip again, plus about 15 ms
per doubtful word. It also goes on a `- stage: vocabulary` line.

A definition is a few words in `vocabulary.yaml`, beside the other keys of a
term. Only `v2` reads it.

```yaml
terms:
  Vercel: {definition: hosting platform for web apps}
  Kaelin:
    definition: person, data scientist
    pronunciations:
      - heard: Kaylin
```

A definition that holds ` — `, a newline or a square bracket would break the
prompt's lines, and a list or a map is not text. Either is ignored, the term and
the rest of the file still load, and `--check-config` names it. `--check-config` also says how many terms have a definition.

**Keys of the old gates are read and do nothing.** `gate`, `slot_gate`,
`portrait`, `slot_floor`, `lowercase_refused`, `refuse_small_words`,
`term_judge_wordlist_write`, `term_judge_wordlist_leave` and `gate_sentence`
still load, whatever their value, here, on a `pipeline:` step or in
`vocabulary.yaml`. `--check-config` names each one and says it does nothing.

**Two keys moved out of `vocabulary.yaml`.** `sound_below` and `asks` are
person-chosen switches, and they were sitting in the file the app writes, under
a header telling you not to edit it. They belong here now. The old spelling is
still read, so an install that has one keeps its value, and `--check-config`
names each one and says where to write it.

**An old `pipeline:` keeps working.** A list that still names `- vocabulary`
is read as "on". The pass runs at the head whatever position the line was
written in, any options on the line are carried into the block, and
`--check-config` says the line can go. `when:`, `unless:` and `app:` on that
line are dropped: there is no step left for a condition to sit on.

**`transcription.sentence_repair:` is gone.** Sentence repair is the
`sentence_repair` transform now, the first step of `pipeline:`. See
[pipelines.md](pipelines.md#sentence-marks-a-pause-put-there). A config that
still has the block, `transcription.interpret:`, or a `- sentence_repair` or
`- interpret` line fails `--check-config`. The app upgrades it at launch. See
[`version` and the upgrade at launch](#version-and-the-upgrade-at-launch).

## `transcription.replacements` is retired

It held two kinds of rule and neither belongs there now.

A name the recogniser mangles goes in `vocabulary.yaml`, where the `vocabulary`
stage matches it and then has a model read the sentence before keeping it —
"Versailles" is sometimes the castle, and only something reading the sentence
can tell.

A mechanical rule — a deletion, a regex template — goes in a transform's
`replace:`, which needs no such review and already takes regexes, deletions,
`{{lists}}` and `when:`/`app:` conditions:

```yaml
transforms:
  - name: fillers
    description: delete hesitation sounds
    replace:
      "": ['/[,]?\s*\b(?:u+m+|u+h+|erm+|hmm+)\b[,]?/']
```

Nothing was left in the middle, which is why the table went. A rule that needs
judging is a name; a rule that does not is a transform. `--check-config`
refuses the old key and says this.

## `lists`

Word lists, written once and named. A pattern refers to one as `{{name}}`:

```yaml
lists:
  determiners: ["the", "a", "an", "le", "la", "les", "un", "une"]

transforms:
  - name: dotted
    description: spoken dotted paths as code
    replace:
      '$1.': ['/\b(?!(?:{{determiners}})\b)(\w+) dot (?=\w)/']
```

`{{determiners}}` becomes the words as a regex alternation, longest first —
otherwise `colon` sitting earlier in the list eats `semi colon`. It works in
`replacements:` and in any `replace:` transform.

`--check-config` refuses a name nothing defines, and a list defined with no
words in it, and says which rule named it. If one reaches the app anyway it is
left as the literal `{{name}}`, so the rule matches nothing — an emptied
alternation matches everywhere, and a guard that silently stops guarding is the
worse of the two failures.

`lists` is a reserved name. The words are published under `lists.*` before any
stage runs, so a transform declared with that name would write over them. It is
dropped where transforms are assembled, and `--check-config` says so — the same
treatment an entry with no body gets. `text`, `app`, `bundle_id`, `language`,
`instruction`, `asr`, `vad` and `vocabulary` are reserved for the same reason.

A transform that is a program reads the same words from
`ctx["vars"]["lists"]["determiners"]`, joined by `; `. So one list serves a
table and a script, and adding a language is adding words here.
A script always finds `lists.abbreviations`: the built-in list when you write
none. A `replace:` pattern does not; `{{abbreviations}}` needs the list written.

**Quote every entry.** `on`, `no` and `off` are booleans in YAML 1.1, which is
what the check scripts in `scripts/` parse with. An unquoted `on` reaches them
as the word `true`, so the list silently stops holding the word you wrote.

The lists are not split by language. A pattern can merge English and French
into one alternation where the words do not collide.

## `commands`

Which model does each part of a spoken command. The router matches what you
said to a capability; `spelling` and `catch_all` are two of the things it can
pick, which is why all three bind together.

| Key | What it decides | Default |
|---|---|---|
| `router` | "hey parrot, …" — the call you wait on with the pill on screen | the default model |
| `spelling` | reading a rule out of "Tasmin spells T A S M E E N" | the default model |
| `catch_all` | an instruction no capability covers; `false` refuses them | the default model |

Keep `router` local for as long as you can. It runs on every "hey parrot", it
is timed in tenths of a second, and it sees every word you say.

`spelling` is the opposite case. It runs only when you ask, and reading loose
capitals out of speech is the job a small local model is worst at — so it is
the first one worth pointing somewhere bigger.

There is no entry for the `vocabulary` stage. The term judge decides every
place, on the local sentence model, and a place it does not answer keeps what
arrived. See
[pipelines.md](pipelines.md#the-name-stage). `review:` on that step named the
model that used to decide; it is read and does nothing, and `--check-config`
says so.

There is no `enabled:` key any more. A config that defines no `models:` calls
no model, which says the same thing and cannot fall out of step with itself.

## `models`, and pinning

`keep_loaded: true` pins the model in RAM at launch. Ollama otherwise drops it
after five minutes idle and the next command waits for a reload — measured
**6.7 s cold against 1.5 s warm**, so in practice almost every correction paid
for one. The cost is the model sitting in memory for as long as the app runs:
9.6 GB for `gemma4:e4b`. On a 16 GB Mac, turn it off. On 32 GB, do not. It is
an Ollama setting; the other protocols have nothing to pin.

`default: true` marks the model everything falls back to — a `prompt:`
transform that names none, and any binding left unwritten. With one model it is
implied. With several, exactly one must claim it: none and more than one are
both refused rather than guessed at.

## `models`

Every model this config can reach, under a name you choose. The name is the
only thing a transform mentions.

```yaml
models:
  gpt:
    api: openai
    model: gpt-5.6-luna
    endpoint: https://api.openai.com/v1
    reasoning: off
    timeout_seconds: 30

  claude:
    api: anthropic
    model: claude-sonnet-5
    reasoning: off

  fast:
    api: openai              # Ollama's own OpenAI surface, same server
    endpoint: http://localhost:11434/v1
    model: gpt-oss:20b
```

| Key | What it is |
|---|---|
| `api` | The protocol: `ollama`, `openai` or `anthropic`. Not the vendor — everyone else speaks one of the three. |
| `model` | The model id, as that provider spells it. |
| `endpoint` | Where to send it. Left out, the default for the protocol. |
| `api_key` | Where the key is — see below. Omit it for the keychain. Not needed by `ollama`. |
| `reasoning` | `off`, `minimal`, `low`, `medium` or `high`. |
| `temperature` | Sent only if you write it. The reasoning models reject it. |
| `max_tokens` | Replaces whatever budget the caller worked out. |
| `timeout_seconds` | How long before the transcript is let through untouched. |
| `keep_loaded` | Ollama only. |
| `params` | Put into the request body untouched — see below. |

### `reasoning` is one ladder

Five rungs that mean the same thing everywhere. Each protocol maps them to
whatever it actually has:

| | `off` | `low`, `medium`, `high` |
|---|---|---|
| `ollama` | `think: false` | `think: <rung>` |
| `openai` | `reasoning_effort: none` | `reasoning_effort: <rung>` |
| `anthropic` | thinking disabled | adaptive thinking, `effort: <rung>` |

`minimal` is OpenAI's own rung; on Anthropic it is sent as `low`. A provider
with no such knob gets nothing extra in the body rather than an error.

Reasoning text never reaches your document. `reasoning_content` is not read,
Anthropic thinking blocks are skipped, and a `<think>` block inlined into the
answer is cut out — which some OpenAI-compatible servers do.

### `params` reaches everything else

Merged into the request body last, unchecked. It is what makes a provider this
app has never been run against usable without a new release:

```yaml
  deepseek:
    api: openai
    endpoint: https://api.deepseek.com/v1
    model: deepseek-chat
    params:
      top_p: 0.9
```

A key here replaces whatever the envelope worked out under the same name, and
`null` **removes** it:

```yaml
    params:
      reasoning_effort: null    # this server has no such field
```

That is the way out of any field this app sends by default and a given server
refuses. One special case is handled without it: naming `max_tokens` removes
the `max_completion_tokens` that goes out by default, for a server that only
knows the older name.

### Where the key comes from

Leave `api_key:` out. A model whose `api` is not `ollama` and which names no
key reads your keychain, and nothing about the key goes in `config.yaml`:

```yaml
models:
  gpt:
    api: openai
    model: gpt-5.6-luna
```

The first time the app loads a config like that, it asks for the key and puts
it in the keychain. Declining is fine — the model stays unusable, a transform
naming it declines with your transcript untouched, and the menu says so until
you add one. From a terminal:

```
ParrotFlow --set-key gpt              # prompts, and does not echo
printf '%s' "$KEY" | ParrotFlow --set-key gpt
ParrotFlow --set-key gpt --forget
```

The key is read from stdin, never from an argument, so it stays out of `ps` and
out of your shell history.

Keys are stored under the service `ParrotFlow`, or `ParrotFlow Dev` for the dev
build, with the model's own name as the account. The dev and release apps
therefore never see each other's keys, the same split as `~/.config/parrotflow`
and `~/.config/parrotflow-dev`.

**Keychain access follows the code signature.** The installed app is signed and
keeps its access across upgrades. A `swift build` binary is not, so macOS asks
you to allow it — once per build, because an unsigned binary's identity changes
every compile. Use `file:` during development if that gets tiring.

`api_key:` still takes a reference for the setups that need one:

| Written | Read from |
|---|---|
| *omitted* | the keychain, for any `api` but `ollama` |
| `keychain` | the keychain, said out loud |
| `env:OPENAI_API_KEY` | the environment |
| `file:~/.config/parrotflow/openai.key` | that file, trimmed |
| anything else | taken as the key itself |

ParrotFlow launches from Finder, which hands it none of your shell's
environment — so `env:` works for `--pipeline` and `--eval` and is empty in the
app. `file:` is the form that works in both. A key written in full works too,
and `--check-config` announces it as plain text in your config every time.

### Naming one on a transform

```yaml
transforms:
  - name: terse
    description: shorten text without losing anything it says
    model: gpt
    prompt: |
      …

  - name: plan
    description: turn what I said into a short plan
    model:
      use: gpt          # a name from `models:`
      reasoning: low    # gpt is `off` by default; this prompt gets to think
      max_tokens: 800
    prompt: |
      …
```

The mapping form may change `reasoning`, `temperature`, `max_tokens`,
`timeout_seconds` and `params` — the settings of one call. It may not change
`api`, `model`, `endpoint` or `api_key`: a different connection is another
entry in `models:`, not an override buried in a transform. Writing one there is
refused by name.

A name nothing defines falls back to the default model rather than failing.
`--check-config` refuses it by name — a typo should cost you the model you
meant, never the sentence.

### Failing open

Every way a model call goes wrong leaves the transcript exactly as it arrived:
no key, an expired key, a rate limit, a timeout, a dead network. This is the
same rule Ollama has always had here, and a cloud model needs it more, not
less.

## `updates`

One call a day to GitHub's release API — no account, nothing about you, nothing
about what you dictate.

The number is a waiting period, not a frequency: `-1` never asks, `0` offers a
release the day it is published, `7` only offers one that has existed for a
week. `0` is the default.

A wait has a point — a bad release is one that gets noticed and pulled, and a
week of distance means your Mac never saw it. Set `after_days: 7` if you want
that; the default takes the release the day it ships.

When one is offered you get a panel with the release notes and three answers:
**Update and restart**, which downloads, checks and replaces the app; **Skip
this version**, which never offers that version again; and **Later**. A dev
build offers the install command instead of the button — see
[distribution.md](distribution.md#updates).

## `commands.catch_all`

Do what was asked even when no transform description matches: "hey parrot, use
the 24 hour clock". A remark that was never an instruction is still refused,
and you see every result before it replaces anything. `false` goes back to a
fixed menu of transforms; a model name runs it on that model.

It was `free_form: true` at the top level. It is here because it is one of the
router's answers rather than a setting of its own, and because it is the case
that most deserves its own model — the free-form prompt is where a small local
one is measured at its ceiling.

## `audio.output_dir`

Where recordings and `trace.jsonl` go. Defaults to
`~/.config/parrotflow/recordings`, beside `transforms/` and `vocabulary.yaml`,
so there is one folder to know about rather than two. Not in
`built-in/config.example.yaml`: write the key in to move it.

The dev build uses `~/.config/parrotflow-dev/recordings`, like everything else
it keeps separate. `PARROTFLOW_CONFIG_DIR` moves this too, so a check script
running the binary against a config in `/tmp` writes its trace there and not
into yours. It moves the log to `<dir>/logs/` the same way.

Recordings are off by default — see [`logging`](#logging). What is normally in
this folder is one trace file.

## `audio.microphones`

Which microphone to record through, best first. The first entry that is plugged
in wins.

```yaml
audio:
  microphones:
    - Studio Display Microphone
    - Nathan's AirPods Pro
    - MacBook Pro Microphone
```

**The menu writes the first one.** A config that has never carried this setting
gets a list the first time the microphone menu is opened: everything attached,
with the one already being recorded through at the top. Nothing about which
microphone is used changes — what changes is that it is written down, so moving
the default in System Settings no longer moves ParrotFlow. Prune it from the
menu; a virtual device like `ZoomAudioDevice` is a microphone as far as CoreAudio
is concerned, and it is not one you want to fall back to.

`microphones: []` means the opposite, and is what `Follow the System Setting`
writes: follow the system, deliberately. It is left alone. The key missing
altogether is the only thing that seeds.

An entry is what System Settings calls the device, or CoreAudio's UID for it,
or a fragment of the name: `AirPods` reaches `Nathan's AirPods Pro`. Case is
ignored. An exact match wins over a fragment, so a device actually called
`Display Audio` does not lose to one called `Display Audio (2)`. Two microphones
answering to the same name is what the UID is for — `--microphones` prints both.

**Only this app moves.** ParrotFlow opens the device it wants for itself and
leaves System Settings alone. Zoom keeps using whatever it was using, and the
default input device is still whatever you set it to.

**It follows the hardware.** Plug the first microphone in and the next dictation
is on it; unplug it and the next one is on the second entry. Nothing waits for a
relaunch, and nothing changes during a dictation — a device arriving mid-sentence
does not take the microphone away from the sentence.

**From the menu bar.** The `Microphone · …` row unfolds into the list. Each entry
can be moved up, moved down, removed, or made the one recording right now;
anything else plugged in is listed underneath and joins the top of the list when
you pick it. `Follow the System Setting` empties it again. Every one of those
writes this setting, so the file and the menu never disagree.

Run `--microphones` to see what is attached and the exact names to type.

## `audio.speech_gate`

Skips clips with no speech in them, so a key pressed by accident costs nothing.
Gated on speech being *present*, not on how much — a one-word dictation is a
real one.

## `audio.second_opinion`

Decodes the clip a second time, with silence added at both ends, and keeps that
decode when it reaches further into the audio than the first one did. On by
default: every dictation pays about 100ms so that the ~2% that lose words stop
losing them. Set it to `false` to keep the 100ms. A config written from an
older template carries `second_opinion: false` explicitly and keeps it.

**What it fixes.** Parakeet predicts a token and a duration at every step — how
many encoder frames to skip before it looks again. A frame is 80ms and the
model may skip 4 of them, so one prediction can pass over 320ms of audio
without examining it. Words inside a skipped span are never seen. They are not
mis-heard; they are not looked at. The result is a dictation that quietly loses
its ending, or loses words mid-sentence. Measured rate: 3 of 150 random live
dictations, about 2%.

**Why a second decode and not a check.** Nothing in the output says a span was
skipped, because the decoder leaves no record of frames it never examined. Five
signals were measured over the archive — the timing gap to the last speech, how
much of the speech span the words cover, tokens per second, decoder confidence,
and the longest stretch of detected speech with no word on it. All five put the
broken clips inside the healthy distribution, and on the last one the broken
clips score *better* than the median healthy clip. Padding the clip moves the
speech against the frame grid, so a different set of frames gets skipped. That
is the only thing that finds it.

**When the second decode wins.** Three guards. It has to reach further into the
clip than the first pass did, it has to say everything the first pass said in
order before it says anything new, and it has to actually add words.

The first two are shared with the long-pause retry. The second is what stops a
recovered ending being paid for with a silently rewritten opening. It also
refuses some genuinely good recoveries. That is the trade: nobody re-reads the
part that was already right.

The third guard is this setting's own. A decode that says the same words is
still a different decode — a different token split, different casing — and
swapping one in buys nothing. Over 60 archived clips it was the only thing the
second opinion ever did, on 2 of them: "RXV" for "RX V", and "red rock roadmap"
for "Red Rock Roadmap". With the guard in, those 60 clips come back identical
with the setting on and off.

Two pads are tried, so two decodes can clear all three guards. The one that
recovered the most words wins. Reach cannot separate them — a word running past
the end of the clip is clamped back to the clip's length, and on a short clip
every decode lands there.

**What it costs.** Two padded decodes — 0.5s and 1.0s of silence, the same
ladder the empty-decode retry uses — run at the same time as the first pass,
each on its own decoder. The model weights are shared, so the extra memory is
about 12MB per decode, not another copy of the ~1GB model. Measured on a 1.86s
clip, release build, 9 runs each: 138ms median for the first pass alone, 238ms
median for all three together. One decode costs about 140ms, so running them
one after another would cost roughly three times as much.

Needs `speech_gate`, which is what reads the clip as samples. With the gate off
this setting does nothing, and `--check-config` says so. Clips too long to fit
one decoder window with the padding on are left to the first pass.

## The microphone

Whatever the system input device is, picked in System Settings. There is
nothing to set here: the app follows that choice, the menu bar names the device
in use, and `--check-config` prints it.

**A Bluetooth microphone costs you words, and the app says so once.** AirPods
and most headsets record over a Bluetooth voice profile. That profile carries
less of your voice than a wired mic does, its noise reduction mutes quiet
pauses and soft consonants, and the wireless delay makes the recogniser drop
words in fast speech. What you see is a transcript missing its trailing words,
with nothing on screen to say why.

So a notice appears in the bottom right after a dictation, saying which
microphone it is and to use the built-in one instead. *Why* opens the three
reasons; *Got it* dismisses it. It is said once for as long as you stay on that
microphone — not at launch, when you are not dictating and it would be advice
about nothing, and not every time, which is nagging. Dictate on another
microphone and come back to this one and it is said again: that is a decision
being revisited.

The microphone it names is the one that recorded the words, read when the
recording starts. Change the input device while a transcript is still coming
back and the notice still talks about the microphone you actually used.

The transport is what is asked about, not the name. A list of brands is wrong
the day somebody buys a headset nobody thought of, and the transport is the
thing that costs you the words.

## `feedback`

`sound` is the chime when a transcript lands. `overlay` is the pill that shows
the mic is hot. Both on by default; the pill is the only thing on screen that
says recording is happening, so turning it off is a real choice.

**The start chime means the microphone is sending**, not that the key was
registered. It used to play as soon as the audio graph was running, which is
before the device delivers anything — 330 ms before it, measured cold on one
machine — so it invited you to speak into a gap that never reached the clip.
Wait for the chime and the first word is recorded. A press that captures
nothing plays nothing, and the menu bar says so instead.

`sound_volume` is how loud the chimes are, from 0 to 1, on top of system
volume. Default 0.3. The macOS system sounds are mixed to be heard once, as an
alert; dictation plays them several times a sentence, and at 1.0 that is a lot
of chime for something you already know happened. Set it to 1.0 for the alert
level. Values outside the range are clamped.

**Where the pill appears.** Next to the place your words are about to go, so you
can see where they are headed before you have said any of them. Where the app
will not say where that is, it sits at the bottom of the screen instead. That is
where it always used to be.

A terminal that will not say where its caret is still shows its input line, and
the pill goes under that. In Ghostty this works at a shell prompt with history,
in a split, and in Claude Code. When no input line can be found, the pill goes to
the left edge of the pane, a few rows above its bottom.

A rewrite that lands says nothing. The text is the confirmation — it changes
where you are already looking, with the pill sitting under it — so a notice
would be describing what you just watched happen. A chime plays and the log
records it. Every way of *not* landing still speaks: nothing to change, the app
refused the edit, the words went to the clipboard instead.

A transform that could not run at all says so on the pill for a few seconds. One
with a `failed:` of its own says that instead, as a taller pill with a bar
draining over it: Markdown, 30 seconds, a click copies a code block, and the
pointer on it stops the clock. See
[pipelines.md](pipelines.md#failed-or-saying-what-to-do-about-it).

`correct_offer` is what the pill does after a dictation. It stays where it
is and names what can be done to the words, one chip per command:
`Vocabulary` first, then every transform with `offer: true` — see
[pipelines.md](pipelines.md#offer-and-key-or-getting-on-the-pill).
`Vocabulary` opens the teach-a-word panel over what was just dictated; a transform rewrites it
straight away, with no preview.

**After every dictation, not only one that landed in a field.** A word the
recogniser got wrong is worth fixing whether or not the sentence reached a text
field. A dictation that ended on the clipboard — focus moved, nowhere to type,
`insert_mode: clipboard`, or no Accessibility grant — gets the same offer, and
what a command produces goes back to the clipboard. So the ⌘V you were about to
press pastes the corrected version. The notices those endings used to put on the
pill are in the menu bar now, under the parrot.

Only over the dictation itself. Copy something else while the panel is open, or
while a transform is running, and the clipboard is yours rather than the
dictation's — the result is not written over it, and the menu bar says so.

| | Does |
|---|---|
| a chip's letter — `V`, `G` | Runs that command |
| a click on a chip | Runs that command |
| a click anywhere else | Dismisses, and reaches whatever you clicked untouched |
| any other key | Dismisses, and reaches whatever it was headed for untouched |
| `esc` | Dismisses |
| `↩` | Dismisses, and reaches the app underneath untouched |
| the dictation hotkey | Starts the next dictation, exactly as before |

It fades rather than vanishing. It stands at full strength for four seconds,
thins out over the next two, and then it is gone. The keys, the click, and the
chips work the whole way down — the fading only says how long is left. Putting
the pointer on the pill stops the clock, and taking it off starts the six
seconds again. Any of the endings above takes the pill at once.

**The letters are taken from every app for those six seconds.** The pill
never holds keyboard focus, so it swallows a chip's own letter system-wide or
it does not get it at all. Only that bare letter runs a command — a letter
with a modifier on it is somebody else's shortcut and is left alone, `⌘C`
still copies and `⇧G` still types a capital G. Every other key you press ends
the offer instead, the same as clicking anywhere but the pill does, and is
passed straight through: it still lands wherever it was headed. So a dictation
followed straight away by a sentence starting with `V` or `G` runs a command
on that first keystroke — the offer is up, and that is still its letter — but
every keystroke after it is safe, because the offer is already gone. Pick a
chip's letter with that in mind: one you are unlikely to start a word with
right after dictating.

Off by setting it to `false`. Then no key is taken at any time.

### `confidence` — how sure the decoder was

Off by default. Set `feedback.confidence: true` and the offer carries the
sentence you just dictated above the chips, one colour per word: white where
the decoder was sure, then amber, then scarlet where it was not.

It needs `correct_offer`. There is no offer to draw it on without one.

**There is no published threshold this could be read against.** Parakeet gives
one probability per token and documents nothing about what a value means.
NVIDIA's own guidance for NeMo is that a raw probability is a weak correctness
signal and that the operating point has to be found on your own data. So the
colours are anchored on percentiles of the archive in `trace.jsonl` — the
median word scores 0.995 and 68% sit at 1.0, so a ramp over the raw 0–1 scale
would paint the whole sentence white. White is the top 75% of words, amber is
around the bottom 10%, scarlet is the bottom 1%. Those numbers came from one
person's voice and one microphone; `docs/cli.md` has the `jq` for measuring
your own.

Under the sentence sits one number: the decoder's own confidence for the whole
utterance, printed raw. It is `ASRResult.confidence`, the mean over the tokens,
the same value a pipeline condition reads as `asr.confidence` and the same one
`trace.jsonl` records.

It takes the same three colours as the words but not the same numbers. A mean
over every token moves in a far narrower range than one word does: over 16,513
dictations here it runs 0.73 at p1, 0.83 at p10 and 0.93 at the median. So its
bands are the percentiles of that column — white above 0.89, amber around 0.83,
scarlet at 0.73 and below. On the word bands three dictations in four would
print white and the colour would say nothing.

Read it knowing it barely moves. Of the dictations holding a word below the
amber band, only 13% fall under its own p10. A sentence with one bad name in it
still scores near 0.93 — the word colour catches that, and this number does
not.

`theme` chooses the appearance of the floating Context surfaces: the recording
and feedback pill, the startup model panel, and the vocabulary editor. `dark`
and `light` force those literal appearances. The default, `system`, follows the
current macOS appearance. It updates when macOS changes appearance and when
`config.yaml` is saved; no restart is needed.

This does not sample or guess the background of whichever app is frontmost.
The regular titled setup window continues to follow macOS so its native controls
and permission guidance behave like a normal Mac window. Native permission
dialogs remain macOS-owned, and the release menu-bar icon remains a template so
macOS supplies its contrast automatically. The one-time blue menu callout keeps
its fixed branded palette.

Anything except `dark`, `light`, or `system` is reported by `--check-config`
and falls back to `system`; the rest of `feedback` still loads.

`primary_color` sets the Context accent used by the pill's voice meter,
selected choices and actions, and by the startup screen. Write one six-digit
sRGB colour as `#RRGGBB`; the default is Context indigo, `#5F46CA`. The light
appearance uses that colour directly when it has enough contrast. The dark
appearance keeps its hue and lifts it only as far as needed to remain visible
on graphite. The neutral greys do not follow it. Warning and error colours
stay amber and scarlet, regardless of the primary colour.

A malformed value is reported by `--check-config` and the app safely uses the
default indigo. Saving `config.yaml` applies a valid replacement immediately;
no restart is needed.

A grey word is one with no reading at all: nothing the decoder said became it.
That happens where a stage inserted a word — the question mark a punctuation
pass added, a sentence a prompt rewrote whole. It is rare: 19 dictations in
15,394 have one. A word the vocabulary or a substitution *replaced* is not
grey — it takes the score of the decoded word it replaced, because that is the
same piece of audio, and a name corrected from a shaky decode is exactly the
word worth colouring.

The pill grows to hold the sentence: up to 640pt wide and three lines, then it
truncates. That is a lot of pill after every dictation, which is why this is
off unless you ask for it. It is worth turning on for a while to learn which
words your own dictation is weak at, and turning off again.

### `low_confidence` — when the words may not be your words

On by default, unlike `confidence`. A dictation that went fine costs nothing.

```yaml
feedback:
  low_confidence:
    sentence: 0.80   # the decode was poor overall
    word: 0.50       # and it holds a word this bad
```

When both trip, the pill comes up amber — washed ground, amber rim — and
carries one line above the chips: `This may not be what you said`, then
the word. The colour is the signal. The line says what it means.

It needs `correct_offer`. It does not need `confidence`: the coloured sentence
and the score are a separate, off-by-default view for tuning, and the warning
is meant to work without them.

**Both, not either.** Each threshold alone is noise. A mean over every token
stays high through one mangled name — over 16,640 dictations here, one where
the vocabulary pass had to fix a name scores a median 0.931 and one where it
did not scores 0.931, identically. And one low word is ordinary: a fifth of all
dictations hold a word under 0.40, usually a clipped `the` or a trailing `uh`
that changes nothing. What is worth stopping for is a decode that is poor
throughout *and* holds a word the decoder could not place.

At the defaults that is 3.9% of dictations on this machine — about one in 26.
The earlier either-one rule was 21.8%, better than one in five.

| | rate |
|---|---|
| `sentence: 0.85`, `word: 0.50` | 11.0% |
| `sentence: 0.80`, `word: 0.50` | 3.9% |
| `sentence: 0.80`, `word: 0.40` | 3.2% |
| `sentence: 0.75`, `word: 0.50` | 1.1% |

Zero for either turns the warning off.

**The reflex Return is held.** For 1.5 seconds after a warned dictation lands,
a bare Return is taken instead of typed: the pill turns scarlet and says
`Enter held · check what was written, then press it again`. The one after it
goes through.

```yaml
feedback:
  low_confidence:
    hold_return: 1.5   # seconds; 0 lets every Return through
```

The number is what makes this a guard rather than a mode. What it catches is
the Return already on its way down as the words land, before anything has been
read. Past a second and a half, pressing Return is a decision — the warning is
still on screen, and the key goes through anyway.

Four more things bound it. It only arms on the 3.9% of dictations that raised
the warning. It takes one key and disarms itself as it takes it, inside the
tap, so nothing downstream can hold a keyboard even if it hangs. It only takes
a bare Return — `⌘↩`, which is how most chat apps send, goes straight through.
And it cannot outlive the offer: the tap is destroyed with the pill.

It rides on the same `CGEvent` tap the offer's letters use, so it needs Input
Monitoring in System Settings. Without that grant the tap is created and fed
nothing — the log says so at every offer, and Return simply works as usual. A
terminal with Secure Event Input on blocks it the same way.

Set it to `0` to keep the warning and let every Return through.

**Words the vocabulary pass wrote do not count.** A substituted word carries the
score of the decode it replaced — see `confidence` above — and that score is low
by definition, because a shaky decode is what made the pass fire. Measured here,
38.8% of the words substitutions replaced were under 0.60 against 9.9% of words
generally. Without this rule the warning would shout loudest about the names the
app has just fixed for you.

Worth knowing: at the defaults this rule changes nothing. All 651 warnings in
the archive fire either way, because a decode poor enough to be under 0.80
always holds a second bad word besides the substituted one. Loosen `sentence`
to 0.90 and it starts to matter — 117 warnings suppressed there.

**It cannot catch a confident mistake.** Confidence says how sure the decoder
was, not whether it was right. The same archive has the vocabulary pass
correcting words the decoder scored 0.987 and 1.000. A low score is good
evidence something is wrong; a high one is not evidence anything is right.

## `meetings`

Where meeting transcripts go, whether the audio is kept, and who can be
named. For now only the command line records a meeting: see
[cli.md](cli.md#meeting-transcripts).

```yaml
meetings:
  notes_dir: ~/Documents/Meetings   # one folder per meeting
  keep_audio: false                 # true keeps audio.m4a beside the transcript
  people:                           # read after the personal people.yaml
    - ~/code/acme-api/.parrotflow/people.yaml
```

Each meeting gets a folder named `<date> <time> <title>`, for example
`2026-12-16 1400 Weekly API sync/`. It holds:

| File | What it is |
|---|---|
| `transcript.md` | Markdown with YAML front matter: `title`, `date`, `start`, `end`, and `speakers`. You and Claude read this one. |
| `segments.json` | Word timings, speaker regions and one voiceprint per speaker. The app reads this one, to rename speakers later. |
| `audio.m4a` | Only with `keep_audio: true`. Stereo: your microphone on the left, the call on the right. |

`speakers` maps each label to a person's key: their email, else
`<file>/<id>`, like `personal/nathan`. `S1: me` is your microphone until you
name yourself. Everyone else is `null` until named, by hand or by voice. See
[naming speakers](cli.md#naming-speakers).

```yaml
---
title: "Weekly API sync"
date: 2026-12-16
start: "14:00"
end: "14:32"
speakers:
  S1: me
  S2: null
  S3: null
---

**Me** · 00:00:00
Okay, let's start with the ingest job. Where are we on that?

**Speaker 2** · 00:00:04
The retry queue is what keeps falling over.
```

With `keep_audio: false`, nothing is kept. While the meeting records, the
microphone goes to a temporary WAV in `audio.output_dir`, the way a dictation
does. It is deleted when the recording stops, before transcription, even when
`logging.audio` keeps dictation clips. If the process is killed first, or the
delete fails, the WAV stays behind. System audio is only in memory.

With `keep_audio: true`, `audio.m4a` is written before transcription starts. If
transcription fails, the audio is still there.

### People files

`people.yaml` beside `config.yaml` is your personal file. It is always read
first. `meetings.people` adds more, such as one committed in a repo:

```yaml
# ~/code/acme-api/.parrotflow/people.yaml
name: acme-api
domains: [acme.com]      # new people with these emails are saved here

people:
  - id: sarah-chen
    name: Sarah Chen
    aliases: [Sarah]
    email: sarah@acme.com
```

The same email in two files is one person. The first file in the list wins.
`--meeting-name` rewrites the file it adds to in this layout, so comments in
it are lost. A people file holds names only. Voices are kept in `voices/index.json` beside
`config.yaml`, on this Mac.

## `voice`

ParrotFlow can speak what Claude Code, Codex and mini-swe-agent do and what
they answer.

### Quick start

The voice is off by default. The config has its section, so turning it on is
one word: set `enabled: false` to `true`. It then speaks Claude Code in
`~/.claude`, with PocketTTS on this Mac. At launch, and each time the config
changes, the app writes its hooks into `~/.claude/settings.json`. When it writes them, the log says
`claude hooks: installed in ~/.claude`. A folder that does not exist yet gets
no hooks, and the log says `claude hooks: ~/.claude: no such folder`. Quit and
open ParrotFlow once Claude Code has created it.

1. Restart open Claude Code sessions. Claude Code reads hooks when a session
   starts.
2. Send a prompt. While the app that session runs in is in front, you hear a
   short line on what Claude does. When the turn ends, you hear the answer
   in a few sentences, more for a long report. The first line waits for the voice on this Mac,
   PocketTTS, to download.
3. `$PF --check-config` says `claude ~/.claude` on its `agents` line.

To add Codex or mini, name them under `agents`. An agent left out is off, so
keep `claude:` too:

```yaml
voice:
  agents:
    claude:
    codex:
    mini:
```

- **Codex** (the CLI and the desktop app): the app writes four hooks into
  `hooks.json` in the Codex folder, `~/.codex` unless you moved it. Approve
  them once in Codex, under `/hooks` in the CLI or Settings > Hooks in the
  desktop app.
- **mini-swe-agent**: install the `parrotflow-mini` plugin and run mini with its
  agent class. See
  [integrations/mini-swe-agent/README.md](../integrations/mini-swe-agent/README.md).

`enabled: false` turns the voice off and takes the hooks out. A config with
no `voice:` section is off too. The flags that
install hooks by hand are in [cli.md](cli.md#coding-agents-voice).

### In detail

`agents` says which agents it listens to, and where each keeps its config:

```yaml
voice:
  enabled: true
  agents:
    claude: [~/.claude, ~/.claude-personal]   # one folder, or a list
    codex:                                    # empty: its default folder
    mini:                                     # no folder: mini speaks through a plugin
```

An agent named under `agents` is on. Its value is its config folder, or a list
of them. An empty value means its default folder: `~/.claude` for `claude`, and
`$CODEX_HOME`, then `~/.codex` for `codex`. An agent left out is off, and its
hooks are taken out of its default folder. Hooks in a folder you no longer
list stay; `--uninstall-claude-hooks --folder <dir>` takes them out. An agent
left out is not spoken, even from such a hook. Without an
`agents` key, `claude` alone is on, in `~/.claude`, as before agents had a
choice. `agents: {}` turns every agent off. Another name under `agents` fails
`--check-config`. So does a value that is not a folder or a list of folders;
that agent then uses its default folder, and the rest of the config loads.
`mini` takes no folder. A folder after `mini:` fails `--check-config`, is
ignored, and mini stays on.

This section was `claude:` before version 3. The upgrade at launch renames it:
`folders` becomes `agents.claude`, and `codex: true` becomes `agents.codex`,
with the old `codex_folder` as its value.

The app installs the hooks by itself while `enabled` is true, and takes them
out when it is false. It checks at launch and each time the config changes,
and writes nothing when the hooks are already right. The log says
`claude hooks: installed in ~/.claude` or `claude hooks: removed from ~/.claude`.

The Claude Code hooks are four entries in `settings.json` in each of its folders:
`PreToolUse`, `Stop`, `Notification` and `UserPromptSubmit`. Each one sends
a `pid=` line, an `agent=claude` line and the event to the app's socket with
`nc`, and exits in about 10 ms. It never
runs the app binary, so Claude is not held up when the app is not running,
is uninstalled, or is a build without this feature. Restart open Claude Code
sessions after the hooks are installed. A hook from an older build sends no
`agent=` line. It still works, and the app rewrites it once.

Only the entries that name this app's socket change. The dev and release apps
each keep their own, and your own hooks and other keys stay as they were. The
file keeps its permissions, and is 0600 when the app creates it. A
`settings.json` that is not a JSON object is left alone, with one line in the
log. The first copy the app changes is kept as `settings.json.parrotflow-backup`.
`$PF --install-claude-hooks` and `$PF --uninstall-claude-hooks` do the same by
hand, from the installed app.

Codex (the CLI and the Codex desktop app) is opt-in. With `codex` under
`agents` and `enabled: true`, the app writes four entries in `hooks.json` in the
Codex folder: `UserPromptSubmit`, `PreToolUse`, `PermissionRequest` and `Stop`.
Each sends an `agent=codex` line. No `codex` line takes them out. An app
opened from the Finder does not see a `CODEX_HOME` set in a shell profile, so
write the folder after `codex:` when you moved it. No folder means no Codex: the app does
nothing and does not create it. It never touches `config.toml` or `notify`.
The same rules as for Claude apply: your hooks and keys stay, the mode is
kept, a broken file is left alone, and `hooks.json.parrotflow-backup` is the
first copy.

Codex runs a new hook only once you approve it. After the app writes the
hooks, the log says `codex hooks: installed in ~/.codex; approve them once in
Codex, under /hooks or Settings > Hooks`. Open `/hooks` in the CLI, or
Settings > Hooks in the desktop app, and trust the four entries. The app never
approves them for you. Codex asks again when an entry changes: the command,
which holds the socket path (`~/Library/Application Support/ParrotFlow/claude.sock`,
or `ParrotFlow Dev/` for the dev app), its timeout or its matcher. It also asks
again when the entry moves, because Codex keys the approval by its place in the
list. A new entry goes last, so it never moves yours, but removing an entry
above it moves it. The dev and release apps are approved apart. Hooks are on by
default since Codex 0.124; `[features] hooks = false` in `config.toml` turns
them off. A `[hooks]` table in `config.toml` beside `hooks.json` runs both,
with a warning at startup.

mini-swe-agent has no hooks. It speaks through `parrotflow-mini`, a small
Python package in this repository (`integrations/mini-swe-agent`). You install
it once, by hand, into the Python environment mini runs in. The app writes
nothing for mini. The `uv` and `pipx` commands are in
[integrations/mini-swe-agent/README.md](../integrations/mini-swe-agent/README.md).
Then run mini with the plugin's agent class:

```sh
mini --agent-class parrotflow_mini.ParrotFlowAgent
# or, from a config: -c mini.yaml -c agent.agent_class=parrotflow_mini.ParrotFlowAgent
```

Add `mini:` under `voice.agents`. Without that key the app ignores mini's
events. The plugin sends four events, in the same shape as the hooks:
the task as `UserPromptSubmit`, each command before it runs as `PreToolUse`
(with the model's text before it), the wait for your approval in confirm mode
as `PermissionRequest`, and the end of the task as `Stop`, with the model's
last text as the answer. A task you type at the end of a run is a new prompt in
the same session. Each `mini` process is one session. A run that stops on its
step, cost or time limit, or on an error, is not spoken. The plugin sends to
the release app's socket, `~/Library/Application Support/ParrotFlow/claude.sock`.
Set `PARROTFLOW_SOCKET` to `~/Library/Application Support/ParrotFlow Dev/claude.sock`
for the dev app. When the app is not running, mini runs as before: each send
gives up after 0.2 s and never raises. The plugin is written against mini 2.4.6
and uses four of its private methods, so a later mini can drop events.

```yaml
voice:
  enabled: true          # false stops listening and removes the hooks
  agents:                # left out: claude alone, in ~/.claude
    claude:              # one folder per Claude Code account
      - ~/.claude
      - ~/.claude-personal
    codex:               # empty: $CODEX_HOME, then ~/.codex
    mini:                # no folder: needs the parrotflow-mini plugin
  progress: true         # short lines while the session in focus works
  explain: true          # those lines in the model's words, with the reason
  frame: true            # a glow around the speaking session's window, or a mark on its Claude app row
  model: ""              # a name under models:; empty means the default
  speed: 1.0             # the remote voice's speed, above 0; PocketTTS has none
  local_voice: alba      # the first session's PocketTTS voice
  local_voices: [alba, george, jane, michael, eve, paul]  # one per session; PocketTTS has 27
  local_placement: gpu   # where English PocketTTS runs: gpu, ane or ane-state (Neural Engine)
  progress_local: false  # progress lines on the local voice, answers on `speech`
  speech: ""             # a name under models: for a remote voice; empty = PocketTTS
  speech_voices: []      # the provider's voice names; empty: six for a Gemini model
  # speech_voice: Achird # one remote voice for every session; speech_voices wins
  speech_tone: >-
    Speak in a relaxed, friendly, natural tone, like a software engineer colleague
    collaborating with a teammate, speaking face to face. Clear and conversational,
    not performative.
  pause_key: { key: p, modifiers: [control, option] }  # pause and resume; none turns it off
  skip_key: { key: s, modifiers: [control, option] }   # skip the answer playing; none turns it off
  pause_during_calls: true  # hold the voice while another app uses the mic
  catch_up: true            # after a pause, one session's update at a time, its window in front
```

Each session takes the first voice no active session holds, and keeps it.
On this Mac, that is one of six PocketTTS voices. A `local_voice` you write
goes first in that list. `local_voices: []` gives every session `local_voice`.

`speech` sends each sentence to an OpenAI-style `/audio/speech` endpoint and
plays the 24 kHz 16-bit PCM it returns. It names an entry under `models:`,
and that entry's `model:` is the voice model: any model the endpoint serves.
OpenRouter has many. The shipped config has Gemini 3.8 Flash-Lite there,
commented out. The entry takes its key like any other model:

```yaml
models:
  remote-voice:
    api: openai
    model: google/gemini-3.8-flash-lite-tts
    endpoint: https://openrouter.ai/api/v1
voice:
  speech: remote-voice
  speech_voices: [Achird, Sulafat]   # Gemini has 30; any of them
```

Voice names belong to the provider. With no `speech_voices`, a Gemini model
gets six of Gemini's friendly, warm, casual and easy-going voices. The firm
and informative ones (`Kore`, `Charon`) sounded like announcements. Any other
model needs its provider's names in `speech_voices`. Without them no voice
name is sent, and most providers refuse that: on OpenRouter only Fish Audio
takes it. A refused sentence is said by PocketTTS. `--check-config` prints a
`·` line for it.
With a remote voice, the `model` call that shortens an answer also returns a
tone: `speech_tone`, shifted for what happened (pleased, a little sorry,
curious). It goes out as `instructions`. A recap or a short answer keeps its
own words; only the tone is asked for. A model that refuses `instructions` is
asked again without them.

A sentence the remote voice fails on is said by PocketTTS, which loads then.
The spoken text leaves your Mac, as it already does for a hosted `model`.

What it says:

- **Only in focus:** progress lines are said only for the session in focus
  (**Focus** on its pill). With no focus, you hear only answers, questions,
  plans to approve and permission prompts.
- **While Claude works:** with `explain` and a model, a short status line,
  at most 12 words: the action, then what it is for. In English it starts
  with an -ing verb ("Reading the logs for the failed push"). In other
  languages it is in the first person ("Je regarde les logs pour voir s'il
  y a une erreur"). The model gets the tool call and the last thing
  Claude wrote before it, and the command text leaves your Mac with them,
with anything that looks like a secret replaced by `<redacted>`: bearer
tokens, `*_KEY=` and `--token` values, provider keys, long opaque strings and
URL query strings. An
  explanation that takes over 5 s is dropped, since the call is likely done.
  Without a model, or when the call fails: the Bash description as a status
  ("Checking the dev app"), "Editing Config.swift", or "Looking through the
  code". At most one line every 6 seconds, and
  none while you dictate or while it is already speaking.
- **When Claude asks:** a question or a plan to approve is said at once.
- **When the turn ends:** in the desktop app, the turn's recap. It is said
  as soon as Claude sends it, before the closing message is written. Elsewhere the
  answer is cleaned (code, paths and links removed, `owner/repo#12`
  said as "PR 12 in repo") and rewritten by `model`. The spoken answer follows
  the length of the written one, and keeps the result, the state of the
  work and what you have to decide. It never says back what you just said:
  an instruction you gave is "noted", not repeated. One sentence for a one-line reply, up to
  about eight for a long report, grouped by theme. It stops near 1,000
  characters, about a minute of speech. The model reads table rows as text,
  and a reply over 24,000 characters is sent as its first quarter and its
  end. With no model, or when the call fails, the recap is said. Without
  one, the reply's summary (the lines after a "Summary", "TL;DR" or "Bottom
  line" heading) or its first two sentences, then its closing question.
- **Which session:** a line starts with the session's title, in a varied way
  ("Update from Voice highlight for chat panel:"), when the line before came
  from another active session. The title is the one the Claude app's sidebar
  shows: a name you set with `/rename` wins, then the app's name, then the one
  Claude Code wrote. It is read again at most every 30 seconds, so a rename
  is heard. A session with no title is not named by its folder or its id.
  Its reminder opens the line instead: one sentence, at most 20 words, on
  what the session is working on. A session that was quiet for two minutes
  is named again when its window is not in front. The reminder never says a
  result or a status, since the answer comes right after it. `model` writes
  it from the session's title (Claude Code's, or Codex's thread name). With
  no title, it uses the latest request, and the latest summary only to name
  the topic. A reminder over 20 words is dropped, not cut, and so is one with
  no topic to name. The pill and the Answers menu show the title too, cut at
  40 characters.
- **Which window:** with `frame`, a glow in `feedback.primary_color` sits
  around the speaking session's window and brightens with the voice. The
  window is found from the Claude process: the app it runs in (the Claude
  app, Terminal, Ghostty, VS Code…), then the window or pane you last sent a
  prompt from, else that app's only window or the one whose title names the
  project. After the app restarts, a session goes back to its window or pane
  when the same app still has exactly one there, for up to 8 hours after the
  prompt, a window move or the last restart that found it. The app keeps
  numbers only: the session id, the agent's and the app's process ids, the
  place and the time. Never the title. Under tmux there is no app above
  Claude, and no glow.
- **In the Claude app:** every session shares one window, so the speaking
  session is marked on its row in the sidebar instead. The row gets an
  outline, and a five-bar wave left of the row's own icons moves with the
  voice. When the window shows the speaking session, its chat pane, right of
  the sidebar, also gets the glow. A session whose answers wait, held by a
  pause or by a focus on another session, shows ⏸ and the number waiting at
  the same place. The row
  is found by the session's title, from the app's record of the session, so
  two sessions with the same title get no mark. A session whose row is not on
  screen (sidebar hidden, row scrolled away or in a closed group) gets the
  glow around the window instead. Each Claude window counts apart: a session
  is "in front" only while the window in front shows it, so a session in
  another sidebar row is named when it speaks, like one in another terminal.
  The log says `claude voice: Claude sidebar rows for parrotflow, redcrawl`
  when the rows found change.
  Codex in its desktop app (ChatGPT.app) is framed the same way. Codex 0.157
  and later run terminal sessions through one shared app server, so the
  process no longer tells which terminal a session is in. Then the window is
  the terminal window in front when you send a prompt, if its title names the
  project folder. Else it is the only terminal window whose title names it.
  Two such windows, or none, mean no glow and no pill. Codex writes the
  project's root folder into the title, so a session started in a subfolder
  is not found. mini runs in the foreground of its terminal, so it is framed
  like Claude, from its own process.
- **Which session, on screen:** while an answer, a notification or a
  question plays, the pill names its session: the project folder and two or
  three words about the task, like "parrotflow · fixing the glow". The words
  come from the same model call that writes the answer; before the first
  answer, they are the first words of the request. Progress lines do not
  raise the pill. Next to the name, "2 waiting" counts the lines queued
  behind it. After a pause or a dictation, the list plays as a run and the
  pill says "1 of 3" instead. **Pause** (⏸) holds the voice for every session;
  the pill then says "Voice paused", counts what waits, and stays until you
  press **Resume**. **Skip** (⏭) stops the answer and plays the next one
  waiting. "Go to session" shows only while the session's window is
  not in front. It brings its app to the front and raises its window; tabs in
  one window cannot be told apart, so the window comes up. The pill goes away
  a moment after the voice stops. A dictation always takes the pill; it comes
  back when the dictation is over. Under tmux there is no app to go to, so
  there is no "Go to session".

### Pausing the voice

While the voice is on, the menu bar menu has a **Voice** section with three
ways to pause it: **Pause until I resume**, **Pause for 1 hour** and **Pause
until tomorrow**. Tomorrow means the next 8:00, local time: before 8:00, that
is today's. While paused, the section says until when and how many answers
wait, like "Paused until 15:42 · 3 waiting", and offers **Resume**. The menu
bar icon shows the same count next to it. Answers that arrive while paused
join the list, and the list plays in order on resume.

The pill's **Pause** is the same as Pause until I resume. Resume from the
menu, the pill or the shortcut ends any pause. Pausing again replaces the
deadline. A pause survives a relaunch: one whose deadline passed while the app
was closed is over at launch. Turning the voice off and on again keeps it too.

`pause_key` pauses the voice until you resume, or resumes it. It is ⌃⌥P by
default. It takes the same `key` and `modifiers` as `hotkey`, with at least
one modifier and no bare modifier key. `none` turns it off. The menu shows it
beside the item it does. Registered only while the voice is on. When macOS
refuses it, the log says `claude voice: pause shortcut ⌃⌥P not registered`
and the menu still works. macOS does not refuse a combo another app already
holds, so pick one no other app uses. The dev and release builds share ⌃⌥P.
The log says each change: `claude voice: paused until 16:42 (menu)`,
`claude voice: resumed (shortcut)`, `claude voice: pause ended at 16:42`.

**Skip** on the speaking pill, or `skip_key` (⌃⌥S by default), stops the
answer playing now and plays the next one waiting. With nothing waiting, the
voice stops and the pill goes. During "1 of 3", Skip moves to 2 of 3. It
also stops an answer replayed from the menu. With nothing playing, it does
nothing. A skipped answer is listed under **Answers**, so **Play again**
still works. `skip_key` is written like `pause_key`, and `none` turns it off.
When macOS refuses it, the log says `claude voice: skip shortcut ⌃⌥S not
registered`. Each skip is logged: `claude voice: skipped parrotflow (pill),
2 waiting`.

`pause_during_calls` holds the voice while another app uses the mic, as Zoom,
Teams, FaceTime or a call in the browser do. The app must keep the mic open
for 2 seconds; the call is over once the mic has been closed for 5 seconds.
The answer that was playing goes back to the front at its sentence, and new
answers wait. While answers wait, the pill says "Voice paused · Zoom is using
the mic"; the menu says it too. **Resume** plays them during the call, and
that call does not hold the voice again. When the call ends with answers
waiting, the voice stays paused, and the pill says "Call over · 3 waiting"
with **Resume** and **Not now**. Not now takes the pill away; the menu and the
shortcut still resume, and the menu bar icon still counts. When nothing
waits, the voice simply goes on. A pause of your own
from before the call is left as it was. ParrotFlow's own recording does not
count, and neither does the other build's. Some apps keep the mic open
between calls; set `pause_during_calls: false` if one does. The log says
`claude voice: call started (Zoom), held` and `claude voice: call over (Zoom),
3 waiting`.

### Catching up after a pause

With `catch_up: true`, the default, the voice does not read every answer you
missed. When you resume after a pause or a call, it takes one session at a
time, oldest first:

1. The session's window or pane comes to the front, as with **Go to session**.
   During a dictation it waits until the words are pasted.
2. The pill docks under that window, centred. With no room below, it sits
   inside the window's bottom edge. A session with no known window plays with
   the pill where it usually floats.
3. Its update plays: its one answer, or one summary of two or more. The
   summary says where the work ended up, then what comes next if the agent said
   so. It starts with the time away, like "While you were away, about an hour,
   in parrotflow:". The pill says "parrotflow · 1 of 3". **Skip** ends the
   update early.
4. Then nothing plays. The pill shows **Next update: redrock** with the Skip
   key, how many are left, and ✕. Next update, or the Skip key, goes to the next
   session. ✕ stops: the rest wait, and the pill says "Voice paused · 2 waiting".
5. After the last one, the pill says "All caught up" for two seconds. You stay
   in that session's window.

An answer that comes during the steps joins the end. A pause that ran out on
its own brings no window forward: the first update plays where you are, and
Next update moves on as above.

Only an agent's answer at the end of its turn counts. Notifications and
permission requests play as before. An answer that comes during the pause is
not rewritten then: the model gets it on resume. A new prompt in a session
drops what that session said before it, so the summary covers only the
answers after your latest prompt. The answer that was playing when you paused
joins its session's summary. A dictation alone does not catch up: the answer
it held picks up at its sentence.

The summary is one entry under **Answers**, with **Play again**; the answers
it covers leave the list. When the model fails, each answer is said plain, as
with no model. The log says `claude voice: update 1 of 3, parrotflow`,
`claude voice: catch-up parrotflow, 3 answers over about an hour`, and the
reason when it falls back. The time away survives a relaunch. `catch_up:
false` plays every answer in order, with no steps.

### One session's pill

Each terminal session has a small pill in the bottom-left corner of its pane
or window. It shows while the pointer is near that corner and the window is
not covered there. It has icons only. Rest the pointer on one for half a
second, and its words show above it, such as "Pause this session". ✕
hides it until the pointer leaves the corner and comes back. A session gets a
pill once its window is known: you typed a prompt in it, a relaunch restored
it, or its glow found it. Tabs in one window get none, since their sessions
share one place.

The Claude app's window gets the pill of the session selected in its sidebar.
It sits in the bottom-left corner of the session's pane, right of the sidebar,
or of the whole window when the pane is not found. It stays shown while that
window is the one in front at that corner, and it has no ✕. A click on the ?
of any pill opens a panel above it: what the pill is, then one line per icon.
It opens below the pill when there is no room above. A second click on the ? closes it, and so does the pointer
leaving the pill and the panel.
Switch sessions there, and the pill follows within about a second. A terminal
session under remote control, shown in the app as "Connected", gets this pill
too, besides the one on its own pane. A session the app started gets its pill
even while the app has stopped its process, as it does when it relaunches. A
cloud session, or a page that is not a session (New, Scheduled), gets none.
The Codex app gets none. The `session pills:` log line ends with one part per
Claude window, such as `Claude shows local_cb3f…: redcrawl at 0,79 2056x1185`
or `Claude shows epitaxy, no session here`. When the pointer nears a corner,
`session pill hover:` says which pill shows, or why none does.
`session pill label: "Pause this session" on parrotflow` says which words
showed. They show beside the pill while its help is open, so they never
cover it.

- **Pause** pauses this session only. Its answers wait, and the other
  sessions keep talking. A paused session survives a relaunch.
- **Resume** plays what it kept: one answer as it is, two or more as one
  summary.
- **Skip** stops this session's answer. It is off while another session
  speaks.
- **Focus** lets only this session speak, its progress lines too. The others
  are held, and their answers wait. **Focus here** on a held session moves the focus there. The
  solid Focus icon, with the held count, ends it, and the held sessions catch
  up as after a pause. A focus does not survive a relaunch.

While the focused session is silent, the glow around its window breathes: it
rises and falls over 4 seconds. A Claude app session whose sidebar row is
marked has no glow, so it does not breathe. With Reduce Motion it stays still. When the
session speaks, the glow follows the voice again. `frame: false` turns this
glow off too. The log says `claude voice: paused parrotflow (session pill),
2 waiting` and `claude voice: focus on parrotflow (session pill), 3 held
elsewhere`.

### Answers

The Voice section's **Answers** submenu lists the answers waiting, in the
order they will play, then the last 10 heard, newest first. Its title counts
the waiting ones: "Answers · 3 waiting". Each row says the session, how long
ago the answer came, and how it starts. The answer playing now is in neither
list.

A row's own submenu has **Play now** for a waiting answer, **Play again** for
a heard one, and **Go to session** when its window is known. Either one plays
at once, in the voice and tone it had, without the session's name first. The
answer it cuts off goes back to the front at its sentence and goes on after.
It plays through a pause or a call, and the pause stays on after. A dictation
holds it like any answer; it goes on after the dictation. Pause, or a call
starting, stops it, and it waits at the front like any held answer. A replay
leaves the heard list as it was.

ParrotFlow keeps the audio of each answer it said in one go, up to about
30 MB in all, in memory only. A replay of one plays that audio: no new call to
the remote voice. Past 30 MB, the oldest answers lose their audio. An answer
that was held part way, or one a voice failed on, has none; its replay is made
again, and that new audio is kept. The log says `claude voice: replay
parrotflow (cached)`, `claude voice: replay parrotflow (made again)` or
`claude voice: play now parrotflow`.

Pressing the hotkey holds the voice. The answer it was saying goes back to
the front of the list, and answers that arrive while you dictate join the
end. When the dictation is over, the list plays in order, and the held answer
picks up at the sentence it stopped on. Progress lines that come during a
dictation are dropped. A new prompt in a session drops that session's
answers and stops its voice; other sessions keep their place. The voice on
this Mac is PocketTTS, through FluidAudio. It downloads on first use and
streams each sentence. `voice` and `local` chose Kokoro, which is gone;
`--check-config` names them so you can delete the lines.
A local model adds its load time to the answer: 14.5 s was measured cold
on `gemma`. A fast hosted model suits this job better.

Each line is said in the language its text reads as. A line too short to
tell keeps the language it was written in. PocketTTS has one pack per
language: English, French, German, Italian, Portuguese and Spanish. A pack
other than English downloads the first time a line written in its language
needs it, about 1.6 GB for French. Until it is downloaded, that line goes to
the remote voice when `speech` names one, else to the English voice, and the
log says why: `claude voice: the French voice is still loading, English says "…"`.
A pack whose files are bad, such as after an interrupted download, is
deleted once per run and fetched again by the next line in its language. It
is kept when the error is a network one, or when less than 5 GB is free:
there, macOS can purge Core ML's cache mid-load and the files may be fine.
The English pack is never deleted, because the installed release shares it.
A language with no pack, such as Dutch, goes the same way. A pack already on
this Mac loads when a prompt in its language arrives, and a line waits for it:
about 9 s for French.

A PocketTTS voice carries its speaker's accent, so each language has its own
speakers. English uses `local_voices`, one per session. French has one
speaker, `estelle`, so every French session sounds the same; German has
`juergen`, Italian `giovanni`, Spanish `lola` and Portuguese `rafael`.
`local_voices` does not change them. Those five names never say an English
line, even when `local_voices` lists them.

French has only a 24-layer pack. Measured on an M-series Mac, it starts
speaking about 1.6 s into a line, against 0.35 s for English, and makes
speech at about real time. It holds about 850 MB on top of English, so a
pack other than English unloads after 10 minutes unused. `local_placement`
applies to English. The other packs run on the GPU, with the int8 model:
French on the Neural Engine stopped lines early.

### Prompts

The voice sends `model` four prompts. Each one is a file you can replace:

| File | What the model writes |
|---|---|
| `rewrite.md` | the spoken answer at the end of a turn, and its tone. It has no numbered openings, so an answer starts with its content, never with "Good news" or "Okay" |
| `explain.md` | the status line while the agent works. It has no numbered openings, so every line has the same telegraphic shape |
| `reminder.md` | the reminder of what a session is about |
| `catch-up.md` | after a pause, one summary of a session's missed answers, its opener and its tone |

The built-in text ships with the app. On every launch the app copies it to
`voice/built-in/` in the config folder, so you can read what it uses. That
folder is the app's: an edit there is gone at the next launch, as in
`transforms/built-in/`.

To change a prompt, copy its file one folder up and edit the copy:

```
~/.config/parrotflow/          # ~/.config/parrotflow-dev/ for the dev app
  voice/
    explain.md                 # yours: replaces the built-in explain prompt
    built-in/                  # the app's, refreshed on every launch
      rewrite.md
      explain.md
      reminder.md
      catch-up.md
```

The file is read again for each line, so the next line uses it, with no
restart. Delete it to go back to the built-in prompt. A note at the top
between `<!--` and `-->` is not sent to the model. An empty file, or one that is
not UTF-8 text, is a `✗` in `--check-config`, and the built-in prompt is used. `--check-config` names the
prompt in use for each: `· voice explain built-in`, or the path of your file.

The reply format is not in these files. The app adds it after your text, so
your prompt only changes the instructions, and it cannot break what the code
reads. For `rewrite` and `catch-up`, the app asks for JSON with `opener`, `say`, `tone` and
`task`, where `task` is two or three lowercase words for the pill. For
`explain` and `reminder`, it asks for the sentence alone. Do not write a reply
format of your own. If a reply to `rewrite` is not that JSON anyway, a short
one (at most 220 characters and three sentences) is said as written. A longer
one is not: the answer is said plain, as when the call fails. The
log says `claude voice: rewrite reply is not JSON (prompt: …)`.

`voice/` also holds the recordings of your own voice that the vocabulary keeps
(`samples/`, `observations.jsonl`). The prompt files sit beside them.

## `logging`

What gets written to disk about a dictation, apart from the transcript itself.
Two separate switches, because the two artifacts have nothing in common but
where they end up.

`text` controls the line-by-line log at `~/Library/Logs/ParrotFlow.log` — see
[Where things live](#where-things-live). On by default: it is how every
problem in this app gets diagnosed, from a hotkey that will not register to a
pipeline stage that silently did nothing. Turn it off and the app still works
exactly the same; it just stops narrating itself to that file.

`--peek` and `--edit-test`/`--span-test` write to the log whatever this says.
Both are meant to be run as `open -na ParrotFlowDev --args --peek`, the only
way to carry the app's own Accessibility grant from a terminal, and
LaunchServices throws away the stdout of a process launched that way — the log
is the one transport that survives, and the harnesses built on these commands
read it back out.

`audio` controls whether each dictation's recording is kept on disk, in
`audio.output_dir`. **Off by default** — a recording of your voice should not
accumulate there unless you asked for it. This is a change from earlier
versions, which always kept every clip.

Turn it on to get the old behaviour back: every recording, including a
cancelled one (see [Escape stops a dictation](#escape-stops-a-dictation)) and
one whose ending was lost to a device change, stays in your recordings folder.
Turn it on before you want to build up a history of clips to work from — for
calibration, or to re-run against a change with `--transcribe`.

With it off, a clip exists on disk only for as long as the app needs it to
transcribe your words, and is removed the moment that is done. With
`transcription: { enabled: false }` nothing transcribes it at all, so nothing
is kept either. Commands you run yourself from the terminal — `--record`,
`--transcribe <file>`, `--spot` — are unaffected either way: they write and
keep the file you asked them to, because you asked for it by running them.

## See also

- [pipelines.md](pipelines.md) — `pipeline:`, `transforms:`, conditions, apps
- [corrections.md](corrections.md) — teaching it a word, spoken corrections
- [cli.md](cli.md) — validating a config, and testing a change without speaking
- [permissions.md](permissions.md) — what needs Accessibility and what does not
