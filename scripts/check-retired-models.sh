#!/usr/bin/env bash
# The launch prune, on a fake support folder in /tmp.
#
#   scripts/check-retired-models.sh
#
# `--prune-retired <folder>` runs what a launch runs, on the folder it is given.
# It must remove exactly the retired caches and their locks, leave every other
# model alone, and leave a cache whose lock another process holds.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN=""
for candidate in "$ROOT/.build/release/ParrotFlow" "$ROOT/.build/debug/ParrotFlow"; do
  [ -x "$candidate" ] || continue
  if [ -z "$BIN" ] || [ "$candidate" -nt "$BIN" ]; then BIN="$candidate"; fi
done
[ -n "$BIN" ] || { echo "build first: swift build"; exit 1; }

WORK="$(mktemp -d -t parrotflow-retired)"
trap 'rm -rf "$WORK"' EXIT
export PARROTFLOW_CONFIG_DIR="$WORK/config"
M="$WORK/support/models"
failed=0
check() {
  if [ "$2" = "$3" ]; then printf '  ✓ %s\n' "$1"
  else printf '  ✗ %s: got %s, expected %s\n' "$1" "$2" "$3"; failed=1; fi
}
present() { [ -e "$M/$1" ] && echo present || echo gone; }

fill() {
  rm -rf "$WORK/support"
  for d in qwen3-embedding-0.6b-4bit qwen3-0.6b-base-4bit modernbert-base-64 \
           qwen3-1.7b-base-4bit term-judge tinyclick-mlx; do
    mkdir -p "$M/$d"
    head -c 2000000 /dev/zero > "$M/$d/model.safetensors"
  done
  for l in qwen3-embedding qwen3-0.6b-base modernbert-base-64 qwen3-1.7b-base term-judge; do
    : > "$M/$l.lock"
  done
}

fill
out="$("$BIN" --prune-retired "$WORK/support" 2>/dev/null)"
for d in qwen3-embedding-0.6b-4bit qwen3-embedding.lock qwen3-0.6b-base-4bit qwen3-0.6b-base.lock \
         modernbert-base-64 modernbert-base-64.lock; do
  check "$d is removed" "$(present "$d")" gone
done
for d in qwen3-1.7b-base-4bit qwen3-1.7b-base.lock term-judge term-judge.lock tinyclick-mlx; do
  check "$d is kept" "$(present "$d")" present
done
check "the log names the size" "$(printf '%s\n' "$out" | grep -c 'qwen3-embedding-0.6b-4bit, 2 MB')" 1

out="$("$BIN" --prune-retired "$WORK/support" 2>/dev/null)"
check "a second run removes nothing" "$(printf '%s\n' "$out" | grep -c removed)" 0

fill
python3 -c '
import fcntl, sys, time
f = open(sys.argv[1], "w"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(20)
' "$M/qwen3-embedding.lock" "$WORK/held" &
holder=$!
for _ in $(seq 1 50); do [ -e "$WORK/held" ] && break; sleep 0.1; done
out="$("$BIN" --prune-retired "$WORK/support" 2>/dev/null)"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check "a held lock keeps its cache" "$(present qwen3-embedding-0.6b-4bit)" present
check "and says so" "$(printf '%s\n' "$out" | grep -c 'Qwen3-Embedding 0.6B cache is in use')" 1
check "the others still go" "$(present qwen3-0.6b-base-4bit)" gone

[ "$failed" = 0 ] && echo "every retired cache check passed" || exit 1
