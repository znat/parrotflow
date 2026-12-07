#!/usr/bin/env bash
# Checks `term_judge_ordinary_leave` on invented places. No model: each row
# carries the judge's P(yes).
#
#   scripts/check-ordinary-leave.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
ROWS="$ROOT/tests/ordinary-leave-cases.jsonl"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }
# The binary loads a config before it reads any flag: never the user's own.
WORK="$(mktemp -d -t parrotflow-ordinary-leave)"
trap 'rm -rf "$WORK"' EXIT

run() {
  local dir="$WORK/$1"
  mkdir -p "$dir"
  printf '%s\n' "$2" > "$dir/config.yaml"
  cp "$ROOT/tests/ordinary-leave-uses.yaml" "$dir/vocabulary-uses.yaml"
  out="$(PARROTFLOW_CONFIG_DIR="$dir" "$BIN" --ordinary-leave "$ROWS" 2>/dev/null)"
  code=$?
}

run on 'transcription:
  languages: [en, fr]
  vocabulary:
    term_judge_ordinary_leave: true'
printf '%s\n' "$out"
n="$(grep -c . "$ROWS")"
if [ "$code" != 0 ] || ! printf '%s\n' "$out" | grep -qx "$n/$n as expected"; then
  echo "✗ a place did not get the verdict or the reason its row wants"; exit 1
fi

run unwritten 'transcription:
  languages: [en, fr]'
printf '%s\n' "$out" | grep -qx "$n/$n as expected" || { echo "✗ unwritten, the flag is not on"; exit 1; }
echo "unwritten: $n/$n as expected"

run off 'transcription:
  languages: [en, fr]
  vocabulary:
    term_judge_ordinary_leave: false'
printf '%s\n' "$out" | grep -qx 'moved 0' || { echo "✗ written false, the flag moved a place"; exit 1; }
echo "written false: moved 0"

run step_off 'transcription:
  languages: [en, fr]
  vocabulary:
    term_judge_ordinary_leave: true
  pipeline:
    - {stage: vocabulary, term_judge_ordinary_leave: false}'
printf '%s\n' "$out" | grep -qx 'moved 0' || { echo "✗ a step written false still moved a place"; exit 1; }
echo "step written false: moved 0"
