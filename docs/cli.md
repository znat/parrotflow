# The command line

Test a configuration, run a transform on a sentence, and inspect what happened—
without recording a new dictation. The same commands work for you, your coding
agent, and automated checks.

Choose the binary you want to test. For the released app:

```sh
PF=/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow
```

For a development build, use
`/Applications/ParrotFlowDev.app/Contents/MacOS/ParrotFlow` instead. Do not
assign both paths: the second assignment would replace the first.

Start with `$PF --check-config`. Then choose a task below. Configuration checks
and fixture-based pipeline tests are different from commands such as
`--seed-config` or teaching vocabulary, which can write files; read the command's
section before running it.

Each flag runs and exits; nothing here launches the menu bar app. **Exit code 0
means it did what it says**, so these compose into scripts — which is what
`scripts/check-*.sh` are.

## Start here

| Command | Answers |
|---|---|
| `--check-config` | Is the config valid, and what will actually run? |
| `--schema` | Which keys can `config.yaml` hold, and what does each take? |
| `--envelope-schema` | What does a `returns: json` transform read, and what may it print? |
| `--upgrade-config` | What would the upgrade at launch change in my config? |
| `--pipeline <file.yaml> "<text>"` | What does this pipeline do to this sentence? |
| `--replace "<text>"` | What do my replacement rules do to this sentence? |
| `--route "<what you'd say>"` | Which transform does this instruction reach? |
| `--eval <transform>` | How does it score against its own case set? |
| `--seed-config` | What does a first launch write, and what did it leave alone? |
| `--bug-report` | Everything a bug report needs, in one paste. |

Every one of them reads `~/.config/parrotflow/`. Set `PARROTFLOW_CONFIG_DIR` to
point them somewhere else — a whole config directory in `/tmp`, say — which is
how the check scripts score the binary without inheriting whatever this machine
happens to have configured. The app reads it too, so do not export it from your
shell profile.

With `PARROTFLOW_CONFIG_DIR` set, the log goes to `<dir>/logs/ParrotFlow.log`
instead of `~/Library/Logs`, and nothing goes to the unified log. The phoneme
and portrait caches move into `<dir>` too. So a run on real dictations leaves no
copy of them in the shared log or caches.

### `--check-config`

Validates the YAML and prints what the app would use — not what the file says,
what survives it.

```
$ $PF --check-config
config: /Users/you/.config/parrotflow/config.yaml
  ✓ version           1
  ✓ hotkey            Right ⌥  (push-to-talk, polled)
  ✓ sample rate       16000 Hz mono
  ✓ output dir        /Users/you/.config/parrotflow/recordings
  ✓ min duration      0.3s
  · feedback          sound=true overlay=true theme=system
  ✓ microphone        Granted
  ✓ input device      MacBook Pro Microphone
```

An older config, before the app has upgraded it:

```
  · version           0 — 3 upgrade(s) pending. The app makes them at launch; `<binary> --upgrade-config --write` rewrites the config, after a backup
      1  sentence repair is the sentence_repair transform, the first pipeline step
      2  built-in scripts declare returns:, parse: and readings:, so the values the example wrote for them are gone; disfluency gets parse: vectors
      3  claude: is voice:, and its folders and codex keys are voice.agents
```

It also names, every time and whether or not anything is wrong:

- the config's `version:`. `✓ version 7` is current. An older file gets a `·`
  line that counts the upgrades pending and gives the
  `--upgrade-config --write` command, then one line per pending upgrade (shown
  above). A file newer than the app says so and is read as it is. See
  [`--upgrade-config`](#--upgrade-config)
- a `transcription.sentence_repair:` or `transcription.interpret:` block, or a
  `- sentence_repair` or `- interpret` step. Each is a `✗` that names
  `--upgrade-config --write`: sentence repair is the `sentence_repair`
  transform now
- every `command:` transform, because that is config that executes code
- **the resolved absolute path of every transform's body**, so a file present
  both in `transforms/<name>/` and beside `config.yaml` cannot leave you
  guessing which one ran
- a file still at the old location beside `config.yaml`, and where to move it —
  a notice, not a fault: it runs, and nothing is moved for you
- a pipeline step naming a transform that does not exist
- a `pipelines:` key, which is retired: nothing under it is read, so it is
  refused and only the fixed passes run until you write `pipeline:`
- an `app:` lookahead that is not anchored, which would run the stage
  everywhere it was written to exclude
- a `fuzzy` stage with no `replacements` stage before it
- which agents `voice.agents` hooks, and in which folders. A `claude:` section
  is a `✗` that names `--upgrade-config --write`. A name under `agents` other
  than `claude`, `codex` or `mini` is a `✗` too, and so is a folder after `mini`
- the shortcuts that pause the voice and skip an answer, `voice.pause_key`
  and `voice.skip_key`, or `none`. A key it cannot read is a `✗`, and the
  shortcut is off
- whether the voice pauses while another app uses the mic, `voice.pause_during_calls`
- what happens to missed answers after a pause, `voice.catch_up`: one session
  at a time, or every answer
- which prompt the voice uses for `rewrite`, `explain`, `reminder` and `catch-up`: `built-in`,
  or the path of your file in `voice/`. An empty or unreadable file there is a `✗`. See
  [Prompts](configuration.md#prompts)
- a key no setting reads, by its full path, with the closest key. This is a
  `⚠` warning: it does not change the exit code

**Accessibility is the one thing it cannot tell you.** macOS credits a
permission check made from a terminal to the terminal, not to ParrotFlow, so
this reports it missing even when it is granted. The app tests it properly at
launch and writes the answer down:

```sh
grep "launched —" ~/Library/Logs/ParrotFlow.log | tail -1
```

### `--schema`

Prints a JSON Schema (draft 2020-12) of `config.yaml` to stdout. It has every
key, its type, the values it takes, its default and one line of help. It reads
only the binary, not your config, and writes no file.

```sh
$PF --schema > ~/.config/parrotflow/config.schema.json
```

It is built from the same table that `--check-config` warns from. When that
table and the parser disagree, it exits 1, prints nothing on stdout, and names
each key on stderr: a key the parser reads with no entry, or an entry the parser
does not read. `scripts/check-schema.sh` runs it on every pull request.

To use it in VS Code, see [configuration.md](configuration.md#configuration-reference).

### `--envelope-schema`

Prints a JSON Schema (draft 2020-12) of the envelope a `returns: json`
transform reads on stdin. The reply it prints back is `$defs/Reply`. It reads
only the binary, not your config, and writes no file.

```sh
$PF --envelope-schema > envelope.schema.json
```

Each type lists its keys from the Swift `CodingKeys` that encode it, so a key
added in Swift without a schema entry does not build. `scripts/check-envelope.sh`
checks recorded envelopes and `built-in/runner/envelope.py` against it on every
pull request. See [authoring.md](authoring.md#types-for-the-envelope).

### `--upgrade-config`

Shows what the upgrade at launch would change in a config, and makes the change
with `--write`. See [configuration.md](configuration.md#version-and-the-upgrade-at-launch)
for what an upgrade is.

```sh
$PF --upgrade-config                      # the variant's config.yaml: show the change
$PF --upgrade-config --write              # make it, after a backup
$PF --upgrade-config <path> [--write]     # any other config file
```

With no path it reads the variant's `config.yaml`, and honours
`PARROTFLOW_CONFIG_DIR`. It prints the version change, one line per upgrade
and a unified diff:

```
/Users/you/.config/parrotflow/config.yaml: version 1 -> 3
  2  built-in scripts declare returns:, parse: and readings:, so the values the example wrote for them are gone; disfluency gets parse: vectors
  3  claude: is voice:, and its folders and codex keys are voice.agents
--- config.yaml
+++ config.yaml
…
· not written. Add --write to make the change
```

Without `--write` it writes nothing. With `--write` it does what the app does
at launch: it copies the old file to `config.yaml.bak-v<old version>-<yyyy-MM-dd>`
beside it (`-2`, `-3` when that name is taken), writes the new one, writes the
same lines to the log and prints the launch notice after a `✓`:

```
✓ config.yaml upgraded to version 7: join fits the text to what is already in the field, as the last pipeline step. The old file is config.yaml.bak-v6-2026-12-08
```

A failure prints the notice after a `✗` and writes nothing.

A second run is a no-op: `✓ <path> is version 7. Nothing to upgrade`. A file
newer than the app is left as it is, with a `·` line.

Exit 0 when it did what it says, including a no-op. Exit 1 when the file
cannot be read, or when the upgraded file would not load; the file is then
untouched. `scripts/check-upgrade-config.sh` runs it on every fixture in
`tests/upgrade-config/`, in CI.

### `--config-edit-test`

Runs one edit the settings window makes on a copy of a YAML file and prints
the result. It writes nothing and reads no config.

```sh
$PF --config-edit-test config.yaml set feedback.theme dark
$PF --config-edit-test config.yaml set hotkey.modifiers '[control, option]'
$PF --config-edit-test config.yaml remove commands.router
$PF --config-edit-test config.yaml rename models.gemma local
$PF --config-edit-test config.yaml copy models.gemma gemma-copy
$PF --config-edit-test config.yaml add models.gpt 'api: openai;model: gpt-6'
$PF --config-edit-test config.yaml steps x                  # list the pipeline
$PF --config-edit-test config.yaml move-step 1 +1
$PF --config-edit-test config.yaml move-step-to 0 3
$PF --config-edit-test config.yaml insert-step 5 'transform: dates_fr'
$PF --config-edit-test config.yaml remove-step 2
$PF --config-edit-test config.yaml add-transform shorter prompt   # or replace, script
$PF --config-edit-test config.yaml step-key 2 when 'language == "fr"'   # - removes it
$PF --config-edit-test config.yaml transform-lines fillers.replace '"": [um, uh]\nOK: [okay]'
$PF --config-edit-test config.yaml transform-text fillers.replace   # what the window shows
$PF --config-edit-test config.yaml step-key 3 app '/sl(ack/' --check  # ok, or why it is refused
$PF --config-edit-test config.yaml switch-step 2 off
$PF --config-edit-test config.yaml transform grammar.offer true
$PF --config-edit-test config.yaml transform grammar.failed -    # remove the key
$PF --config-edit-test config.yaml transform-block translate.prompt 'Line one\nLine two'
$PF --config-edit-test config.yaml use commands.catch_all local      # use: in a mapping
$PF --config-edit-test config.yaml transform-use grammar local
```

`set` writes the value as given, so quote a string that needs it. A key that
is commented out where it belongs (`# router: gemma`) is uncommented in place.
A missing key goes after the last setting of its block, and a missing block
at the end of the file.

Pipeline steps count from 0, commented-out steps included. A step moves with
the comment lines above it. `move-step-to` puts it at that place in the list.
`insert-step` writes a new step above step `i`, or at the end when `i` is the
step count. `remove-step` deletes a step and the comments above it. `add-transform` appends the
starter entry the settings window writes, and makes `transforms:` if it is
missing. It does not write the script a `script` transform names. `step-key` sets a key
on a step, and turns a bare `- input` into `- stage: input` so it can take one.
`transform-lines` replaces what is under a transform's key. `--check` runs the
check the settings window runs before it writes, against the config folder's
transforms.
`switch-step off` comments the step out, and `on` uncomments it. A pipeline
left with no live step is written `pipeline: []`, because an empty
`pipeline:` reads as null and runs the built-in steps. `transform` and `transform-block` edit one key of the
`- name:` item in `transforms:`.

### `--vocabulary-edit-test`

Runs one edit the settings window makes to `vocabulary.yaml` on a copy of the
file, and prints the result or why the window would refuse it. It writes
nothing, except the two `uses-` ops.

```sh
$PF --vocabulary-edit-test vocabulary.yaml order            # the terms, in file order
$PF --vocabulary-edit-test vocabulary.yaml add "Claude code"
$PF --vocabulary-edit-test vocabulary.yaml remove Legacy
$PF --vocabulary-edit-test vocabulary.yaml rename Vercel vercel
$PF --vocabulary-edit-test vocabulary.yaml set Mira floor off   # - removes the key
$PF --vocabulary-edit-test vocabulary.yaml set Claude floor off
$PF --vocabulary-edit-test vocabulary.yaml add-heard Kathuria Katoria
$PF --vocabulary-edit-test vocabulary.yaml remove-heard Claude cloud
scratch=$(mktemp -d) && cp ~/.config/parrotflow/vocabulary-uses.yaml "$scratch"/
PARROTFLOW_CONFIG_DIR="$scratch" $PF --vocabulary-edit-test - uses-forget Claude "So I have a custom Claude folder."
PARROTFLOW_CONFIG_DIR="$scratch" $PF --vocabulary-edit-test - uses-rename Vercel "Vercel Inc"
```

`set` writes the value as given, so quote a string that needs it. The last
`remove-heard` of a term also removes its `pronunciations:` key. `uses-forget`
and `uses-rename` edit `vocabulary-uses.yaml` in the config folder, so the
example copies it to a new private folder and points each command there. `uses-forget`
refuses a sentence that more than one row holds.

### `--bug-report`

Prints what the bug form asks for: the version, macOS and the chip, the
permission state, the whole `--check-config` output and the last 50 lines of the
log. Every absolute home path is written as `~`, so the report carries no
account name.

```sh
$PF --bug-report            # the report, on stdout
$PF --bug-report --url      # the prefilled issue form, without the report
```

It exits 0 with no config and no log file. A report about an install that does
not work is the one that has to come out.

🦜 → **Report a Bug…** shows the same text in a window, and copies it only after
you have read it — the log can carry what you dictated. The URL it opens fills
in the short fields; the report itself goes on the clipboard, because a log in a
URL overflows what GitHub accepts and gives an error page rather than a form.

## Testing a rewrite

```sh
$PF --pipeline tests/pipelines/apps.yaml "on en a vingt et un" --app Ghostty
$PF --replace "we deployed to super base" [--app <name>]
$PF --normalize "<text>"
$PF --dates "<instruction>" "<text>" [--locale FR] [--lang en,fr]
$PF --inflected <term> <heard>
$PF --word-gate <word> [term] [--in "<sentence>"]
$PF --teaching "<sentence>" <word>
$PF --suggest "<sentence>" [--lang fr]
```

`--inflected` asks what the vocabulary pass would write where a decoded word
stood — `--inflected Matthieu "Mathieu's"` prints `Matthieu's`. It is
`Vocabulary.inflected` and nothing else: no audio, no model, no config. The
question it answers is whether a possessive survives a substitution, and
`scripts/check-possessive.sh` scores it against `tests/possessive-cases.yaml`.

`--word-gate` asks whether a vocabulary term may be written over this word with
nothing reading the sentence — `--word-gate Frederick` prints `open`,
`--word-gate Versal` prints `auto-apply`. Two word lists decide and both have
to say they have never seen the word: `NSSpellChecker`, which has no first
names in it, and the whole-word half of a tokenizer vocabulary
(`built-in/data/wordpiece.txt`), which has no rare compounds in it. Both
verdicts are printed, because a word reaches `open` from either side. `open` is
the route label for "this gate does not settle it"; nothing is asked, and a
place nothing settles keeps what arrived. No model runs — it is a set lookup.

Name the term as well and the whole gate answers about that pair —
`--word-gate "Mirza's" Mirza` prints `possessive dropped` and `open`. One
condition is not about a word at all: a `'s` the heard text carries and the
term does not would be taken out of the sentence, so this gate leaves it open.
`scripts/check-word-gate.sh` scores both forms against
`tests/word-gate-cases.yaml`.

Name the sentence too — with the term, which the model tiers are about —
`--word-gate merge Vercel --in "Go back to main and merge."` prints
`slot Verb` and `route decline`. `slot` is what the masked slot wants, from
ten fillers put back and tagged; `route` is where the proposal goes. The slot
only ever declines: a name goes in a `Noun`, `Adjective` or `Pronoun` slot and
never in a `Verb`, `Adverb` or `Preposition` one, and every other proposal
reads `open` — see `SlotGate`. It prints `language` first and tags the fillers
in that language, as the vocabulary pass does. Nothing is downloaded: with no
cached slot model the slot reads `unavailable` and the route is `open`.
`scripts/check-slot-gate.sh` scores the whole route against
`tests/judge-cases.yaml`. It needs the 283 MB model, so it is not in
`make test`.

`--teaching` asks whether a substitution sits inside a spelling lesson —
`--teaching "Hey Barrot Versal Spells V E R C E L" Versal` prints `REVERT`, and
`ASK` for anything else. The word before `spells` is what a lesson is teaching,
so writing the term over it destroys the correction: "Mirza spells mirza"
teaches nothing. The vocabulary stage no longer reads this rule: the term
judge decides those places too. On the four cases in `tests/judge-cases.yaml`
it wrote none of them. Two are spoken commands, which skip the stage, and it
asked about the other two.

Most lessons never reach it. "hey parrot, Tasmin spells T A S M E E N" is a
[spoken instruction](#testing-a-spoken-instruction) and the vocabulary stage is
skipped for it.
The rule is for the ones where the wake phrase was itself mangled — "Hey
Barrot", "by the way pirate" — so the command was never recognised and the
sentence arrived as ordinary dictation. `scripts/check-spells-rule.sh` scores
it against `tests/spells-cases.yaml` and sweeps all 59 of
`tests/judge-cases.yaml` to check it fires nowhere else.

`--suggest` prints the rows the correction panel would propose for a sentence,
one `heard<tab>kind` per line, and nothing when it proposes nothing. A row is a
word the macOS dictionary does not know; the kind comes from the word tagger and
is a proposal, not a verdict. `scripts/check-suggest.sh` scores it against the
`approve` cases of `tests/judge-cases.yaml` — 12 of the 17 words that genuinely
needed fixing, at 0.6 rows per sentence.

`--pipeline` takes a YAML file holding a pipeline — its own, not your config —
so a case file states the setup it assumes instead of inheriting this machine's.
`tests/pipelines/` holds the ones the check scripts use. Its `vocabulary:` is a
`vocabulary.yaml`, and a top-level `packs: [developer]` lays packs under it the
way `transcription.vocabulary.packs` does.

- `--app <name>` is the app the stage conditions are matched against. An empty
  `--app ""` means "nothing was in front", which is a different question from
  not passing the flag, and is how the fail-closed rule gets tested.
- `--no-prompts` skips the stages that would call the model, so a run stays
  deterministic and fast.
- `--quiet` prints only the result, for scripts.
- `--vars` prints the whole variable scope when the run is done, one line per
  path, before the output line — so `--quiet --vars | tail -1` is still the
  result. It is how a stage whose only contribution is a fact gets scored at
  all, and the first thing to reach for when a condition is not deciding what
  you expected. See [pipelines.md](pipelines.md#variables).
- `--warm` waits for the models the fixture's stages read before the run: the
  parser for a transform that asks for the parse, the sentence model for
  context spelling or the readings, and the term judge. A stage that reads a
  model never makes a dictation wait, so in a one-shot run it is skipped unless
  this loads the model first. Off by default: it is a download, and `make test`
  must not need one.
- `--lang en,fr` stands in for the configured `languages:`, so a case file does
  not depend on how this Mac is set up.

A `runner: python` step runs in the warm Python worker here too, as in the
app. `--pipeline` and `--eval` start it at the first such step, and it ends
with the command, so the output is the same as the app's. `PARROTFLOW_PYTHON_WORKER=off`
runs every step as a process, which is how to compare the two. See
[authoring.md](authoring.md#run-it-warm).

```
$ $PF --pipeline tests/pipelines/vars-shipped.yaml \
      "a python function called max retries" --vars
in:   a python function called max retries
  → transform
      a python function called max_retries
      code_identifiers.changed = true  code_identifiers.count = 1
  ⊘ transform  — skipped, when code_identifiers.count == 0 did not match (code_identifiers.count = 1)
var   code_identifiers.changed = true
var   code_identifiers.count = 1
var   code_identifiers.ms = 69.0
var   code_identifiers.ok = true
var   code_identifiers.ran = true
var   dotted.ran = false
var   language = "en"
var   vocabulary.changes = ""
var   vocabulary.count = 0
out:  a python function called max_retries
```

The line under a stage is what *that* stage contributed; the `var` block at the
end is the whole scope. A skipped stage names the values that decided it, which
is the question you actually have.

## Scoring a transform: `--eval`

One sentence tells you a rewrite is wrong. Only a set tells you a change made
it better rather than moved the failure.

```sh
$PF --eval code_identifiers                        # transforms/…/cases.yaml
$PF --eval slack_mentions --cases heldout.yaml     # another set in the folder
$PF --eval grammar --probe restraint --verbose
$PF --eval ~/scratch/my-cases.yaml                 # one-off, outside a folder
```

It resolves the transform from your config and runs **that** — the same code
the app runs, including the part where every way of failing leaves the text
alone. A runner that reimplements the thing it scores drifts from it, and the
number then describes code nobody ships.

```yaml
# The contract, in prose: what counts as a case here and what is deliberately
# out of scope. It is what you will disagree with yourself about in a week.
cases:
  - probe: ambiguity_common        # optional; groups the breakdown
    input:  mark it as resolved
    expect: mark it as resolved
```

`input` and `expect` are the whole requirement. **`expect` left out means "comes
back exactly as it went in"**, and those cases are reported as their own half —
detected, never declared. A rewrite that scores well on `change` and badly on
`keep` is not 80% of the way there; it is one that makes you proof-read every
dictation.

Four optional keys, each earning its place:

| | |
|---|---|
| `probe:` on a case | the breakdown. One broken category hides behind eleven healthy ones for exactly as long as nobody breaks it out |
| `instruction:` | what the speaker said, for a prompt reached by voice. The same prompt scores differently as a pipeline stage, which is given nothing |
| `control:` | a command doing the same job without a model. The only thing that answers "is the model earning its place" — on Slack mentions it scored the same and the model was dropped |
| `intermediate:` | `field:`, `resolve:` and optionally `produce:`, for a two-stage transform. Scores what the model alone returns, separately, so you can tell whether the prompt or the code is at fault |

Where an intermediate gold exists it is **checked against itself before
anything is scored**: resolving it must produce `expect`. A typo in a gold
otherwise scores every candidate against the typo, silently, for as long as the
set exists — so that is a refusal, not a warning.

Latency is reported warm, after a throwaway first call. A cold start is Ollama
reading weights off a disk and has nothing to say about the thing you changed.

`--eval` exits 0 whenever it managed to score, whatever the number: a set worth
having keeps its residue in, failing. It exits 1 when it could not score at all.

Custom gates — "a handle belonging to someone who was not named must be zero" —
do not generalise and stay in a script of your own. See
[authoring.md](authoring.md).

## Testing a spoken instruction

```sh
$PF --route "hey parrot, make that a bullet list"
$PF --prompt <name> "<instruction>" "<text>"
$PF --command "hey parrot, Tasmin spells T A S M E E N" "<last transcript>" \
    [--phrases "hey parrot,by the way parrot"]
$PF --learn <heard> <corrected> [--definition "<what it is>"]
$PF --for <term> "<sentence>" [word]
$PF --against <term> "<sentence>" <word>
$PF --correction <wrote> <put> --in "<sentence>" [--dry]
$PF --sound-group <word>
$PF --group-decide <term>:<score>:<floor>... [--plain <score>]
$PF --name-place <heard> <term>
$PF --picked <word> <term> --in "<sentence>" [--dry]
```

`--route` shows which transform an instruction reaches and why — the router
matches your words against each transform's `description`, so this is how you
find out that a description is too vague before a user does.

`--route "…" --keyed` scores the other path: a hold on the open panel, where a
key said this was an instruction and there is no router at all. A name anywhere in the
sentence wins, `say:` aliases included; everything else is `ANY`. No model, so
it answers instantly. `scripts/check-keyed.sh` drives it against
`tests/keyed-cases.yaml`, which supplies its own catalogue.

`--prompt` runs one named transform against text you supply, with the
instruction that would have been spoken. `--command` runs the whole
wake-phrase path: is this a command at all, is it a correction, which words in
the previous transcript does it target.

`--learn` adds a pronunciation to `vocabulary.yaml` from the terminal, the
same one the correction panel would have written. `--definition` also writes
`definition:`, as the "What is it?" step does after Yes creates a term.

`--for` records a sentence a term belongs in, without touching the
pronunciations. `--against` records the opposite: a sentence where the term
does not belong, with the ordinary word that stands where it would go. Both
are written to `vocabulary-uses.yaml`, which is what a term's portrait is
built from. `--against` writes no pronunciation — a counter-example teaches
nothing about how a word sounds. One of them under a term is enough: the
portrait stops reading that term against a floor, and a new sentence is written
when it sits closer to the sentences the term belongs in than to these.

```
$ ParrotFlow --against Vercel "I love visiting the Versailles Castle." Versailles
✓ Vercel does not belong at "Versailles"
```

`--correction` is what a correction the app watched you make writes, and it
writes it. A term put back over another term is a use of the one you typed,
carrying the spelling it replaced; an ordinary word put back is a counter under
the term that was proposed. Never both. `--dry` prints the rows without
touching the file.

```
$ ParrotFlow --correction Mik Mick --in "Mick is adjusting the piano."
use Mick "Mick" heard Mik
```

`--sound-group` prints the terms that share a word's sound, every word that
opens that group, and whether the word is still a substitution rule — one that
opens a group of two or more is not. `--group-decide` runs the decision rule on
scores you write down: a member is `<term>:<score>:<floor>[:<uses>]`, a floor
of `-` is a member with too few uses to have one, a score of `-` is one that
could not be scored, `:0` is a member nobody has ever confirmed — unknown,
which opens the place rather than losing it — and `--plain` is the score
against the group's pooled counter rows. The last line is the verdict.

```
$ ParrotFlow --group-decide Mik:0.90:0.80 Mick:0.86:- --plain 0.70
Mik         0.900  floor 0.800  stands
Mick        0.860  floor —      stands
plain       0.700
write Mik
```

The same decision with the real portraits behind it is
`--portrait <heard> "<sentence>"`, which prints the group the word opens, each
member's score and floor, plain's score and the verdict. A group of one prints
the same way, so the cold start of a new name is readable: one use, no floor,
no counter row, nothing decided.

`--name-place` says whether the slot test stands aside at a place: `names` when
both sides are names and the slot cannot separate them, `ordinary` when it is
an ordinary word against a term.

`--picked` is what an answer on the pill records, and it records it: `use
<term>` for a word that is already a term, `create <name> <kind>` for a name
that is not one yet — written to `vocabulary.yaml` with no pronunciation, under
the kind the tagger read — and `counter <term>` for an ordinary word. `blocked <a> <b>` instead of any of
them means the sentence names two members of one group, so nothing is written.
`--correction` answers the same way.

`--for` takes `--near <n>`, the word the correction was at. A terminal joins
dictations with no space after the stop, so one field holds the same name
several times and the position is what says which sentence to store.

## Giving a model its API key

```sh
$PF --set-key <model>            # prompts, and does not echo
printf '%s' "$KEY" | $PF --set-key <model>
$PF --set-key <model> --forget
```

A cloud model in `models:` with no `api_key:` line reads the keychain. This is
how the key gets there without the app asking. The key comes from stdin, never
from an argument, so it is not in `ps` and not in your shell history.

Only for a model that actually uses the keychain. One with `file:` or `env:`
already says where to look, and an `ollama` model needs no key at all; both are
refused rather than storing a key nothing will read.

```
$ printf '%s' "$OPENAI_KEY" | ParrotFlow --set-key gpt
stored a key for gpt in the ParrotFlow keychain.

$ ParrotFlow --check-config | grep gpt
      gpt     openai  gpt-5.6-luna  https://api.openai.com/v1  reasoning off  the Keychain
```

## Forgetting what a name sounds like

```sh
$PF --forget <term>
```

Everything learnt about how one name comes out, in one go: its pronunciations
in `vocabulary.yaml`, every line naming it in `voice/observations.jsonl`, and
every clip under `voice/samples/<Term>/`. The term itself stays — forgetting is
about the learnt half, and somebody who wants the name gone deletes the name.

It exists because the three files only ever grow. A rendering learnt from one
bad clip goes on shaping the audio search forever, and the only remedy was to
hand-edit a file whose header says not to. Data nobody can correct is data
nobody should be asked to trust.

```
$ ParrotFlow --forget Praisy
✓ forgot Praisy
  14 pronunciation(s) from vocabulary.yaml
  17 observation(s) from voice/observations.jsonl
  17 sample(s) from voice/samples/Praisy/
```

## Proving the microphone and the model work

```sh
$PF --microphones        # every microphone attached, and which one wins
$PF --record 3           # record 3s and verify the file it produced
$PF --transcribe a.wav   # transcribe a clip
$PF --watch-modifiers    # print which modifier keys are physically down, live
$PF --watch-taps         # tap, hold or shortcut — which edge each press comes out as
$PF --audio-recovery     # what the recorder does when the microphone changes
```

`--microphones` prints what is attached, with the exact name and UID that
`audio.microphones` matches on, and marks the one the list lands on right now.
It is where the strings in that setting come from — a name typed from memory is
a name that matches nothing. `--microphones --set "Studio Display Microphone,
MacBook Pro Microphone"` writes the list, best first, and `--microphones --set ""`
clears it; the menu bar does the same thing without the typing. See
[configuration.md](configuration.md#audiomicrophones).

`--record` records through that same list, and says which microphone it used.
It checks the result, not just that it ran: sample rate, channel count,
bit depth, peak level, and whether the file is the right size for its duration.
A silent clip or a short file gets a non-zero exit.

It also prints how long it waited for the first sample. `start` returns as soon
as the audio graph is running, which is before the device sends anything, and
anything said in that window is not in the file. Measured cold on this machine:
330 ms, of which 105 ms was after the engine was up.

`--watch-modifiers` is the one to reach for if a bare-modifier hotkey seems
dead — it shows whether the key is reaching the app at all, and whether left
and right are distinguishable on your keyboard.

`--watch-taps` runs the same key through the real monitor and names the edge
each press came out as: `press`/`release` for a hold, `tap` for one shorter
than `press_delay_seconds`, `abort` for a hold that turned out to be a
shortcut. It reads your configured hotkey and delay unless you name another
(`--watch-taps right_option 20`). A tap is a length of time on a physical key,
so no fixture can score it — the case worth checking by hand is that ⌘S prints
nothing at all.

`--audio-recovery` is for the other kind of dead: the microphone changed —
AirPods connected, a headset came out — and since then dictation records
silence, or the hotkey starts nothing at all. It moves the input binding inside
the process instead of switching your real input device, so it is safe to run
while somebody is dictating and it never starts the microphone. That is also its
limit: it proves the recorder rebinds and that the capture path writes a real
signal afterwards, and it proves nothing about what the hardware then sends.
The cases are in `tests/audio-recovery-cases.yaml`;
`scripts/check-audio-recovery.sh` runs it against a scratch config.

Three blocks. `Device changes` moves the binding — device, rate or channel count
— and checks whether the session was rebuilt; the change is delivered through
the CoreAudio device-list listener's own body, so a break between the listener
and the comparison fails it too. `The device the list names` warms a recorder on
whatever CoreAudio calls the input and checks the same microphone comes back out
of AVFoundation, by UID. `Capture after a device change` pushes a 440 Hz tone
through the write path and checks what lands on disk, including what happens to
a buffer in a format the file cannot take.

The `This machine` block is printed, never scored. Its `open` line is the one to
read: it reports `kAudioDevicePropertyDeviceIsRunningSomewhere` after `warmUp`,
which must be `no` — warming up builds the session and must not start it.

You can make a test clip without a microphone at all — `say` writes exactly the
format the model wants:

```sh
say -o /tmp/t.wav --data-format=LEI16@16000 --channels=1 "testing one two three"
$PF --transcribe /tmp/t.wav
```

## Meeting transcripts

```sh
$PF --meeting-record                        # record until Ctrl-C, then transcribe
$PF --meeting-record 60 --title "API sync"  # record 60s
$PF --meeting-transcribe call.m4a           # transcribe a file you already have
```

`--meeting-record` records two streams at once: your microphone, and what the
Mac plays (the call). Your microphone becomes `Me`. The call is split into
`Speaker 2`, `Speaker 3` and so on by voice. Then it writes
`transcript.md` and `segments.json` into a new folder under
`meetings.notes_dir`. See [configuration.md](configuration.md#meetings).

| Flag | What it does |
|---|---|
| `--title <text>` | The meeting's title, in the folder name and the front matter. Default `Meeting`. The folder name keeps its first 200 bytes. |
| `--out <folder>` | Write here instead of `meetings.notes_dir`. |
| `--keep-audio`, `--no-audio` | Keep `audio.m4a` or not, whatever `meetings.keep_audio` says. |
| `--threshold <0…2>` | The diarizer's clustering distance. Higher merges more voices into one speaker. For tuning only. |

`--meeting-transcribe` reads a stereo file the way the app writes one: you on
the left, the call on the right. Any other file is treated as the call, and
every voice in it is split by speaker.

**System audio needs a permission.** macOS asks for "Screen & System Audio
Recording". Until it is granted, the call records as silence and the command
says so. Run from a terminal, the permission belongs to the terminal app.
Without microphone permission, it records the call alone.

**Echo.** Without headphones, your microphone also hears the call. A word on
the microphone that the call also said within 0.6s is left out, and the
command prints how many. Headphones are still better.

**Turns.** Each speaker's words are grouped until that speaker pauses for
1.5s, so when two people talk at once, each sentence stays whole. A run of
three words or fewer inside someone else's turn ("okay", "yeah") is left out
of `transcript.md` and kept in `segments.json`.

**The pipeline.** Each turn then goes through your dictation pipeline, the
same one as a dictation: vocabulary, fillers, sentence repair, numbers.
Steps that need a field or the screen, such as `join` and context spelling,
do nothing. The words in `segments.json` stay as heard. A meeting's text is
not written to the dictation log, whatever `logging.text` says. A prompt
step whose model is not on this Mac is skipped, with a line that names it: a
meeting holds other people's words.

What was measured, on a 39s meeting made with `say`: three speakers, eight
turns, every turn given to the right speaker. With the call mixed into the
microphone at 35% volume, the same eight turns, and 64 echoed words left out.
Two voices that sound alike can come out as one speaker: two female `say`
voices did, at every threshold.

On a real 33-minute call with two people and no headphones, grouping this way
cut 218 turns, 112 of them one or two words, to 68 turns, 2 of them short.
The pipeline made 77 rewrites: 51 by `fillers`, 19 by `sentence_repair` and
7 by `numbers_en`. It took 158s in all.

The speech and diarizer models download on first use. A warm run takes about
3s for 40s of audio.

## What an answer on the pill writes

```sh
$PF --selector "<text>" "<standing>|<other>|<word>|<answer>"...
```

A place none of the gates settle is put to you on the pill, and the words wait
for the answer. This is that write without the surface: where the span is found
again in the text that shipped, and what goes back there.

```
$PF --selector "can you ask Mick to review it." "Mick|mixed bend|3|1"
  can you ask mixed bend to review it.
```

A place is `standing|other|word|answer` — what stands in the text, the reading
nobody took, where the stage saw it counted in words, and then `0` to keep what
stands there, `1` to take the other reading, `2` for "something else", `-` for
a question nobody answered. Several places are several arguments.
`NOTHING FOUND` means no span was still there: the stages after `vocabulary`
may rewrite, and a span that is gone is a question nobody can answer.

A place where several names share the heard word has one row per member, so the
answer can go past `1`. The row after the last reading is always "something
else": it writes what was heard and records nothing.

The word index is what separates two mentions of the same word, and the write
touches nothing between the places — a newline, a double space and a comma
glued to the next word all survive it.

`--ranges` prints where each answered word ended up instead of the text, which
is what the trace records: a place after one the answer made longer has moved.
`--taught` prints what each answer records instead: the word, and `teaches` or
`nothing`.

`scripts/check-selector.sh` scores both halves, 21 cases. The lowercasing of a
refused glued span is `--lowercase-refused`.

## What word does this slot want

```sh
$PF --slot-model                                           # fetch, compile and load the slot model
$PF --slot-probe "<left half>" "<right half>"              # the ten words the slot expects, and the time
$PF --slot-probe --encode "<text>"                         # the tokenizer alone, no model
$PF --slot-gap "<sentence>" <heard> <term> [--lang fr]     # what the slot says about a rewrite
```

The vocabulary pass proposes a rewrite from spelling and sound alone. The slot
reads the sentence instead: mask the word, ask mmBERT-small for the ten words it
expects there, and measure both readings against them with the word vectors,
the sentence model's states (see `--word-vector`).

```
$PF --slot-gap "The old house looked ghostly in the fog." ghostly Ghostty
  expected  grey like deserted good lost beautiful white cool green ugly
  gap       -0.243   refuse
```

`gap` is `cos(term, centre) − cos(heard, centre)`. Below the floor for the
language the rewrite would be refused; above it the slot has no opinion. The
vocabulary stage no longer reads it: the term judge decides every place. The
floor is built in, 0.20 in English and 0.30 in French, and `--lang` picks which
one the verdict is read at. The gap itself is
the same number either way. It only ever refuses — a term is
unknown to the tokenizer by construction, so it can never win this comparison.
The ten words are printed because they explain the number: a slot whose ten
words are pronouns cannot tell two names apart, and the gap comes out near zero.
`scripts/check-slot-gap.sh` scores the decisions against
`tests/slot-gap-cases.yaml`; it needs both models, so it is not in `make test`.

`--slot-probe --encode` prints ids and loads no model, which is what
`scripts/check-slot-tokenizer.sh` compares against HuggingFace's own tokenizer.

mmBERT-small and not ModernBERT, which this stage used to read: the two tie on
the English bench, and mmBERT-small covers 1,800 languages where ModernBERT is
English-only. It is not cheaper — the same cache size, and 18 ms per pass
against 11, because its head is five times wider. Multilingual is the whole
reason for the swap.

### The word vectors

```sh
$PF --word-vector "<sentence>" <word> [--around] [--all]   # one vector, first 8 numbers or all
$PF --vector-centre <sentences.txt> <out.f32>              # the mean state the vectors subtract
```

The slot test and the term portraits compare vectors read from the sentence
model, Qwen3-1.7B Base: its states after block 24 of 28, with `<|endoftext|>`
put in front and never pooled, averaged over the word's tokens (or, with
`--around`, every other token), minus a fixed centre, then normalised. There
is one centre per language, `built-in/data/portrait-centre-<language>.f32`:
the mean state of the 40 invented sentences in the `.txt` beside it, English
and French. A dictation is read with the centre of the language the pipeline
detected for it; any other language uses the English one. `--portrait` detects
on the sentence it is given, and `--slot-gap` takes `--lang`.
`--vector-centre built-in/data/portrait-centre-fr.txt <out>` rebuilds one byte
for byte; a new centre needs its sha256 in `WordVectors.centreSHA256`, and
changes every portrait. `scripts/check-word-vector.sh` compares the Swift vectors with
`scripts/word-vector-reference.py`, the same function through mlx-lm.

`--prune-retired <folder>` runs the launch's removal of retired model caches on
`<folder>/models`, for `scripts/check-retired-models.sh`. Add
`--sentence-model-loaded` to also remove the old Qwen3 0.6B sentence model, as
the app does once it has loaded the 1.7B. Point it at a throwaway folder. No
other command removes the 0.6B, even one that loads the 1.7B: the CLI shares
the release app's models folder.

## Is this sentence mark real

```sh
$PF --sentence-model                                       # fetch the model the readings need
$PF --sentence-probe "<left half>" "<right half>"          # read one boundary
$PF --sentence-probe --window "<left half>" "<right half>" # the window alone, no model
$PF --sentence-probe --bench <cases.json> --out <out.json> # a whole file, one loaded process
```

A pause in the middle of a sentence makes the transcriber write a period or a
question mark. The probe builds three readings of the boundary — the mark on
the left half, the comma, and no mark at all — and scores each with
Qwen3-1.7B Base, 4-bit (`bluevisor/Qwen3-1.7B-Base-4bit-mlx`). The score is the log-probability of the
continuation divided by its token count. The highest wins, and there is no
threshold.

End the left half with `?` to read a question boundary. With no mark there it
is read as a period.

```
$PF --sentence-probe "…the first usage of the LLM with." "The vocabulary is slower"
  prefix    the first usage of the LLM with
  reading   .        -7.2669  5
  reading   ,        -6.5327  5
  reading   join     -4.5571  4
  winner    join
```

The number after the score is how many tokens it was divided by. `retokenised`
on a line means the mark merged into the last token of the prefix, so that
reading is scored from the first token that actually differs — 2 of 972 bench
sequences do this.

`--bench` reads `[{"left": …, "right": …}]` and writes one row of scores per
boundary, with the mark it read and the milliseconds each decision took. A row
may carry `"mark": "?"` where the left half does not end with the mark itself.
An empty `"mark": ""` counts as no mark given: the mark is read off the left
half.
It loads the model once, so it is the only way to get a latency number.

`--window` builds the prefix and the continuations and stops, as JSON. No model
is loaded.

```
$PF --sentence-probe --window "did you see the parrot?" "At the top right"
{
  "mark" : "?",
  "prefix" : "did you see the parrot",
  "readings" : [
    {
      "continuation" : "? At the top right",
      "key" : "?"
    },
    {
      "continuation" : ", at the top right",
      "key" : ","
    },
    {
      "continuation" : " at the top right",
      "key" : "join"
    }
  ]
}
```

`scripts/check-sentence-window.sh` compares that against
tests/sentence-window-cases.json, whose expectations were written by hand from
the rules rather than from a run. It runs in CI.

`scripts/check-sentence-probe.sh` compares the readings against
tests/sentence-boundary-cases.json; it needs the model, so it is not in
`make test`.

`--sentence-model` fetches the Qwen base model the readings are scored with.
The vocabulary slot gate has its own model and its own command, `--slot-model`.

## The term judge

```sh
$PF --judge-model [<adapter-dir>]                    # no model
$PF --judge-check <rows.jsonl> [--judge-adapter <adapter-dir>] [--windows <cases.json>] [--out <rows.json>]
$PF --sentence-probe --bench <cases.json> --judge-adapter <adapter-dir>
$PF --context-spelling-test <cases.json> --judge-adapter <adapter-dir>
```

The term judge is a LoRA adapter on the sentence model. It answers
`Change "<span>" to "<term>"?` with P(" yes") against P(" no"). The adapter is
on only while a question is scored.

The app downloads the adapter itself, from
`znaat/parrotflow-term-judge` at a pinned commit, the first time the judge
loads. It is 20 MB, in `models/term-judge` beside the sentence model. Its
`adapter_config.json` must name the base the app loads, in `base_model` and
`base_revision`, and both files must match their pinned sha256. A copy that
fails is fetched once more. `--judge-model` fetches and checks it; with a
folder, it checks that folder as if it were the download.

`--judge-check` scores each row's `prompt` with the downloaded adapter, or the
one `--judge-adapter` names, or else the config's `term_judge_adapter:`. It
compares each score with the row's `p_yes`
from the pilot's `eval.py`, and with `--windows` fails if any boundary reading
changes once the adapter is loaded. An adapter folder must name the same base.
`--judge-adapter` loads the adapter before the other two commands run, so
their output can be compared with a run that never loaded it.
The judge is on by default, but `--pipeline` loads it only for a vocabulary
step that leaves it on, and only when that step writes `term_judge: true`, when
there is a local adapter, or with `--warm`. A step with `term_judge: false`
loads nothing, whatever the flags. The adapter is
the folder `--judge-adapter` names, else the step's `term_judge_adapter:`, else
the download. A fixture never fetches it otherwise. If it does not load, it
says so and every place keeps what was heard. The step's `term_judge_prompt:`
picks the prompt, `v2` unless it says `v1`. The download is the v2.1 adapter, so
a `v1` step needs a `v1` folder; without one it loads nothing, and every place
keeps what was heard. With
`PARROTFLOW_JUDGE_DUMP=1` the log carries every prompt sent. `--replace` skips
the vocabulary step.
`scripts/check-judge.sh [rows.jsonl] [--judge-adapter <dir>]` runs the check;
it needs the model, so it is not in `make test`.
`scripts/check-term-judge.sh` needs no model. It rebuilds the `v1` prompts of
tests/term-judge-prompts.jsonl, and the `v2` prompts of
tests/term-judge-v2-prompts.jsonl from each row's sentence, offsets and lines,
byte for byte. `--term-judge <rows.jsonl>` runs either kind of row.
`scripts/check-judge-adapter.sh` checks the base and sha256 refusals with no
model.

```sh
$PF --judge-memory-replay <rows.jsonl> [--verbose] [--jump 3,4,5]   # no judge model
```

Replays `term_judge_memory` on labelled places in time order. One JSON row per
place: `term`, `sentence` (the judge's sentence, heard spelling in brackets),
`label` (1 when the term belonged), `at` (compared as a string; rows with the
same `at` are one dictation) and `z` (the judge's logit) or `p`. `heard`
defaults to the bracketed text. The verdict uses the `v2` cut-offs, and the
learned-spelling cut-off when an earlier row said yes to the same term and
heard word, unless `taught` says otherwise. `words` (`at`, `len`, `text`,
`upos`) stands in for the parse. Without it the cached parser reads the
sentence, and nothing is downloaded. It prints right and wrong writes and
leaves, and asks, for four arms: the judge alone, neighbour words alone, the
whole history alone, and the memory rule. `--verbose` adds one line per row.
`want` and `want_key` are checked when a row has them.
`--jump N` adds an arm per N, a rule the app does not ship: N or more agreeing
answers and none against move a leave straight to a write, and a write to a
leave. The memory and jump arms are also split by basis (history or neighbour
key). Each jump arm prints how many leaves became writes and writes leaves, how
many of those were wrong, how many landed on an ordinary heard word, the wrong
ones by term, and how many label-no places had N or more yes answers counted.
`scripts/check-judge-memory.sh` runs tests/judge-memory-cases.jsonl with no
model.

```sh
$PF --ordinary-leave <rows.jsonl> [--with-parse]   # no judge model
```

Runs `term_judge_ordinary_leave` on invented places with the config's first
vocabulary step and its `vocabulary-uses.yaml`. One JSON row per place: `id`,
`term`, `sentence` (heard spelling in brackets) and `p`, the judge's P(yes),
which the step's cut-offs turn into a verdict. `taught` and `group` (the
members) set the place. `words` (`at`, `len`, `text`, `upos`) stands in for the
parse; with `--with-parse` the cached parser reads a row that has none. The
language is detected on the sentence unless
`language` names it. `want` (the
verdict after the rule), `why` (`ordinary` when the ask or write leaves, else why it is
kept: `not an ask`, `group`, `taught`, `case-only`, `not ordinary`,
`confirmed`) and `ordinary` (the word lists alone) are checked when present.
It prints one line per row, `<n>/<n> as expected` and `moved <n>`.
`scripts/check-ordinary-leave.sh` runs tests/ordinary-leave-cases.jsonl with
the key written true, unwritten (on), written false, and written false on a
step.

## What the word after a removed mark becomes

```sh
$PF --sentence-case "<text>"     # no model
```

The `sentence_repair` transform takes out a sentence mark a pause put there.
See [pipelines.md](pipelines.md#sentence-marks-a-pause-put-there).
`--sentence-case` answers one part of that: for each sentence mark in the
text, how the next word is written once the mark is gone.

```
$PF --sentence-case "I will ask him. Nathan knows."
  next       Nathan -> Nathan
```

`NLTagger` and your vocabulary decide, so no model is loaded. A word with a
lemma that is not a name is lowercased. A name, a word in capitals throughout,
`I` and a term in `vocabulary.yaml` keep the capital. A mark the abbreviation
list refuses prints nothing. The pill uses the same rule to write a span you
refused in lowercase.
`scripts/check-sentence-case.sh` scores it against
tests/sentence-case-cases.json and runs in CI.

The transform itself is scored by its own case set, with
`built-in/transforms/sentence_repair/score.py`. Three scripts score it on
larger sets and need the models, so they are run by hand:
`scripts/check-sentence-join.sh` (the joins, against
tests/sentence-boundary-cases.json), `scripts/check-bare-capital.sh` (the
capitals rule, against tests/bare-capital-cases.json) and
`scripts/check-french-boundary.sh` (the French readings).

## What ParrotFlow makes of an app

```sh
$PF --profile com.openai.codex ChatGPT
$PF --profile com.mitchellh.ghostty Ghostty
```

Prints the four things `AppProfile` decides from an app's identity: whether its
focused element can be believed (`examine`, `screen` or `blind`), where the pill
opens (`ladder` or `window`), whether the visible pane can be read as context,
and which rich pasteboard flavour a paste into it may carry (`plain`, `html` or
`rtf`).

`paste` is `plain` until the app is measured — see
[proposals/formatted-paste.md](proposals/formatted-paste.md) and `--paste-probe`
below. A terminal and a blind app return before the lookup is reached, so
neither can be promoted out of plain by adding a line to a set.

The name is optional and matters only for terminals, which are matched on either
half — one terminal ships under several bundle ids. Blind apps are matched on the
bundle id alone.

`scripts/check-profiles.sh` runs this over `tests/profile-cases.yaml`. It is the
only part of the destination path that can be checked without a screen and a
real app in front, so it runs in CI. It does not check what an app actually does
— that Codex refuses `AXManualAccessibility`, that a ⌘V lands — only that the
classification is what the case file says.

## What kind of word each word is

```sh
$PF --tag "he asked" --lang en
$PF --tag "Sarah a reporté la réunion" --lang fr
```

Prints the tokens a `returns: json` transform is handed as `tokens`: the offset,
the length, the word, its tag and its lemma. The tags come from macOS
`NLTagger` under `.nameTypeOrLexicalClass`, so `Sarah` is a `PersonalName` and
`Postponed` is a `Verb`. That is the one question a stage cannot answer from a
string — whether a capital is the decoder starting a clip or the speaker naming
somebody.

`--lang` matters. `NLTagger` will not guess a language from four words and
returns `Other` for everything without one. In a pipeline the language comes
from the scope; here it falls back to the first configured language.

## The syrinx parse of a sentence

```sh
$PF --parse "I want to, I mean, I need a ticket to Paris on Tuesday."
$PF --parse "Je n'ai pas vu qu'il l'aimait." --lang fr
$PF --parse --batch items.json [--with-mask] [--vectors]
$PF --parse --encode "<text>"
```

Prints what a transform with `parse: true` is handed as `parse`, one line per
word: index, word, head, relation, part of speech, features, NER type,
offset-length and the four tag probabilities. `--lang` picks the splitter's
table, `en` when left out. The model is the slot model's package; the first run
fetches it.

`--batch` reads `[{"id", "language", "text" | "words"}]`. A `text` item is split
and windowed as the pipeline does it. A `words` item is one window of those
words. Each item prints one JSON line: the word records with full-precision
tags, the ids of each window, and `ms`, `parse_ms` and `ner_ms`; or
`{"id", "abstain"}`. A summary line ends it: load seconds, first, median and
slowest item, the memory footprint after each load and at the end, and the
peak. `--with-mask` loads the slot model's `mask` and runs one prediction on
it first, to measure all three functions resident together. `--vectors` adds
each word's `vector`, as `parse: vectors` sends it.

`--encode` prints the parser tokenizer's ids for the whole string.
`scripts/check-parser-tokenizer.sh` compares them with HuggingFace's, and
`scripts/check-parser-parity.sh` compares `--batch` with the Python reference
on `tests/parser-parity.json`.

## Where the input stage cuts a field

```sh
$PF --input-test "the quick brown fox" 4 5 [limit]
```

Takes a field, a caret, how much is selected and a budget. Prints the three
blocks the `input` stage would publish, delimited with `⟪⟫` so their own spaces
are visible. `scripts/check-input.sh` scores it against
`tests/input-cases.txt`. The capture itself needs a real focused field and the
accessibility grant, so it is not faked here — see
[pipelines.md](pipelines.md#input-what-is-already-in-the-field).

## Reading an app's screen

```sh
$PF --tree-test
$PF --tree-read <bundle-id> [--runs N] [--window <title>]
```

`--tree-test` scores the screen readers on built-in fixtures. No app, no
accessibility. It runs Slack's label rules on the fixtures, then the same
fixtures turned into records, then whole windows built by hand. Then the
generic, Teams and Outlook readers on windows built as records, and the press
read's deadline on a fake clock.

`--tree-read` prints what the `context` stage would publish for that app's
window, with `transcription.context.every_app` on. It starts from the app's
focused element and reads the pane around it. With nothing focused, it reads
from each composer in Slack, and from the focused or main window elsewhere. It works for any
app except the ones it never reads: password managers, the system's password
prompts, Keychain Access and System Settings (`ContextReader.deniedBundleIDs`).

A `shape` line gives counts only: the reader, text lines and chars, place
length, code spans, records walked, which rule picked the pane, and whether the
walk stopped early. `--runs N` (1 to 50) reads N times and prints the words
once. `--window` reads the window whose title contains the text, from the
window down, so a scratch window can be read beside the ones in use.

It needs the accessibility grant. It sets
`AXManualAccessibility` on the app, as the app itself does when you switch to
it.

## Text insertion, which is the risky path

```sh
$PF --peek 3 [--find <sentinel>]
$PF --edit-test <needle> <replacement> --find <sentinel> [--after 3] [--literal]
$PF --span-test <start> <length> <replacement> --find <sentinel> [--after 3]
$PF --clipboard-test
$PF --landing-test
$PF --span-rule
$PF --paste-probe <plain|markdown|html|rtf|all> [--file <fixture.md>] [--bare] [--show]
```

`--peek` reads the surface the way the app would — the value, the selection, and
then the same thing as `Surface` sees it: the content as one string and the span
as offsets into it. That last block is the one that decides what a write does;
when it and the raw accessibility lines above it disagree, the surface block is
the one that matters.

The `offsets` line says whether the two can disagree at all. An app's value is a
string and its selected range is a number, and nothing guarantees the number
indexes the string — Chromium's does not. Every block boundary appears in the
value as `\n` and is skipped by the offsets, so a caret at the end of a
three-paragraph message reports two characters early:

```
value     96 chars, 3 line(s)
range     location 94, length 0
offsets   asked 62+12, the app answered "es Tuesday m" where the value has "Does Tuesday" — the app's offsets run 2 behind
  span    96+0 — ""
```

`range` is what the app said. `span` is what it meant, measured with
`AXStringForRange` and corrected. When the two differ, everything aimed by
arithmetic on the value — where a rewrite is written, what the `input` stage
reports either side of the caret — was wrong by that much before the
correction.

`markers` is where the `input` stage puts the caret when the field has a line
break. It reads the selection through Chromium's text markers rather than the
range, so it is right where `range` runs behind. `scripts/probe-offsets.sh`
compares both against what a Chrome page really set.

`--edit-test` performs a real in-place edit after a delay, finding the text by
searching for it. `--span-test` does the same to a character range given
outright, which is how the app itself now works — a caller that knows which
characters it wants changed says so, and nothing searches for anything.

`--find <sentinel>` is **required** for both: without it these write into
whatever happens to be in front, which during a test run is as likely to be a
real window as the scratch one you meant.

`--clipboard-test` needs neither a window nor a sentinel. A paste borrows the
clipboard, so an in-place edit that gets refused arrives at its own fallback
with the count already moved by its own paste — this checks that the fallback
writes anyway, that it still refuses once somebody else has copied, and that the
restore queued behind the paste does not land on the rewrite. Your clipboard is
saved and put back.

`--landing-test` checks the second look at focus for a press that found nowhere
to type. The words paste only when a field of the same app has focus by the
time they are ready. Anything else copies. It also checks the ⌘V by hand that
follows: the usual offer appears only when our words are still on the
clipboard and sit right before the caret of a field, line endings aside.

`--paste-probe` answers a different question: which pasteboard flavour each app
accepts. A pasteboard item can carry `public.html`, `public.rtf` and plain text
at once and the receiving app picks, and nothing in this repository can say
which. So this puts one fixture on the clipboard and stops. You press ⌘V
yourself, which keeps the test about the flavour and not about the event tap.

It renders through `Markup`, which is what `TextInserter` writes with. One
registry, two callers, so what you score here is what the app will get.

The fixture exercises seven things in one paste — bold, italic, code, bullet,
nested bullet, numbered list, link — and a link counts twice: the words it was
written on, and the URL behind them. `--file` swaps in your own Markdown and
refuses to run without a path, rather than falling back to the fixture and
scoring a document you did not ask for. `--show` prints the Markdown, the plain
text and the HTML.

**Run `all` first.** It puts HTML and RTF on one item, which is the shape a
shipping paste has, so an app that keeps everything under it is finished and
needs no entry. A single flavour is the follow-up, for an app that scored badly,
to find out which one to withhold.

Plain text rides along with every flavour, because a rich flavour alone is not a
shape anything puts on a real clipboard — a clipboard manager reads it as empty,
and a paste that lands as plain looks the same as a paste that did not land.
`--bare` withholds it, to ask whether an app *could* have taken the rich flavour
or only preferred not to.

`--bare` works for `html` and not for `rtf`. Setting `public.rtf` on an item
makes AppKit derive the plain-text types from it, so RTF is never offered alone
and that question cannot be asked of it. The command says which case it is in.

Unlike `--clipboard-test`, this does **not** put your clipboard back. The
payload has to survive for you to paste it.

The matrix it exists to fill is in
[proposals/formatted-paste.md](proposals/formatted-paste.md).

`--span-rule` needs nothing at all. It scores the range a rewrite is turned into
before any app sees it: the smallest range is often one no paste can carry — an
insertion is a caret with nothing selected, a deletion pastes an empty string,
and a trailing space is Slack's to trim — so the span grows until it covers a
real character and neither end of the replacement is whitespace.

## Looking at the floating surfaces

```sh
$PF --panels preview 20       # put one surface on screen and leave it there
$PF --panels sequence 40      # run a whole dictation's worth of states, on a loop
$PF --panels tutorial 60      # every tour screen, on a loop, in one window
$PF --panels callout 12       # the callout the install leaves under the icon
$PF --panels names 40         # just the vocabulary screen
$PF --panels slack 30         # just the Slack screen
$PF --panels hack 20          # just the transforms screen
$PF --panel-sheet s.png       # draw every surface into one PNG, light beside dark
$PF --tutorial-sheet t.png    # the tour's beats, one per row
$PF --tutorial-sheet n.png names     # one screen's beats
$PF --tutorial-sheet s.png slack
$PF --tutorial-sheet h.png hack
$PF --tutorial-sheet w.png walk      # every screen as the setup window frames it
$PF --tour-film out names,slack,hack:2 15 3  # the tour as numbered PNGs, for a film
```

`--panels` takes `pill`, `notice`, `caution`, `failure`, `speaking`, `paused`,
`thinking`, `offer`, `confidence`, `learn`, `learn-long`, `selector`, `selector-long`,
`selector-two`, `vocabulary`, `punctuation`, `rule`, `dictation`, `preview`,
`microphone`, `keyboard`, `update`, `languages`, `models`, `setup`, `launch`, `sequence`,
`tutorial`, `names`, `slack`, `hack`, `downloads` or `ready`.
`--panel-sheet` draws all of
them at once, which is where drift between them shows up.

The tour is what the setup window really plays while the models download. It
comes after the permission screens and the list of models, it loops for as long
as the download takes, and the walk moves on to eSpeak NG once it has played
through once and every model is in. Both halves of that matter: the download
often finishes while the permissions are still being granted, and the speech
model lands about a gigabyte before the rest.

There is nothing to press on it. The tour turns its own pages, and under
`--panels` it simply loops. The bar in the corner is the downloader's own
figure: drawn, never read out, and full when the models are in. Each screen
keeps the height of its own tallest beat, so the window changes size at a cut
and never inside one.

There are three demonstrations, and a screen that opens them.

The opening is `downloads`: the words "Downloading models" and a bar, in the
middle of the screen, which then lift into the corner and stay there for every
screen after it.

The first demonstration is **ParrotFlow understands what and who you are
talking about**, told in four dictations. Two of them are
corrected by hand and the app offers to keep each correction: `My teammate Mick
is a software engineer.` becomes `Mik`, and then the field is emptied and `my
friend Mick plays the guitar.` comes back as `my friend Mik plays the guitar.` —
the rule the first correction saved, written over the second name — so the person
puts the letter back and the app keeps that too. Two names are one sound after
that, and the last two dictations are dictated into a field that already holds
the first of them and need nothing done to them: `Mik is writing code.` is said,
and then `Mick is a musician.` goes in at the end of the same line, where the
caret was left.

The second is **Dictations are shaped around your work**: a sentence in the
Slack composer, a PR number that arrives as a link, the options panel on the
hotkey, `add slack mention` turning a name into a mention, and the message going
out with its preview.

The third is **Extensible**: four config examples — a `replace:` table, a
`command:`, a `prompt:` and the agent that writes them for you — each shown as
the config file writes it and as it changes a dictation. The `command:` one ends
on two ways to reach the same transform. First the panel those transforms put on
the pill, with the key each was given on its chip. Then the panel gives way to
the pill that is up while the mic is open, labelled with the words about to
change, and the spoken command arrives beside it a word at a time.

The first two are dictated into the same composer — one surface, drawn once —
with their own line in it. `tutorial` plays the four screens the setup window
plays, on one clock, cutting from each into the next — `ready` is not one of
them. The dots at the bottom count pages rather than screens, so there are
seven: the last screen is four config examples, and each has a dot of its own
you can click. `names`, `slack` and `hack` play one on its own, which is what
you want while editing one. They were cross-faded for a while and are
not any more: an `opacity` over a whole screen is one SwiftUI draws into a layer
of its own, and the window stopped drawing new frames from the hand-off onwards.
Each screen is a function of how long it has been running rather than a list of
timers, so they loop for as long as you give them without drifting, and a
dropped frame cannot leave one a beat behind. They need the app bundle rather
than the bare binary — the meter is drawn from `ParrotSolid`, and without the
resources it falls back to a capsule.

`--tutorial-sheet <png> <screen>` stacks one frame per beat, which is the only
way to look at a beat without waiting for the loop to come round. The foot is
left off those frames: `ImageRenderer` cannot draw a button. `--tutorial-sheet
<png> walk` answers the other question — every screen inside the setup window's
own frame, with the buttons on. It is drawn the other way round, so the pill
comes back in a black box on the beats that have one.

`--tour-film <dir> <screens> [fps] [speed]` writes every frame of a film of the
tour as a numbered PNG, for ffmpeg to make a video or an animated image out of.
Nothing is recorded and no window opens: the screens are functions of elapsed
time, so the film is a walk up the clock, and it comes out the same every run.

With one exception. The highlight that sweeps the download bar runs on a clock
of its own, on purpose — a light crossing a bar has nothing to be in step with
— so `downloads` is the one screen whose frames differ from run to run. The
others draw the bar only while something is downloading, and a film has
nothing downloading.

A screen may be cut short: `hack:2` plays the first two of that screen's four
config examples and moves on where the third would have started. A screen with
no number plays whole.

`speed` multiplies the step — `2` asks the clock for twice the time per frame,
so the film plays at twice the pace. The stretches a screen dims over are held
at 1x whatever `speed` says: a screen dims over the thing it is about, so those
are the beats worth watching, and a keystroke or an answered offer at 2x goes by
in under a second.

The download bar, the "WHILE YOU WAIT" kicker and the dots are all off — this is
the app, not an install. One canvas holds the whole film, because a video cannot
change size partway: it is as tall as the tallest screen, measured on every
frame, and the screens are top-aligned in it. Assemble with two passes for a
GIF, one for anything else:

```sh
$PF --tour-film frames names,slack 15 2
ffmpeg -framerate 15 -i frames/frame-%04d.png -c:v libx264 -preset slow \
  -tune stillimage -pix_fmt yuv420p -crf 14 tour.mp4
ffmpeg -framerate 15 -i frames/frame-%04d.png -vf scale=760:-1:flags=lanczos \
  -c:v libwebp_anim -q:v 92 -loop 0 -an -r 15 tour.webp
```

`yuv420p` halves the chroma plane and refuses an odd side, so the canvas is
rounded up to an even width and height. A GIF wants `palettegen`/`paletteuse`
with `dither=none` — this is flat colour on a flat ground, and the Bayer dither
puts visible noise on the words.

`confidence` is the same offer with `feedback.confidence` on: the sentence
above the chips, each word coloured by how sure the decoder was of it, and the
decoder's score for the whole utterance under it, on bands of its own. It is
the tallest pill there is — four rows when it also warns.

The sheet carries two more: the warning on its own, an amber pill with one
line, which is what `low_confidence` draws with the colours off and what most
people will ever see of this; and the same pill in scarlet after it has held a
Return. Those two have to read as one escalation rather than two moods, which
is a thing you can only see side by side. See
[configuration.md](configuration.md#low_confidence--when-the-words-may-not-be-your-words).

`microphone` is the Bluetooth notice, with a made-up device name. It is the one
surface with something to click besides the offer: *Why* opens the reasons and
resizes the panel, *Got it* dismisses it. The sheet draws it both ways.

`selector` is the pill for a place the vocabulary step could not settle. The
sentence is written once and the two options stand one above the other, with the
prose running through the middle of the stack. Nothing is marked: a click on
either option is the answer. `selector-long` is the same one place in a sentence
the window has to cut at both ends.

`selector-two` is a sentence with two open places, which is two questions. The
pill asks about the first; the answer is written into the words, and the pill
comes back with the second, counted "2 of 2" beside the question. The last
answer prints the sentence it would type.

A real dictation raises the same pill whenever the vocabulary gates leave a
place open — see [transcription.md](transcription.md). What the answer does to
the words is `--selector`, below.

All three wait six seconds before the pill comes up, then read the caret and
hang the panel off it, the way the app aims at the press. Click into a document
during those six seconds. When the app in front gives no caret the preview falls
to its window's bottom edge, and with no window either to a line drawn in the
middle of the screen; the log says which rung answered.

`offer` is the one state that takes the mouse — hover a chip to light it, click
one to print which was chosen. Every other state lets clicks through, so the
pill is never a hole in your screen while you are dictating.

It is also the one state that fades. It stands at full strength for four
seconds and thins out over the next two, the same as in the app, so it leaves
on its own.
Put the pointer on it and the fading stops, which is both what the app does and
how you keep it on screen for as long as you want to look at it.

`setup` is the first-run window, on the one screen the walk ends on. This
process fetches nothing, so it runs on a sample registry whose percentage
climbs — which is the part of that screen a still cannot show. The sheet draws
the same screen in its four states: *Almost ready*, *Ready*, *Something was
switched off*, *Something did not arrive* for each of the two models a
dictation waits on, and the same screen after eSpeak NG was skipped. The title
is the state, so those are the thing to compare. The alert *Done* raises when
eSpeak NG is missing is a sheet on the window and cannot be drawn here.

`sequence` is the one that cannot be checked from a still. The pill is a single
panel that changes width and crossfades its contents rather than being replaced
— hot mic, decoding, applied, the offer, gone — and whether that morphs or
jumps is only visible in motion. It loops for as many seconds as you give it.

## Coding agents' voice

```sh
$PF --install-claude-hooks [--folder <dir>]...   # voice.agents.claude unless --folder
$PF --uninstall-claude-hooks [--folder <dir>]...
$PF --install-claude-hooks --agent codex [--folder <dir>]  # voice.agents.codex, $CODEX_HOME or ~/.codex
$PF --uninstall-claude-hooks --agent codex [--folder <dir>]
$PF --claude-voice-test [cases.yaml]             # text rules; no config, no audio
$PF --claude-spoken <session.jsonl>              # what the last turn would say
$PF --claude-catch-up <missed.json>              # one session's missed answers, as one summary
$PF --claude-explain '<PreToolUse json>' [--context "<text>"]  # one progress line, explained
$PF --claude-remind <cases.yaml> [--runs N]      # session reminders on a case set, scored
$PF --claude-lines <cases.yaml> [--runs N] [--only answers|statuses]  # spoken answers and status lines, scored
$PF --claude-say "<text>" [--tone "<instructions>"] [--voice <name>]  # say it
$PF --claude-say "<text>" --output <clip.wav>     # into a 24 kHz WAV instead of the speakers
$PF --claude-say "<text>" --language en           # the English voice, whatever the text reads as
$PF --claude-say "<text>" --tts-cache <dir>       # PocketTTS models from <dir>, not ~/.cache/fluidaudio
$PF --claude-rows [seconds] [--any]              # the Claude app's sidebar rows, and the session of each
scripts/tone-lab.py                              # a page to try tones on recent lines
```

`--claude-rows` reads each Claude app window's sidebar rows and prints which
running session each one is. It needs Accessibility, so run it from a terminal
that has it. With seconds, it shows the speaking mark on the first matched row
and a waiting mark on the second, and the glow on the first window's chat pane,
for that long. `--any` marks the first two
rows of every window instead, matched or not. It exits 1 when no row matches.

`--claude-say` speaks in the text's language. With no remote voice, it waits
for that language's PocketTTS pack, downloading it if needed. With `--output`
it prints the load times, the first sound, the real-time factor and the
memory footprint, so a pack can be measured without the speakers.

The app installs and removes the hooks by itself when `voice.enabled` or
`voice.agents` changes, so set those too, or the app undoes a hand install at
launch. These two flags do it by hand, and keep their names. `--agent codex` writes Codex's `hooks.json`;
approve the hooks once in Codex afterwards. They must run from the installed app,
not from `.build`. A binary outside an app bundle cannot tell the dev build from the release build,
so its hook would reach the wrong app. `--speak-event` sends stdin to the
running app, as the hooks do with `nc`; it is there for testing. See [configuration.md](configuration.md#voice).
`--claude-catch-up` reads `{"project", "away", "request", "replies": [{"reply",
"recap", "ago"}]}`, times in seconds, and prints the plain answers and the summary.
It exits 1 when the summary fails, so the app would say the plain answers.
`--claude-remind` makes each case's reminder as the app would, from `task`,
`request` and `latest`, and prints the model's text beside what is said. A case
fails when its reminder matches a `never` pattern, when it is said for a
`want: none` case, or when it is silent for another. It exits 1 when any case
fails. The set is
`tests/claude-reminder-cases.yaml`. It calls the voice's `model`.
`--claude-lines` does the same for spoken answers (`rewrite.md`) and status
lines (`explain.md`). A line fails when it misses a `want` pattern, matches a
`never` one, runs over `max_words`, or does not match its language's `must`
pattern. An answer also fails when it says five words in a row from a short
request back. The set is `tests/claude-line-cases.yaml`.
mini-swe-agent has no hooks to install. It speaks through a plugin. See
[integrations/mini-swe-agent/README.md](../integrations/mini-swe-agent/README.md).

## Updates

```sh
$PF --update-check [--after-days N]
$PF --update-install [--dry-run]
```

## The check scripts

Every rewrite in this repo has a case set and a script that scores it. They are
the fastest way to know whether a change to a prompt, a pattern or a stop list
made things better or only different.

```sh
scripts/check-pipeline.sh          scripts/check-replacements.sh
scripts/check-keyed.sh             scripts/check-dates.sh
scripts/check-routing.sh           scripts/check-wake.sh
scripts/check-split.sh             scripts/check-grammar.sh
scripts/check-inplace.sh           built-in/transforms/numbers/score.py
built-in/transforms/dates/score.py built-in/transforms/money/score.py
scripts/check-default-config.sh    scripts/check-transform-folders.sh
scripts/check-eval.sh              # every case set, scored
scripts/check-compose.sh           # what a prompt says once the scope is in it
scripts/check-context.sh           # what the context stage publishes for a screen
scripts/check-input.sh             # where the input stage cuts a field, and the caret
scripts/check-pipeline-config.sh   # which pipeline a config resolves to, and what is refused
scripts/check-schema.sh            # the config schema against the parser, and unknown-key warnings
scripts/check-envelope.sh          # what a returns: json command is handed, against --envelope-schema
scripts/check-python-types.sh     # mypy --strict over the built-in Python
scripts/check-skill.sh             # the keys, flags and files the public parrotflow skill names
scripts/check-join.sh              # fitting a clip to the text either side of the caret
scripts/check-span.sh              # a composer-shaped page, or Slack, or Outlook
scripts/probe-offsets.sh           # measures whether an app's offsets index its own value
scripts/check-vocabulary-config.sh # what vocabulary.yaml adds up to, old keys included
scripts/check-possessive.sh        # whether a possessive survives a substitution
scripts/check-spells-rule.sh       # the old spelling-lesson rule, which the stage no longer reads
scripts/check-suggest.sh           # which words the correction panel proposes
scripts/check-no-voice.sh          # nothing in git is one person's voice
scripts/check-audio-recovery.sh    # a microphone that changes leaves a usable engine
scripts/check-profiles.sh          # which app gets examined, named, or read for context
scripts/check-clipboard.sh         # when a rewrite may go to the clipboard, and stay there
scripts/check-landing.sh           # when a press with nowhere to type pastes after all
scripts/check-span-rule.sh         # which range a rewrite is written as, before any app sees it
scripts/check-bug-report.sh        # what a bug report carries, and that it carries no home path
scripts/check-slot-tokenizer.sh    # the slot tokenizer against HuggingFace's own
scripts/check-parser-tokenizer.sh  # the parser tokenizer against HuggingFace's own
scripts/check-parser-parity.sh     # the parse against the Python reference (needs the model)
scripts/check-sentence-probe.sh    # the three readings of a boundary (needs the model)
scripts/check-judge.sh             # the term judge against Python (needs the model and adapter)
scripts/check-sentence-window.sh   # the window a boundary is read over, against hand-written cases
scripts/check-slot-gate.sh         # where a name proposal is routed (needs the model)
scripts/check-slot-gap.sh          # what the slot says about a rewrite (needs both models)
scripts/check-sentence-case.sh     # the word after a removed sentence mark
scripts/check-invented-tail.sh     # the endings the decoder wrote over silence
scripts/check-fusion.sh            # where Cohere's text takes words back from Parakeet's
scripts/check-sentence-join.sh     # which sentence marks sentence_repair removes (needs the models)
scripts/check-bare-capital.sh      # which mid-sentence capitals sentence_repair lowercases (needs the parser)
scripts/check-upgrade-config.sh    # what --upgrade-config writes, against tests/upgrade-config/
scripts/check-python-runner.sh     # the warm Python worker: a raise, a hang, a kill, an edit
scripts/check-selector.sh          # where an open place lands, and what an answer writes

PF_VIEWPORT=Ghostty scripts/check-inplace.sh   # the same set, in another terminal
$PF --peek 3 --via-copy                        # what Select All + Copy hands back

scripts/validate-prompt.py gemma4:e4b        # spelling + French correction sets
scripts/validate-generic.py                  # free-form instructions
scripts/validate-gate.py                     # what should never be treated as a command
```

Several read their input out of `Config.defaultYAML` or
`built-in/config.example.yaml` rather than a fixture, so what gets scored is
what a new install actually gets.

See [authoring.md](authoring.md) for the loop these belong to.

## The log

```sh
make logs                                # tail the dev log
VARIANT=release make logs                # tail the shipped app's
tail -f ~/Library/Logs/ParrotFlow.log
```

It records the hotkey, both permission states, every clip written, every stage
that was skipped and why, and the before-and-after of every rewrite a model
made. A stage that silently does not run looks exactly like one that ran and
found nothing — only one of those is answerable by editing a condition, so the
log distinguishes them.

It is for reading over your own shoulder while something goes wrong: prose,
second resolution, and a rolling buffer that throws the oldest away at 1 MB.
Ask a question of more than one dictation and you want the trace instead.

## The trace

```sh
tail -1 ~/.config/parrotflow/recordings/trace.jsonl | jq .
```

One JSON object per line, appended and never rotated, beside the clips it
describes. It holds what the decoder actually returned before anything touched
it — the raw text, its confidence, and **every word with its start, end and
confidence** — plus the speech gate's segment boundaries and its own cost, one
row per decode arm, then each pipeline stage with its sub-steps, what it
changed and what it cost in seconds, and finally the text that was delivered.

`v: 3` replaced a stage's `before` and `after` with `edits` — what it changed,
in the coordinates of the text it was handed. Applying every stage's edits in
order to `cohere.fused`, or to `asr.text` when there is no `cohere`, gives
`final`, which is the one thing that ties the stage
list to the two ends. Older lines are `v: 2` and were never converted: nothing
in 3 is derivable from 2 except the edits themselves. `wav` joins a line to its recording; `source` is
`live` for something you spoke and `cli` for a `--transcribe` re-run, so a
sweep over the archive does not read as a day of dictation.

The decoder computed all of it either way. It used to be dropped one line after
it arrived.

`kind` says which sort of line you are holding.

- **`dictation`** — the shape above.
- **`correction`** — `heard`, `corrected`, and `via` (`panel`, `command` or
  `learn`). Written whenever a rule is taught, which is minutes after the
  transcript it is about and from a different place entirely, so it gets its
  own line rather than a field on one. These are the only human labels in the
  system, and nothing else on disk can reconstruct them.

`v` is the schema version — records written before it existed have no `v` and
should be read as 1.

A note on what is **not** here. `lang` is ParrotFlow's own verdict, the one a
`when: language == "fr"` step reads; Parakeet reports no language of its own,
so there is nothing else to log. `app` carries the name and the bundle id and deliberately
not the window title, which is the highest-yield field available and the one
that leaks document names, client names and ticket subjects. And a correction is
only recorded when ParrotFlow mediates it — reading the field back after the
text has landed would catch more of them and would mean looking at another app's
content after focus has been given away, which is a different thing to be.

Nothing derived is stored: pause gaps, filled pauses, confidence dips and
whether a gate would have fired are all computable from `asr.words` and
`vad.segments`, and baking them in would mean recomputing history every time a
threshold moves.

The questions it answers, which the log cannot:

```sh
cd ~/.config/parrotflow/recordings

# Which words is the model least sure of? Candidates for the replacement
# table, ranked instead of guessed at.
# `[]?` because a dictation that failed before the decoder returned is still
# written down, with a null `asr` — and iterating that aborts jq outright.
jq -r '.asr.words[]? | select(.confidence < 0.5) | .word' trace.jsonl |
  sort | uniq -c | sort -rn | head -20

# A dictation whose ending went missing: did the decoder stop, or the gate?
# Both halves are guarded: `vad` is absent whenever the speech gate is off or
# its detector would not load, and a record can have every word and no segments.
jq -r 'select((.asr.words|length > 0) and (.vad.segments|length > 0)) |
       [.wav, (.vad.segments[-1][1]), (.asr.words[-1].end), .vad.total] | @tsv' trace.jsonl

# A dictation that vanished whole: the gate heard speech and the decoder wrote
# nothing at all. Distinct from the query above, which needs words to measure a
# short ending against. 59 of 16,288 records over three weeks, and the reason
# `silenceRetryPads` exists — see Transcriber.swift.
jq -r 'select(((.asr.text // "") | length) == 0 and (.vad.segments|length > 0)) |
       [.wav, .vad.speech, .vad.total] | @tsv' trace.jsonl

# How much of a dictation is spoken before the microphone is recording.
# `capture.first_sample` is seconds from the key going down; `capture.engine`
# is the part of it spent getting the audio graph running. Live dictations
# only — a clip replayed from disk was never pressed for.
jq -r 'select(.capture.first_sample) |
       [.wav, .capture.engine, .capture.first_sample] | @tsv' trace.jsonl

# Which arm decoded what you heard, and what the losers cost.
jq -r 'select(.decodes) | .decodes[] | [.arm, .seconds, .reached, .taken] | @tsv' trace.jsonl

# Where a stage's time really goes. `vocabulary` is one number covering an
# exact pass, a near-miss pass, a phoneme pass and two gates.
jq -r '.stages[]? | .name as $s | (.parts // [])[] |
       [$s, .name, .seconds, .note] | @tsv' trace.jsonl | sort -k3 -rn | head

# Every word a stage changed, and to what.
jq -r '.stages[]? | .name as $s | (.edits // [])[] |
       [$s, .was, .now] | @tsv' trace.jsonl

# Press to text, end to end. `capture.at` is the key going down, to the
# millisecond; `at` is when the pipeline finished and only to the second.
# `.stages[]?` and a default: a clip the gate refused has `capture.at` and no
# stages at all, and `add` over nothing is null.
jq -r 'select(.capture.at) |
       [.capture.stopped, .vad.seconds, .asr.processing,
        ([.stages[]?.seconds // 0] | add // 0)] | @tsv' trace.jsonl

# What each stage really costs on your own sentences.
jq -r '.stages[]? | select(.seconds) | [.name, .seconds] | @tsv' trace.jsonl |
  awk '{n[$1]++; s[$1]+=$2} END {for (k in n) printf "%-28s %6.3fs  ×%d\n", k, s[k]/n[k], n[k]}' |
  sort -k2 -rn

# Where the vocabulary stage's time goes. It has two halves that call a model
# and the stage's own `seconds` covers both: `sound_ms` is the sound pass
# asking the G2P model for pronunciations, `gate_ms` is the term judge
# deciding. A dictation past a second here is
# almost always one of the two, and this says which.
jq -r '.stages[]? | select(.name == "vocabulary" and .vars.gate_ms) |
       [.seconds, .vars.sound_ms, .vars.gate_ms, .vars.slots] | @tsv' trace.jsonl |
  sort -rn | head -20

# Every dictation a prompt stage rewrote, and into what.
jq -r '.stages[]? | select(.before and .before != .after) |
       [.name, .before, .after] | @tsv' trace.jsonl

# Which stage conditions are doing the skipping, by category rather than by
# whichever regex happened to be written into the prose.
jq -r '.stages[]? | select(.skip_reason) | .skip_reason' trace.jsonl |
  sort | uniq -c | sort -rn

# Every rule you have ever taught, and from where.
jq -r 'select(.kind == "correction") | [.via, .heard, .corrected] | @tsv' trace.jsonl
```

## The timeline

`trace.jsonl` says what each stage cost. It cannot say what the *decoder* cost,
because only the winning arm is recorded, and it has no zero — `at` is written
when the pipeline ended, to the second. A timeline has both.

On by default, and rotating at 64 MB — `logging.spans: false` turns it off.

One line per dictation in `spans.jsonl`, beside `trace.jsonl`. Each line is a
flat list of spans threaded by `parent`, measured in seconds from `t0` — the
key coming *up* for something you spoke, and the start of the run for a
`--transcribe` replay.

Zero is the key going up, not going down. Holding a key for fifteen seconds is
not work the app did, and drawn to scale it squashes the second that is. What
the press cost — the wait for the engine, the wait for the first sample, how
long you held it — is in `capture` on the `trace.jsonl` line, which is where a
number belongs when it is not a span.

```sh
# what the last dictation spent its time on, longest first
jq -r '.spans[] | [.dur, .kind, .name, .note] | @tsv' spans.jsonl |
  tail -40 | sort -rn | head

# every decode of the same clip, including the arms that lost
jq -r 'select(.source=="live") | .spans[] | select(.kind=="decode") |
       [.name, .dur, .note] | @tsv' spans.jsonl
```

A span is wall-clock time the app spent. Word timings and speech segments are
positions *in the audio* — they look the same and mean nothing alike, so they
stay in `trace.jsonl` and never become spans.

### Reading it

```sh
ParrotFlow --trace-view              # the last live dictation, on stdout
ParrotFlow --trace-view clip.wav     # a particular one
ParrotFlow --trace-view --redacted   # nothing anybody said in it
ParrotFlow --trace-view --perfetto   # a file to drag onto ui.perfetto.dev
```

```
2026-09-07T14:19:23.206Z   Ghostty   0.797s

  gate                            0.037s  ██                              2.50s of speech
  decode pass 1                   0.190s    ██████████                    reached 6.08s
  decode pass 2                   0.292s    ████████████████              500ms pad, reached 8.40s
  decode pass 3                   0.241s    █████████████                 1000ms pad, reached 9.36s
  vocabulary                      0.245s                    █████████████ Gwen -> Qwen, sarah -> Sarah
    sound                         0.243s                    █████████████ 0 of 80 over the floor
  transform punctuation           0.072s                                  ███  dot -> .
```

Three decodes of the same clip inside a fifth of a second, and a phoneme pass
that took more than the decode and matched nothing. Both are invisible in
`trace.jsonl`, which keeps one figure for the winning arm and one for the whole
stage.

A stage that changed the text says what it changed, in words. A side that is
empty renders as `""`, so `um -> ""` is a deletion and `"" -> really` an
insertion. A stage that moved only whitespace says `spacing`, which is what
`join` usually did. Both halves are capped: a run over six words reads as
`7 words`, and the whole note stops at 56 characters, because a row that wraps
is a row nobody reads. The exact character offsets stay in `trace.jsonl`, where
`edits` keeps them — see `--trace-edits`. `--redacted` drops every note, so a
timeline in a bug report carries none of it.

From a terminal it goes to stdout, so it pipes and it **diffs** — two of these
through `diff` answer "did that change make it slower", which no chart does.

Run from a transform, where there is no terminal, it writes a file and opens it.
The file goes to the temporary directory, named after the clip:
`trace-2026-09-07T16-36-41-18F52ACD.txt`. Named, so a second press opens a new
document instead of rewriting one your editor already holds — an editor shows
you the buffer it loaded, so a fixed name means reading the previous dictation
and believing it is this one. Temporary, because this is a view and not a
record: `spans.jsonl` keeps the timeline, and the system clears these out.

Each decode arm is a row of its own because they overlap: they are three decodes
of one clip running at once, and anything that stacked them would be drawing
something that did not happen.

**`--redacted` is what makes one safe to send.** Timings survive redaction
perfectly and text does not, so it drops the transcript, the app name and every
note, and keeps the shape: a timeline with no words in it still shows that the
phoneme pass took 817 ms. `--bug-report` carries a wordless one already.

**`--perfetto`** writes Chrome Trace Event JSON, beside the text one and named
the same way, to drag onto
<https://ui.perfetto.dev>, for a long dictation where you want to zoom.
Perfetto parses it in the browser and uploads nothing — but the page itself
loads from Google, and the file holds what you said unless you passed
`--redacted`. There is no deep link: `?url=` is HTTPS-only, an `https` page
will not fetch from `http://127.0.0.1` whatever the localhost exemption does
elsewhere, and the alternative is putting your dictations on a public host to
look at a chart.

### A chip that opens it

Not shipped, because a chip claims its letter from every dictation for the nine
seconds the offer is up. Paste it into your own config if you want it:

`built-in/config.example.yaml` ships this entry with `offer:` and `key:`
commented out, so a fresh install can ask for a trace out loud and gains no
chip:

```yaml
transforms:
  - name: trace
    description: open this dictation's trace
    display: Opening the trace
    say: [timeline, timings, why that was slow]
    # offer: true
    # key: t
    done: Trace opened
    command: sh -c 'said=$(cat); app=/Applications/ParrotFlow.app;
      [ -x "$app/Contents/MacOS/ParrotFlow" ] || app=/Applications/ParrotFlowDev.app;
      "$app/Contents/MacOS/ParrotFlow" --trace-view >/dev/null; printf %s "$said"'
```

A full path, because `ParrotFlow` is not on `PATH`, and chosen at run time
because the dev build is at `/Applications/ParrotFlowDev.app/...` and reads its
own `spans.jsonl`. Writing one path literally also makes `--check-config` report
an error on a machine that has only the other build, and that is a check
failure, not a warning.

**Whatever a `command:` transform prints becomes the new transcript.** That is
why `--trace-view` writes everything a person reads to stderr and hands stdin
straight back on stdout: the sentence returns unchanged, so
`finishOfferedTransform` writes nothing to the field and `done:` is what the
pill says. A version before 2026-09-07 printed to stdout instead, and pressing
the chip on one of those replaces the dictation with a file path. This form is
right against either:

```yaml
    command: sh -c 'said=$(cat); "/Applications/ParrotFlow.app/Contents/MacOS/ParrotFlow"
      --trace-view >/dev/null; printf %s "$said"'
```

`t` collides with "the", "this", "that" — so a dictation starting with one of
those, within the offer window, opens a trace. That is the whole cost: the
command only reads, and the window it opens is a text file. A chip that changed anything would want `x` or `z`, which
nothing starts with.

`done:` is what the pill says afterwards. Without it a transform that leaves
the text alone reports "nothing to change" — true about the sentence, and it
reads as a failure for a transform whose whole job is not to touch it.

### Checking the trace itself

```sh
ParrotFlow --trace-edits    # what a stage recorded replays to what it produced
ParrotFlow --trace-spans    # spans survive being closed from many tasks at once
```

Both are in `make test`, as `check-trace-edits`. The first is the one that
matters: a stage stores what it changed rather than both versions of the
sentence, so the corpus is only worth anything if applying the edits in order
to the text the pipeline was handed (`cohere.fused`, or `asr.text` without
`cohere`) gives `final`. It is checked on written cases and several
thousand fuzzed pairs, because the pairs that break a diff are never the ones
anybody thinks to write down.

### Watching it live

```sh
scripts/watch.py                       # follow live dictations
scripts/watch.py --last 10             # the last 10, then follow
scripts/watch.py --stage disfluency    # only where that stage changed something
scripts/watch.py --all                 # include cli sweeps and evals
```

Tails `trace.jsonl` and prints one block per dictation: the decoder's text, then
each stage as a **word-level diff** with what it cost and what it published. It
calls no model and reads no log — the trace record turns up complete, and a
dictation is one to three seconds end to end, so there is no middle to
reassemble.

Two things it does that are not obvious. It filters on `source: live`, because
the Dev trace holds roughly three `cli` records for every one you spoke and a
check script running in another terminal otherwise floods the output. And it
parses only lines that arrived with a newline: records reach 17.8 KB, which is
past the size where a single append is reliably atomic, so a read can land
mid-record.

`--archive <dir>` points it at another variant's directory.

`--transcribe` writes a trace line too, which is what makes it worth having:
change a table, re-run the clips, and both sets of numbers sit in one file
joined to the same audio.

```sh
for f in ~/.config/parrotflow/recordings/*.wav; do ParrotFlow --transcribe "$f" >/dev/null; done
```
