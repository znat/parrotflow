# Writing a transform, and proving it works

Start with one thing you keep correcting by hand: a project name, an identifier,
a link, or a message format. Turn that behavior into a replacement, script, or
prompt, then test it against both sentences it should change and ones it should
leave alone.

You can follow this guide yourself or give it to your coding agent. No app
rebuild is needed to add a transform.

## Choose your starting point

| You know the change you want | Start here |
| --- | --- |
| A fixed phrase or text pattern | [Replacement](#recipe-a-substitution) |
| A lookup, calculation, or custom logic | [Script](#recipe-a-program) |
| A rewrite that needs language judgment | [Prompt](#recipe-a-prompt) |
| A transform that publishes values for later stages | [Structured script output](#recipe-a-program-that-reports-what-it-did) |

Keep experiments in a separate pipeline fixture rather than replacing your
working config. Follow the test loop below before enabling a change in everyday
dictation. The [pipeline reference](pipelines.md) explains the available fields;
the [CLI reference](cli.md#testing-a-rewrite) shows how to run your tests.

## The one decision that matters

Before writing a prompt, decide what should be doing the job at all:

| Body | Costs | Right when |
|---|---|---|
| `replace:` | nothing (0.035 s for a whole pipeline) | the answer is already in the text, marked by a pattern you can write |
| `command:` | one process start (~30 ms `python3`, ~5 ms shell) | the rule is real but needs code — casing, a lookup table, anything with a branch |
| `prompt:` | ~1.5 s warm, 6.7 s cold | only judgement will do — which words the speaker meant, what an instruction is asking for |

Getting this wrong is the expensive mistake, and it is usually made in the
direction of the model. Two measurements from this repo:

- Asked to **rewrite** a sentence containing a spoken identifier, the model
  scores 68% and fails expensively — capitalising "python", adding articles,
  translating French names. Asked only to **extract** which words are a name,
  and leaving the casing to a table in a script, the same model gets 8/8 on the
  cases rules cannot see. Split the job: the model judges, code decides.
- Told "Phillip with one l", models answered "Phill" and "Philp". The described
  change is applied by code for that reason; the model's only job is finding
  which word was meant.

`.claude/skills/prompt-iteration/SKILL.md` is the long form of this argument,
including how to build a validation set that can tell you which one you need.

## The loop

```
1. write the cases            transforms/<name>/cases.yaml
2. score what exists now      $PF --eval <name>               <- the baseline
3. change one thing
4. score again                same command, same set
5. keep it only if the number went up and no category collapsed
```

Steps 1 and 2 are not optional overhead. Tuning by eye fixes the example in
front of you and silently breaks one you are not looking at — which is why
every rewrite in this repo ships with a set, and why the sets keep their
failures in rather than dropping them to make a number look better.

`--eval` is that loop in the binary, against your own config, so it is
available to anyone who installed the app and not only to this repository. It
runs the transform your config actually names — not a copy of it — and always
reports the must-not-change half and the per-probe grid separately. The full
format and every optional key is in [cli.md](cli.md#scoring-a-transform---eval).

The sets in this repository that predate it still have bespoke runners in
`scripts/`, and some of them always will: a custom gate — "a handle belonging
to someone who was not named must be zero" — is not something a generic runner
can express, and should not try to.

## Recipe: a substitution

For a name that comes out wrong, nothing needs writing — say
`"hey parrot"` and fill in the panel, or:

```sh
$PF --learn "super base" Supabase
```

For a pattern or a deletion, put it in a transform's `replace:` and check
it:

```yaml
transforms:
  - name: tidy
    description: delete hesitations and shorten ticket numbers
    replace:
      "": ['/\b(?:u+m+|erm+)\b/']          # empty target deletes
      '$1 ticket': ['/\bticket number (\d+)\b/']
```

```sh
$PF --replace "ticket number 42 and um it worked"
scripts/check-replacements.sh
```

## Recipe: a named table, scoped to an app

A table gets a name when it has to run somewhere specific, or twice with
different output. That is the whole reason `transforms:` exists.

```yaml
transforms:
  - name: backticks
    description: wrap dotted paths in backticks, for chat
    replace:
      '`$1`': ['/\b([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+)/']

pipeline:
  - vocabulary
  - transform: backticks
    app: /slack|discord/
```

```sh
$PF --pipeline my-test.yaml "read config.port" --app Slack     # should wrap
$PF --pipeline my-test.yaml "read config.port" --app Ghostty   # should not
```

Write the pipeline you are testing into its own YAML file rather than editing
your real config: `--pipeline` takes the file, so the test states its own setup
and does not inherit this machine's. `tests/pipelines/` holds the ones the
check scripts use.

A fixture has no `transcription:` level. `pipeline:` and `transforms:` sit at
the top of the file, and the list under `pipeline:` is written exactly as it is
in a config.

**There is no `not_app:`.** Exclusion is a negative lookahead —
`/^(?!.*(term|ghostty))/` — and the `^` anchor is not optional. Unanchored it
matches one character into the name it was meant to exclude, and the stage runs
everywhere. `--check-config` refuses it rather than letting that ship.

## Recipe: a prompt

```yaml
transforms:
  - name: hesitation
    description: strip filler words from dictated speech
    prompt: |
      Remove filler words. Change nothing else.
      Return only the text.
```

```sh
$PF --prompt hesitation "strip the filler" "so like, we should genre ship it"
$PF --route "hey parrot, clean up the ums"      # does the description match?
```

Two things about the `description` that are easy to miss:

- **It is not a comment.** It is what the router matches spoken words against,
  so write it the way someone would say it. `--route` is how you find out it is
  too vague before a user does.
- **The whole instruction reaches the prompt.** One entry therefore covers
  "format those dates ISO" and "format those dates with slashes" — you do not
  need an entry per phrasing.

Then decide whether it belongs in a pipeline at all. A prompt reached by voice
runs when asked. A prompt in a pipeline runs on **every** transcript that
matches its conditions, at ~1.5 s each, and rewrites your words without you
asking — so it wants a `when:` narrow enough to earn it:

```yaml
- transform: hesitation
  when: /\b(genre|du coup|en fait|like|basically)\b/
```

`when:` and `unless:` read the text *as it stands at that point*, after the
stages above — so a cheap stage can make an expensive one unnecessary rather
than merely earlier.

## Recipe: a program

The transcript arrives on **stdin** and comes back on **stdout**. That is the
whole contract.

```yaml
transforms:
  - name: shout
    description: everything in capitals
    command: shout.py
    timeout_seconds: 2
```

```
~/.config/parrotflow/transforms/shout/
  shout.py        # the entry point, named after the transform
  cases.yaml      # the set, right there
  volumes.json    # whatever data it owns
```

- A relative path is looked for in **the transform's own folder**, and nowhere
  else. That folder is the working directory, so `shout.py` opens
  `volumes.json` by that name and the folder is a thing you can copy whole. A
  bare name that is not a file there (`sed`, `tr`) is looked up on PATH, so a
  one-liner with arguments works; anything else is reported by
  `--check-config` rather than left to fail once per transcript.
- The script is run directly, so its **shebang** picks the interpreter, and it
  needs the **execute bit** — a script that is there but not `chmod +x` is the
  likeliest thing to be wrong with a `command:` transform. Both the log and
  `--check-config` name that case as itself rather than as "command not found".
- Non-zero exit, no output, or over `timeout_seconds` leaves the transcript
  exactly as it arrived, and says so in the log. A script you are halfway
  through writing is an ordinary state to be in.
- Two seconds is right for a script and wrong for one that asks a model. A
  command ending in `--model something` wants `timeout_seconds: 12` beside it.

`built-in/transforms/disfluency/disfluency.py` is the shipped one, and the best
template: rules first, the one rule that needs a parse behind a check for it,
and a case file beside the script.

**Remember that this makes `config.yaml` execute code.** Nothing else in that
file does. `--check-config` names every `command:` transform out loud, every
time — a config that runs something you have forgotten about, or that arrived
in a config you copied from somewhere, should not be able to stay quiet.

## Recipe: a program that reports what it did

Text in, text out cannot say anything except the text — so a stage that
*looked* and found nothing is indistinguishable from one that ran and changed
nothing, and the stage below has to re-derive the judgement from the same
words. Adding `returns: json` swaps the plumbing for one that carries
variables. See [pipelines.md](pipelines.md#variables) for what a condition can
then do with them.

```yaml
  - name: tidy
    description: delete hesitations, repeats and false starts
    command: tidy.py
    returns: json
    parse: true
```

**In**, on stdin:

```json
{ "text": "a python function called max retries",
  "ctx": { "app": "Ghostty", "bundle_id": "com.mitchellh.ghostty",
           "language": "en",
           "vars": { "asr": { "confidence": 0.91, "duration": 4.2 },
                     "vocabulary": { "ran": true, "count": 1,
                                       "changed": true, "ms": 0.4 } } },
  "tokens": [ { "at": 2, "len": 6, "text": "python",
                "tag": "Noun", "lemma": "python" } ],
  "aligned": false,
  "trace": { "wav": "…", "source": "live", "lang": "en",
             "asr": { "text": "…", "confidence": 0.91, "words": [] },
             "vad": { "speech": 3.1, "total": 4.2, "segments": [] },
             "stages": [] } }
```

- **`tokens`** is every word of `text`, tagged by macOS `NLTagger` under
  `.nameTypeOrLexicalClass`: `Noun`, `Verb`, `PersonalName`, `PlaceName`,
  `Determiner` and so on, plus the lemma. It answers the one question a script
  cannot answer from a string — whether a capital is the decoder starting a clip
  or the speaker naming somebody. Recomputed per stage against the text that
  stage was handed, so `at` and `len` are always offsets into `text`. It costs
  0.29 ms for a sentence and 0.97 ms for two hundred words, so it is not
  conditional. `--tag "<text>" --lang en` prints the same thing.
- **`trace`** is what the run has gathered so far: the decoder's own text with
  per-word timings and confidences, the speech segments, and the stages that
  already ran with their `before`, `after` and vars. It is absent under
  `--pipeline`, which has no trace collector, so read it defensively.
- **`aligned`** says whether `text` is still the decoder's own, and so whether
  the word offsets in `trace.asr.words` line up with it. It is false as soon as
  any stage rewrites. Check it before using a word offset: acting on a stale one
  fails silently.
- **`parse`** is there only when the transform also declares `parse: true`.
  See [the parse](#the-parse) below.
- **`readings`** is there only when the transform also declares
  `readings: true`. See [the sentence readings](#the-sentence-readings) below.
- **`removals`** is there only when the transform names a `tagger:` that
  answered. See [pipelines.md](pipelines.md#tagger).

**Out**, on stdout — and only what this stage contributes:

```json
{ "text": "a python function called max_retries",
  "vars": { "count": 1 } }
```

- **Both keys are optional.** No `text` means "I looked and left the sentence
  alone", which is not the same as echoing the input back and is not a failure.
  No `vars` means the stage published nothing this time.
- **Never echo the context back.** You cannot erase another stage's variables
  by leaving them out, because carrying them is the pipeline's job. The reply
  is a contribution, not a replacement.
- Values are strings, numbers or booleans. One level, no nesting.
- Print something that is not JSON and the transcript comes through untouched
  with `<stage>.ok` set false, and the log says what was printed. That is a
  script bug rather than a config one, so `--check-config` cannot catch it.

The app sets **`PARROTFLOW_PROTOCOL=json`** in the environment when — and only
when — the transform declares `returns: json`. Read that rather than taking a
flag, so `returns:` stays the single declaration and the script is still
runnable by hand:

```python
structured = os.environ.get("PARROTFLOW_PROTOCOL") == "json"
raw = sys.stdin.read()
text = json.loads(raw)["text"] if structured else raw.rstrip("\n")
...
if structured:
    sys.stdout.write(json.dumps({"text": out, "vars": {"count": n}}))
else:
    sys.stdout.write(out)
```

That branch is worth keeping. Every harness in `scripts/` pipes plain text, and
so will you the first time a stage misbehaves.

> **Upgrading an existing transform.** A transform folder you own —
> `transforms/<name>/` — is never overwritten, so adding `returns: json` to a
> config whose script predates it means the script prints bare text, the app
> cannot read it, and the stage silently stops doing anything. Edit the script
> first, then the config. `--pipeline <fixture> "<text>" --vars` is how you
> check, before it matters. `transforms/built-in/` is different: it is
> refreshed on every launch, so the shipped scripts there are always current.

### Declare it in the script

The keys can live in the script instead, which is where the built-in scripts
keep them. One comment line in the first ten lines names them, with the keys
and values a config entry takes:

```python
#!/usr/bin/env python3
# parrotflow: {returns: json, parse: vectors}
```

The config entry then needs only `name:`, `description:` and `command:`.

- **Any comment marker works:** `#`, `//`, `--`, `;`. A script in any language
  can carry the line. Each script carries its own, so `dates/en.py` and
  `dates/fr.py` in one folder each declare theirs.
- **A key in the config entry wins.** `parse: true` there gives one transform
  the parse without the vectors, whatever the script says. With neither, the
  defaults apply: plain text, no parse, no readings.
- **`--check-config` says what each command is handed** and where each value
  came from, as `returns json (script), parse true (config)`. It also says when
  the config asks for less than the script declares.
- **The app reads the line when it loads the config,** at launch and on every
  reload, never per dictation. An edit to the line takes effect at the next
  reload.
- **The line is read from the file the command names first.** Write the command
  as the script's path, `command: tidy.py`, not `python3 tidy.py`. A compiled
  program or a shell one-liner has no such line, so it writes its keys in the
  config.
- **A line the app cannot read refuses the transform,** like a bad config key,
  and `--check-config` names it. So does a line that asks for `parse:` or
  `readings:` without `returns: json`.

### Run it warm

A Python script started per step pays for the interpreter and its imports on
every dictation: 35 to 70 ms per step, and several hundred ms right after
launch. `runner: python` runs it in one Python process the app keeps warm
instead. The script exposes `run(envelope)`, which returns the dict it would
print, and keeps `main()` so it still runs by hand:

```python
#!/usr/bin/env python3
# parrotflow: {returns: json, runner: python}
import json, os, sys

def run(envelope):
    return {"text": envelope["text"].upper()}

def main():
    raw = sys.stdin.read()
    if os.environ.get("PARROTFLOW_PROTOCOL") == "json":
        print(json.dumps(run(json.loads(raw))))
    else:
        sys.stdout.write(run({"text": raw})["text"])

if __name__ == "__main__":
    main()
```

- **It needs `returns: json`** and a first line of `#!/usr/bin/env python3`.
  The worker is the interpreter that line finds. A script with another
  interpreter, or whose arguments need the shell (quotes, `$`, `|`, globs),
  runs as a process, and the log says why once.
- **Module-level state now lives across dictations.** The script is imported
  once. A constant, a compiled pattern or a table read at import is fine. A
  global that one call changes and the next reads is not. Read anything that
  changes per call, such as `sys.argv`, `os.environ` or a file the user edits,
  inside `run`.
- **Each call gets its own environment, `sys.argv` and working directory,**
  the ones a process would get. `sys.exit()` fails the step and leaves the
  worker running. A `print()` goes to the app's log, not into the answer.
- **An edit takes effect at the next call.** The worker imports the script
  again when its file changes, or a module it imported from its own folder, or
  a file it loaded by path. A data file it read at import is read once: read it
  in `run`, or edit the script too.
- **A raise or `sys.exit()` in `run` fails the step,** as a crash would as a
  process: the text is kept and `ok` is false. It is not run again.
- **The rest falls back to a process.** A script the worker cannot import, one
  without `run`, a call past the timeout, or a worker that died: that step runs
  as a process, as it would without the key. After a timeout or a death the
  worker is killed and started again. A script that hangs either way so costs
  two timeouts, 4 s by default, before the text goes on.
- **`runner: process` in the config entry turns it off** for one transform.
  `PARROTFLOW_PYTHON_WORKER=off` in the environment turns it off for all.

### Types for the envelope

`--envelope-schema` prints the envelope as a JSON Schema (draft 2020-12). The
root is what a `returns: json` command reads on stdin. `$defs/Reply` is what it
prints back. The schema is built from the Swift types that write the envelope,
so it cannot drift from them.

```sh
$PF --envelope-schema > envelope.schema.json
```

For Python, `envelope.py` has the same shapes as stdlib `TypedDict`s:
`Envelope`, `Ctx`, `Token`, `Parse`, `Word`, `Readings`, `Boundary`, `Trace`
and `Reply`. It ships in the app, at
`ParrotFlow.app/Contents/Resources/built-in/runner/envelope.py`
(`built-in/runner/envelope.py` in this repository). The built-in scripts use it
like this:

```python
from __future__ import annotations
from typing import TYPE_CHECKING
if TYPE_CHECKING:
    from envelope import Envelope, Reply

def run(envelope: Envelope) -> Reply:
    return {"text": envelope["text"].upper()}
```

- **Import it under `TYPE_CHECKING` only.** It is not on the script's path at
  run time. The type checker reads it, the script never does, so it costs
  nothing per dictation.
- **Point your type checker at its folder.** For mypy, set `MYPYPATH` to the
  `runner` folder. For pyright, add it to `extraPaths`. Or copy the file next
  to your script.
- **It needs Python 3.9 and no package.** `NotRequired` comes from
  `typing_extensions`, which type checkers bundle, and the import is never run.
- **A `NotRequired` key can be absent.** `parse` is absent when the parser is
  not ready, `readings.missing` says why there are no readings, and `trace`
  is absent outside a dictation. Read them with `.get`.
- **`ctx` holds more than its listed keys.** Any other bare name in the scope
  is a string, a number or a boolean.

If you prefer Pydantic models, generate them from the schema in your own
environment. ParrotFlow does not ship Pydantic:

```sh
pip install datamodel-code-generator
$PF --envelope-schema > envelope.schema.json
datamodel-codegen --input envelope.schema.json --input-file-type jsonschema \
  --output-model-type pydantic_v2.BaseModel --output envelope_models.py
```

Then `Envelope.model_validate_json(sys.stdin.read())` parses and checks the
envelope. A script run as a process pays Pydantic's import time at every step.
Under `runner: python` it pays it once.

`scripts/check-envelope.sh` checks recorded envelopes against the schema, and
`envelope.py` against the schema key by key. `scripts/check-python-types.sh`
runs `mypy --strict` over the built-in scripts. Both run in CI.

### The parse

`parse: true` beside `returns: json` adds the syrinx parse of `text` to the
envelope. It is the dependency tree, the part of speech, the features, the
named entities and the tag head's four probabilities, per word:

```json
"parse": {
  "language": "en",
  "tag_names": ["other", "abandoned", "cue", "repair"],
  "words": [
    { "at": 0, "len": 1, "text": "I", "upos": "PRON",
      "feats": { "Number": "Sing", "Person": "1" },
      "head": 2, "deprel": "nsubj", "ner": null,
      "tags": [0.0334, 0.9666, 0.0, 0.0] }
  ]
}
```

- **`language`** is the scope's language, the one `tokens` uses. The parse runs
  in every language. The language only picks the splitter's table: `fr` splits
  French elisions (`qu'`, `l'`, `c'`, either apostrophe), every other language
  English clitics (`n't`, `'s`, `'ll`, ...).
- **`words`** are the splitter's words, not `tokens`' words. Punctuation is its
  own word, split off both ends of each run of non-space characters.
- **`at`** and **`len`** count characters into `text`, as in `tokens`. The
  splitter walks code points, so a word that splits a grapheme cluster (an
  emoji with a skin tone, a combining accent standing alone) gets the cluster
  that holds its first code point, and two words can share one cluster.
- **`upos`** is the Universal Dependencies part of speech, one of 17.
- **`feats`** maps a feature (`Number`, `Person`, `Gender`, `Mood`, `Tense`,
  `VerbForm`, `Voice`, `Degree`) to its value. A feature the word does not
  carry is left out, so it is often `{}`.
- **`head`** is the 1-based index into `words` of the word this one depends on.
  `0` is a root. A long text is parsed in windows of whole sentences, and each
  window has one root, so a text can have several.
- **`deprel`** is the Universal Dependencies relation to the head, `root` for a
  root. `reparandum` marks a word the speaker took back.
- **`ner`** is the type of the named entity holding this word, or `null`. One
  of `date`, `time`, `duration`, `number`, `quantity`, `money`, `percent`,
  `person`, `organization`, `location`, `product`, `event`, `work of art`.
  Two neighbours with the same type can be two entities: the field says the
  type, not where a span starts.
- **`tags`** are the tag head's probabilities, in `tag_names` order, rounded to
  4 decimal places. `abandoned` is a word the speaker dropped, `cue` a word that
  announces a correction (`I mean`), `repair` the words that replace it.
- **`vector`** is there only with `parse: vectors` in place of `parse: true`.
  See [the word vectors](#the-word-vectors) below.

It is absent, never partial, when the parser is not on disk yet, has not
loaded within 2 seconds, failed to load in the last 5 minutes, or abstains: no
words, a window over 256 subwords, a one-word NER chunk over 256, a window
without a single root, or a probability or vector value that is not a number.
The log says which, and the transcript goes through either way. Read it
defensively.

The parser is the `parse` and `ner` functions of the package the vocabulary
slot gate already downloads, 283 MB, so it costs no second download. Nothing
loads unless some transform asks. It is computed per stage, against the text
that stage was handed, like `tokens`. `--parse "<text>"` prints the same thing
(see [cli.md](cli.md#the-syrinx-parse-of-a-sentence)).

#### The word vectors

`parse: vectors` sends the same parse, and each word also gets `vector`: the
parser's hidden state for that word, for a script that runs its own classifier
on top of the parse.

- It is the `s_hidden10` output of the `parse` function: the syntax path after
  its 11th block, before any norm. That is the state the cut filter was
  trained on.
- Per word, it is the mean over the word's subwords, rounded to float16. A
  word's subwords are the ones `words` was encoded into, so a punctuation word
  has its own vector.
- It is base64 of 384 little-endian float16 values: 768 bytes, 1,024
  characters. In Python:
  `numpy.frombuffer(base64.b64decode(word["vector"]), dtype="<f2")`.
- A long text is parsed in windows, and each window runs on its own. No word
  is in two windows, so each word has one vector, from the window that parsed
  it, as its `head` does.

It adds about 1 KB per word to the envelope. Ask for it only if you read it.
`disfluency.py` reads it: the cut filter scores each cut the parse's
`reparandum` arcs propose from these vectors and the `abandoned` and `cue`
tags.

### The sentence readings

`readings: true` beside `returns: json` adds the scores a sentence boundary
is decided by. The `sentence_repair` transform reads them. Each boundary is
read three ways by
`Qwen3-1.7B-Base`: with the mark the transcriber wrote, with a comma, and with
nothing at all.

```json
"readings": {
  "language": "en",
  "boundaries": [
    { "at": 23, "mark": ".", "word_at": 25,
      "means": { ".": -3.5018, ",": -3.4308, "join": -3.3369 },
      "winner": "join" }
  ]
}
```

That is `You should see a parrot. At the top right of your screen.`: the
period after `parrot` is read as a pause, not a sentence end.

- **Which boundaries.** A sentence mark followed by a capital or a number:
  `word. Capital`, `word? Capital`, `word? 25`. These are not boundaries: a
  mark inside a run of marks (an ellipsis); a full stop after a lone capital
  (`J. Smith`) or after a letter that follows a full stop (`e.g.`, `U.S.`); a
  mark after a lone digit or after anything but a letter or a digit; a mark
  before a list number (`2.`, `2)`); a word in `lists.abbreviations`. A lone
  lowercase letter (`a.`, `à.`) and any lone letter before `?` (`can I?`) are
  boundaries. A doubled full stop `..` is read as one. `word. lowercase` and a
  capital with no mark in front of it are not read.
- **`at`** is the character offset of the mark in `text`, and **`word_at`**
  that of the capital or number after it, in the units of `tokens` and `parse`. For a
  doubled full stop `at` is its first stop.
- **`mark`** is the mark written there.
- **`means`** holds, per reading, the log-probability of the text after the
  boundary divided by its token count. The keys are the mark, every built-in
  mark that does not end a sentence (the comma, and the colon in French), and
  `join` for no mark. The window is 12 words either side, and the
  readings of one boundary are scored in one batch.
- **`winner`** is the reading with the highest mean, with an exact tie going
  to the first in key order above. `sentence_repair` removes the mark when
  `join` wins, and leaves it otherwise.
- **`attaches_across`** is true when the last word before the mark hangs off
  a word after it and is not a `reparandum`, in a syrinx parse of the text
  with every boundary's mark taken out and the next word lowercased. "the
  speaker just. Spelled out" is one: `just` hangs off `spelled`.
  `sentence_repair` drops the comma reading there, so the best of the others
  wins. The key is absent when that parse is missing. A parse of the text as
  cut misses most of these.
- **`language`** is the scope's language. Readings are made in English and
  French only.

`boundaries` is empty when there are none. It is also empty when they cannot
be read, and then **`missing`** says why: the language is not English or
French, the model is not in memory yet, or a boundary could not be read. Never
partial. The log says the same, and the transcript goes through either way.

Nothing here waits for the model. It is a 935 MB model, fetched and loaded in
the background when a transform asks for the readings or `context_spelling` is
on. The readings are of the text the step is handed, after the steps above it.
`built-in/transforms/sentence_repair/sentence_repair.py` reads them, with the
parse, to repair the boundaries as a pipeline step.

Only a pipeline step gets the readings. A transform asked for by name or from
the pill gets the bare text, as every command does on that path.

## Recipe: a language

There is one pipeline, and it runs whatever the language. A step that belongs
to one language says so on its own line:

```yaml
languages: [en, fr]
pipeline:
  - vocabulary
  - transform: hesitation
    when: language == "fr"
```

`language` holds one of your `languages:`, detected from the transcript. Read
it like any other variable, so a step can ask for a language and something else
at once — `when: language == "fr" && asr.confidence < 0.7`.

Test it without changing your machine's setup. Detection needs two or more
`languages:` in the fixture, and `--vars` prints what it decided:

```sh
$PF --pipeline my-test.yaml "on en a vingt et un" --vars
```

A skipped step names the values that skipped it, so a step that did not run
tells you which language it saw.

## Writing the case set

It goes in the transform's own folder, called `cases.yaml`, which is where
`--eval <name>` looks:

```yaml
# The contract, in prose — see below.
cases:
  - probe: language-said
    input:  add a python function called max retries
    expect: add a python function called max_retries
  - probe: prose
    input:  we should discuss the retry count tomorrow    # no expect: —
                                                          # it must not change
```

Twenty to forty cases. Fewer and you cannot tell a real change from noise; more
and you stop running it.

- **Use real inputs.** These come out of speech recognition, so the test inputs
  must be mangled the way speech recognition mangles them. A set built from
  tidy sentences measures nothing, because tidy sentences were never the
  problem. `trace.jsonl` beside your recordings is where they are: every
  dictation you have given, with the decoder's own confidence on each word, so
  the ones it struggled with can be pulled out rather than invented — see
  [cli.md](cli.md#the-trace).
- **Include negatives — a lot of them.** Roughly one in five, and closer to
  half for anything that runs on every transcript rather than on demand. Models
  are strongly biased toward producing output, and a confident wrong answer
  beats a refusal on any set without negatives. `built-in/transforms/disfluency/cases.yaml`
  carries the cases that must come back untouched, and that half is the one that
  catches regressions.
- **Keep the residue in, failing.** A set that reaches 100% by dropping what it
  cannot do is worse than a number. Record the cases the rule cannot reach and
  let them fail, so the score says what the feature actually covers.
- **Write the contract at the top of the file**, in prose: what counts as a
  case for this feature and what is deliberately out of scope. It is the thing
  you will disagree with yourself about in a week.
- **Group by `probe:`**, so a regression reads as "all the two-word ones broke"
  rather than an unattributable drop of four points. `--eval` prints the grid.
- **Run the control.** If the job can be done without a model, `control:` in
  the case file scores that too, on the same cases. It is the only thing that
  answers "is the model earning its place", and twice in this repo the answer
  was no.
- **State the language with `lang:`** on any case that is not in your first
  one. Without it the pipeline detects, and detection is unreliable at the
  length a case is — "C'est vraiment fantastique." comes back `en`. A French
  case scored under English rules passes for the wrong reason.

The sets that exist. A transform's set lives in its folder; the ones belonging
to a built-in stage or to the router have nowhere else to be and stay in
`tests/`:

| Where | Sets |
|---|---|
| `built-in/transforms/<name>/` | `dates` (133, two languages), `numbers` (99, two languages), `grammar` (17), `email` (26), `join`, `priorities`, `disfluency` (107) |
| `tests/` | `spelling` (62), `french` (45), `routing` (45), `wake` (25), `split` (14), `generic`, `dates`, `inplace`, `pipeline`, `replacement`, `word-gate` (25) |

Each has a runner in `scripts/`, or a `score.py` beside the set as `dates`
does; the transform sets can also be scored with `--eval`.
`built-in/transforms/` is copied whole into
`~/.config/parrotflow/transforms/built-in/`, refreshed on every launch — one
tree, not files kept in sync by hand. See `Config.builtInTransformsDirectory`.

## Before you call it done

- [ ] `--check-config` is clean, names every `command:` transform you added, and
      the resolved path it prints for each is the one you meant
- [ ] `--eval <name>`, or the check script for what you touched, still passes —
      and you know its number before and after, on both halves
- [ ] any stage costing a model call has a `when:`, an `unless:` or an `app:`
- [ ] failure leaves the transcript alone — kill the model, run it again, see
      the sentence come through untouched
- [ ] a new default in `built-in/config.example.yaml` is covered by
      `scripts/check-default-config.sh`, which reads the real file rather than a
      fixture

## See also

- [pipelines.md](pipelines.md) — the reference: stages, conditions, apps, the
  ordering constraints, and what each shipped transform costs
- [cli.md](cli.md) — every flag these recipes use
- [configuration.md](configuration.md) — where `transforms:` and `pipeline:`
  sit in the file
- `.claude/skills/prompt-iteration/SKILL.md` — deciding between a prompt, a
  regex and a script by measuring instead of by eye
