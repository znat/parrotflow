# Transcription

The speech model is Parakeet, run by FluidAudio on the Neural Engine.
`Transcriber.swift` implements it. Cohere Transcribe 2.0 Nano also reads the
same clip, and its text is kept; see [Cohere](#cohere-a-second-model).

## The model takes no instructions

Parakeet has no text input. You cannot tell it "the speaker is French" or
"write this as bullet points". Two things do that work instead, both on the
finished transcript.

### 1. A replacements map — for patterns and deletions

Literal, word-boundary, case-insensitive substitution on the finished
transcript, written by hand in `config.yaml`. A name the recogniser mangles
does not belong here — that is what the vocabulary below is for.

A source wrapped in slashes is a regular expression instead, and an empty
target deletes rather than substitutes. That combination is what handles
filler words, which a literal map cannot: `um` arrives as "um", "umm",
"ummm", "uh", "erm", "hmm", "mm-hmm", and each one drags punctuation along
with it.

```yaml
transforms:
  - name: fillers
    description: delete hesitation sounds
    replace:
      "": ['/[,]?\s*\b(?:mm[-‑]?hmm|uh[-‑]?huh|u+m+|u+h+|erm+|hmm+|mm+)\b[,]?/']
```

The punctuation in that pattern matters more than it looks. Deleting only the
word leaves "And uh, if" as "And, if"; taking the trailing comma too gives
"And if", and a filler sitting between commas loses both so the clause reads
straight through. A tidy pass then closes the remaining gaps — doubled spaces,
a space stranded before a comma, a lowercase word left starting the sentence.

Word boundaries do the rest of the work: "umbrella" and "hummingbird" contain
fillers and are left alone. Near-miss matching in the `vocabulary` stage never
sees these at all — it reads `vocabulary.yaml`, and a pattern is not a spelling
anything could sound like.

A regex source can also write back what it captured. `$1` in the target refers
to the first group, and that is the only way to express a rule whose output
depends on its input:

```yaml
    replace:
      $1.$2: ['/\b(\w+) dot (\w+)\b/']    # "user dot name" -> user.name
```

The slashes switch the target into a template the same way they switch the
source into a pattern. A **literal** source keeps a literal target: a name is a
word you want written exactly, so `$` in one survives and "AT$T" comes out as
typed. That escaping is why a template needs the regex form to be reachable at
all.

A template naming a group its pattern never captures is refused by
`--check-config` and by `--pipeline`, rather than being written as nothing —
the rule would fire, the output would be quietly short, and the log would show
a substitution that looked like it worked.

A rule like this generalises, which is the thing the map otherwise cannot do.
It cuts both ways: `\b(\w+) dot (\w+)\b` joins any two words either side of
"dot", ordinary prose included, and no pattern tells "user dot name" from "the
word dot on" — they are the same sentence to a regex. Scope it to where you
mean it with `app:`, which is in docs/pipelines.md.

### 2. A vocabulary — for words the recogniser gets wrong

Names, brands, jargon, acronyms. Anything you say that the model was not
trained on. A term is matched by sound, so one entry covers renderings you
have never written down.

It lives in `vocabulary.yaml` beside `config.yaml`. The two files have
different owners: you write the config, the app writes the vocabulary — from
corrections, from `--learn`, from the calibrate skill.

```yaml
terms:
  Tasmeen:                     # nothing close in this speaker's speech
  Praisy:
    pronunciations:
      - heard: Prissy
        seen: 6
        from: mined
      - heard: Preci
        phonemes: pɹɛsi        # espeak reads the spelling "pre-sigh"
        from: correction
  Claude:
    floor: off
    kind: person
    pronunciations:
      - heard: cloud
        from: correction
```

**The settings window edits both files.** Its *Vocabulary* page lists the
terms of `vocabulary.yaml` in file order, with their renderings, their count
of sentences in `vocabulary-uses.yaml`, and the packs that also list them.
The panel on the right edits one term:

- *Term*: its spelling, `definition:`, `floor: off`, and its
  `pronunciations:`. A rendering added here is written with no `from:`.
- *Uses*: its sentences, split into the term and the plain word. A sentence
  can be forgotten, and one can be typed in. A typed one is `from: seeded`.

Each edit is made line by line, so the header and the comments stay. The
result is decoded before it is written. An edit that does not load, or that
changes anything else, is refused and nothing is written. A term written in an
old shape (`Praisy: [Prissy]`, `Claude: {floor: off}`, `Legacy: 0.85`) is
refused for most edits: edit it by hand. Renaming a term moves its sentences.
Deleting it also removes its sentences and its audio in `voice/`, after a
confirmation. The page also has `transcription.vocabulary.enabled`, `by_sound`,
`asks` and `packs` from `config.yaml`.

#### The number

**`sound_below`** is how close a run of words must *sound* to a term before the
place is offered at all, from 0 to 1, where 1.0 is the term said exactly. It is
the only threshold the vocabulary has. Set it in `config.yaml`, as
`transcription.vocabulary.sound_below`. A top-level `sound_below:` in
`vocabulary.yaml` is the old place: it is read only when `config.yaml` sets
none.

`acoustic:`, `offer_below:`, `min_similarity:`, `decide_above:` and a per-term
`floor:` *number* are read and do nothing. They belonged to a search of the
audio itself, on a second 98 MB model, that never worked well enough to switch
on and is gone. They still load so that a file nobody edits by hand does not
stop working, and `--check-config` names each one it finds. `floor: off` is
unaffected: it still means never matched by sound.

It is the one thing spelling cannot do. `geler` is 0.60 from `Gelar` by letters
and identical to it by sound. So are `Ghost E` and `Ghostty`, `cloth code` and
`Claude Code`, `eye brands` and `Ibrance`, `parrot flow` and `ParrotFlow`. A
sound has no spaces in it, so a word boundary the recogniser invented costs
nothing here.

Unlike the two above, this one **was** measured — on 20891 real dictations,
every 1- and 2-word window against every term and every rendering:

| `sound_below` | proposals | per dictation |
| --- | --- | --- |
| 0.70 | 11659 | 0.56 |
| 0.75 | 8262 | 0.40 |
| 0.80 | 826 | 0.04 |
| 0.85 | 147 | 0.007 |

At 0.85 the whole archive holds 41 distinct windows and most are a name that
was lost. Below it the list fills with `praise`, which sounds like `Praisy`
because it is a homophone — that is not a floor's to settle, and the sentence
settles it instead. Nothing is written by sound alone; every match is one more
reading the model votes on.

#### Two ears, and one is optional

Two converters turn a word into sounds, and they are not a replacement for each
other. Measured on 20891 real dictations at `sound_below: 0.85`, scoring every
1- and 2-word window:

| converter | windows found | right | wrong |
| --- | ---: | ---: | ---: |
| espeak-ng | 41 | 36 | 5 |
| the sound model | 46 | 39 | 7 |
| both | 62 | 54 | 8 |

Three false windows more over the whole archive, eighteen true ones. They fail
differently too, which is the strongest sign they belong together: the model
invents `praising → Praisy`, espeak invents `and re → Andrey`, and neither
makes the other's mistake.

What each finds alone says why. The model reads the whole string at once, so it
hears through a word boundary the recogniser invented — `Priss y` (259 times),
`O lama`, `au lama`, `press a`, `versol`. espeak applies letter-to-sound rules,
so it is better on a spelling nobody has ever written — `geler` (45 times),
`Prazi`, `Ghost E`, `Jemma`, `cloth code`.

**The model is the default.** 81 MB, fetched on the first English dictation
with a vocabulary in it, like every other model. Nine languages, French
included. Nothing has to be installed by hand.

**espeak-ng is the improvement.** It is a separate GPL-3 program, so it can
never ship inside the app, and it is not bundled:

    brew install espeak-ng

With the model in place its absence costs coverage rather than the whole
feature. Every proposal names both ears in the log, so which one earned it
stays countable:

    vocabulary sound: "geler" -> Gelar 1.00 by espeak
                      espeak /dʒɛlɚ/ 1.00 Gelar  model /ɡiɫɝ/ 0.75 Gelar

A window's reading is only ever compared with a form's reading **from the same
ear**. The two inventories differ — `ɫ` against `l`, `ɝ` against `ɚ` — so the
better of the two scores wins, and the average of two incomparable numbers
would mean nothing. A pronunciation written by hand under `phonemes:` is
compared against both.

#### A pronunciation can carry its sound

`phonemes:` on a rendering is IPA, and it makes the entry a class of sounds
rather than one spelling. `Silverstein` as a string reaches only
`Silverstein`; as a sound it also reaches `Silberstein`, which this recogniser
writes and nobody wrote down.

Write it when the spelling misleads. espeak sounds out `Preci` as
/pɹɛsaɪ/ — "pre-sigh" — so that entry reaches nothing until the sound is
written down. Left out, the sound is worked out from the spelling, which is
right whenever the spelling is a word.

#### Per term

**`kind`** is what the term names: `person`, `place`, `organization` or `word`.
The correction panel writes it, proposing a value from the macOS word tagger,
and so does a term created from an answer on the pill. Two things read it.
`NamePlace` asks whether the heard word and the term are both names, and the
slot test stands aside when they are. A word picked on the pill under a term
that says `kind: person` is written as a person. A term written before the key
existed has no `kind`, and that is not the same as `word`.

**`pronunciations`** is the ways this term actually comes out of the
recogniser. Each entry does two jobs. It is an exact rule, which is what
reaches the renderings no number can: "Prezi" is 0.33 from "Praisy", and a
threshold that low would swallow every "praise". And its *sound* is matched on
the text, like the term's own: a run of words that sounds like the rendering is
offered as the term. A rendering reaches words the term's spelling cannot:
`Silberstein` is 0.90 from the rendering `Silverstein` and 0.56 from
`Zylbersztejn`.

A rule alone cannot tell two things apart that are spelled the same. "deployed
on Vercel against the Versailles castle" has both, and the rule rewrites both.

Per entry:

| | |
| --- | --- |
| `heard` | the spelling. The only required field. |
| `seen` | how many times it has turned up. 0 means never counted. |
| `from` | `correction`, `mined` or `calibration`. Absent means unknown. |
| `note` | a line for a person. Never parsed. |

Nothing mechanical reads `seen` or `from` yet — they are what a per-term cap
and a prune rule will decide on, and a count that starts being kept the day it
is first needed starts at zero.

**`expect`** is the spellings the recogniser is expected to write for the
term, for example from text-to-speech tests: a list for every language, or a
map from a language to a list. While the term judge is on and can answer,
each one opens a place for it. With `term_judge: false` it opens nothing. It
never writes by itself. The app never writes this key. See
[configuration](configuration.md#transcriptionvocabulary).

**`floor: off`** turns sound matching off for one term. Use it when the
recogniser writes the term and an ordinary word identically. Measured on one
machine: "Claude" and "cloud" both come back as `cloud`, "Matthieu" and
"Matthew" both as `Matthew`. No threshold separates them, because the
distinction is gone before anything downstream can look.

It turns the whole term off, its pronunciations included. Those stay exact
rules and are not matched by sound. That is the right reading rather than a
limitation: a term is usually `floor: off` because it *sounds* like the
ordinary word, so its sound cannot separate the two.

`floor: off` in YAML is the boolean `false`, not the string. So are `on`,
`yes` and `no`. The decoder reads both.

#### Files written before the two numbers

They still load and still behave. `--check-config` says what was read.

| written | read as |
| --- | --- |
| `min_similarity: 0.75` | `offer_below: 0.75` |
| `floor: 0.85` on a term | that term's `offer_below` |
| `floor: off`, `floor: no` | unchanged — never matched by sound |
| `heard: [Prissy, Pressy]` | `pronunciations:`, each `from: legacy` |

A number under `floor:` is legacy: it now only decides what is offered, and the
setting is `offer_below:` at the top of the file. `floor: off` is not legacy.
It is a switch rather than a threshold, and the two file-level numbers do not
replace it.

#### What is in reach of a term

`scripts/calibrate.py confusables <term> --lang en,fr` lists the ordinary words
a term can be confused with:

    Praisy   praise 0.83   raise 0.67   pray 0.67
    Redrock  bedrock 0.86  redock 0.86
    Vercel   vessel 0.67   vertex 0.67

Pass only the languages you dictate in. "Praisy" is 0.83 from the English
"praise" and 0.67 from the French "vrais", so the neighbourhood differs by 0.16
depending on who is speaking. Under `offer_below` a close neighbour is no
longer a word that gets overwritten — it is one more place the gates settle,
and the sentence decides.

Two things to check that a word list does not tell you. `NSSpellChecker`
accepts any all-caps run as a word, so `XQZPT` looks known — ask about the
lowercase form. And a term shaped like a verb-particle pair is unsafe whatever
its neighbourhood: "turn down the volume" glues to `Turndown` at 1.00.

#### What it costs

Matching by sound downloads CharsiuG2P, an 81 MB model, on first use. It works
on the text, so there is no audio pass. Until the model arrives, terms are
matched by spelling. The pronunciation rules apply either way, as rules.

Over 400 archived clips, damage — clips containing no vocabulary term that came
out different — falls as the similarity rises:

| similarity | clips damaged | terms recovered |
| --- | --- | --- |
| 0.65 | 10/386 | 5/8 |
| 0.75 | 4/386 | 3/8 |
| 0.85 | 0/386 | 2/8 |

Measured on the pass that substituted. There was no setting that caught
everything and broke nothing, which is the finding that split one number into
two: a damaged clip at 0.65 is now a question, not a rewritten word.

#### `voice/` — what this machine has heard you say

The vocabulary says which words matter. `voice/`, beside `config.yaml`, says
how they actually come out of your mouth on your microphone.

```
voice/observations.jsonl      one line per rendering seen
voice/calibration.yaml        the bands the calibrate skill measured
voice/samples/<Term>/*.wav    the audio of each rendering, cut out
```

Three reasons it is not in `vocabulary.yaml`. It grows without limit, and a
setting a person reads should not. It is audio, which no YAML file wants. And
it is one person's voice saying their colleagues' names — it stays on the
machine, and `scripts/check-no-voice.sh` refuses a repository that carries any
of it.

The microphone is part of an observation. A rendering is a fact about a mouth
*and* a capture chain, so `mic` is recorded per line; absent means unknown
rather than "the one plugged in today". Samples are cut spans, a few hundred KB
each, never a whole dictation.

`--forget <term>` empties all three for one name — see
[the command line](cli.md#forgetting-what-a-name-sounds-like).

#### Checking the result

Neither mechanism reads the sentence, so both replace ordinary words that
resemble a term: "blocking merge" became "blocking Vercel".

So the pass no longer substitutes what it is unsure about. It proposes, and the
`vocabulary:` stage decides — see [The name
stage](pipelines.md#the-name-stage). It runs only when something was found —
`when: vocabulary.count > 0`.

**There used to be a model here.** Every place the free rules left open went to
a local model, one KEEP or REVERT each. It worked. Scored on 74 substitutions
from one speaker's own dictation, `--runs 3`, zero flips:

| | all | name was said | name was not |
| --- | --- | --- | --- |
| one KEEP or REVERT per change | 63/74 | 21/22 | 42/52 |
| the retired lettered menu | 29/74 | 18/22 | 11/52 |
| the stage switched off | 22/74 | 22/22 | 0/52 |
| the vocabulary rules switched off | 52/74 | 0/22 | 52/52 |

The two bottom rows are the blind controls, and they are the point: a mechanism
that does not beat its own blind version has not been shown to work. On
`tests/judge-cases.yaml` it scored 46 of 50, where reverting every substitution
scores 33 of 50.

It is gone. It cost about 900 ms a dictation and an Ollama on the machine.

**The term judge decides every place now.** It is a 20 MB adapter on the local
sentence model: write, ask on the pill, or keep the heard word. **A place it
does not answer keeps the word that was heard.** A case-only spelling or a
pattern still writes, and opens no place. See
[configuration](configuration.md#transcriptionvocabulary) for the cut-offs and
what they were measured on.

**The old gates, for the record.** Before the judge decided every place, four
free gates decided some of them: the two word lists, the slot's part of speech,
the two tests that read the sentence, and the lowercase rewrite of a refused
span. The next sections say what each one did and what it measured. The stage
reads none of them now. On 584 labelled places, removing them cost 47 right
writes (35 now asked, 12 left) and changed no wrong write. See
[configuration](configuration.md#transcriptionvocabulary).

A word-list gate cannot do this job alone. Its rule is "never replace a word
somebody has already written", so it cannot fix `cloud` -> `Claude` or
`Versailles` -> `Vercel`. Those need the sentence.

**What the word lists settle.** Some substitutions need nothing else — the
sound already agrees, and nobody wants a question about `Versal` -> `Vercel`.
Two word lists decide that, and both have to say they have never seen the
decoded word:

| list | knows | misses |
| --- | --- | --- |
| `NSSpellChecker`, `en` then `fr` | `subtask`, `repo`, `rebase`, `Mathieu` | ordinary first names — `Sarah`, `Nathan`, `Frederick` |
| `built-in/data/wordpiece.txt` | those first names | jargon — `subtask`, `repo`, `rebase` |

Each list has the other's blind spot, which is the whole reason there are two.
The dictionary alone rewrote "Um not Peter, uh Frederick." to "…uh Redrock."
without asking, because no dictionary has `Frederick` in it.
`built-in/data/wordpiece.txt` is the whole-word half of
`distilbert-base-uncased`'s tokenizer vocabulary (Apache-2.0, 23694 entries): a
tokenizer keeps a word whole when it has seen it often and chops the rest into
fragments, so membership is a frequency fact and not a lexicographer's. No model
runs — the test is a set lookup, and the query is folded so `Chloé` is looked up
as `chloe`.

Some words are missed by both and still auto-apply: `webhook`, `worktree`,
`kubernetes`, and the first names `Priya` and `Siobhan`. Two lists remove most
of that class, not all of it.

One condition is not a list. Both lists are asked about letters, so `Mirza's`
is looked up as `Mirzas` — a form neither has seen, where `Mirza` itself is
known to one of them. So a `'s` the heard text carries and the term does not
is refused before the lists are asked, and the place is left open.
Dropping a possessive changes what the sentence says — "Mirza's thoughts" is
not "Mirza thoughts" — and only something that reads the sentence can decide
it. The other direction is untouched: `Matthew at` -> `Matthieu's` is a term
carrying a possessive the decoded span does not, and that correction is right.

Neither list is asked about a span with a space in it. Both halves are ordinary
words, so the pair is matched glued instead: `red crawl` is `Redcrawl` with a
space in it. That test cannot tell a split name from an English phrase whose
glued form is also a term, and `better stack` is one — "how this is a better
stack for us" shipped as "a BetterStack for us". So a `replacements` rule that
has already written the term over a glued span is left open here and the two
sentence tests below decide it, which costs nothing: an open place keeps what
is already in the text. The sound path has written nothing yet, so it still
applies the glue and `Ghost E` still becomes `Ghostty`.

If the list cannot be read the gate stops auto-applying entirely and leaves
every place open. `--word-gate <word>` prints both verdicts and the
decision, and `--word-gate <word> <term>` prints the possessive verdict and the
decision for that pair; `scripts/check-word-gate.sh` scores them.

**What the lists cannot settle, the slot model can.** The word lists are about
one word. A second tier reads the slot the word sits in, using mmBERT-small —
the masked language model `SlotModel` fetches. Mask the word, take the ten most
likely fillers, put each one back and tag it: the modal tag is what the slot
wants. A name goes in a `Noun`, `Adjective` or `Pronoun` slot and
never in a `Verb`, `Adverb` or `Preposition` one, so `merge` -> `Vercel` and
`ready` -> `Arexvy` are refused. This tier only refuses. It never writes a
term, and everything it does not refuse it leaves open, `Determiner` slots
included: those are modifier positions and names do sit in them (`cloud code`,
`bedrock principles`).

Measured over the 50 English cases of `tests/judge-cases.yaml`: 12 written by
the word lists, 15 refused by the slot, 23 left open, and no error either way.
`scripts/check-slot-gate.sh` is the run. See `SlotGate`. The route label for
"left open" is still `judge`, from when a model answered those. ModernBERT
refused 14 and left 24 on the same set, also with no error; mmBERT-small
replaced it because it covers French, at no cost in English. The six French
cases add 4 refusals and 2 left open, with no error.

The model is never waited for. Until it is on disk, every place this tier would
judge is simply left open, which is the behaviour before this tier. This tier is
reached only from the sound pass, which runs in every language. The fillers are
tagged in the dictation's language, because tagged as English a French filler is
noise. Over 573 French dictations that turned 10 of 821 places from an offer
into a refusal, 9 of them rightly, and changed no write and no output text.

**The slot is not asked about one name against another.** It compares the term
with the word that was heard, and a term is unknown to the tokenizer by
construction, so a heard word that is itself a name wins every time whatever
the sentence says: `Eric` against the term `Erik` scored −0.254, −0.253 and
−0.257 in three different sentences, refusing all three. A place is read as
name against name when the term says `kind: person`, when `NLTagger` reads the
heard word as a personal name, or when the heard word is a `heard:` rendering
somebody wrote down. Those go straight to the portrait, and to the pill when it
says nothing — which is how a second name starts from nothing. An ordinary word
against a term — `versus` against `Vercel` — still goes to the slot.

**What the slot cannot settle, the term itself can.** Every sentence you
confirm a term in is kept in `vocabulary-uses.yaml`, and one of them gives the
term a portrait: the average of what those sentences look like, with the term
itself left out. Every sentence you correct a term *out* of is kept there too,
as a counter-example, and one of those gives the term a second average. Then a
new sentence is written when it sits closer to the first than to the second,
and refused when it sits closer to the second. There is no threshold to set:
the two are compared directly, and a difference under 0.032 says nothing either
way. The sentences are read by the sentence model, the same Qwen3-1.7B that
reads the boundaries: its states after block 24, averaged over every word but
the term's, minus a fixed centre for the sentence's language (English or
French; any other language uses the English one).

This is what separates "how this is a better stack for us" from "BetterStack
paged me again at three": both look like sentences BetterStack lives in, and
only the first also looks like the ones it was taken out of. Measured on 20
held-out sentences over four terms: 18 right, 0 wrong, 2 quiet, where the
floor rule that came before it scores 16 / 3 / 1. Qwen3-Embedding, which read
them before, scored 20 / 0 / 0 and 17 / 2 / 1 here; on 348 rows of real
dictation the two tie (AUC 0.867 against 0.869). A term with no counter-example at all keeps that
floor rule, and the floor needs three uses: it is read off each use scored
against the others, so there have to be others. So a term with one use and no
counter says nothing until it gets either a counter or a third use.
`--portrait <term> "<sentence>" <word>` prints both scores and the verdict;
`scripts/check-counter-portrait.sh` is the run.

**Two names with one sound are a group.** The judge asks about each member
(prompt `v2`). What follows is how the portraits used to decide a group place.
`Mik` and `Mick` are two people and
the decoder writes "Mick" for both. A group is derived, never declared: two
terms are in one when one term's spelling is a `heard:` rendering of the other,
when they share a rendering, or when a counter row under one has a span that is
the other's spelling. The links are transitive, and almost every term is a
group of one, which behaves exactly as above.

A rendering that opens a group is no longer a substitution rule. The word opens
the place instead, and every member is a reading of it. Each is scored against
its own portrait, and one more member has no name — **plain**, the ordinary
word that sounds like this, whose portrait is the counter rows of the whole
group pooled. A member below its own floor is out; the best of the rest wins if
it leads the second by more than 0.01. A named member winning writes its
spelling, plain winning keeps what was heard, and nobody standing keeps it too.
Two standing and no lead is an open place, and the pill asks.

A member with no portrait is **unknown**, which is not the same as out: nothing
is known about it, so it cannot lose a comparison it was never in. One unknown
member opens the place and the pill lists it, which is the only way that member
gets a first sentence. And "nobody standing" is the ordinary word winning, so
it needs an ordinary word to win: with no counter row anywhere in the group
there is no plain centre, and the place is opened rather than kept — best
first, so the pill's top row carries the ranking the floors threw away.

Both were measured on decoded audio, 2026-09-10. Two names, three sentences
each, no counters: every score sat below a floor read off three short
sentences, and keeping what was heard typed the wrong name and asked nothing.
Opened instead, the right name is the top row on both held-out sentences —
Erik 0.791 against Eric 0.649 on "Eric is a musician.", and Eric 0.747 against
Erik 0.647 on "Eric is a software engineer."

`--portrait <heard> "<sentence>"` prints the group a word opens, every member's
score and floor, plain's score and the verdict.
`scripts/check-sound-group.sh` scores the derivation, the decision rule and
what a correction records; the portraits behind them have no bench of their own.
See `docs/proposals/sound-groups.md`.

**What the judge is unsure of is asked.** The pill draws the sentence with the
readings stacked where the open place is, and a digit answers it. Two readings
almost always — what was heard and the one word that could not be ruled out —
and one row per member where several names share the sound, four at most. The
last row of every question is "something else": it writes what was heard and
records nothing, so the correction you then make by hand goes through the panel
as any other does. The words wait for the answer: nothing is typed until the
last question is answered, so the sentence is only ever written once.

Every way of not answering writes what the stage returned, which is what an
open place has always shipped. Escape, a click outside the pill, any other key,
thirty seconds, or starting the next dictation — all of them type the same text
the stage returned. A pill you do not notice costs you the question, never the
sentence.

Several open places in one sentence are several questions, asked one at a time,
and the count on the pill says how many are left.

The answers are the reason to ask. What is recorded depends on the word that
was written, not on which row it sat in: a word that is a term is a **use** of
that term, with `heard:` set to the spelling it replaced, and an ordinary word
is a **counter** under the term that was proposed — the half a portrait cannot
get any other way, because accepting an offer only ever teaches where a term
*does* live. One correction never writes both: putting `Mick` back over `Mik`
is a use of Mick and says nothing about Mik. "Something else" writes no row at
all. A counter-example and the term stops being read against a floor.

**A name picked on the pill becomes a term.** Every person is a term, and plain
is for ordinary words — but a person the recogniser spells right is never
corrected, so nothing ever creates their term and every sentence about them
piles up as a counter under somebody else's name. When the word picked is not a
term and the tagger reads it as a name, it is written to `vocabulary.yaml` with
no pronunciation, under the kind the tagger read — `person`, `place` or
`organization` — and the sentence is a use of it. A word the tagger cannot read
is written as a person only when the term proposed over it says `kind: person`,
which is the one thing left saying this is a name at all. The group then holds
both names.

**A correction onto a name with no term creates it.** `Anna` corrected to
`Annah` where only `Anna` is a term is not an ordinary word being put back: it
is a third person. The rendering is written, the term is created with
`kind: person`, and the sentence is a use of it — the ordinary correction path,
which the counter branch used to intercept. A place or an organization put back
is still a counter, because a counter is what a portrait is built from:
`Vercel` corrected to `Versailles` says where Vercel does not live. Measured on
decoded audio, 2026-09-10: five sentences about a third person had become five
counters under the second, and the pooled plain centre then scored 0.945 on a
sentence that was hers.

**A place has one owner.** A sentence recorded under one member is taken off
every other member of the group, whatever its polarity. The pill records "Eric
has a new piano." under Eric, you correct it to Erik, and without this both
names hold the same sentence at the same place and their centres are pulled
together by the words meant to separate them. A place is the text on either
side of the term, so the two spellings are the same place. Only a row whose own
span opens the group goes. The log names the row that moved. The portrait of
the member that lost it is keyed on a fingerprint of its uses, so it rebuilds
itself the next time it is read.

**A sentence naming two members of one group is recorded nowhere.** It belongs
to neither, and the rival clip cannot save it: cutting the window at the other
name leaves the words between them, which are the sentence. "So I tried again
with Erik the musician and Eric the software engineer." was kept as a counter
under Erik on 2026-09-10, and every later "Eric the musician" was refused,
0.80 against 0.93 and 0.90 against 0.92. Corrections and pill answers both
refuse it, and the log names the two. Each answer also goes to `trace.jsonl` as `kind: chose`, kept apart from
the hand edits: a place the app said out loud it could not decide is a harder
label than a mistake somebody fixed.

`asks: false` under `transcription.vocabulary` in `config.yaml` turns the question off. An open place then
keeps what arrived in silence, the way it did before there was a surface to ask
on.

What the stage decided is written to `trace.jsonl` under its variables, so a
decision can be replayed rather than guessed at.

A literal substitution cannot generalise to a mishearing you have not seen, so
that half of the map grows one entry at a time. It also cannot corrupt a transcript that was already
right. A pattern rule gives that property up for reach, and `app:` bounds the
trade.

### 3. A local LLM pass — for everything else

Free-form instructions ("format as bullets", "keep it terse") belong in a
second stage that reads the finished transcript. On macOS 26+ Apple's
Foundation Models framework gives a local LLM with no download and no
dependency. An MLX model is the fallback for older systems.

Keep it optional and off by default. It adds latency to every dictation and
can rewrite text you meant literally. Filler words are not a job for it — a
regex removes them for free.

## A pause is not a full stop

Stop for breath mid-sentence and the transcriber writes a period, then
capitalises the next word. One sentence becomes two:

```
said     "you should see a parrot at the top right of your screen"
written  "You should see a parrot. At the top right of your screen."
```

The `sentence_repair` transform takes the mark out again. It is the first step
of the shipped pipeline and runs after the `vocabulary` pass. It reads the
syrinx parse and the sentence readings from its envelope and calls no model
itself. See [pipelines.md](pipelines.md#sentence-marks-a-pause-put-there) for
the config. It has three rules, one per shape:

- **`word. lowercase`**: the period goes, unless the word before it is an
  abbreviation. In 9,399 clips this shape was never a sentence end, so no model
  is asked.
- **`word Capital`**: a capital mid-sentence is lowercased, unless the parse
  says it is a name. No pause is read.
- **`word. Capital` and `word? Capital`**: the readings decide. When the
  joined reading wins, the mark goes and the next word is re-cased by the
  capitals rule. A number after the mark is read the same way.

### The readings

Every `word. Capital` or `word? Capital` boundary in an English or French
transcript is read three ways, and each reading is scored with a small causal
language model (Qwen3-1.7B Base, 4-bit, 935 MB):

```
". At the top right"     the period is real
" at the top right"      a pause cut one sentence in two
", at the top right"     it is really a comma
```

Each reading is the log-probability of its continuation divided by its token
count, and the highest wins. Nothing is compared to a threshold, so there is
nothing to calibrate. The marks are built in per language: `.`, `,` and `?`
in English; French adds `:`, where English writes a full stop. `;` and `:` were
measured in English and never changed a decision.

The sentence enders, `.` and `?`, are where a boundary is looked for. The comma
is a reading tried at one. The first reading is always the mark the
transcriber wrote, so a `word? Capital` boundary is read `"? Word"`, `", word"`
and `" word"`. Reading every ender at every boundary was measured too and is
worse: 259 of 325 question cuts repaired against 265, for a fourth forward pass.

Three things are load-bearing. Per token, not summed: on summed
log-probability the joined reading wins by being shortest, which repairs 97% of
the cuts and destroys 33 real endings. The comma is a reading and not a term in
a subtraction: 26% of real endings pick it, and that is why none of them picks
the join. And the three readings go into one padded forward pass, which costs
50 ms against 70 ms for three passes; a shared KV cache for the prefix is
slower still.

Measured over one speaker's dictation. Periods: 81% of 140 cuts repaired, none
of 172 real periods joined. Question marks: 82% of 325 cuts repaired, and **one
wrong join in 111 real questions**. The two thresholds an earlier version
carried repaired 26% of the period cuts, and the higher one could not be
raised: it was set by the single lowest-scoring real ending.

The question shape is not silent-safe the way the period shape is. One wrong
join in 111 bounds the true rate at 4.9 per 100 with 95% confidence, against 1.7
for the period shape. The wrong join was a real question ending that lost to
the join by 0.045 of a log-probability.

French sets a space before `?`. It is stepped over when a boundary is looked
for, and without that every French question would be skipped with nothing to
say so. When a join wins, the space goes with the mark, so one separator is
left and not two. Over 234 French boundaries the readings score AUC 0.968
against 0.984 in English and repair 91% of cuts, for about 2 false joins per
100 real periods.

Nothing waits for the model. It is fetched in the background when a transform
asks for the readings. With no cached model, a load that threw or a boundary
it cannot read, the joins are skipped and the text arrives as it was. The
`declined` field of the transform's output says which rule was skipped and why.

### Which capitals stay

Not every capital is there because of a pause: "I will ask him. Nathan knows
the answer" must not become "ask him nathan knows". So the capitals rule, and
the re-casing after a join, keep a capital when the parse tags it `PROPN`, when
it is in a named entity, when it hangs off a capitalised `PROPN` nearby, when
it has a capital after its first letter, when it is `I`, when it is a
nationality word in the dictated language, or when the `vocabulary` pass wrote
it. The full list is in [pipelines.md](pipelines.md#sentence-marks-a-pause-put-there).

The capitals rule reads no pause, so it has a known cost: a real sentence start
the transcriber wrote with no mark in front of it is lowercased.
`scripts/check-bare-capital.sh` counts these.

**Spoken commands get no repair.** "hey parrot, …" skips every transform.

### Scoring it

`built-in/transforms/sentence_repair/score.py` scores the transform's own
cases. `scripts/check-sentence-join.sh` scores the joins and
`scripts/check-bare-capital.sh` the capitals rule on larger sets; both need the
models and are run by hand. `scripts/check-sentence-window.sh` scores the
window a boundary is read over, and `scripts/check-sentence-case.sh` the
lowercasing rule the `vocabulary` pass shares (`--sentence-case`). Neither
needs a model, so both run in CI. See `SentenceReadings`.

## Measured and rejected

Nine approaches to sentence repair and word correction were measured on
2026-09-02 and rejected. Each one looked reasonable, and each will look
reasonable again. This records what was tried, the number it produced, and the
mechanism behind the failure.

### Sentence boundary — five

**mmBERT in place of ModernBERT on the probe.** 59% of the cuts repaired
against ModernBERT's 83%, on the contaminated bench and again on the cleaned
one. 74% of the loss is the `log P(".")` term, not the next-word term: it does
not know where an English sentence ends. Its medians on real endings are better
(+5.58 against +5.42), but its tail is a cluster, so forgiving its worst case
gains nothing while ModernBERT gains 3 points.

**Scoring on `log P(".")` alone.** Same ordering as the shipped subtraction —
AUC 0.968 against 0.969 — and 56% repaired against 81%. The subtraction
normalises rather than compares. A real ending at a hard-to-predict position
has a low `P(".")` and a low `P(next)`, and subtracting cancels the shared
difficulty.

**Other ways to normalise the same two terms.** Four were measured:

| score | repaired |
|---|---|
| `log P(.) − log P(top-1)` | 47% |
| `log P(.) − log sum P(top-5)` | 48% |
| `log P(.) + entropy` | 29% |
| `log P(.) − mean(next, top-1)` | 85% |

The last one is not a win. A 2000-sample bootstrap puts its 90% interval at
-3.6 to +7.2 points against the shipped score, which is noise.

**Syntactic rules on the left side.** The rule is "the last word before the
break cannot end a sentence". A closed-class word list gives 10 false joins for
4 extra catches. `NLTagger` does far better — `Conjunction` covers 10 cuts and
0 real endings — but the rule fires on 45 cuts of which the probe already
catches 39. A language model already encodes syntax, so the two instruments
read the same signal.

**Commas, colons and semicolons as the thing being detected.** AUC 0.443 to
0.465, below chance.

### Word correction — four

**Deleting a word by asking whether removing it helps.** The score is
`delta = log P(without) − log P(with)`, for mumbled fragments, repetitions and
fillers. Naive AUC 0.460, below chance, and 0.123 against recogniser
substitutions. A vocabulary term looks more like an intrusion than an artifact
does. A context-aware version reaches 0.707 but flags 51% of vocabulary terms
at 80% recall.

**A mumbled fragment cannot be deleted on its own.** 7 of 13 score negative:
the model prefers the sentence with the fragment in it. A mumble is an
abandoned word-start, so the restart it was abandoned for always follows it —
`And wa and iterate`, `a rar no a rare noun`, `The inta the install script`.
Deleting the fragment leaves the restart, so the neighbourhood is disfluent
either way. The fix needs fragment and restart together, which a single-span
deletion cannot express.

**Fillers want a word list, not a model.** 13 of 22 phrases are all but never
fillers for this speaker. He uses them contrastively:

| phrase | filler uses |
|---|---|
| `actually` | 0 of 15 |
| `of course` | 0 of 8 |
| `right now` | 0 of 9 |
| `you see` | 0 of 8 |
| `quoi` | 0 of 12 |
| `i think` | 1 of 15 |

Three go the other way and need no model either: `en fait` 12 of 12,
`basically` 7 of 8, `voilà` 2 of 2. Only `you know` and `i mean` are
genuinely ambiguous, on n=14 and n=11. A word list settles the rest. The model
is what is rejected, not the step.

**Detecting a real-word mishearing.** The target is a wrong word that is
itself a real word — `blink slate`, `just prone Claude`. On 40 held-out
dictation lines, 769 words: 1.04 flags per 100 words, 5 of 8 flags on words
that were fine, and 0 of 8 proposing the right word. The true pairs barely
sound alike on the shipped metric — `prone`/`point` 0.20, `drew`/`few` 0.33,
`pier`/`PR` 0.43, against a vocabulary floor of 0.80 — so no sound gate
separates them from words that merely fit the context. This entry covers the
masked-model version of that detector.

### Three findings worth keeping

**AUC and threshold placement keep coming apart, and only the second matters.**
Three times a method matched the shipped ordering and lost 20 points or more
in use. AUC is a mean over every pair. The threshold is a minimum over the
real endings. A mean is robust to outliers; an extremum is defined by them.

**The mined real sentence endings are contaminated.** They were found by
searching sent messages for `. Capital`, which assumes every period the speaker
sent was meant. Of the 25 lowest-scoring, 8 were recogniser errors and 4 were
not dictations at all. One case that was blocking Qwen by 17 points turned out
not to be a dictation. The hand labels are in
`~/Documents/parrotflow-scratch/sentence-join/harness/en_real_labels.json` and
they only transfer to ModernBERT, since they are ModernBERT's worst 25.

**Retrieval works where ranking does not.** In the mishearing work the right
word was in the candidate list in 3 of 4 wrong proposals and lost on score:
`clot → click` with `Claude` in the list, said 30 times; `herd → had` with
`heard` in the list at sound similarity 1.00. Anything worth pursuing in that
direction is the ranking, not the retrieval.

The benches are not committed. They live under
`~/Documents/parrotflow-scratch/`, and the boundary bench and its scorers are in
`sentence-join/harness/`.

One earlier rejection is recorded in code rather than here: the rank rule that
wrote a name at the weakest-reading span, in `SlotGate`'s header. A second, the
French ModernBERTs that score near chance on the probe, left the app with
ModernBERT itself. The boundary reads Qwen now, in English and French.

## Voice corrections

Saying "hey parrot, <name> spells T A S M E E N" adds a pronunciation to
`vocabulary.yaml`. A local model picks which words in the previous transcript
were meant; the spelling comes from the letters by regex, never from the
model.

That split is deliberate and measured. Given the whole job the model returns
the right span but mangles the letters it is copying — "S I O B H A N" came
back "Sibhan". Given only the span it scores 35/35 on
`tests/spelling-cases.yaml`.

Two shapes were added later and both stayed on the same side of that split.
A speaker can describe the change rather than spell it ("Mathieu ne prend
qu'un seul t", "Jerome with a G at the beginning"), and `describedEdit`
applies it in code: gemma4:e4b scored 5/10 writing those names itself and
gemma4:12b 8/10, against 10/10 when the model only names the span. And one
utterance can carry two corrections joined by "and" or "et", which the panel
opens as two rows. End to end, English went from 71% to 89% and French from
89% to 96% on the extended sets.

`scripts/validate-prompt.py <model>` reruns that set in about a minute, and
`.claude/skills/prompt-iteration/SKILL.md` documents how the prompt was
arrived at, including the version that scored worse.

Two settings matter more than the prompt:

- `think: false`. gemma4 models reason by default and spent ~1000 tokens on a
  one-line answer: 98s with it on, 4.5s off.
- `num_predict: 32`. A mapping line cannot need more, and it bounds any
  rambling.

`gemma4:e4b` at 8B matches `gemma4:12b` on this set at half the latency, since
output tokens dominate rather than parameter count.

## Numbers

Parakeet writes numbers as words — "two hundred forty-three" — because inverse
text normalisation is a separate stage in NeMo, not part of the acoustic model.
Something has to run it.

**FluidAudio's `TextNormalizer` is not that something.** It looks like an exact
fit, and its documented examples are precisely the cases wanted here. But the
Swift type is a `dlopen`/`dlsym` shim over a native NeMo library, and the SPM
package does not ship the library. `--normalize` reports what that means:

    native library: NOT LINKED — normalize() is a no-op
    custom rules:   0
      · two hundred
      · five dollars and fifty cents

All ten samples pass through untouched, and would do so silently — a rule that
did not match and a library that is not there look identical from the outside,
which is the reason that command prints the linkage rather than assuming it.
Getting the real thing means vendoring and notarising a native blob for one
pass. Not worth it.

`built-in/transforms/numbers/` does it instead: no model, no library, a linear
scan. It is a shipped command transform with one script per language — `en.py`,
`fr.py`, and `engine.py` holding everything that is not a language — so a
language is on only when the pipeline lists its step. The default config lists
`- transform: numbers_en` and nothing else. The step carries no language gate:
each script declines a number built from words that are not its own. French
ships and is scored; adding it is one `transforms:` entry and one step, see
[docs/pipelines.md](pipelines.md).
Alone among these passes it rewrites
transcripts that were already correct, and whether "chapter three" wants a 3 is
a question of house style rather than of accuracy. About seventy words build
every number in English, so it parses a grammar over that vocabulary rather
than enumerating results — a substitution table cannot work when "forty" means
40 in "forty-three" and 40,000 in "forty thousand".

| | | |
| --- | --- | --- |
| Cardinals | `two hundred and forty-three` | `243` |
| Ordinals | `the twenty third of June` | `the 23rd of June` |
| Decimals | `three point one four` | `3.14` |
| Years | `nineteen eighty-four` | `1984` |
| Spoken digits | `five five five one two three four` | `5551234` |
| Percent | `seventy-five percent` | `75%` |

Under ten a lone number word stays a word, which is both ordinary prose style
and what keeps "one" the pronoun and "a" the article out of reach. Compounds
convert at any size.

### What the guards are for

Addition is the easy half; knowing where a number *ends* is the hard half. A
plain accumulator sums whatever it is handed, so "meet at ten fifteen" comes out
as 25 — wrong in the worst way, because it looks like a number someone said.
Every transition is checked instead, and anything invalid ends the number rather
than folding into it. Two more guards came out of testing:

- **A year is a standalone pair, never a slice of a longer one.** "ten fifteen
  twenty" briefly produced `10 1520`, the year rule having matched the middle
  two of three.
- **Numbers left side by side are left as words.** If the parser could not read
  them as one number they are a time, a ratio or a hesitation — "eleven thirty",
  "sixty forty split", "nine eleven" — and writing them separately gives `11 30`
  and `nine 11`, which nobody would type. Refusing to guess is the only option
  that cannot make a transcript that was already right worse.

The leading group of a year is held to 13–20, covering 1300–2099. That is every
year anyone dictates, and stopping short of ten, eleven and twelve is what keeps
a clock time from becoming one.

Percent is the one thing the pass writes that is not a number. "seventy-five
percent" and "soixante-quinze pour cent" both become `75%`, with no space in
either language, and percent lifts the below-ten floor because `five%` is never
right. The other direction is left alone: "pour cent" with no number in front is
the preposition and a hundred, so "il paie pour cent euros" is untouched.

`built-in/transforms/numbers/score.py` scores every language, and
`--text "<line>" --lang fr` runs a single line. `ParrotFlow --eval numbers_en`
and `--eval numbers_fr` score the copies installed on this machine.

Which script reads a given sentence is a question about the pipeline, not about
either grammar, so it is scored there: `tests/pipelines/numbers.yaml` and the
`numbers` cases in `tests/pipeline-cases.yaml`, whose fixture carries the
French step as well because that is the only shape where the question exists.
No step carries a language gate, so every configured script reads every
transcript. That is deliberate: below four words detection answers with the
first configured language, so a gate cost the short French sentences that are
the common ones.

What keeps one grammar off the other language's sentence is the guard inside
each script. A number is written only if its own words include a unit, a teen
or a tens word of that grammar. That is what keeps French from reading the
`cents` in "I have 99 cents" as hundreds.

## Cohere, a second model

Each clip is also transcribed by Cohere Transcribe 2.0 Nano, and Cohere's text
is kept. It is always on, with no setting. The model is a 585 MB download on
first launch. A dictation never waits for it: until the model is in memory,
the clip is Parakeet's alone.

**Why.** Measured on 2022 live dictations, against the 137 words the user later
fixed by hand. Cohere had the right word in 34 of them, Parakeet in 11, and
Parakeet never had it where Cohere did not. Examples: "Apple request" → "a pull
request", "cloud" → "Claude", "oath" → "auth". Cohere also writes less over
silence: 300 words outside the speech segments, against 715 for Parakeet.
On 37 dictations where the two differ, written out by hand by the user,
Parakeet got 15.5% of words wrong, Cohere 7.7%, and the fused text 7.6%.

**What it loses, and how that is fixed.** Cohere sometimes drops a clause
Parakeet heard: 27 runs of 5 words or more over the 2022 dictations. So a run
of 3 or more Parakeet words that Cohere has nothing for is put back, when it
lies in a speech segment or Parakeet scored it 0.7 or more. That leaves 14.
Every run put back also needs a mean score of 0.5: a run Parakeet invented at
the edge of a segment scored 0.12, and right runs 0.73 and up.
Three things only look like a drop and stay out: a false start Cohere left
out ("je veux mettre, je veux changer"), Parakeet's reading of words Cohere
wrote at the same time (such as a number Cohere wrote in digits), and a run
Parakeet invented over silence. The rule is `TranscriptFusion`, and
`scripts/check-fusion.sh` checks it.

**What it does not do.** Cohere takes no vocabulary, so it does not know your
names. The vocabulary pass runs on its text as it does on Parakeet's. When
Cohere's text is kept, the top-64 places are skipped: they index Parakeet's
tokens. The word scores the pill reads stay Parakeet's.

**What it costs.** 0.18s per dictation (median) on the Neural Engine, beside
the first pass. With one entry in `transcription.languages` that language is
passed to Cohere. Otherwise it detects the language itself.

The trace records Cohere's text, the text kept, and `taken`, the number of
Parakeet words put back. Past about 2,000 words a side, or when Cohere's word
times do not cover its text, nothing is put back and Cohere's text is kept as
it is.

**Long clips.** Cohere reads at most 35s at a time. A longer clip is cut into
pieces of up to 35s, each ending at the quietest 100ms of its last 10s, and
the pieces do not overlap. FluidAudio's default instead reads 35s windows every
30s and joins them where both windows wrote the same 4 tokens. When the 5s
overlap held only a word or two, the windows spelled them differently ("et
songent." and "Et songe"), the join found no match, and the words came out
twice. Measured on 31 dictations over 35s: the sliding windows repeated words
in 10 of them, the pause cuts in none. The pause cuts also lost no speech
segment, and kept one sentence the windows had dropped. A named Japanese or
Chinese keeps FluidAudio's own pause cuts of up to 20s.
