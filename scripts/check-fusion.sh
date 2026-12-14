#!/usr/bin/env bash
# Where Cohere's transcript takes words back from Parakeet's.
#
#   scripts/check-fusion.sh [cases.json]
#
# The cases are in tests/fusion-cases.json: both decodes as word arrays, the
# speech segments, and the text that must come out. No audio and no model.
#
# The config is a scratch one, so nothing is written into the recordings folder.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

CASES="${1:-$ROOT/tests/fusion-cases.json}"
[[ "$CASES" = /* ]] || CASES="$PWD/$CASES"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/parrotflow-fusion.XXXXXX")" || exit 1
trap 'rm -rf "$SCRATCH"' EXIT

mkdir -p "$SCRATCH/config" "$SCRATCH/clips" || exit 1
cat > "$SCRATCH/config/config.yaml" <<YAML || exit 1
# Written by scripts/check-fusion.sh. Nothing reads it but this run.
audio:
  output_dir: $SCRATCH/clips
transcription:
  enabled: false
YAML

cd "$ROOT" || exit 1
PARROTFLOW_CONFIG_DIR="$SCRATCH/config" "$BIN" --fuse-test \
  --cases "$CASES"
