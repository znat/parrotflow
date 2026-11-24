#!/usr/bin/env bash
# Checks the judge memory rule on invented places, in time order. No model:
# each row carries its own part-of-speech tags.
#
#   scripts/check-judge-memory.sh [rows.jsonl]
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
ROWS="${1:-$ROOT/tests/judge-memory-cases.jsonl}"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }
# The binary loads a config before it reads any flag: never the user's own.
WORK="$(mktemp -d -t parrotflow-judge-memory)"
trap 'rm -rf "$WORK"' EXIT
export PARROTFLOW_CONFIG_DIR="$WORK/config"

while read -r heard term want; do
  got="$("$BIN" --word-gate "$heard" "$term" 2>/dev/null | sed -n 's/^gate  *//p' | cut -d' ' -f1)"
  [ "$got" = "$want" ] || { echo "✗ --word-gate $heard $term says $got, the cases need $want"; exit 1; }
done <<'PAIRS'
Versal Vercel auto-apply
prism Prisma open
Zorvecks Zorvex auto-apply
PAIRS

out="$("$BIN" --judge-memory-replay "$ROWS" 2>/dev/null)"; code=$?
printf '%s\n' "$out"
[ "$code" = 0 ] || { echo "✗ a place did not get the verdict or the key its row wants"; exit 1; }
n="$(grep -c . "$ROWS")"
keys="$(grep -c '"want_key"' "$ROWS")"
printf '%s\n' "$out" | grep -qx "$((n + keys))/$((n + keys)) as expected" \
  || { echo "✗ not every row was checked"; exit 1; }

# The jump arm: v4 (leave, 3 yes in its history) jumps to a write, and p8
# (write, 3 no next to "bent") jumps to a leave, which is wrong. Only on the
# invented rows: a file passed in has its own counts.
[ $# -eq 0 ] || exit 0
jumped="$("$BIN" --judge-memory-replay "$ROWS" --jump 3,4 2>/dev/null)"
printf '%s\n' "$jumped" | grep -q '^jump 3: leave -> write 1 (0 wrong), write -> leave 1 (1 wrong); history 1 (0 wrong), key 1 (1 wrong)$' \
  || { echo "✗ --jump 3 did not move v4 to a write and p8 to a leave"; exit 1; }
printf '%s\n' "$jumped" | grep -q '^jump 4: leave -> write 0 (0 wrong), write -> leave 0 (0 wrong)' \
  || { echo "✗ --jump 4 jumped on three answers"; exit 1; }
[ "$(printf '%s\n' "$out" | grep '^memory  [0-9]')" = "$(printf '%s\n' "$jumped" | grep '^memory  [0-9]')" ] \
  || { echo "✗ --jump changed the memory arm"; exit 1; }
echo "jump arm as expected"
