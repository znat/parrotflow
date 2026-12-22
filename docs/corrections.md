# Teaching it a word

Your vocabulary includes names a general speech model may not know: teammates,
projects, libraries, and tools. Teach ParrotFlow the spelling you want, then let
the vocabulary pass evaluate it in the context of future sentences.

Confirmed vocabulary is saved in `vocabulary.yaml` beside your config. It is
not a blind replacement of every similar-sounding word. For the matching and
context rules, see [the vocabulary pass](pipelines.md#the-name-stage).

## Start with a correction

1. Select the misheard text in the destination app.
2. Hold your dictation hotkey and say **“hey parrot.”**
3. Check the proposed spelling and save it.

Opening this panel does not require a language model. Describing a correction
in natural language does; see [what it needs](#what-it-needs).

Jump to [spoken spelling](#saying-the-spelling-instead),
[correcting without speaking](#without-speaking), or [undoing a rule](#taking-it-back).

## Review before saving

When a name comes out wrong, select it in whatever app you're in, hold the
hotkey and say **"hey parrot"**. A panel opens with a row for each word that
looks wrong: what it heard and what it should be.

    VOCABULARY  TEACH A WORD

    HEARD AS            SHOULD BE

    [ Tasmin        ] → [ Tasmeen      ]   ✕
    [ Versal        ] → [ Vercel       ]   ✕
    + Add a word

    2 rules to save              Cancel esc    Save ↩

The rows are proposed, not typed from nothing. Any word the macOS dictionary
does not know gets a row, which on the recordings on disk is 0.6 rows per
sentence — most sentences propose one row, and a sentence with nothing suspect
in it opens with one blank row to type into. `scripts/check-suggest.sh` scores
this: it finds 12 of the 17 words that genuinely needed fixing.

It cannot find a real word that was simply the wrong one. "cloud" for Claude is
a word the dictionary knows, so no row is proposed and you type it yourself.

**Both sides are fields.** The left one matters when the decoder splits a name
in two — "red crawl" for Redcrawl arrives as two ordinary words and no proposal
can join them. Type over the left field to widen the row to the span you meant,
and the rule taught is `red crawl => Redcrawl`, which leaves the colour alone.

**Every word you change by hand is written down**, whether or not the panel
opens on it. One line per change in `trace.jsonl` beside your recordings,
with `kind: "edit"`: the word as heard, what you typed, the twelve words
either side as they were before you changed them, and where the heard word
stands in that text. A misheard ordinary word — `backgrounds` for `bigrams` —
is never a vocabulary rule, and this is the only record of it. The file holds
your own sentences, and that is deliberate: a count without its context is
no use to anything that would put the right word back. The same file holds
your dictation records, so to forget the edits alone keep the other lines:

    jq -c 'select(.kind != "edit")' trace.jsonl > kept.jsonl

Saving writes one rule per row to `vocabulary.yaml` — comments and your other
settings untouched — and puts the corrected sentence back where it came from.
A row with a blank right-hand side is skipped, so the words you did not come to
fix cost nothing.

**A new term asks what it is.** When a row would create a term the vocabulary
does not have yet, the panel asks "What is Langfuse?" under the rows. A few
words, such as `tracing tool for LLM apps`, are written as the term's
`definition:`. The term judge reads it to tell the name from an ordinary word
that sounds like it. A term the vocabulary already has asks nothing.

When you fix one word in place, the pill asks instead: **Learn this spelling?**,
with Yes, No and Edit. For a new term it says so, and Yes then opens a small
"What is Langfuse?" panel where the pill was. Save needs some text. **Later**
keeps the term without one, and the Vocabulary page in Settings lists it under
**No definition** until you add it there.

**A correction the other way teaches nothing to save.** When you put an
ordinary word back over a term the app wrote — `Vercel` back to `Versailles` —
no rule is offered. The rule would be the mirror of one you already have, and
then each word would propose the other forever. The sentence is kept under the
term instead, as a counter-example: a place that term does not belong. One is
enough. From then on the term is not written wherever it is proposed: a new
sentence has to look more like the ones you confirmed than like the ones you
took it out of — see [Checking the result](transcription.md#checking-the-result).

**One word in another form teaches nothing either.** Correcting `passez` to
`passé` is a grammar fix, not a pronunciation: both forms sound the same, so
the rule would spell one tense as the other in every sentence afterwards. Two
readings that lemmatise to the same word are never offered, which covers tense,
gender and number in any language macOS tags — `grand`/`grande`,
`cheval`/`chevaux`, `user`/`users`, `mouse`/`mice`. A pair macOS holds as two
words is still offered, so `chien` to `chienne` gets through. The edit is
written to `trace.jsonl` either way.

## Saying the spelling instead

You can skip the panel entirely and just say the correction:

    "hey parrot, Tasmin spells T A S M E E N"
    "hey parrot, Mick is spelled M I K"
    "hey parrot, it's spelled S U P A B A S E not super base"

A local model works out which word was wrong; the panel opens prefilled so you
confirm with one keystroke rather than trusting it blindly.

You do not have to spell it. Describing the change works too, in either
language:

    "hey parrot, Jerome with a G at the beginning"
    "hey parrot, Mathieu ne prend qu'un seul t"
    "hey parrot, Elastic search is one word"
    "hey parrot, Jean Luc avec un trait d'union"

And one breath can carry two corrections, which open as two filled-in rows
in the panel:

    "hey parrot, Tasmin spells T A S M E E N and Mick spells M I K"
    "hey parrot, Nathalie sans le h et Philipe avec deux p"

## Why the model does so little of this

The spelled-out letters are read from the text, not the model — a run of single
letters can only be the target spelling, and relying on the model for that got
the direction backwards on "X spells Y" phrasing in three of seven test cases.
Described changes are applied by code for the same reason: asked to write
"Phillip with one l", the models answered "Phill" and "Philp". The model's only
job is finding which words in your transcript you meant.

The word being corrected is found in your **previous transcript**, not in the
command. The command is dictated too, so the name gets misheard a second time:
saying "Tasmine spells T A S M E E N" can come through as "Das mean spells…",
and a rule for "Das mean" matches nothing you will ever say. Since the target
spelling is already known from the letters, the closest match to it in the last
transcript is the word that needs fixing.

## In Slack, in a browser, in Outlook

These all work the same way and are not told apart: what a correction needs is
the field's text and the characters to change, and a composer, a webview and a
mail body all supply both.

The one that took measuring is Chromium — Slack, the new Outlook, every browser
tab. It accepts a request to move the selection, answers `.success`, and does it
a moment later; asked what it has selected in a contenteditable it says `""`
whatever is highlighted. Read too early, that is indistinguishable from an app
that ignores the request, and it was misread that way for a while. Waiting for
the answer is the whole of the fix.

`scripts/check-span.sh` scores this against a local fixture page that behaves
like a composer, and against Slack or Outlook directly if you focus one.

## What it needs

Ollama running with the model your `models:` entry names (`ollama pull gemma4:e4b`), and
the Accessibility permission — reading your selection is exactly what that
permission governs.

ParrotFlow loads that model at launch and asks Ollama to keep it there. Ollama
otherwise drops it after five minutes idle, and reloading is most of what you
wait for: measured 6.7 s cold against 1.5 s warm, so in practice almost every
correction paid for a reload. The cost is the model sitting in memory for as
long as the app runs — 9.6 GB for `gemma4:e4b`. Set `keep_loaded: false` on that entry to
have the RAM back and the wait with it. On a 16 GB Mac that is the right
setting; on 32 GB it is not.

Without a model, `"hey parrot"` and `"hey parrot, fix vocabulary"` still open
the panel — those are matched without one.

Change the trigger with `transcription.activation_phrases`.

## How it is scored

`tests/spelling-cases.yaml` holds 62 cases — French, Indian, Chinese, Turkish,
Vietnamese, Korean, Nigerian, Polish, Irish, Arabic names, plus product names
recognition splits, described changes, two-in-a-breath corrections, and
negative cases; `tests/french-cases.yaml` holds 45 more where the dictated
sentence is French. Score a model or a prompt against them with
`scripts/validate-prompt.py gemma4:e4b`.

## Without speaking

`--learn <heard> <corrected>` adds a rule from the terminal, and
`--command "<what you'd say>"` shows how a phrase would be routed. See
[cli.md](cli.md).

## Taking it back

Every substitution says how to undo it, in the toast that confirms it:

    grammar applied · "Hey parrot, undo"

Say that and the text goes back to what it was. It is matched as a literal
phrase, never through the model — the moment you want it is the moment
something went somewhere unexpected, and "Ollama is not running" is not an
acceptable answer then. `cancel`, `revert` and `put it back` work too, as do
`annule` and `annuler`.

It refuses if you have edited the text since. An undo fired against text that
has moved on is not an undo, it is a second unwanted edit, landing exactly where
you had started fixing things by hand.

And it only ever writes to the field it changed, which it remembers rather than
looks for. Two fields holding the same sentence are not unusual — a message and
the reply quoting it, the same text pasted into a second window — so matching
text alone would happily rewrite the wrong one while leaving the substitution
you wanted reversed exactly where it was.

One deep, on purpose. This is not an edit history; it is the answer to "that
went somewhere I did not expect", which is only ever asked about the thing that
just happened.

## In a terminal

Selections are fragile: they get dropped on a keystroke or when focus moves,
often before the transcript comes back. ParrotFlow snapshots the selection the
moment the hotkey goes down, which covers most of it, and falls back to your
clipboard when there is nothing to read. So if a terminal selection does not
come through, copy it first — select, ⌘C, then say the phrase. The panel always
opens either way, with a word you can type into.

## An instruction inside a dictation

The same phrase said mid-sentence means something else: the rest is an
instruction about the words in front of it, in the same breath.

```
"there is a bug in get username by the way parrot format that name"
 └─ what gets written, once edited ──┘        └─ what to do to it ─┘
```

Fully described in [pipelines.md](pipelines.md#an-instruction-inside-a-dictation),
along with why two phrases ship and why this path writes your sentence even when
everything about the instruction fails.

## See also

- [transcription.md](transcription.md#2-a-vocabulary--for-words-the-recogniser-gets-wrong) —
  the vocabulary a correction writes into
- [transcription.md](transcription.md#per-term) — `vocabulary.acoustic`, which
  catches renderings you never taught, by sound
- [authoring.md](authoring.md) — changing the prompts behind any of this, with
  the case sets that say whether you made it better
