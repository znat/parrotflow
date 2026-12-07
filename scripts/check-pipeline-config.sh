#!/usr/bin/env bash
# Scores which pipeline a whole config resolves to, and what `pipelines:` gets.
#
#   scripts/check-pipeline-config.sh
#
# Every case asserts the resolved pipeline, not only the message. A config that
# is refused and also loses its steps fails twice, and only the message is
# visible — asserting the message alone is how that got shipped once already.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

WORK="$(mktemp -d -t parrotflow-pipeline-config)"
trap 'rm -rf "$WORK"' EXIT

pass=0; total=0; failed=""

check() {
  local name="$1" got="$2" want="$3"
  total=$((total + 1))
  if [ "$got" = "$want" ]; then
    pass=$((pass + 1))
    printf '  ✓ %s\n' "$name"
  else
    failed="$failed
      $name"
    printf '  ✗ %s\n      got   %s\n      want  %s\n' "$name" "$got" "$want"
  fi
}

run_config() {
  local dir="$WORK/$1"
  mkdir -p "$dir"
  printf '%s\n' "$2" > "$dir/config.yaml"
  # `gate_sentence:` is the only key here that lives in vocabulary.yaml.
  if [ "$#" -ge 3 ]; then printf '%s\n' "$3" > "$dir/vocabulary.yaml"; fi
  out="$(PARROTFLOW_CONFIG_DIR="$dir" "$BIN" --check-config 2>/dev/null)"
  code=$?
}

# The line `--check-config` prints for the resolved pipeline, stages only.
stages() {
  printf '%s\n' "$out" | sed -n 's/^  · pipeline  *//p'
}

# --- the shape that ships -----------------------------------------------------

run_config new 'transcription:
  languages: [en, fr]
  pipeline:
    - vocabulary'

check "a bare pipeline: list loads" "$code" "0"
check "and it is the pipeline that runs" "$(stages)" "vocabulary → context_spelling"

# --- an empty list is a choice ------------------------------------------------

run_config empty 'transcription:
  languages: [en]
  pipeline: []'

check "an empty pipeline loads" "$code" "0"
# The list is empty; the fixed passes are not in it and still run. That is the
# point of the blocks — `pipeline: []` says "no transforms", not "no app".
check "and runs no transforms, the fixed passes still" \
  "$(stages)" "vocabulary → context_spelling"

# --- no pipeline at all -------------------------------------------------------

run_config absent 'transcription:
  languages: [en]'

check "a config naming no pipeline loads" "$code" "0"
check "and gets the built-in default, said out loud" \
  "$(stages)" "vocabulary → context_spelling  (no pipeline: written, so no transforms)"

# --- the retired sentence_repair stage ----------------------------------------
#
# It is the `sentence_repair` transform now. A config still naming the stage,
# under either name, is refused, told the command that rewrites it, and loses
# nothing else.

run_config stage_bare 'transcription:
  languages: [en]
  pipeline:
    - sentence_repair
    - vocabulary'

check "a - sentence_repair line is refused" "$code" "1"
check "and the message names the upgrade" \
  "$(printf '%s\n' "$out" | grep -c '"sentence_repair" is the `sentence_repair` transform now.*--upgrade-config --write')" "1"
check "and the rest of the pipeline still runs" "$(stages)" "vocabulary → context_spelling"

run_config stage_interpret 'transcription:
  languages: [en]
  pipeline:
    - stage: interpret
      marks: [".", "?"]'

check "a - stage: interpret line is refused" "$code" "1"
check "and the message names the upgrade" \
  "$(printf '%s\n' "$out" | grep -c '"interpret" is the `sentence_repair` transform now')" "1"

run_config stage_block 'transcription:
  languages: [en]
  sentence_repair: {enabled: false}
  pipeline: []'

check "a sentence_repair: block is refused" "$code" "1"
check "and the message names the upgrade" \
  "$(printf '%s\n' "$out" | grep -c 'transcription.sentence_repair no longer does anything.*--upgrade-config --write')" "1"
check "and the fixed passes still run" "$(stages)" "vocabulary → context_spelling"

# --- the vocabulary step's judge ----------------------------------------------
#
# The term judge decides every place. The line `--check-config` prints for the
# step names its cut-offs and its prompt.

# The `vocabulary` step lines, one per step, joined with |.
steps() {
  printf '%s\n' "$out" | sed -n 's/^      vocabulary *//p' | tr '\n' '|'
}

# The term judge is on by default and asks v2, which the downloaded adapter
# answers. Rivals, clause cut, memory and ordinary leave are on until written
# false; v1 ignores the first two.
V2_ON="prompt v2, rivals on, clause cut on, memory on, ordinary leave on"
V1_ON="prompt v1, memory on, ordinary leave on; the downloaded adapter is v2, so every place is left as it stands"
JUDGE="term judge on (write at 0.70 (0.05 at a learned spelling), leave below 0.02, $V2_ON)"

run_config judge_default 'transcription:
  languages: [en, fr]
  pipeline:
    - vocabulary'

check "a bare - vocabulary line judges at the v2 cut-offs" "$(steps)" "$JUDGE|"

run_config defaults_on 'transcription:
  languages: [en]' 'terms:
  Vercel:'

check "no key written: rivals, clause cut, memory and ordinary leave are on" "$code$(steps)" "0$JUDGE|"
check "and top-64 places are on" "$(printf '%s\n' "$out" | grep -c 'top-64 places score 1 term(s) of yours: Vercel')" "1"

run_config defaults_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge_rivals: false
    term_judge_clause_cut: false
    term_judge_memory: false
    term_judge_ordinary_leave: false
    topk_places: false' 'terms:
  Vercel:'

check "all five written false: the judge line names none" \
  "$code$(steps)" "0term judge on (write at 0.70 (0.05 at a learned spelling), leave below 0.02, prompt v2)|"
check "and top-64 places are off" "$(printf '%s\n' "$out" | grep -c 'top-64')" "0"

run_config judge_two_steps 'transcription:
  languages: [en, fr]
  pipeline:
    - {stage: vocabulary, term_judge_write: 0.8}
    - {stage: vocabulary, term_judge_write: 0.9, app: /term/}'

check "two vocabulary steps load" "$code" "0"
# There is one pass now, so there is one line. The first step's options are
# carried into the block and the second is dropped with its position.
check "and one line describes the one pass that runs" \
  "$(steps)" "term judge on (write at 0.80 (0.05 at a learned spelling), leave below 0.02, $V2_ON)|"

run_config judge_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge: false'

check "term_judge: false loads" "$code" "0"
check "and the step line says every place keeps what is there" \
  "$(steps)" "term judge off — every place keeps what is already there|"

run_config judge_on 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_write: 0.8'

check "term_judge: true loads" "$code" "0"
check "and is named with its cut-offs, the one not written at its default" \
  "$(steps)" "term judge on (write at 0.80 (0.05 at a learned spelling), leave below 0.02, $V2_ON)|"

run_config judge_rivals 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_prompt: v2
    term_judge_rivals: true'

check "term_judge_rivals: true loads" "$code" "0"
check "and is named on the line with v2" \
  "$(steps | grep -c 'prompt v2, rivals on')" "1"

run_config judge_rivals_v1 'transcription:
  languages: [en]
  pipeline:
    - {stage: vocabulary, term_judge: true, term_judge_prompt: v1, term_judge_rivals: true}'

check "term_judge_rivals: on a v1 step loads" "$code" "0"
check "and says it is ignored" \
  "$(steps | grep -c 'rivals ignored without v2')" "1"

run_config judge_clause_cut 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_clause_cut: true'

check "term_judge_clause_cut: true loads" "$code" "0"
check "and is named on the line with v2" \
  "$(steps | grep -c 'prompt v2, rivals on, clause cut on')" "1"

run_config judge_clause_cut_v1 'transcription:
  languages: [en]
  pipeline:
    - {stage: vocabulary, term_judge: true, term_judge_prompt: v1, term_judge_clause_cut: true}'

check "term_judge_clause_cut: on a v1 step loads" "$code" "0"
check "and says it is ignored" \
  "$(steps | grep -c 'clause cut ignored without v2')" "1"

run_config judge_memory 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_memory: true'

check "term_judge_memory: true loads" "$code" "0"
check "and is named on the line" "$(steps | grep -c 'clause cut on, memory on')" "1"

run_config judge_memory_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_memory: false'

check "term_judge_memory: false turns it off" "$code$(steps | grep -c 'memory on')" "00"

run_config judge_memory_step_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_memory: true
  pipeline:
    - {stage: vocabulary, term_judge_memory: false}'

check "a step's term_judge_memory: false wins over the block" "$code$(steps | grep -c 'memory on')" "00"

run_config judge_memory_step_on 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_memory: false
  pipeline:
    - {stage: vocabulary, term_judge_memory: true}'

check "term_judge_memory: true on a step loads and is named" "$code$(steps | grep -c 'memory on')" "01"

run_config ordinary_leave 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_ordinary_leave: true'

check "term_judge_ordinary_leave: true loads" "$code" "0"
check "and is named on the line" "$(steps | grep -c 'memory on, ordinary leave on')" "1"

run_config ordinary_leave_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_ordinary_leave: false'

check "term_judge_ordinary_leave: false turns it off" "$code$(steps | grep -c 'ordinary leave on')" "00"

run_config ordinary_leave_step_off 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_ordinary_leave: true
  pipeline:
    - {stage: vocabulary, term_judge_ordinary_leave: false}'

check "a step's term_judge_ordinary_leave: false wins over the block" \
  "$code$(steps | grep -c 'ordinary leave on')" "00"

run_config ordinary_leave_step_on 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_ordinary_leave: false
  pipeline:
    - {stage: vocabulary, term_judge_ordinary_leave: true}'

check "term_judge_ordinary_leave: true on a step loads and is named" \
  "$code$(steps | grep -c 'ordinary leave on')" "01"

run_config judge_crossed 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_write: 0.2
    term_judge_leave: 0.5'

check "a leave cut-off above the write cut-off is refused" \
  "$(printf '%s\n' "$out" | grep -c 'The leave cut-off must be at or below the write ones')" "1"
check "and fails the check" "$([ "$code" -ne 0 ] && echo failed)" "failed"
check "and the judge runs the prompt's defaults, not the crossed pair" "$(steps)" "$JUDGE|"

run_config judge_out_of_range 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_write: 1.5'

check "a cut-off outside 0 to 1 is refused on its own" \
  "$(printf '%s\n' "$out" | grep -c 'term_judge_write.*a P(yes) from 0 to 1')" "1"

run_config judge_pair_after_merge 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_prompt: v2
    term_judge_leave: 0.895
  pipeline:
    - {stage: vocabulary, term_judge_prompt: v1}'

check "a pair is checked against the prompt the step runs, not the block's" "$code" "0"
check "and the step judges at the v1 write with the written leave" \
  "$(steps)" "term judge on (write at 0.90, leave below 0.90, $V1_ON)|"

run_config judge_v1_default 'transcription:
  languages: [en]
  vocabulary:
    term_judge_prompt: v1'

check "prompt v1 judges at 0.90 and 0.10 when neither cut-off is written" \
  "$(steps)" "term judge on (write at 0.90, leave below 0.10, $V1_ON)|"

run_config judge_v2_default 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_prompt: v2'

check "prompt v2 judges at its measured write cut-off when neither is written" "$(steps)" "$JUDGE|"

run_config judge_v2_written 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_prompt: v2
    term_judge_write: 0.95'

check "a written cut-off wins over the v2 default" \
  "$(steps)" "term judge on (write at 0.95 (0.05 at a learned spelling), leave below 0.02, $V2_ON)|"

run_config judge_v2_line 'transcription:
  languages: [en]
  vocabulary:
    term_judge: true
    term_judge_prompt: v2
  pipeline:
    - {stage: vocabulary, term_judge_leave: 0.05}'

check "a step line takes the v2 write default from the block's prompt" \
  "$(steps)" "term judge on (write at 0.70 (0.05 at a learned spelling), leave below 0.05, $V2_ON)|"

run_config judge_taught_written 'transcription:
  languages: [en]
  vocabulary:
    term_judge_taught_write: 0.3'

check "a written taught cut-off is named on the line" \
  "$(steps)" "term judge on (write at 0.70 (0.30 at a learned spelling), leave below 0.02, $V2_ON)|"

run_config judge_taught_line 'transcription:
  languages: [en]
  pipeline:
    - {stage: vocabulary, term_judge_taught_write: 0.3}'

check "a taught cut-off on a step line is used" \
  "$(steps)" "term judge on (write at 0.70 (0.30 at a learned spelling), leave below 0.02, $V2_ON)|"

run_config judge_taught_v1 'transcription:
  languages: [en]
  vocabulary:
    term_judge_prompt: v1
    term_judge_write: 0.95'

check "with v1 an unwritten taught cut-off is the written write cut-off" \
  "$(steps)" "term judge on (write at 0.95, leave below 0.10, $V1_ON)|"

run_config judge_taught_follows_leave 'transcription:
  languages: [en]
  vocabulary:
    term_judge_leave: 0.1'

check "an unwritten taught cut-off rises to a written leave cut-off" \
  "$(steps)" "term judge on (write at 0.70 (0.10 at a learned spelling), leave below 0.10, $V2_ON)|"

run_config judge_taught_crossed 'transcription:
  languages: [en]
  vocabulary:
    term_judge_leave: 0.1
    term_judge_taught_write: 0.05'

check "a leave cut-off above a written taught cut-off is refused" \
  "$(printf '%s\n' "$out" | grep -c 'term_judge_leave 0.1 is above term_judge_taught_write 0.05')" "1"
check "and fails the check" "$([ "$code" -ne 0 ] && echo failed)" "failed"
check "and the judge runs the prompt's defaults" "$(steps)" "$JUDGE|"

run_config judge_taught_out_of_range 'transcription:
  languages: [en]
  pipeline:
    - {stage: vocabulary, term_judge_taught_write: 1.5}'

check "a taught cut-off outside 0 to 1 is refused" \
  "$(printf '%s\n' "$out" | grep -c 'term_judge_taught_write.*a P(yes) from 0 to 1')" "1"

# --- the keys of the retired gates --------------------------------------------
#
# The judge replaced them. A config that still writes one loads, whatever the
# value, and `--check-config` says the key does nothing.

retired_notices() {
  printf '%s\n' "$out" | grep -c "$1.*The term judge decides every place now. The key is read and does nothing"
}

run_config retired_step 'transcription:
  languages: [en]
  pipeline:
    - stage: vocabulary
      gate: false
      slot_gate: false
      portrait: false
      slot_floor: nonsense
      lowercase_refused: false
      refuse_small_words: true
      term_judge_wordlist_write: 0.10
      term_judge_wordlist_leave: 9'

check "the retired keys on a step load, any value" "$code" "0"
check "and each is named as doing nothing" "$(retired_notices '^  · pipeline: `')" "8"
check "and the judge decides every place" "$(steps)" "$JUDGE|"

run_config retired_block 'transcription:
  languages: [en]
  vocabulary:
    gate_sentence: false
    refuse_small_words: true
    term_judge_wordlist_write: 0.10'

check "the retired keys in the block load" "$code" "0"
check "and each is named as doing nothing" "$(retired_notices '^  · transcription.vocabulary: `')" "3"
check "and the judge decides every place" "$(steps)" "$JUDGE|"

run_config retired_file 'transcription:
  languages: [en]
  pipeline:
    - vocabulary' 'gate_sentence: false'

check "gate_sentence: in vocabulary.yaml loads" "$code" "0"
check "and is named as doing nothing" "$(retired_notices '^  · vocabulary: `gate_sentence:`')" "1"

run_config retired_other_stage 'transcription:
  languages: [en]
  pipeline:
    - {stage: context, slot_gate: false}'

check "a retired key on another stage loads" "$code" "0"
check "and is named as doing nothing, not as misplaced" \
  "$(retired_notices '^  · pipeline: `slot_gate:`')|$(printf '%s\n' "$out" | grep -c 'is an option on the')" "1|0"

# --- an option on the wrong stage ---------------------------------------------
#
# Refused, not dropped. A switch that loads and does nothing is somebody
# believing a stage is off while it runs.

run_config option_wrong_stage 'transcription:
  languages: [en]
  pipeline:
    - {stage: context, near_misses: false}
    - {stage: input, by_sound: false}'

check "an option on a stage that does not read it is refused" \
  "$(printf '%s\n' "$out" | grep -c 'is an option on the')" "2"
check "and each message names the stage that does read it" \
  "$(printf '%s\n' "$out" | grep -c 'option on the `vocabulary` stage')" "2"
check "and the stage it was written on" \
  "$(printf '%s\n' "$out" | grep -c '`context`: `near_misses:`')" "1"

run_config option_right_stage 'transcription:
  languages: [en]
  pipeline:
    - {stage: vocabulary, near_misses: false, term_judge_write: 0.8}'

check "an option on the stage that reads it is not refused" \
  "$(printf '%s\n' "$out" | grep -c 'is an option on the')" "0"

# --- the retired numbers stage ------------------------------------------------
#
# `numbers` was a built-in stage and is two shipped transforms now, one per
# language. Every config written before that carries `- numbers` as a bare
# line, and a line that silently does nothing would stop converting numbers
# without a word. So the name is refused by name, and the message says both
# halves of the fix: the two `transforms:` entries and the two pipeline lines.

run_config retired_numbers 'transcription:
  languages: [en, fr]
  pipeline:
    - vocabulary
    - numbers'

check "a bare - numbers line is refused" "$code" "1"
check "and the message says it is a transform now" \
  "$(printf '%s\n' "$out" | grep -c 'is two shipped transforms now')" "1"
check "and says what to write in the pipeline" \
  "$(printf '%s\n' "$out" | grep -c 'transform: numbers_en')" "1"
check "and names the other language too" \
  "$(printf '%s\n' "$out" | grep -c 'transform: numbers_fr')" "1"
check "and does not offer the list of stages instead" \
  "$(printf '%s\n' "$out" | grep -c 'is not a stage')" "0"
check "and the rest of the pipeline still runs" "$(stages)" "vocabulary → context_spelling"

# Half the migration: the pipeline line rewritten, the `transforms:` entry
# forgotten. The message has to name the missing half rather than only say the
# transform is unknown — and it answers a per-language name, which is what
# somebody who read the first message will have typed.

run_config numbers_undeclared 'transcription:
  languages: [en, fr]
  pipeline:
    - vocabulary
    - transform: numbers_en'

check "an undeclared numbers transform is refused" "$code" "1"
check "and the message says to declare it" \
  "$(printf '%s\n' "$out" | grep -c 'no transform named "numbers_en"')" "1"
check "and says where the script is" \
  "$(printf '%s\n' "$out" | grep -c 'built-in/numbers/en.py')" "1"

# --- the retired key ----------------------------------------------------------
#
# Refused outright. Nothing under it is read, whatever shape it is in, so the
# built-in default runs — and the message has to say that, because a pipeline
# that is not being read must not look like one that is.

run_config retired 'transcription:
  languages: [en, fr]
  pipelines:
    default: [vocabulary]
    fr: [vocabulary]'

check "pipelines: is refused" "$code" "1"
check "and the message says nothing under it is read" \
  "$(printf '%s\n' "$out" | grep -c 'transcription.pipelines: is retired')" "1"
check "and says what to write instead" \
  "$(printf '%s\n' "$out" | grep -c 'when: language == "fr"')" "1"
check "and says the built-in default is what runs" \
  "$(printf '%s\n' "$out" | grep -c 'no pipeline of yours is running')" "1"
check "and that is what resolves" \
  "$(stages)" "vocabulary → context_spelling  (no pipeline: written, so no transforms)"

# --- any shape under the retired key ------------------------------------------
#
# A bare list is what half a migration produces. It is never decoded, so it
# cannot be mis-read as an empty map — one refusal covers every shape.

run_config retired_list 'transcription:
  languages: [en]
  pipelines:
    - context
    - vocabulary'

check "a bare list under pipelines: is refused the same way" "$code" "1"
check "with the same one message" \
  "$(printf '%s\n' "$out" | grep -c 'transcription.pipelines: is retired')" "1"
check "and the built-in default resolves" \
  "$(stages)" "vocabulary → context_spelling  (no pipeline: written, so no transforms)"

# --- the rest of the config still loads ---------------------------------------
#
# The regression this guards: refusing a key must not cost the file. A throw
# from the decoder leaves ConfigStore.load() entirely, and at launch that is
# swallowed — every other setting would silently revert to stock.

run_config survives 'transcription:
  insert_mode: clipboard
  activation_phrases: [salut perroquet]
  languages: [en]
  pipelines:
    default: [vocabulary]'

check "a refused pipelines: does not cost the rest of the config" \
  "$(printf '%s\n' "$out" | sed -n 's/^  · wake phrase  *//p')" '"salut perroquet"'
check "including a setting read after it" \
  "$(printf '%s\n' "$out" | grep -c 'copy to clipboard')" "1"
check "and the built-in default is still what resolves" \
  "$(stages)" "vocabulary → context_spelling  (no pipeline: written, so no transforms)"

# --- both keys ----------------------------------------------------------------

run_config both 'transcription:
  languages: [en]
  pipeline:
    - vocabulary
  pipelines:
    default: [vocabulary]'

check "pipelines: beside pipeline: is still refused" "$code" "1"
check "and pipeline: is what runs" "$(stages)" "vocabulary → context_spelling"
check "and the message says so" \
  "$(printf '%s\n' "$out" | grep -c 'the `pipeline:` list is what runs')" "1"

# --- context_spelling ---------------------------------------------------------
#
# A switch, not a step, and on by default. On, it runs after the last listed
# step. A listed line does not place it.

run_config spelling_on 'transcription:
  languages: [en]
  context_spelling:
    enabled: true
  pipeline:
    - context
    - input'

check "context_spelling: enabled loads" "$code" "0"
check "and runs after the last listed step" \
  "$(stages)" "vocabulary → context → input → context_spelling"

run_config spelling_listed 'transcription:
  languages: [en]
  context_spelling:
    enabled: false
  pipeline:
    - context_spelling
    - context'

check "a listed - context_spelling does not run while the switch is off" \
  "$(stages)" "vocabulary → context"
check "and the notice says so" \
  "$(printf '%s\n' "$out" | grep -c '`- context_spelling` is not a step')" "1"

echo
echo "  $pass/$total$failed"
[ "$pass" = "$total" ]
