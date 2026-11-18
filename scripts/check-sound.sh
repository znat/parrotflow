#!/usr/bin/env bash
# Scores the vocabulary's sound path — Phonemes, phonemeParts, and the wiring.
#
#   scripts/check-sound.sh
#
# Three halves. `--sound` pins the Swift metric to the Python that measured the
# 0.85 floor and scores the stage on sentences; the fixture run below proves the
# pipeline reaches it at all, which is the part that broke twice — a second
# Step is built in PipelineCommand and dropped the switch on the floor.
#
# Needs espeak-ng, and says so rather than failing without it. It is a separate
# program invoked over a pipe, never linked, so its GPL-3 stays its own.
#
#   brew install espeak-ng
#
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

"$BIN" --sound 2>/dev/null || exit 1

command -v espeak-ng >/dev/null || exit 0

# The stage, through a real pipeline. Each line is a sentence, how many places
# it should open, and why.
FIXTURE="$ROOT/tests/pipelines/vocabulary-sound.yaml"
failures=0
cases=0
check() {
  local want="$1" name="$2" text="$3" fixture="${4:-$FIXTURE}" var="${5:-slots}" flag="${6:-}"
  local got
  cases=$((cases + 1))
  got="$("$BIN" --pipeline "$fixture" "$text" --app "" --quiet --vars ${flag:+"$flag"} 2>/dev/null \
    | sed -n "s/.*vocabulary\\.$var = //p")"
  if [ "$got" = "$want" ]; then
    printf '✓ %s\n' "$name"
  else
    printf '✗ %s  — %s slot(s), wanted %s\n' "$name" "${got:-none}" "$want"
    failures=$((failures + 1))
  fi
}

# Two ordinary words, no rendering written down, no edit distance to it. The
# sound is all there is.
check 1 "a term only its sound reaches"      "I opened Ghost E this morning"
# 0.76, under the floor, and a homophone: no number separates these two.
check 0 "a homophone stays under the floor"  "We should praise the work"
check 1 "and opens a place at sound_below 0.60" "We should praise the work" \
  "$ROOT/tests/pipelines/vocabulary-sound-floor.yaml"
# Already the term. Not a question.
check 0 "the term itself is not a question"  "I use Ghostty daily"

# A rendering belongs to the language it came out of. See
# tests/pipelines/vocabulary-sound-lang.yaml for what `Quen` does to a French
# sentence when it does not.
LANG_FIXTURE="$ROOT/tests/pipelines/vocabulary-sound-lang.yaml"
check 0 "an English rendering is not read in French" \
  "Je ne sais pas quand il arrive" "$LANG_FIXTURE"
check 1 "the French rendering is"  \
  "On a mangé de la couenne hier" "$LANG_FIXTURE"
check 1 "and the English one, in English" \
  "I asked Quen about the model" "$LANG_FIXTURE"

# A heard word that is one listed term and sounds like another: `Grok`, `Groq`.
RIVAL_FIXTURE="$ROOT/tests/pipelines/vocabulary-sound-rival.yaml"
check 2 "a listed term that sounds like another opens a place each time" \
  "Grok wrote the draft and we ran Grok again on the summary" "$RIVAL_FIXTURE"
check 2 "and each counts as a proposal" \
  "Grok wrote the draft and we ran Grok again on the summary" "$RIVAL_FIXTURE" count
check 2 "max_per_term caps them" \
  "Grok, then Grok, then Grok again" "$RIVAL_FIXTURE"
# "Grock" is an ordinary place for Grok and "Grogue" a rule's for Groq, so the
# second "Grok" finds both terms at their budget.
check 3 "and share it with the ordinary places" \
  "Grock said Grogue, then Grok, then Grok again" \
  "$ROOT/tests/pipelines/vocabulary-sound-rival-budget.yaml"
check 1 "so does the other spelling" \
  "The batch jobs run on Groq now" "$RIVAL_FIXTURE"
check 0 "a listed term no other term sounds like opens none" \
  "We run it on Kubernetes now" "$RIVAL_FIXTURE"
check 0 "none opens without term_judge_rivals" \
  "Grok wrote the draft and we ran Grok again on the summary" \
  "$ROOT/tests/pipelines/vocabulary-sound-rival-off.yaml"
check 0 "nor under v1" \
  "Grok wrote the draft and we ran Grok again on the summary" \
  "$ROOT/tests/pipelines/vocabulary-sound-rival-v1.yaml"

# A function word that sounds like a short term. `--warm`: a one-shot run does
# not wait for the parser, and the rule needs its tags.
SMALL="$ROOT/tests/pipelines/vocabulary-small-words.yaml"
SMALL_OFF="$ROOT/tests/pipelines/vocabulary-small-words-off.yaml"
check '"Ray -> Hey"' "an interjection is refused" "Hey. Can you check the logs?" "$SMALL" reverted --warm
check '""' "and left open without refuse_small_words" "Hey. Can you check the logs?" "$SMALL_OFF" reverted --warm
check '"Bun -> But"' "a conjunction is refused" "But I like the new build." "$SMALL" reverted --warm
check '"Ray -> they"' "a pronoun is refused" "Then they said it works." "$SMALL" reverted --warm
check '""' "an adverb is not refused, so So -> Go stays open" "So I'm working on the release." "$SMALL" reverted --warm
check '"Okun -> Okay; Go -> so"' "beside the slot gate's own refusal" "Okay, so we ship today." "$SMALL" reverted --warm
check '"Go -> so"' "which is all that is refused without it" "Okay, so we ship today." "$SMALL_OFF" reverted --warm
check '""' "a function word spelled as a listed term is not refused" "Will you check the logs?" "$SMALL" reverted --warm
check 1 "and its place stays open" "Will you check the logs?" "$SMALL" slots --warm
check 0 "the term itself opens nothing" "Go is fast." "$SMALL" slots --warm

# A word-list place with the judge on and no adapter: written, as with the
# judge off.
UNLOADED="$ROOT/tests/pipelines/vocabulary-term-judge-unloaded.yaml"
check '"We deploy on Vercel every day"' "a word-list place is written when the judge cannot load" \
  "We deploy on Versal every day" "$UNLOADED" judged
check '""' "and nothing is judged" "We deploy on Versal every day" "$UNLOADED" term_judge

echo
[ "$failures" -eq 0 ] && echo "$cases/$cases" || echo "$((cases - failures))/$cases"
exit "$failures"
