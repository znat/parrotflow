#!/usr/bin/env bash
# Scores the term judge against the Python reference, and checks that the
# sentence readings do not move while its adapter is loaded.
#
#   scripts/check-judge.sh [rows.jsonl] [--judge-adapter <dir>]
#
# Without --judge-adapter it scores the downloaded adapter, fetching it first.
# tests/term-judge-v2-cases.jsonl holds 40 invented v2 questions, 20 above 0.5
# and 20 below, with the P(yes) judge-v2's score.py gave the v2.1 adapter on
# the same base. tests/term-judge-cases.jsonl is the v1 set, for a v1 folder.
# tests/sentence-boundary-cases.json is read before the adapter loads and
# again after every question.
#
# Not in `make test`: it needs the sentence model and the GPU.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

ROWS="$ROOT/tests/term-judge-v2-cases.jsonl"
if [ $# -ge 1 ] && [[ "$1" != --* ]]; then ROWS="$1"; shift; fi

WORK="$(mktemp -d -t parrotflow-judge)"
trap 'rm -rf "$WORK"' EXIT

PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --judge-check "$ROWS" \
  --windows "$ROOT/tests/sentence-boundary-cases.json" "$@" < /dev/null
