#!/usr/bin/env bash
# Checks that `--judge-model <dir>` refuses an adapter for another base, and
# one whose bytes are not the published ones. No model, no network.
#
#   scripts/check-judge-adapter.sh
#
# Where the adapter is already downloaded, a copy of it must pass, and the
# same copy with one byte changed must fail. The download itself is never
# touched.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

WORK="$(mktemp -d -t parrotflow-judge-adapter)"
trap 'rm -rf "$WORK"' EXIT
export PARROTFLOW_CONFIG_DIR="$WORK/config"
BASE='"base_model": "bluevisor/Qwen3-1.7B-Base-4bit-mlx"'
REVISION='"base_revision": "d12621072e81eb70d6ba1f01583141785c74fa6a"'
failed=0

# expect <name> <exit> <text the output must hold> <dir>
expect() {
  local out code
  out="$("$BIN" --judge-model "$4" < /dev/null 2>&1)"
  code=$?
  if [ "$code" = "$2" ] && [[ "$out" == *"$3"* ]]; then
    echo "✓ $1"
  else
    echo "✗ $1: exit $code, wanted $2 and \"$3\""
    echo "  $out"
    failed=1
  fi
}

adapter() {
  mkdir -p "$WORK/$1"
  printf '%s\n' "$2" > "$WORK/$1/adapter_config.json"
  printf 'not weights' > "$WORK/$1/adapters.safetensors"
}

adapter other-revision "{$BASE, \"base_revision\": \"0000000\"}"
expect "another revision of the base is refused" 1 \
  "trained on bluevisor/Qwen3-1.7B-Base-4bit-mlx@0000000, but the sentence model is" \
  "$WORK/other-revision"

adapter other-model "{\"base_model\": \"Qwen/Qwen3-0.6B-Base\", $REVISION}"
expect "another base model is refused" 1 "trained on Qwen/Qwen3-0.6B-Base@" "$WORK/other-model"

adapter no-base '{"fine_tune_type": "lora"}'
expect "an adapter that names no base is refused" 1 \
  "trained on no base_model@no base_revision" "$WORK/no-base"

adapter right-base "{$BASE, $REVISION}"
expect "the right base with other bytes is refused" 1 \
  "adapter_config.json does not match its sha256" "$WORK/right-base"

CACHE="$HOME/Library/Application Support/ParrotFlow/models/term-judge"
# The adapters at ef04c03 and 36b95c4, which the app replaces on its next load.
OLD_REVISIONS="31f7d2e1c2c1854910f67f4b951266ec2b5b308465d9b3efc860a75b2331cfbc
df97c1e0bb663440950c4321974ab1bcb657f296d16f2e84b084535f7190df85"
if [ -f "$CACHE/adapters.safetensors" ] \
  && grep -qx "$(shasum -a 256 "$CACHE/adapters.safetensors" | cut -d' ' -f1)" <<<"$OLD_REVISIONS"; then
  echo "- the download at $CACHE is an older revision, the copy cases are skipped"
elif [ -f "$CACHE/adapters.safetensors" ]; then
  cp -R "$CACHE" "$WORK/copy"
  expect "a copy of the download passes" 0 "base and sha256 match" "$WORK/copy"
  printf 'X' | dd of="$WORK/copy/adapters.safetensors" bs=1 seek=4096 conv=notrunc 2>/dev/null
  expect "the copy with one byte changed is refused" 1 \
    "adapters.safetensors does not match its sha256" "$WORK/copy"
else
  echo "- no download at $CACHE, the copy cases are skipped"
fi

exit "$failed"
