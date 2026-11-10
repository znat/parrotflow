#!/usr/bin/env bash
# Checks the term judge's prompt against rows the training scripts scored, and
# its verdicts against a fake scorer. No model.
#
#   scripts/check-term-judge.sh [rows.jsonl]
#
# The default rows are a slice of term-skill-pilot/work/eval-v3-17b-s0-inv.jsonl.
# Pass that file to check all 1,646. The prompts are built in two processes and
# compared, because a hash seeded per process passes inside one.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
ROWS="${1:-$ROOT/tests/term-judge-prompts.jsonl}"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

first="$("$BIN" --term-judge "$ROWS" --prompts 2>/dev/null)" || { echo "✗ the prompts did not build"; exit 1; }
second="$("$BIN" --term-judge "$ROWS" --prompts 2>/dev/null)"
[ "$first" = "$second" ] || { echo "✗ two runs built different prompts"; exit 1; }
echo "✓ two runs built the same $(printf '%s\n' "$first" | wc -l | tr -d ' ') prompts"

exec "$BIN" --term-judge "$ROWS" 2>/dev/null
