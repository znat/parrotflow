# Pipelines

A pipeline is the ordered list of transforms that runs on a finished
transcript. Use it to make your everyday formatting automatic. Keep actions
you want to choose each time—such as turning a name into a Slack mention—on
the post-dictation offer instead.

## Build the behavior you want

- **Create a transform:** start with [the authoring guide](authoring.md).
- **Run it after every dictation:** add a named step to `transcription.pipeline`.
- **Limit where it runs:** use [conditions](#conditions) or [app filters](#apps).
- **Run it on demand:** use [offer and key](#offer-and-key-or-getting-on-the-pill)
  or [a spoken instruction](#say--what-to-call-it-out-loud).
- **Check it without recording:** use [the pipeline CLI](cli.md#testing-a-rewrite).

A transform defines **what** changes. Its pipeline step or offered action
defines **when** it runs. Adding a definition alone does not make it automatic.

## Read a pipeline

For example, these steps format dates and numbers, remove disfluencies, then
apply the `slack` transform only in Slack:

```yaml
transcription:
  pipeline:
    - transform: sentence_repair
    - transform: dates_en
    - transform: numbers_en
    - transform: disfluency
    - transform: slack
      app: /slack/
```

This is an excerpt, not the complete default pipeline. Keep your other steps
when adding or reordering transforms.

`vocabulary` and `context_spelling` are not in this list. `vocabulary` reads the
decoder's own output, so it runs before the list. `context_spelling` runs after
it. Each has a settings block. See [The fixed passes](#the-fixed-passes).

There is one pipeline, and it runs whatever the language. A step that should
only run in one language says so on the line it affects:

```yaml
    - transform: hesitation
      when: language == "fr"
```

Being in the pipeline is the only way a *stage* runs, which is why a new
install is written with them spelled out: turning one off means deleting a line
you can see, not finding a setting you cannot. With no `pipeline:` at all, or
with `pipeline: []`, no step runs.

The fixed passes are the exception, and they are not in this list at all.
They run with no `pipeline:` and with `pipeline: []`; their own blocks turn
them off. See [The fixed passes](#the-fixed-passes).

`pipelines:`, the map keyed by language, is retired. Nothing under it is read.
`--check-config` exits non-zero and says to write one `pipeline:` list, and the
app says the same at launch, in the log and in the menu bar. Until you rewrite
it none of your steps run, only the fixed passes. Move the lists into
`pipeline:` and put `when: language == "fr"` on the steps that only belong to
one language.

It was three stages until the shapes were counted: `replacements` wrote the
exact matches, `fuzzy` caught the near ones, `vocabulary` judged them, and the
order they had to run in was enforced by hand because the three were never
independent. They are one stage, and the order is no longer something a config
can get wrong.

## The fixed passes

`vocabulary` and `context_spelling` are not in `pipeline:`. Each has a settings
block under `transcription:`, each runs at a fixed point, and `enabled: false`
is the only way to turn one off.

| Pass | What it does | Why it cannot move |
|---|---|---|
| `vocabulary` | Names. Matches every `heard:` rendering in `vocabulary.yaml`, reaches the near misses you have not taught, then settles each match against the sentence it stands in — see [The name stage](#the-name-stage). | It is handed spans measured on the transcript as the decoder wrote it. Any edit above it moves them (F10). |
| `context_spelling` | Spells a dictated word the way the screen writes it. See [Spelling a word the way the screen does](#spelling-a-word-the-way-the-screen-does). | It runs after every listed step, on the text they leave. |

```yaml
transcription:
  vocabulary:
    enabled: true
  context_spelling:
    enabled: true
```

`vocabulary` runs before the list and `context_spelling` after it:

```
asr → vad → vocabulary → pipeline → context_spelling
```

Both still publish into the scope, as `asr` and `vad` already do without being
stages. `when: vocabulary.count > 0` on a transform goes on working, and
`--pipeline --vars` prints the same variables.

**The rule.** A pipeline stage rewrites text and may go anywhere. A pass that
reads the decoder's output is fixed and takes a settings block.

A config that still writes `- vocabulary` in its list keeps working. The line
is read as "on" and nothing else: the pass runs at the head whatever position
it was written in, its options are carried into the block, and `--check-config`
says the line can go. `when:`, `unless:` and `app:` on that line are dropped.
There is no longer a step for a condition to sit on.

`sentence_repair` used to be a fixed pass too, with a
`transcription.sentence_repair:` block. It is a transform now, the first step
of the shipped pipeline. See [Sentence marks a pause put
there](#sentence-marks-a-pause-put-there). A config that still has the block,
or a `- sentence_repair` or `- interpret` line, fails `--check-config`. The app
upgrades such a config at launch. See
[configuration.md](configuration.md#version-and-the-upgrade-at-launch).

## The stages

| Stage | What it does |
|---|---|
| `context` | What is on screen around the field, published as `context.*`. Never touches the transcript. Every app but known password managers and System Settings, and off unless you ask for it — see [Context](#context-what-is-on-screen-around-the-field). |
| `input` | What is already *in* the field and where the caret is, published as `input.*`. Never touches the transcript. Every app but the same password managers and System Settings, never a password field, and off unless you ask for it or `context_spelling` is on — see [Input](#input-what-is-already-in-the-field). |
| `transform` | One entry of `transforms:`, named — see below. The only stage that names something outside itself. |

`numbers` used to be a stage here. It is a shipped transform now, and there is
one script per language — `built-in/transforms/numbers/en.py` and `fr.py`.
`dates` is the same shape and runs above it. `money` is the same shape again
and runs below it. The default config ships the three English steps and nothing
else:

```yaml
    - transform: dates_en
    - transform: numbers_en
    - transform: money_en
```

A config still saying `- numbers` is refused by name, with both halves of the
fix.

**Adding French.** The scripts ship and CI scores them; the config does not
name them. Add one `transforms:` entry per script and one step per entry:

```yaml
transforms:
  - name: dates_fr
    description: dictated dates and clock times as digits
    command: built-in/dates/fr.py
    tests: built-in/dates/cases-fr.yaml

  - name: numbers_fr
    description: spoken numbers as digits
    command: built-in/numbers/fr.py
    tests: { path: built-in/numbers/cases-fr.yaml }

  - name: money_fr
    description: dictated amounts of money with the currency symbol
    command: built-in/money/fr.py
    tests: built-in/money/cases-fr.yaml

transcription:
  pipeline:
    - transform: dates_fr
    - transform: numbers_fr
    - transform: money_fr
```

Dates goes above numbers, in every language. A date is made of number words,
and numbers would write them as digits before dates ever saw them.

Money goes below numbers, for the mirror reason. `numbers_en` writes "twenty
dollars" as `20 dollars`, and `money_en` puts the symbol on it. Numbers leaves a
lone number under ten as a word — "chapter three" — so each money script reads
those ten words itself. `numbers` knows nothing about money.

No step needs a language gate. Each script reads its own words only,
and declines a number whose words are none of its own — measured over the other
language's whole case set, every script changed nothing.

**Money is the exception, and its guard is inside the script.** `dollars` and
`euros` are spelled the same in both languages, which no pair of `dates` files
is. With no gate `money_en` runs first and would write a French `20 euros` as
`$20`. So each money script declines a transcript the pipeline detected as
another language. It counts no words, unlike `numbers`: the text has already
been shortened by `numbers` — "vingt et un euros" is three words once it reads
"21 euros" — and a count would turn the guard off on a French sentence. A short
transcript gets the first configured language from the app, and that script
writes it. `built-in/transforms/money/score.py --cross` runs each script over
the other language's cases and wants no change.

`dates_fr` resolves a bare hour to the next time it comes round: at 12:00 "à
4h" is `16h`. Add `--no-wall-clock` to its `command:` line to write `4h`
instead. English writes 12-hour times and invents no pm.

All three rewrite transcripts that were already correct, so run
`built-in/transforms/numbers/score.py --text "<line>"` — and the same script in
`dates/` and `money/` — to see what they would do before leaving them in. Adding another
language is a copy of one file per folder; see the "Adding a language" note in
each `engine.py`.

**AI model names go above all three.** `model_names` writes a model's version
and size the way the lab does: "Quinn 3.52 billion" → `Qwen 3.5 2B`, "Gemma two
nine B" → `Gemma 2 9B`, "Gemini deux virgule cinq" → `Gemini 2.5`. It must run
above `dates_en`: `numbers_en` turns "three point three eight billion" into
`3.38 billion`, and the split is gone. The default config has it there.

It reads only the numbers right after a name in `FAMILIES`, in
`built-in/transforms/model_names/model_names.py`, so "3.5 days" stays as it is.
A misheard name ("Quinn") becomes the model's only in front of a version or
size the list knows, so "Quinn" the person stays Quinn.
`built-in/transforms/model_names/score.py` scores it.

## What ships unwired

The app copies `built-in/transforms/` into
`~/.config/parrotflow/transforms/built-in/` on every launch. Not all of it is
in the default pipeline: `email` and `priorities` are there with their case
files and no step.

The default pipeline holds what is free and needs nothing running. A prompt
transform costs about a second and does nothing without Ollama.

`punctuation`, `dotted`, `backticks`, `code_identifiers` and `terse` used to
ship here. They were removed, not switched off — the files are gone. Each of
the first four decided that a word you said was code, and the words they acted
on — *dot*, *dash*, *point*, *question mark* — are words people also just say.
They are in git history if you want one back.

## Sentence marks a pause put there

A pause mid-sentence makes the transcriber write a period or a question mark
and capitalise the next word, so one sentence becomes two. The
`sentence_repair` transform takes the mark out again. It is the first step of
the shipped pipeline:

```yaml
transcription:
  pipeline:
    - transform: sentence_repair
    # … the rest of your steps

transforms:
  - name: sentence_repair
    description: repair sentence boundaries a pause cut
    command: built-in/sentence_repair/sentence_repair.py
```

It runs after `vocabulary`, so it sees the names that pass wrote. Keep it
first in the list, so the steps below it read whole sentences. It reads the
syrinx parse and Qwen's readings from its envelope and calls no model itself.
See [transcription.md](transcription.md#a-pause-is-not-a-full-stop) for what
it repairs and what it costs.

Three rules, one per shape:

| Shape | What it does |
|---|---|
| `word. lowercase` | The period goes, unless the word before it is in `lists.abbreviations`. No model: in 9,399 clips this shape was never a sentence end. |
| `word Capital` | A capital mid-sentence is lowercased, unless a guard below keeps it. No pause is read. |
| `word. Capital`, `word? Capital`, `word? 25` | Qwen's readings decide. When `join` wins, the mark goes and the next word is re-cased by the rule above. A comma does not win when the word before the mark hangs off a word after it in the parse (`attaches_across`). |

A capital stays when the parse tags it `PROPN`, when it is in a named entity,
when it is joined to a capitalised `PROPN` at most two words away as
`compound`, `amod`, `flat` or `nmod` (Hugging Face), when it is one letter
(after a joined mark, not when the parse calls it a function word: that is the
article `A`), when it has a capital after its first letter (PR, iOS), when it is `I` or
starts with `I'`, when it is a nationality word in the dictated language, or
when the `vocabulary` pass wrote it. A mark before a line break stays. A
doubled full stop `..` is written as one. The rules are the same in every
language; only the nationality list differs, and French's is empty. The
readings are made in English and French only, so the third rule runs in those
two.

Each rule that needs the parse or the readings is skipped when the envelope
has none, and `sentence_repair.declined` says which. Nothing waits for a
model: the 935 MB sentence model is fetched in the background when a transform
asks for `readings: true`, and until it is in memory the joins are skipped and
the text goes through. It publishes `sentence_repair.count` (joins),
`periods` and `capitals`. Score it with
`built-in/transforms/sentence_repair/score.py`.

**Spoken commands get no repair.** "hey parrot, …" skips every transform, and
this is one.

Delete the line to turn it off.

## The name stage

`vocabulary:` decides which of the substitutions the app made are really names.
It is a stage rather than a transform because the evidence it needs — where
each substituted word sits, and what the decoder wrote there — is measured
during transcription and cannot survive being written to a file.

```yaml
- vocabulary
```

With anything to say about it, spell the stage out — a list entry is either a
name or a mapping, and it cannot be both:

```yaml
- stage: vocabulary
  when: vocabulary.count > 0
  near_misses: true   # optional; default. false matches renderings exactly
  by_sound: true      # optional; default. false matches spelling only
  term_judge_write: 0.7   # optional; the judge writes at or above this
  term_judge_leave: 0.02  # optional; the heard word stays below this
  term_judge_taught_write: 0.05  # optional; the write cut-off at a learned heard: spelling
  max_per_slot: 2     # optional; readings per place, the decoder's included
  max_per_term: 2     # optional; places in one sentence about the same name
```

`max_per_slot` cannot go above 2. A place is one span with one alternative —
what the decoder wrote and the term — so a third reading would be built and
never shown. Refused rather than rounded down, because a number that says one
thing and does another teaches nobody anything.

**An option on the wrong stage is refused.** `near_misses:` on a `transform`
step used to load and do nothing. `--check-config` names
the key, the stage it was written on and the stage that reads it. A switch that
loads and does nothing is somebody believing a gate is off while it runs.

**The term judge decides every place.** Every substitution used to go to
Ollama, one KEEP or REVERT each, at about 900 ms a dictation. Now the term
judge, a 20 MB adapter on the sentence model, answers each place: write, ask,
or keep the heard word. A learned `heard:` spelling, an `expect:` spelling, a
near miss and a sound match each open a place, and none writes by itself. The
judge downloads with the other models. See [configuration](configuration.md).

The word lists, the slot's part of speech, the two tests that read the
sentence, the small-word refusal, the spelling-lesson rule and the lowercase
rewrite of a refused span used to decide some places before or after the
judge. They are gone, and their keys are read and do nothing: `gate`,
`slot_gate`, `portrait`, `slot_floor`, `lowercase_refused`,
`refuse_small_words`, `term_judge_wordlist_write` and
`term_judge_wordlist_leave`. `--check-config` names each one.

**A place the judge does not answer keeps the word that was heard.** Nothing
was written there. With no judge at all, every place keeps what was heard, and
the pill asks about none. Two kinds of rule still write without the judge, and
open no place: a spelling that differs from its term only in capitals, and a
pattern.

`review:` named the model. It is read and does nothing, and `--check-config`
says so; delete the line. `max_slots:` capped one model call and is refused by
name, as `max_readings:` is.

**There is no prompt file, and naming one is an error.** It used to name one
and you owned it. If your pipeline says `- vocabulary: verify_names.md`, delete
the filename. The config will not load until you do. It is refused rather than
ignored because a filename that loads and does nothing is worse: you would edit
that file, see the stage behave exactly as before, and have nothing to tell you
why.

**A place the pass only proposed is a place too.** The near-miss and sound
passes hand over spans they have not written, and the text still holds the
decoder's word there. The question is the same either way — does this name
belong here.

**`near_misses:` widens what a `heard:` rendering matches.** On by default. Two
things, and they are separate mechanisms:

- A word spelled like a rendering but for its apostrophes *is* that rendering.
  `Praises` in the list and `Praise's` in the transcript is a name lost for one
  character, because `\bPraises\b` does not match an apostrophe.
- A word one edit from a rendering, and only when no dictionary knows the word.
  `Versel` opens a place; "praise" does not, even though it is one edit from
  `Praises`.

Neither writes anything. Each opens one more place for the judge, and a place
it does not answer keeps the word that was heard — so the looser match costs a
judge call, not a sentence. `near_misses: false` puts matching
back to exact and whole-word.

`--check-config` prints one line per `vocabulary` step, with the judge's
cut-offs and prompt:

```
  · languages         en, fr
      vocabulary  term judge on (write at 0.70 (0.05 at a learned spelling), leave below 0.02, prompt v2)
```

**`max_per_term` is the one to move if a name is being missed.** One name
reaches the list from five directions — a rule that already rewrote the text,
a fuzzy rendering, the sound-matching pass, the wider spans it builds around a
split name, and the keyword spotter hearing the name somewhere else in the
clip. The cap keeps the two best-evidenced places and says in the log which it
dropped. A learned `heard:` or `expect:` spelling is never dropped: it counts
against the cap, and only the other places are cut. Raise it when a name really does appear
three times in one sentence.

**Order matters, and the app refuses the wrong one.** The stage is given spans
measured on the text the decoder produced. Put it above everything that edits
text. `--check-config` refuses a pipeline that puts a transform above it, because a span that has moved cannot be told from a span that was
always wrong.

Nothing runs above it now. `sentence_repair` used to, as a fixed pass. It is
a transform now, so it runs after this stage and sees the names it wrote.
`replacements` used to be an exception too, because the stage offers a rule's
substitution back and the rules had to have fired first. That pass is inside
this stage now.

It publishes `vocabulary.slots` (how many places the sentence offered),
`vocabulary.reverted` (the substitutions it undid, as `term -> word`) and
`vocabulary.judged` (the sentence it settled on).
With the term judge on, the default, it also publishes `vocabulary.term_judge`, one
`heard -> term P(yes) verdict` per question joined by `; `, and
`vocabulary.term_judge_ms`. With `term_judge_memory` on, the default, the
verdict is the one after the memory, and the log says which places it moved.
With `term_judge_ordinary_leave` on, the default, an ask on ordinary words of
the dictation's language is a leave, unless you confirmed the term at that spelling. So is a
write over nothing but grammar words, such as `What -> UAT`. The log says which places it moved. A place asks one question. With
`term_judge_prompt: v2`, a group place asks one per member, and a written group
place says which member: `write Kaelin`.
Under `v2` with `term_judge_rivals` on, the default, a heard word that is one listed term
and sounds like another listed term opens a group place of the two, and counts
in `vocabulary.count`.

## Transforms

The three stages above are fixed. A **transform** is one you write, named in
`transforms:` and run with `- transform: <name>`. It has one of three bodies:

```yaml
transforms:
  - name: prose
    description: tidy up dictated prose
    prompt: |
      Fix grammar and punctuation. Return only the text.

  - name: dotted
    description: spoken dotted paths as code
    replace:
      $1.$2: ['/\b(\w+) (?:dot|point) (\w+)\b/']

  - name: code_identifiers
    description: spoken names as identifiers
    command: code_identifiers.py
```

`prompt:` asks the local model — about a second, and the reason conditions
exist. `replace:` is a substitution table of its own, in the same shape as
the `vocabulary` stage, and costs nothing. `command:` runs a program of
yours, which costs a process start — about 30ms for `python3`, 5ms for a shell
script.

### The folder, and `path:`

A transform named `X` owns `transforms/X/` beside the config that declared it.
A relative path is looked for there first and beside `config.yaml` second, and
the folder is the working directory a `command:` runs in — so a script can read
a data file of its own by a bare relative name.

`prompt:` and `replace:` can name a file instead of holding one. `command:`
already is a path:

```yaml
transforms:
  - name: slack
    description: tidy dictated text into a chat message
    prompt: { path: slack.md }          # transforms/slack/slack.md

  - name: dotted
    description: spoken dotted paths as code
    replace: { path: dotted.yaml }      # the same table, in a file

  - name: slack_mentions
    description: turn people's names into Slack mentions
    command: slack_mentions.py          # transforms/slack_mentions/…
    tests: { path: heldout.yaml }       # what --eval scores; default cases.yaml
```

A scalar stays a scalar: an inline `prompt: |` is unchanged, and a three-line
prompt is worse in a file than in the config it belongs to. A prompt file is
read verbatim — no front matter, no templating. A `replace:` file holds the
same mapping the inline table would.

A `path:` naming a file that is not there, or is not readable, takes out **that
transform and nothing else**: it is skipped, `--check-config` says why, and the
rest of the config goes on working.

`--check-config` prints the resolved absolute path of every body. A prompt
present both in the folder and beside `config.yaml` is otherwise invisible, and
"which one is running" is the first question when an edit had no effect.

### `display:`, or: what the pause is for

A stage that takes a second is a second in which the menu bar says
`Transcribing…`, which stopped being true when the decoder finished. `display:`
is what it should say instead while this transform runs:

```yaml
  - name: grammar
    description: fix grammar and punctuation mistakes
    display: Fixing grammar
    prompt: |
      Correct grammar, spelling and punctuation. Return only the text.
```

The two strings are read by different audiences and are not interchangeable. A
`description:` is matched — it is what the router compares your spoken
instruction against, so it reads like the thing you would ask for. A `display:`
is only ever shown, so it reads like a status: what is happening, not what you
wanted. The ellipsis is appended for you.

Write one for anything with a wait worth explaining — a `prompt:`, or a
`command:` that thinks. Leave it off a `replace:` table: it finishes in
microseconds, and a label that appears and vanishes inside one frame is noise
where there was none. Stages that write no display leave the current message
alone, which is why the menu bar does not flicker through the whole pipeline on
every dictation.

`--check-config` prints every display it found, which is the only way to see
that one is wrong before the second it was meant to explain has passed.

The catch-all is the one transform that cannot have a display written for it,
because it does whatever you just said rather than one fixed thing. So its
label is generated from the instruction: say "hey parrot, sort that list
alphabetically" and the menu bar reads `Sort that list alphabetically…` while
it runs. Long instructions are cut at a word boundary. Reading it mid-wait is
also how you catch the router having heard you wrong, a second before the
preview would have told you.

### `offer:` and `key:`, or: getting on the pill

After a dictation the pill names what can be done to the words — wherever they
went, a field or the clipboard. `Vocabulary` is always first — it is not a
transform, it needs no model, and it cannot fail. After it comes every transform
that asked for a place:

```yaml
  - name: grammar
    description: fix grammar and punctuation mistakes
    display: Fixing grammar
    offer: true       # put a chip on the pill
    key: g            # the letter drawn on it
    prompt: |
      Correct grammar, spelling and punctuation. Return only the text.
```

Press the letter on a chip, or click it. A transform taken from the pill runs
over the sentence that was just dictated and writes the result straight back —
into the field it went into, or onto the clipboard if that is where it went.

**No preview, whatever `confirm:` says.** That setting guards text you selected
and are about to have overwritten. Nothing is overwritten here: the words came
from the dictation you just made, they are on screen above the pill, and you
picked the command with a key. If the transform fails or changes nothing, the
words are left exactly as they are and the menu bar says why.

**Both are off by default.** The offer is on screen for a few seconds and every
entry costs the others room, so a transform joins it only by asking. Put a
chip on what you reach for without thinking. Leave it off anything you would
only ever ask for out loud — that is what the wake phrase is for.

### `failed:`, or: saying what to do about it

A transform that could not run puts the error on the pill. `failed:` is what it
says instead — its own words, for the one failure it can predict:

````yaml
  - name: grammar
    failed: |
      Requires a language model.

      ```sh
      brew install ollama
      ollama run gemma4:e4b-mlx
      ```
````

It is Markdown, and it is drawn as a taller pill: paragraphs wrap, and a fenced
code block sits in a box of its own that copies to the clipboard when you click
it. It stands for 30 seconds. Put the pointer on it and the clock stops; take it
off and the rest of the time runs. The raw error still goes to the log.

Leave it out and nothing changes: the error's own text goes on the pill, the way
it always did.

### `say` — what to call it out loud

```yaml
  - name: slack_mentions
    description: turn names into slack mentions
    say: [slack mentions, mentions]
    command: slack_mentions.py
```

A name is written for a config file. Nobody says an underscore, and nobody
calls a script `code_identifiers` when asking for it. `say:` is the words you
would actually use, and one string is as good as a list.

Only a hold on the open panel reads them, and there it decides whether a tool is
reachable at all. That path has no router: a name anywhere in what you said
wins, and everything else goes to the catch-all. The catch-all is a prompt, so
it can stand in for another prompt and for nothing else — a script or a
`replace:` table that is never named is a tool you cannot reach. See
[configuration.md](configuration.md#tap-it-to-bring-the-offer-back).

`"hey parrot, …"` ignores `say:`. That path asks a model, and `description:`
is the field written to be matched against.

`key:` is one letter, drawn as a keycap and shown in capitals whatever you
write. More than one character is cut to the first. A transform with `offer:
true` and no `key:` still gets a chip, without a keycap on it — clickable, and
on no key.

The letter is taken from whatever app you are typing into, for the nine
seconds the offer is up. Pick one you are unlikely to start a word with right
after dictating — the first keystroke of a word that starts with it still
runs the command, though every keystroke after that is safe: typing anything
else ends the offer, the same as clicking off the pill does. `V` is already
`Vocabulary`'s; a second chip asking for it is drawn but never reached, because
the first chip with that letter wins.

`--check-config` prints what is on the pill and the letter each chip carries.
A chip that is missing, or a `key:` that was cut, is otherwise invisible: the
pill fades out after a few seconds and a short offer looks like a normal one.

Only the shipped `grammar` asks for a place. Everything else in
built-in/config.example.yaml is left off.

### `command:`, or: the app stops needing new primitives

The transcript arrives on **stdin** and comes back on **stdout**. That is the
whole contract. A command that exits non-zero, says nothing, or takes longer
than two seconds leaves the transcript exactly as it arrived, and says so in
the log — a script you are halfway through writing is an ordinary state to be
in, and a dictation tool cannot answer it by dropping your words.

The two seconds are `timeout_seconds` on the transform, and they are counted to
the process **exiting**, not to its output ending: a command that closes stdout and keeps working is over time like any
other, and is killed rather than waited for. What a script starts and leaves
behind is its own business — a plain command is `exec`ed, so the process
ParrotFlow holds is your program itself and not a shell wrapping it, but a
script that backgrounds something of its own outlives the timeout.

Two seconds is right for a script and wrong for one that asks a model — Ollama
takes 7–10s when the weights have gone back to disk — so a `command:` that ends
in `--model something` wants `timeout_seconds: 12` beside it. Per transform,
because a `tr` one-liner and a model call live in the same pipeline and want
different answers.

Paths with spaces work, in the directory and in the command: `command: my
scripts/rewrite.py` is one path, not a program and an argument. The whole value
is tried as a file before anything is split, because YAML quoting cannot help
here — the parser removes the quotes long before the app sees them.

The script is run **directly**, so its first line picks the interpreter — the
shebang, `#!/usr/bin/env python3` or `#!/bin/bash` or whatever you write it in.
The app never needs to know the language. What it does need is the execute bit:
a shebang does nothing without one, and a script that is there but not
`chmod +x` is the likeliest thing to be wrong with a `command:` transform. Both
the log and `--check-config` name that case as itself rather than as "command
not found", which would send you looking for a file that is sitting right where
you put it.

A bare name is looked for in the transform's own folder, and nowhere else:
`command: code_identifiers.py` on a transform named `code_identifiers` is
`transforms/code_identifiers/code_identifiers.py`. Writing it out in full names
the same file. **The folder is the working directory**, so a script reads its
neighbours by bare relative name.

A path *with a directory in it* may also name a file elsewhere under
`transforms/`, which is how two transforms share one script:

```yaml
transforms:
  - name: fitted
    command: built-in/join/join.py   # transforms/built-in/…
```

The rule is the slash. `join.py` can only ever mean your own folder, so
the spelling you write every day cannot resolve in two places. `built-in/…`
says out loud that it reaches sideways, and it still cannot leave
`transforms/`.

The working directory does not move: a shared script runs in the folder of
whichever transform called it, not in its own. So a shared script finds its own
data files from `__file__` rather than by bare relative name — a private one
still uses the bare name, and both keep working when you copy the folder.

One place per spelling, deliberately. An earlier draft searched the config
directory too, so a script left beside `config.yaml` kept running; two
directories that can disagree turned out to cost more than they bought, because
*which* one a command runs in stops being answerable once the command names
files in both. A program that is in neither the folder, nor under
`transforms/`, nor on `PATH` is a fault `--check-config` names, and moving the
file is the whole fix. Writing the path out in full — `command:
transforms/code_identifiers/code_identifiers.py` — names the same file and is
not reported. A bare name that is not a file in either place — `sed`, `python3`
— is left to the shell to find on PATH, so a command can be a one-liner with
its own arguments:

```yaml
  - name: shout
    description: everything in capitals, for no good reason
    command: tr '[:lower:]' '[:upper:]'
```

This exists because the other two bodies can only do what the app already knows
how to do. `replace:` cannot change the case of what it captured, so spoken
identifiers were going to need a case operator in the substitution engine, and
whatever came next would have needed something else. A command needs nothing
added ever again — which is the point, and the reason it is worth the process
start.

#### What a script declares

`returns:`, `parse:` and `readings:` say what a command is handed. A script
can declare them itself, on a comment line in its first ten lines:

```python
#!/usr/bin/env python3
# parrotflow: {returns: json, parse: vectors}
```

Every built-in script does, so the shipped config writes none of them. `tagger: built-in`
can be declared the same way. A
key written in the config entry wins over the script's line, and with neither
the defaults apply. `--check-config` prints each value and where it came from.
See [authoring.md](authoring.md#declare-it-in-the-script).

#### `runner: python`

The built-in Python scripts also declare `runner: python`. They then run in one
Python process the app starts at launch and stops at quit,
`built-in/runner/worker.py`, instead of a process per step. Each step sends the
same envelope over a pipe and gets the same answer back. A step the worker
cannot answer runs as a process. A script that hangs in both costs two
timeouts, 4 s by default, where it cost one before. See [authoring.md](authoring.md#run-it-warm) for how a script of your
own opts in, and the rule on module-level state.

Two steps on the same text and language within one dictation share one parse.
A `parse: true` step after a `parse: vectors` step gets that parse without the
vectors. The other order parses twice, since the first parse has no vectors.

#### `parse: true` and `parse: vectors`

A `returns: json` command can ask for the syrinx parse of its text:

```yaml
  - name: tidy
    description: delete hesitations, repeats and false starts
    command: tidy.py
    returns: json
    parse: true
```

Its envelope then carries a `parse` field: per word the tree, the part of
speech, the features, the named entity and four tag probabilities. The fields
are in [authoring.md](authoring.md#the-parse). `parse: vectors` sends the same
parse, plus the parser's hidden state per word
([the word vectors](authoring.md#the-word-vectors)). `disfluency.py` declares
`parse: vectors`, so it runs the tree cutter after its rules; `parse: true` in
its config entry turns the tree cutter off. The stage waits at most 2
seconds for the parser and runs without it after that. On any other body the
key is refused, and so is a value that is not a boolean or `vectors`;
`--check-config` names the transform. With no transform asking, the parser is
never loaded.

#### `readings: true`

A `returns: json` command can ask for the scores a sentence boundary is
decided by. `sentence_repair.py` does, on its own line:

```python
# parrotflow: {returns: json, parse: true, readings: true}
```

Its envelope then carries a `readings` field: per `word. Capital` or
`word? Capital` boundary, or a number after the mark, the mean log-probability of each reading and the one
that scores highest. The fields are in
[authoring.md](authoring.md#the-sentence-readings). Nothing waits for the
model: it is fetched in the background when a transform asks for it, and
until it is in memory the field says it is missing. On any other body
the key is refused, and so is a value that is not a boolean; `--check-config`
names the transform.

#### `tagger:`

A `returns: json` command can be handed the words a model says to cut:

```yaml
  - name: disfluency
    description: delete hesitations, repeats and false starts
    command: built-in/disfluency/disfluency.py
    tagger: built-in
```

`disfluency.py` declares this itself, so it is on with nothing written. Write
`tagger: false` in the config entry to go back to the script's rules. `built-in`
fetches
[ParrotFlow's own taggers](https://huggingface.co/znaat/parrotflow-disfluency-coreml),
245 MB each, one for English and one for French. Only those in `transcription.languages`
are fetched, and the next launch deletes the model of a language taken out of it.
`tagger: false` deletes nothing. French checks its cuts with Qwen3 1.7B. A dictation never waits for
the download. Until it is done, and in other languages, the script's own rules
run.

Against those rules, on dictations of one person: in English the tagger alone was
right 48 times in 900 and the rules alone 20 times. In French, 20 times in 500
against 0, with 12 more nobody judged. The French one missed the bar set for it
on an earlier test. The model card says how.

It misses some things the rules catch: an empty "like" or "you know", and one
letter said before its word, "t teammates". On the script's own `cases.yaml`,
written for the rules, it gets 90 of 115 and the rules 111.

The value can also be a full path to a folder on this Mac, such as
`~/Library/Application Support/ParrotFlow/taggers/mine`. It holds three files:

| File | Holds |
|---|---|
| `tagger.mlmodelc` | A Core ML model. `input_ids` and `attention_mask`, `[1, 256]` int32, in; `p`, `[1, 256]` float32, out: the chance that each subword's word goes |
| `tokenizer.json` | A tokenizer of the same kind as the syrinx parser's |
| `tagger.json` | `threshold`, `languages`, and `words`, the most words per call. Two more are optional: `start` and `check` |

With `start`, neighbours over `threshold` are cut together, and only if one of
them reaches `start`. With `check`, Qwen3 1.7B reads each cut. The cut is made
only when the text is clearly likelier without those words. The value is what
Qwen reads before the text, such as `"Texte :"`. It is the model the sentence
readings use, so it is fetched if it is not on this Mac.

For one tagger per language, put a folder named by the language code inside this
one, such as `mine/fr`, with its own three files. It answers for that language.

The envelope then carries `removals`: `at` and `len` of each word to cut, in code
points of `text`. An empty list means nothing to cut. `disfluency.py` makes those
cuts **in place of** its own rules and its tree cutter, and the parse is not run.

The field is absent when the language is not in `languages`, the folder does not
load, or it has not loaded within 2 seconds. It is also absent when there is a
cut to check and Qwen is not in memory yet. `disfluency.py` then runs its own
rules, as without the key. The log says why. `--check-config` prints the folder
and says when it is not there.

### `join`, which fits a clip to the box it lands in

`built-in/transforms/join/join.py` reads `input.*` and decides two things: what
goes at the leading edge of the clip, and whether the trailing full stop
survives.

```yaml
transforms:
  - name: join
    command: built-in/join/join.py

pipeline:
  - transform: disfluency
  - input
  - transform: join
    when: input.ok
```

The default pipeline runs it last, with `- input` right above it. A config
from before version 7 gets both at launch, unless its pipeline is empty or
missing, or already names `join`. See
[the version table](configuration.md#version-and-the-upgrade-at-launch). It has no `description:`, so the
activation phrase cannot reach it: outside the pipeline there is no field to
read.

**The problem it solves.** The decoder writes every clip as a standalone
sentence — leading capital, trailing stop — because it never saw what surrounds
it. That is right when you are appending to a paragraph and wrong every other
time: dictating into the middle of a sentence gets you a capital and a stop you
did not want.

**The leading edge is a first-match-wins table.** Five rules over what precedes
the caret, in precedence order:

| rule | when | |
|---|---|---|
| `line start` | nothing or a newline behind | no space, capital |
| `compound` | after a hyphen or a slash | no space, lower case |
| `glued` | after a bracket or a quote | no space, lower case |
| `new sentence` | after `.`, `!`, `?` or `…` | space, capital |
| `mid sentence` | anything else | space, lower case |

Each rule reports its own name in `join.applied`, so the trace says which branch
decided a sentence. That is the whole reason they are named: as an `if`/`elif`
chain the only way to find out which branch fired was to read the file and
guess, which produced three wrong diagnoses in one evening.

**Only the tagger lowers a capital.** The envelope's `tokens` say what the first
word is. `Verb`, `Determiner`, `Adjective` and the rest of the closed classes
are lowered; `PersonalName` and `Noun` are not. `Noun` is deliberately on the
safe side — `User`, `Release` and `Tasmeen` all tag `Noun`, and so does any name
the tagger does not recognise. With no tag at all nothing is lowered: a stray
capital is a character you can see and delete, a lowercased name reads as
correct.

**It never adds a capital to a word with one inside it.** `iPhone` and `macOS`
stay as they are at the start of a sentence.

**It also removes a stop the decoder wrote at a hesitation.** "I think you
should. try this" is the decoder hearing a pause. The signal is the lower-case
word after the stop, because the decoder capitalises after a boundary it means.
Measured over 369 mid-clip stops in one archive, 16 had a lower-case word after
them and nearly all were wrong. Over 3,785 archived clips the rule fired 10
times and every one was right.

**The glued version of that rule was deleted.** `should.try`, with no space, is
indistinguishable from `join.py`, `package.json` and `Method.variable`. Over the
same 3,785 clips it fired 24 times: 19 on real dotted names and at most 2
usefully. A word list of extensions held some and could never hold the rest —
`work`, `example` and `variable` are ordinary words that happen to sit right of
a dot. Deleted rather than tuned.

**It respects `protected`.** A dot an earlier stage wrote is not a guess, and an
identifier an earlier stage cased keeps that case. Without this, `max_retries`
at a line start became `Max_retries`. See
[`protected`](#protected-what-a-later-stage-must-not-undo).

**In a terminal it still runs, and does less.** No caret is readable there, so
no question about the edges has an answer and every leading-edge rule stands
down. The stops inside the sentence are a different question and need no caret,
so that half still fires.

`scripts/check-join.sh` scores it — 52/52 — against
`built-in/transforms/join/cases.yaml`. It runs the deployed script on the
envelope it really receives, because `--eval` feeds a transcript and nothing
else. The tags come from `--tag` rather than from the case file, so what is
scored is the tagger the app ships. A case may name the `rule:` it expects, and
a right answer reached by the wrong rule counts as a miss.
### Writing to people: `email` and `slack`

Two prompts scoped to one kind of window each, and the first stages that ask
the model from a pipeline rather than from the activation phrase:

```yaml
- transform: email
  app: /mail|outlook|thunderbird|superhuman|missive/
- transform: slack
  app: /slack/
```

`grammar` mends a sentence. These two also **lay one out**, which is the part
no substitution can express: dictated prose arrives as a single block with the
greeting run into the first sentence, no paragraph breaks, and the hesitations
still in it. A comma and a newline after "Bonjour Marie" is not a rewrite of
your words, and it is not something a table can be taught.

`email` puts the greeting on its own line with a blank line under it, breaks
the body where the subject changes, and treats a name at the end as a
signature. `slack` does almost none of that — no greeting, no sign-off, one
paragraph — and is explicitly told to emit no markup at all.

**That instruction is older than the delivery path.** It was written because
markup pasted into Slack showed as characters. A multi-line list now reaches
Slack as a real list, with the bold and the links inside it — see
[bullets, bold and links](configuration.md#bullets-bold-and-links) — so the
reason no longer holds. Loosening it is a prompt change and needs scoring
against its case set first; nothing has been changed here on the strength of
the delivery path alone.

Both are told twice not to write anything. That is the failure worth spending
tokens on: a model handed a dictated email will gladly return a better one, in
its own voice, and nothing on screen says it happened — a pipeline stage runs
on a transcript nobody has seen yet, so `confirm` does not apply to it.

**8/10 and 3/3 on gemma4:e4b**, and the versions in between are written into
built-in/config.example.yaml beside each prompt, because what they cost is the
useful part. Four findings, all of them the prompt making things worse before
better:

| Wording | What it did |
|---|---|
| "If none was dictated, do not invent one" | invented a greeting anyway — a prohibition read as a topic |
| "Nothing is ever deleted" | answered with a literal `[Signature]` placeholder |
| the greeting rule given examples | put the examples in the output: "Hi Tom," and "À toi," |
| the list rule moved after the short-reply clause | a two-word reply came back as "[No body text]" |

The first is the lesson `built-in/transforms/grammar/cases.yaml` already records — a rule
about restraint making the model less restrained. The third is that file's
other lesson running the opposite way: elsewhere here examples beat rules, and
in a prompt whose output is the same shape as its examples they get copied.

What fixed the greeting was turning the prohibition around and saying what the
email starts with when there is no hello. What fixed a dropped `thanks` was
tying the closing word to the signature instead of listing it among the things
not to add. And `slack` says "Add nothing" rather than "No greeting, no
sign-off", because the second wording was read as an instruction to *remove*
one: "hey uh quick one the build is red" came back as "The build is red".

`email` also sets out lists, which is the one place it adds structure rather
than removing it. Three or more things in a row take a colon and a dash each.
The rule has to say that **no number needs to have been spoken** — "three or
more things in a row" on its own left `here is what I need from you the invoice
the signed contract and the shipping address` inline, because the model was
waiting to be told there were three.

**Numbered lists are deliberately absent.** Spoken ordinals — "first we deploy,
second we run the tests" — stay as sentences. The version that forced them to
1. 2. 3. dropped an item on the floor, and prose where a list was wanted is a
better thing to ship than a list missing a line.

The two cases still failing are one shape: a short reply ending in a goodbye
comes back as the goodbye alone — `yes that works for me see you thursday` →
`See you Thursday.`, and `ok pour moi, à jeudi` → `À jeudi,`. The same sentence
with a comma is right. Three framings have bounced off it, so it is recorded
rather than argued with.

**Neither is in the shipped default pipeline.** Every stage a new install gets
is free and needs nothing running; these cost about a second and do nothing at
all without Ollama.

**Gmail in a browser tab is not an app.** `app:` reads the window that was in
front, which is `Google Chrome com.google.Chrome` — so name your browser in the
pattern if you live in Gmail, and accept that every other tab gets the stage
too. There is no narrower answer available: the condition is a window, not a
URL.

**They cost the router something, and it is measured.** Both join the catalogue
the activation phrase reaches — as every transform with a description now does,
whatever its body — and each description added is another way for an idle
sentence to find a tool. `tests/routing-cases.yaml` was rerun and grew: 41/45 on
three prompts, 50/54 on six, and 50/54 again when the tables and scripts joined
the list. One new failure appeared and it is the expensive class, the one the
negative half of that set exists for:

```
I sent her an email yesterday  ->  email
```

A sentence, not an instruction, sent to a prompt that would rewrite your
selection. Four descriptions were measured against it and all four routed it
identically, so it is recorded there rather than tuned away.

### `slack_mentions`, which you have to ask for

Said out loud — "hey parrot, use Slack mentions" — and deliberately in no
pipeline. A message that names someone is not a message that pings them, and
nothing in a transcript tells the two apart. So it is the one you ask for.

**`confirm` covers one of the two ways of asking, not both.** Said with text
selected, the result is shown before it replaces anything and you see who is
about to be tagged. Said mid-sentence — "by the way parrot, use Slack mentions"
— there is no preview whatever `confirm` says: nothing is being overwritten
there, and a dialog in the middle would give back the round trip that path
exists to remove. That is the rule for every inline transform, not this one —
see *An instruction inside a dictation* below.

What both produce is text in your composer. ParrotFlow never sends a message,
so the last look before anyone is notified is yours.

**The mapping lives in the script.** `transforms/slack_mentions/slack_mentions.py`
holds a `ROSTER` of names to handles, written once on first launch and yours
after that. With an empty roster the S chip opens the folder and the pill says
`open slack_mentions.py to set up Slack mentions`. A name is matched whole and
case-sensitive, so "mark it as done" is not Mark, and a name already written as
a handle is left alone. Nothing runs but a lookup, so it cannot invent a handle.

It was a prompt before that, and a `replace:` table before the prompt. The
prompt's first draft answered "the config file is here, Sofia already looked at
it" with "…@priya already looked at it" — a handle made up for a name it had
never been given, which in Slack is a message sent to the wrong person. The
lookup reached **7/7** on the same cases, for free, with nothing running.

**Why the table lost was the trigger.** A `replace:` rule has to fire from
inside the sentence, and the only natural word for it is one English already
uses as a verb:

```
"I should mention here that the deadline changed"
  ->  "I should @here that the deadline changed"
"I wanted to mention Marie is off next week"
  ->  "I wanted to @marie.dupont is off next week"
```

Anchoring the marker to the start of an utterance or to a `.` `!` `?` `;` or
comma fixed those — **11/11** — at the price of "can you mention marie about the
invoice" doing nothing at all. And a pipeline stage has **no preview**: it runs
on a transcript nobody has seen yet, so a false positive is a message that has
already gone. Asking out loud, or pressing the chip, fires when you ask and
never otherwise. The lookup is the mapping; the ask is the trigger, and the
trigger is where the expensive mistakes live.

**One thing is still open, and it decides whether any of this is worth having.**
`TextInserter` puts the text on the pasteboard and synthesises ⌘V — in both
insert modes, so everything ParrotFlow writes arrives in Slack by paste. And
Slack's composer does not re-read what arrives by paste: that is the finding
that keeps `backticks` out of the shipped pipeline, tested on a real Slack. If a
pasted `@handle` does not linkify either, this writes something that looks like
a mention and notifies nobody, which is worse than not having it — you would
believe you had told someone. Paste one into a Slack composer without sending
and see whether it turns blue.

### Order matters, and only one set notices

`numbers_en` runs before `dotted`, because English says "three point one four"
for a decimal and it is `numbers_en` that consumes that word. Swap the two and
`dotted` gets there first: "three one.four". The `DECIMAL` cases in the set exist to fail
if anyone reorders them.

Transforms are also what the activation phrase reaches: "hey parrot, tidy that
up" routes on the same `description`. **All three bodies**, because what a
transform is made of is not a reason you cannot ask for it out loud — a table
costs nothing and a script costs a process start, and both answer to a
description exactly as a prompt does.

It was prompts only until it became a real bug. The catalogue was built from
`config.prompts`, which drops every `command:` body, so a transform that became
a script left the list silently — and a router shown nine of your ten tools
does not report the tenth missing, it picks the nearest of the nine. Measured:
"use slack mentions" reached `slack`, the chat-tidying prompt, which tidied the
sentence and left the name alone. `--check-config` now prints what each
capability is made of, so a program answering your voice is visible rather than
implied.

An entry with **no `description:`** is not in the catalogue — there is nothing
to match spoken words against. It still runs from a pipeline, where the name is
written down rather than said, and `--check-config` names it apart so that is
visible rather than surprising.

The spoken instruction reaches a `prompt:` and nothing else. A script and a
table take text in and give text back; there is nowhere to put "in French" and
no honest way to invent one.

`prompts:` is the older name for this section and still reads, `content:`
alongside `prompt:` with it. `- prompt: <name>` still works as a pipeline step.
An entry defined in both sections is taken from `transforms:`.

## Conditions

A stage can carry a condition, which is what makes an expensive one affordable
— it is skipped on the transcripts that do not need it:

```yaml
pipeline:
  - vocabulary
  - transform: numbers_fr
    when: /\b(vingt|cent|mille)\b/     # only if a number word is left
```

`when` and `unless` read the text *as it stands at that point*, after the
stages above — so a cheap stage can make an expensive one unnecessary rather
than merely earlier. Both may be set and `unless` wins, because a reason not to
run is a stronger statement than a reason to.

Between slashes it is a regular expression, matched case-insensitively.
Anything else is an **expression** — see [Variables](#variables) below.

> A bare word used to mean "this word appears, on word boundaries". It now
> parses as a variable, and `--check-config` refuses it by name rather than
> letting a stage quietly stop running: `when: genre` is told to become
> `when: /genre/`.

A skipped stage says so in the log. A stage that silently does not run looks
exactly like one that ran and found nothing, and only one of those is
answerable by editing a condition.

## Variables

A regex can ask one thing: does the text say this. It cannot ask whether the
stage above already did the job — so a stage had to re-derive that judgement
from the same words, or run when it should not have.

Every stage publishes facts about itself, under its own name, and a condition
can read them:

```yaml
pipeline:
  - vocabulary
  - transform: code_identifiers
  - stage: transform
    transform: dotted
    when: code_identifiers.count == 0     # only if nothing else took it
```

Four are derived for every stage, whatever it is and whether or not it knows
any of this exists:

| | |
|---|---|
| `<stage>.ran` | false when a condition skipped it |
| `<stage>.ok` | false when it errored, timed out, or returned nothing |
| `<stage>.changed` | whether the text differs from what went in |
| `<stage>.ms` | how long it took |

They are **derived, never claimed**. A stage cannot forget to report `changed`,
and cannot report it about the wrong string.

Stages add their own on top. The built-in ones publish `vocabulary.count`,
`vocabulary.changes` and `vocabulary.before` — how many places the vocabulary
found, the spellings it wrote as `heard -> term`, and the sentence the stage was
handed — and, for a prompt stage, `model`. `changes` is a report: a spelling
the exact pass wrote stays on it even when a gate takes it back.
Each shipped `numbers` script publishes `count` under its own name, so
`numbers_en.count` and `numbers_fr.count`, and each `dates` and `money` script
the same. `sentence_repair.count` is how many boundaries that transform
joined.
No step carries a language gate, so they run on every transcript and always
publish. A step that a condition *does* skip publishes only
`<name>.ran = false`, and a later condition then has to ask
`numbers_en.ran && numbers_en.count == 0`, not `numbers_en.count == 0`. The
name stage reads all three of
the `vocabulary` ones: `changes` says which spellings were written and `before` says
*where*, because the rules leave no positions behind. A `command:` transform
publishes whatever it likes; see
[docs/authoring.md](authoring.md#recipe-a-program-that-reports-what-it-did).

### `protected`: what a later stage must not undo

`protected` is one variable with a meaning agreed across stages: **the exact
characters this stage wrote on purpose.** A later stage reads it and leaves
those characters alone.

It is one string, terms joined on `; `, because a scope value is a scalar. A
condition reads it as `code_identifiers.protected.contains("max_retries")`.

Two stages publish it today.

- `model_names` publishes every name it recognised, such as `gpt-oss 120b`,
  even one that came in already spelled right. Without it, `join` writes
  `Gpt-oss` at the start of a sentence.
- A `replace:` table publishes what its rules put in, as does the `vocabulary`
  stage. A table has no code of its own, so `Replacements.exact` publishes on
  its behalf. The value is the **template expanded**: `dotted` writes `$1.` and
  publishes `user.`, not `$1.`.

`join` is the consumer. It re-cases the first word of a clip and it removes a
full stop the decoder wrote at a hesitation. Neither is right on something a
stage wrote deliberately, and no amount of part-of-speech tagging fixes that:
`max_retries` is a name because a stage made it one, which is a fact about the
pipeline and not about the language.

Any stage that writes a term it does not want undone publishes the same key.
Nothing in `join` knows about `code_identifiers` in particular — `ctx.vars`
already nests by stage name, so the stage that wrote a term names itself by
where the value lands.

**Values, not offsets.** A range published by an earlier stage is stale by the
time a later one reads it: the stages in between rewrite the text and none of
them can adjust somebody else's ranges. That is the same fact the envelope
states as `aligned`. The cost is that two identical strings in one clip cannot
be told apart, so a term a rule wrote protects an untouched twin as well. That
errs the safe way — over-protecting leaves a capital you can see and delete,
under-protecting turns `max_retries` into `Max_retries`.

**Only what a pass actually wrote.** A pattern can match a term already written
the way the rule would write it. That match changed nothing, so it publishes
nothing — otherwise the speaker's own punctuation would be read as a rule's
work. `tests/pipelines/protected.yaml` holds both halves down.

Before any stage runs, the scope already holds `text`, `app`, `bundle_id`,
`language`, every named word list under `lists.*` — see
[configuration.md](configuration.md#lists) — and what transcription measured:
`asr.confidence`, `asr.duration`, `asr.processing`, `asr.words`. On a dictation
it also holds `press.run`, which says which hotkey press this transcript came
from. Dictations overlap, so a stage that reads something captured at the press
has to ask for its own — `input` does. It is absent off the hotkey path,
`--pipeline` included.

`language` is what a step that belongs to one language reads:
`when: language == "fr"`. It holds one of your `languages:`, detected from the
transcript, and it is the whole of what per-language pipelines used to do.

So a stage can stand down on a recording the recogniser was not sure about:

```yaml
    - stage: transform
      transform: disfluency
      when: asr.confidence < 0.7 && asr.duration > 3.0
```

### The rules

**A stage writes under its own name and nowhere else.** The namespace comes
from the pipeline, not from the stage, so one stage reaching into another's
facts is not guarded against — it is unspellable.

**Everything else carries through.** A stage contributing nothing erases
nothing. Carrying is the pipeline's job, not something each script has to
remember; a `sed` one-liner could never have echoed a namespace back.

**A name is a fact about the stage, not a claim about the text.**
`code_identifiers.count` — how many names it converted — stays true after a
later stage rewrites the sentence. A variable called `has_identifier` would
not. The namespace makes the first reading the natural one.

**The same stage twice writes the same namespace, and the later run wins.** A
condition between the two sees the earlier facts. Keys the second run does not
mention survive it.

**A skipped stage gets `ran: false` and nothing else** — no `ok`, no `changed`.
Inventing them would let `grammar.ok` read true for a stage that never
happened. Ask `grammar.ran && grammar.ok`; `&&` short-circuits, so the second
half is never evaluated on a stage that has no `ok`.

### The expression language

A subset of [CEL](https://cel.dev), which is chosen for the spec rather than
for any library: if the pipeline is ever rewritten in another language, the
configs people have written keep meaning what they meant.

```
paths          text, numbers_en.count, asr.confidence
literals       "a string", 12, 1.5, true, false
operators      &&  ||  !  ==  !=  <  <=  >  >=
methods        matches(re)  contains(s)  startsWith(s)  endsWith(s)
```

Strings compare and match case-insensitively, and `matches` is ICU — the same
engine `/…/` conditions use, so a pattern moved from one form to the other
behaves identically.

`!` is a real negation, which is why the anchored negative lookahead below is
not needed in an expression:

```yaml
      app: /^(?!.*(term|ghostty))/          # a pattern needs the anchor
      when: '!app.matches("term|ghostty")'  # an expression does not
```

**An unknown name is an error, not false.** Silently reading false is how a
condition stops working without anything saying so. Two of the three cases are
caught at load, by `--check-config`, before a transcript ever reaches them:

- a name nothing defines — `when: genre`, the old bare-word form
- a stage that runs *later* in the pipeline than the condition reading it,
  which no runtime error can catch in time: by then the transcript is already
  halfway through, and "has not run yet" and "reported nothing" are the same
  absence

The third — a variable a script stopped publishing — can only be seen at run
time. The stage is skipped, and the log says why.

`--pipeline … --vars` prints the whole scope, and a skipped stage names the
values that decided it:

```
  ⊘ transform  — skipped, when code_identifiers.count == 0 did not match
                 (code_identifiers.count = 1)
```

## Context: what is on screen around the field

Every other stage sees the sentence and nothing else. `context` is the one that
looks up: it reads the screen behind the field you are dictating into and
publishes it, so a later stage can know what the sentence is answering.

```yaml
pipeline:
  - vocabulary
  - context
  - stage: transform
    transform: reply
    when: context.ok && context.chars > 200
```

It publishes ten things, on top of the four every stage gets:

| | |
|---|---|
| `context.text` | what was on screen, minus the input box |
| `context.chars` | how much of it there is |
| `context.lines` | how many rows |
| `context.truncated` | whether the cap cut anything off the front |
| `context.place` | which conversation this is — the channel or direct message in Slack, the chat in Teams, the subject in Outlook, else the page, file or window name; empty in a terminal |
| `context.people` | who is named on screen, joined on `; ` — message authors and the members the header lists in Slack, the names Teams marks in messages |
| `context.code` | what was written as code, joined on `; ` — a backticked run in Slack, empty in a terminal |
| `context.roster` | every channel and person the window offers, joined on `; ` — Slack's sidebar, empty in a terminal |
| `context.declined` | why nothing was read, when nothing was |
| `context.source` | which reader read it: `terminal`, `slack`, `teams`, `outlook` or `generic`; empty when nothing was read |

**It never changes the transcript.** `context.changed` is false on every run and
means it — the stage returns its input by construction, not by outcome. A stage
that could put the screen into the transcript is a stage that could paste your
terminal into a chat message.

**Terminals and Slack.** A terminal's accessibility value *is* its visible
screen, so the whole context costs one call — the same call the app already
makes to edit a line in place, about 1ms. No other app works that way. A Slack
composer publishes its own contents and nothing above it, so the messages come
from walking the window's children: 973 nodes for one window and 130–150ms,
measured 2026-09-18. Both run off the main thread once recording has started, so
neither is on the path that makes the hotkey feel fast.

The walk pays for itself by answering what a flat screen cannot. Slack labels
each message group with its author, so `context.people` holds names the text
alone does not give — a name at the start of a line before a colon is exactly
what a tagger reads as a heading. And the list naming the conversation gives
`context.place`, so "the eng platform channel" has a spelling on screen.

Only the conversation you are typing in is read. The walk climbs from the
focused box to the nearest pane that names a conversation and holds a message.
A short conversation is published as it is. The rest of the window is never
read for `text`, `place`, `people` or `code`, because it holds other
conversations. Slack's Threads view has no such pane: it stacks threads in one
list, each ending with its reply box. There the thread is the run of items above
the box you are typing in, back to the previous reply box, and the place is the
name of the box, "Reply to thread in …". When neither finds anything, those four
are empty and `context.roster` is still published.

Only the messages are published as `context.text`. The composer's formatting
bar and the channel header are in the same pane and are dropped: the author
label is the boundary, and everything under it is language rather than the app
talking about itself. The sidebar is kept out of `context.text` too, and is
published on its own as `context.roster`: every channel and person it lists.

Any other app is read by a generic reader, because
`transcription.context.every_app` is on by default. Known password managers,
the system's password prompts, Keychain Access and System Settings are never
read, nor are password fields (`ContextReader.deniedBundleIDs`). A password
manager missing from that list, or a vault open in a browser tab, is read like
any other window, password fields still excepted. With the switch off, any
other app is declined out loud. The Slack and terminal readers still read their own apps, and their output
does not change. `every_app` covers the screen read only. The field read
reads every app but the denied ones, whatever it says. See
[What is read, and what is never read](#what-is-read-and-what-is-never-read).

Teams and Outlook get their own readers when the switch is on. In Teams
(`com.microsoft.teams2`) the reader takes the message list nearest the focus
and publishes one line per message. Teams draws each message twice, once as a
summary for screen readers, so the summary is skipped. `context.people` holds
the names Teams draws as person buttons inside messages: authors and
mentions, never names guessed from the text. The place is the chat header. A
chat with no message yet gives the place only. In Outlook
(`com.microsoft.Outlook`) the reader reads the mail in the reading pane, and
its subject is the place, without email addresses. It never reads the message
list, whose rows hold previews. A reply or a forward gives the mail it
quotes, newest first: the body from the first header block ("From:", "Sent:",
"To:", "Subject:", in any language) on. The block must hold the reply's
subject without its "Re:". What you typed above that block is your draft and
is left out. A new mail gives only its subject. Any other window
gives only its title.

An app whose focus the system reports wrong, such as Codex, is read from its
own focused element, asked by process id. The words are still pasted with ⌘V
as before.

```yaml
transcription:
  context:
    every_app: true            # false reads only terminals and Slack
    after_release_seconds: 0.5 # how long the read may run on after the key comes up
```

### What is read, and what is never read

Two reads run at each press. The screen read (`context`) reads the window
around the field. The field read (`input`) reads the focused field: its text
and where the caret is. `context_spelling` is on by default and turns both on
at every press, so by default both run.

| | screen read | field read |
|---|---|---|
| a terminal or Slack | read | read |
| any other app | read while `every_app` is on, the default | read, whatever `every_app` says |
| an app in `ContextReader.deniedBundleIDs` | never | never |
| any app, while a denied app's panel holds the focus | never | never |
| a focused element whose app cannot be identified | never | never |
| a password field (`AXSecureTextField` role or subrole) | skipped, the rest of the window is read | never |
| a field whose subrole cannot be read | its value skipped | never: it may be a password field |

The denied apps are 1Password, current and older versions, Bitwarden, Apple Passwords,
KeePassXC, Proton Pass, Enpass, Keychain Access, System Settings, the
system's password prompt (`SecurityAgent`) and the Touch ID prompt
(`LocalAuthentication`). The match is by bundle ID, in any case. It is checked
on the app the press was for and on the process that owns the focused
element. For a denied app the field read makes no accessibility call at all.
A password manager missing from the list, or a vault open in a browser tab, is
read like any other app, password fields still excepted.

A refused field read publishes `input.declined` as `this app is never read: it
holds passwords or system settings`, `the app that owns the focused field could
not be identified` or `the focused field is a password field`. In a denied app the screen read is refused too, so context spelling
has no screen and no text above the caret. It logs `context spelling: no
screen and no text above the caret` and leaves the sentence as dictated. In a
password field in any other app, it still has the rest of the window.

**What the log keeps.** At each press the field read logs its character counts
and whether you were appending or inserting. Where the caret is known, it also
logs up to 20 characters either side of it, and the first 20 of a selection,
escaped on one `caret:` line. That is real text from the field, in
`~/Library/Logs`. A refused read logs only its reason. The screen read logs
its character count at the press. The `context` stage, when you name it, logs
what it read, see [Why it is not in the default](#why-it-is-not-in-the-default).
Context spelling logs the dictated words it matched and the terms it chose.

**How long the read may run.** From the press until
`after_release_seconds` after the key comes up, 0.5 s by default; 0 stops it
at the release. At that deadline the generic reader publishes what it found,
and the log says `stopped: deadline`. The Slack reader declines a walk cut
short, because a conversation without its newest messages reads as complete.
The generic reader walks at most 4000 elements, 64 levels deep, and waits at
most 0.1 s for each call. The stage waits for a read still running, up to the
same deadline, instead of declining with `nothing was captured`. If the read
has still not ended, it declines with `the screen read had not ended by its
deadline`.

**The screen is read when the hotkey goes down, not when the stage runs.** The
press is the last moment the pane is known. By the time the pipeline reaches
this stage there has been a transcription and possibly a model call, and focus
may be somewhere else — so a read then answers "what is on screen now" when the
question is "what were you looking at when you decided to say this".

Those are the same screen nearly always. Measured over 17 dictations, a press
reading and a stage reading agreed 15 times, and both differences were under 35
characters of spinner and token counter. The reason to take the earlier one is
not that it is fresher. It is that the pane is certain.

A terminal read costs about 1ms on a small pane and 36–39ms on a long
scrollback. A Slack walk costs 130–150ms. Both run on a background queue after
the recorder has started. The read runs when `transcription.pipeline` names the
stage or when `context_spelling` is on (`Context.isConfigured`).
`context_spelling` is on by default, so in practice the screen is read at every
press. To skip the read, turn `context_spelling` off and leave `context` out of
the pipeline.

**This does not fix where the text lands.** If you dictate into one pane and
switch to another before the transcript is ready, the ⌘V still goes to the pane
you switched to. That is a real gap and it is not this stage's — the fix is to
put the transcript on the clipboard instead of pasting it somewhere you did not
aim, and it belongs next to the paste. Until then, the context at least
describes the pane you meant.

**Only the hotkey captures.** Any other entry point — `--pipeline`, a scripted
transcription — reaches the stage with nothing to publish and gets
`context.declined: nothing was captured when the hotkey went down`. Use `--peek`
to see a live read on demand.

**The input box is left out.** It holds the sentence being dictated right now,
which the pipeline already has as `text`. A stage handed the same sentence twice
— once as its input, once as "context" — has every reason to read it as a
quotation.

**The last 2000 characters, cut on a row boundary where there is one.** The
tail, because the rows nearest the box are the ones the sentence is answering.
On a boundary, because a half row reads like something somebody said and there
is nothing in the string to say otherwise.

A single row longer than the whole budget has no boundary inside it, and is cut
anyway — 2000 is how much of your screen may leave it at all, not only how much
is worth reading. A wrapped terminal keeps rows near the pane width, so that is
the log line or the pasted blob that did not wrap.

### Why it is not in the default

Every other stage is on the moment it exists — delete `pipeline:` and you get
all of them. `context` is not, and `transform` is the only other exception.

It reads the screen. Turning that on for everybody who never wrote a
`pipeline:` block would be a silent change to what the app looks at, and that
is the one kind of change that has to be asked for by name. Write the line and
you have it.

Worth knowing before you write it: **while the stage is on, the log holds what
was on screen when you dictated.** That is deliberate — the whole point is to
find out what is worth reading off a screen, and that judgement cannot be made
from "1840 chars" — but it is a real consequence and `~/Library/Logs` is a real
file.

### Seeing what it captures

`--pipeline` cannot show you. TCC pins the accessibility grant to the app
bundle, so a binary run from a terminal is attributed to the terminal and gets
nothing; the stage declines every time and `tests/pipelines/context.yaml` scores
that declining rather than a stub.

`--peek` can, because it runs inside the bundle:

```sh
open -na ParrotFlowDev --args --peek 6
# click the window you want, then read the log
```

It prints what the stage would publish, in full, under `as context:`.

### Spelling a word the way the screen does

`transcription.context_spelling` is a pass that runs after the last pipeline
step. It is on by default, and `{enabled: false}` turns it off. It takes terms
off the screen captured at the press — backticked runs, identifiers, names, long words the dictionary does not
know, and Slack's place, people, roster and code — and matches each run of one
to four dictated words against them, by letters or by sound. The sentence model
the readings come from then scores the sentence as dictated against each
rewrite, and a rewrite is kept when it wins by enough: "rewrite line" becomes
`rewrite_line` when the screen shows it. By sound, one voiced sound for its
unvoiced pair ("b" for "p", "z" for "s") counts as nearly the same, and so does
a near vowel, unless the dictated word is an ordinary word of the dictation's
language. Accents do not count, so "Jérôme" matches `Gérome` on screen. A
person's name from Slack's people or roster may be further off by sound, 0.7
instead of 0.85, when it stands for one word the dictionary does not know: so
"Prizzy" becomes `Praisy`. Such a name is written even when the model likes the
sentence a little less, but only over a word said as a name: one that is not in
the ordinary words of the language, or that the syrinx parse tags as a person.
So "Hey Mark" can become `Marc`, "leave a mark" stays, and "the team" does not become the `Teams` of a
Slack app. When the parser is not downloaded or not ready, the ordinary words
decide alone. A span that already holds the term as a word is not matched, so
"Name, do you" keeps its "do". A name that is only English words joined by
hyphens, such as `#thank-you`, is written English and not code: it needs the
same gain as any exact match, so "Thank you" stays as said unless the model
prefers the channel. A `#channel` or `@name` in the window text keeps its sigil,
so "swoop IT support" becomes `#swoop-it-support`. Case alone never respells an
ordinary word: "branch" stays "branch" when the screen writes "Branch". A name
is said the way people say it:
a separator as a space, a digit as its number word in the dictation's language,
and a dot as "dot" ("point" in French) or as nothing. So "serve one" becomes
`serve1` and "parrotflow dot io" `parrotflow.io`. A name made of parts is also
matched part by part when a part cannot be English: `redcrawl-serve1-prod`
offers `serve1` as well as the whole name. It reads the screen and the field at
every press, whether or not the pipeline names `context` or `input`, and uses
the text above the caret when there is no screen. With neither, it still
matches Slack's place, people and roster names, so a name said in a new, empty
direct message is respelled too. Neither read happens in a
denied app, so there it has nothing to match against and leaves the sentence
alone. A password field is never read; the rest of its window still is. It
never waits for the model:
until it is in memory, the text goes through as dictated. It never respells a
word the vocabulary step left open for the pill: the pill finds that word again
in the text that lands, and a respelled word would be a dropped question. The
log says `context spelling: left "<word>" alone; the vocabulary step asks about
it`. Each rewrite costs one
model pass, so at most 8 are scored, exact matches first, and scoring stops at 5
seconds with what it finished. `--context-spelling-test <cases.json>` runs it
over a case file, where a case's `open` lists the places the vocabulary step
leaves for the pill (`{was, now, word}`), and `scripts/check-context-spelling.sh` scores the invented
cases in `tests/context-spelling-cases.json`. Both need the sentence model and
the syrinx parser already cached.

## Input: what is already in the field

`context` reads the screen *around* the box. `input` reads the box itself —
what you have already typed, and where the caret sits in it.

```yaml
pipeline:
  - input
  - transform: join
    when: input.ok
```

| variable | |
|---|---|
| `input.before` | what precedes the caret, or the start of the selection |
| `input.selection` | what is selected, empty for a plain caret |
| `input.after` | what follows the caret, or the end of the selection |
| `input.appending` | nothing after the caret and nothing selected |
| `input.text` | the whole box, on a surface whose caret could not be located |
| `input.total` | the size of the whole field, before the budget cut anything |
| `input.chars`, `input.truncated` | how much came through, and whether it was cut |
| `input.ok`, `input.declined` | whether anything was read, and why not when nothing was |

**Three blocks, not a string and an offset.** An offset has to be applied by
whoever reads it, and applying it wrong is silent: a caret off by the size of
the cut still points at a real character and the text still reads fine. Two
strings cannot be misapplied. `selection` is the third because dictating over a
selection replaces it, and what is about to be replaced is worth seeing.

**It never changes the transcript**, the same way `context` does not. A stage
that could put the field into the transcript could paste what you already typed
back on top of itself.

**Why it is a separate stage.** Two reasons. `context` reads the screen around
the box. It shares one read with context spelling: `Context.capturePress` takes
it at the press, and `ContextReader.choose` picks the reader for the app. Outside
a terminal that read walks the window's children. The box *is* the focused
element, so reading it is one call in a native field, a browser and an Electron
composer alike. And naming `context` says "publish what is on screen". It must
not also come to mean "publish what I have typed in every app I dictate into".
You turn each on by name.

**Appending or inserting.** This is what the stage is for. A transcript joining
the end of a paragraph wants a capital and a full stop. One dropped into the
middle of a sentence wants neither, and nothing else in the pipeline can tell
the two apart.

**On a terminal you get `input.text` instead**, and `before`, `selection`,
`after` and `appending` are absent. A terminal publishes the whole screen as its
accessibility value, so the box is dug out from between the rules the TUI draws,
and the offset does not survive that extraction. Ghostty is the measured case:
it returns `AXError -25213` for the caret and advertises no selected range. Which
keys you got says what the surface could answer.

Absent throws in a condition, which is the point. `when: input.appending`
should fail loudly where it cannot be answered rather than read as "no". Guard
with `input.ok` first.

**Each side gets half the budget** and keeps the end nearest the caret, where
`context` keeps one tail over the whole screen. A single window centred on the
caret would let a long tail crowd out the text immediately before it, which is
the half a dictated sentence is being joined to. The budget is the same 2000
characters `context` uses, so a plain caret discloses at most 2000. A selection
is capped on its own at 2000 on top of that, because it is a third block and
not part of either side.

**Read at the press**, like `context`, and for the same reason: by the time the
pipeline runs, focus may be elsewhere.

**One capture per press.** The stage asks for the capture belonging to
`press.run`, not for the newest one. Starting a second dictation while the
first is still being transcribed is ordinary, and with one shared slot the
first would read the second's field.

**Never in a denied app, never in a password field.** The field read uses
the same list as the screen read, `ContextReader.deniedBundleIDs`, checked on
the app and on the owner of the focus. An owner that cannot be identified is
refused, because it may be a denied app. A field with the `AXSecureTextField`
role or subrole is not read. Neither is a field whose subrole cannot be read,
because it may be one. Both decline before the field's value is asked for. See
[What is read, and what is never read](#what-is-read-and-what-is-never-read).

**While the read is on, the log holds part of what was in the field when you
dictated**: the character counts, where the caret was, and up to 20 characters
either side of it on a `caret:` line. The read is on whenever the pipeline
names `input` or `context_spelling` is on, which is the default.

### Seeing what it captures

`--pipeline` cannot, for the reason `context` cannot. TCC pins the
accessibility grant to the app bundle, so a binary run from a terminal gets
nothing and the stage declines every time.

`--peek` can, because it runs inside the bundle:

```sh
open -na ParrotFlowDev --args --peek 6
# click the field you want, then read the log
```

It prints what the stage would publish under `as input:`, with the caret marked
`‸` and a selection in `[]`.

What *is* exact is where the window lands and where the caret ends up in it,
and getting that wrong is silent. So it is scored separately:

```sh
ParrotFlow --input-test "the quick brown fox" 4 5
scripts/check-input.sh
```

`--input-test` takes a field, a caret, how much is selected and a budget. It
prints the three blocks delimited with `⟪⟫`, so their own spaces are visible.

## Apps

`app:` runs a stage only where you want it — the rewrite that belongs in a
terminal and nowhere near an email:

```yaml
pipeline:
  - vocabulary
  - transform: numbers_en
    app: /term|ghostty|iterm|warp/
  - prompt: prose
    app: /^(?!.*(term|ghostty|iterm|warp))/
```

**There is no `not_app:`.** The pattern is a regular expression like every
other one here, so exclusion is a negative lookahead. One key covers both
directions, at the cost of the anchor in `/^(?!.*…)/` — and forgetting it is
not a silent failure: `--check-config` and `--pipeline` both refuse an
unanchored lookahead, because unanchored it matches one character into the very
name it was meant to exclude, and the stage would run everywhere.

**The app is the one that was in front when the hotkey went down**, not when
the transcript came back. Between the two there is a transcription and possibly
a model call, and the window you dictated into is not reliably still in front.

**Name and bundle identifier are matched as one string** — `Ghostty
com.mitchellh.ghostty` — so a pattern can name either. Match on the identifier
when you want the rule to survive someone renaming an app, on the name when you
want to read it back in six months. It is one string rather than two on
purpose: `/^(?!.*microsoft)/` matches `Code` while failing
`com.microsoft.VSCode`, and "either one matched" would run the stage in the app
it was written to exclude.

**No app means the stage does not run.** On a path with no window to read, a
positive `app:` fails closed — running anyway would put a terminal-only stage
everywhere else, which is the one outcome the condition existed to prevent. The
log says which it was.

To try one without speaking into the right window:

```sh
ParrotFlow --pipeline tests/pipelines/apps.yaml "on en a vingt et un" --app Ghostty
```

An empty `--app ""` means "nothing in front" rather than "no flag given" — the
two are the same question, and saying so lets a caller pass the flag
unconditionally. `scripts/check-pipeline.sh` relies on it.

### What app conditions do not do

**They do not need Accessibility.** The app is read from `NSWorkspace`, not off
the focused element, so gating a stage by app costs no permission that gating
it by text does not.

**They only apply to dictation.** The pipeline runs on a transcript on its way
into a window. A voice command — anything after the activation phrase — is
routed and transformed on a different path that never assembles a pipeline, so
an `app:` there gates nothing. `--replace` passes no app unless you give one:
without `--app`, an app-conditioned stage never runs under it. That is the
fail-closed rule doing its job on a path with no window. `--replace "<text>"
--app <name>` says who to pretend is in front, the same way as `--pipeline
--app`, so a stage gated on that app runs.

**Negation reads differently for text and for apps.** `unless:` excludes on
text; an app is excluded with a negative lookahead inside `app:`. Two idioms
for one idea, and the reason is that an app pattern is matched against one
joined string where a lookahead is exact, while a second key would have been a
second thing to learn for a case the pattern already covers. Worth knowing
before you go looking for `not_app:` — it is not there and will not be.

**A stage is gated, not parameterised.** `app:` decides whether a stage runs.
It cannot hand the stage a different table or a different prompt per app; two
behaviours mean two steps, each with its own condition.

## Prompt transforms

A `prompt:` transform is the reason conditions exist: it calls the local model,
so it costs about a second where every other stage costs nothing. Measured on
one line, 3.2s with the prompt running against 0.035s with it skipped.

```yaml
- transform: hesitation
  when: /\b(genre|du coup|en fait)\b/
```

It is the only stage that rewrites your words without you asking, and nothing
on screen shows it happened — so every rewrite is written to the log with the
text before and after.

If the model is not running, the prompt does not exist, or the call fails, the
transcript comes back exactly as it arrived. A dictation tool can afford to
skip a stage and cannot afford to lose a sentence.

### Reading variables from a prompt

A prompt names a variable the way a condition does. Anything a stage published
is reachable, as long as that stage runs earlier in the pipeline.

```yaml
pipeline:
  - context
  - transform: rewrite

transforms:
  - name: rewrite
    prompt: |
      Rewrite the dictation as a clear instruction.

      This is on the speaker's screen right now:
      {{context.text}}

      Use it to spell names and paths. Never quote it back.
```

`{{context.text}}`, `{{numbers_en.count}}`, `{{language}}`, `{{app}}` — the same
names `when:` reads, so there is one vocabulary rather than two.

**A name with nothing behind it takes its paragraph with it.** Most variables
are absent most of the time: `context` only reads terminals, so in Slack that
prompt is just the first line and the last. Substituting an empty string would
leave `This is on the speaker's screen right now:` over a blank, which tells a
model there is a screen and then shows it none — and a small model asked to use
something that is not there will invent it.

The paragraph is the unit because that is what a prompt is written in. A heading
and its content are one thought, and dropping only the line with the placeholder
would keep the promise and remove the thing promised. One empty name takes the
whole paragraph even if another in it resolved.

So **give a placeholder its own paragraph, beside at least one paragraph that
has none.** A prompt where every paragraph holds a placeholder cannot be emptied
— an empty system message is no instruction at all, and the model would be left
with the transcript and whatever it felt like doing to it — so in that one case
the paragraphs stay and the gaps are simply blank. That is the shape the rule
cannot save.

Score a prompt's placeholders without a model:

```sh
$PF --compose 'On screen:\n{{context.text}}\n\nBe brief.' 'context.text=hello'
scripts/check-compose.sh
```

**`{{instruction}}` is one of these names, not a special case.** It holds the
spoken instruction from ["hey parrot, make that a list"](#an-instruction-inside-a-dictation).
In a pipeline there is no spoken instruction, so it is always empty there and
takes its paragraph with it like any other name.

### Two things to know before interpolating a screen

`{{context.text}}` puts up to 2000 characters of your terminal into the system
message. That is the point, and it has two consequences worth stating.

If the screen holds something shaped like an instruction, the model may follow
it. A Claude Code pane is exactly where arbitrary text lives, so this is
prompt injection from your own screen.

And it goes wherever `llm.endpoint` points. On localhost that is the same
machine. Point it at a hosted model and the interpolation is the moment your
screen leaves the machine. The `context` stage alone never sends anything
anywhere; `{{context.text}}` in a prompt is what does.

## Why there is no `dates` or `digits` prompt

There used to be both, and `free_form` does their job. On the sixteen cases
they covered in `tests/generic-cases.yaml` they scored 12/16 against the
built-in's 14/16. `digits` was a straight tie, five cases to five. `dates` was
worse — asked to make "the deadline is March 3 2026" ISO it answered
"2026-03-03", dropping the sentence around the date, which is what a prompt
written for one subject does when handed a whole sentence.

The deterministic `dates_en` and `dates_fr` transforms now cover the dictated
half of that job: they write the date or the time in the shape it was spoken,
with no instruction to read and no model to ask.

`grammar` ships for the opposite reason. It has a validation set of its own and
beats the built-in on it, 5/5 against 4/5, and the case it wins is the one that
matters most here: leaving alone a sentence that was already right.

## An instruction inside a dictation

An activation phrase in the *first* position means the whole utterance is a
command, about your selection or your last dictation. The same phrase in the
*middle* means something else: the rest is an instruction about the words in
front of it, in the same breath.

```
"there is a bug in get username by the way parrot format that name"
 └─ what gets written, once edited ──┘        └─ what to do to it ─┘
```

Two phrases ship, because one cannot be said in both positions: "hey parrot"
opens an utterance and reads as nonsense inside one, and "by the way parrot" is
the reverse. Configure them with `activation_phrases:`.

**Why it exists.** Saying it afterwards means a second dictation, and a
transform that then has to find its target again — reading a selection, or
editing a field in place, which is where the risk is. Here the target is the
same utterance, and nothing has been written yet.

**The mid-sentence match is exact**, where the first-position one is
deliberately fuzzy. That one has to survive a clipped or misheard wake phrase,
because the audio engine is still starting up when you say it. Mid-sentence the
audio is clean, and there is a whole sentence of ordinary words for a loose
match to fire on — "the parrots are loud today" must stay a sentence.
`tests/split-cases.txt` scores this at 14/14, and half of it is sentences that
must *not* split.

**Every failure still writes what you said.** No model, a router that says this
is not an edit, a prompt that returns nothing — the dictated text goes in and
the reason appears for seven seconds. This is the opposite of the rule
everywhere else, where a failed transform leaves the text alone: there the
words are already on screen, and here they exist nowhere else. Losing the
instruction costs a second attempt; losing the sentence costs the sentence.

**No preview**, whatever the transform's `confirm` says. That setting guards
text you selected and are about to have overwritten, and nothing is being
overwritten here — a dialog in the middle would give back the round trip this
removes. The rewrite goes to the log with its before and after.
