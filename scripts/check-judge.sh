#!/usr/bin/env bash
# Scores the term judge against the Python reference, and checks that the
# sentence readings do not move while its adapter is loaded.
#
#   scripts/check-judge.sh <adapter-dir> [rows.jsonl]
#
# tests/term-judge-cases.jsonl holds 40 invented questions, 20 above 0.5 and
# 20 below, with the P(yes) the pilot's eval.py gave on the same base and
# adapter. tests/sentence-boundary-cases.json is read before the adapter
# loads and again after every question.
#
# Not in `make test`: it needs the sentence model cached and the adapter.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }
[ $# -ge 1 ] || { echo "usage: scripts/check-judge.sh <adapter-dir> [rows.jsonl]"; exit 2; }

WORK="$(mktemp -d -t parrotflow-judge)"
trap 'rm -rf "$WORK"' EXIT

PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --judge-check "$1" \
  "${2:-$ROOT/tests/term-judge-cases.jsonl}" \
  --windows "$ROOT/tests/sentence-boundary-cases.json" < /dev/null
