#!/usr/bin/env bash
# Checks the term judge's prompt against rows the training scripts scored, and
# its verdicts against a fake scorer. No model.
#
#   scripts/check-term-judge.sh [rows.jsonl] [v2-rows.jsonl]
#
# The default rows are a slice of term-skill-pilot/work/eval-v3-17b-s0-inv.jsonl.
# Pass that file to check all 1,646. The prompts are built in two processes and
# compared, because a hash seeded per process passes inside one.
#
# The v2 rows are a slice of the frozen judge-v2 test files, each joined with
# the sentence, offsets and lines it was built from.
#
# The clause-cut rows are invented sentences whose prompts judge-v2's
# context.py built with its S2 cut. Every one must rebuild byte for byte.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
ROWS="${1:-$ROOT/tests/term-judge-prompts.jsonl}"
V2ROWS="${2:-$ROOT/tests/term-judge-v2-prompts.jsonl}"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }
# The binary loads a config before it reads any flag, and that refreshes the
# config's built-in transforms: never let it reach the user's own config.
WORK="$(mktemp -d -t parrotflow-term-judge)"
trap 'rm -rf "$WORK"' EXIT
export PARROTFLOW_CONFIG_DIR="$WORK/config"

first="$("$BIN" --term-judge "$ROWS" --prompts 2>/dev/null)" || { echo "✗ the prompts did not build"; exit 1; }
second="$("$BIN" --term-judge "$ROWS" --prompts 2>/dev/null)"
[ "$first" = "$second" ] || { echo "✗ two runs built different prompts"; exit 1; }
echo "✓ two runs built the same $(printf '%s\n' "$first" | wc -l | tr -d ' ') prompts"

"$BIN" --term-judge "$ROWS" 2>/dev/null || exit 1
"$BIN" --term-judge "$V2ROWS" 2>/dev/null || exit 1

CUTROWS="$ROOT/tests/term-judge-clause-cut.jsonl"
out="$("$BIN" --term-judge "$CUTROWS" 2>/dev/null)"; code=$?
printf '%s\n' "$out"
[ "$code" = 0 ] || exit 1
n="$(grep -c . "$CUTROWS")"
printf '%s\n' "$out" | grep -qx "$n/$n also rebuilt from a place as the vocabulary step reads it" \
  || { echo "✗ a clause-cut row is not rebuilt byte for byte"; exit 1; }
