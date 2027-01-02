#!/usr/bin/env bash
# `tagger:` on a transform: what disfluency.py does with a tagger's cuts, and
# that a tagger that is not there leaves the script's own rules running.
# Needs no model. The sentences are invented.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
SCRIPT="$ROOT/built-in/transforms/disfluency/disfluency.py"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }
WORK="$(mktemp -d -t parrotflow-tagger)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home/Library/Logs" "$WORK/config"
export HOME="$WORK/home" CFFIXED_USER_HOME="$WORK/home" PARROTFLOW_CONFIG_DIR="$WORK/config"
failed=0
check() {  # check <name> <got> <want>
  if [ "$2" = "$3" ]; then echo "  ✓ $1"; else echo "  ✗ $1"; echo "      got  $2"; echo "      want $3"; failed=1; fi
}

python3 - "$SCRIPT" <<'PY' || failed=1
import json, os, re, subprocess, sys
CASES = [  # words in [brackets] are the tagger's cuts
    ("nothing to cut", "Send it to Paul.", "Send it to Paul."),
    ("a rule would cut this, the tagger did not", "Send the the note.", "Send the the note."),
    ("one word", "Send [the] the note.", "Send the note."),
    ("a phrase at the start keeps the capital", "[We could] we should ask Paul.", "We should ask Paul."),
    ("a cue with its commas", "Meet on Tuesday[, sorry,] Wednesday.", "Meet on Tuesday Wednesday."),
    ("two places", "I [I] think [it] that works.", "I think that works."),
    ("an accent and an emoji before the cut", "Café 👍🏽 is [is] open.", "Café 👍🏽 is open."),
    ("a full stop the words before it need", "Send it, [you know.] Call Paul.", "Send it. Call Paul."),
    ("a full stop at the end", "Send it to Paul [to Paul.]", "Send it to Paul."),
    ("a full stop inside a restart", "I think [we.] we can go.", "I think we can go."),
    ("no full stop twice", "Send it. [I mean.] Call Paul.", "Send it. Call Paul."),
    ("no full stop after a colon", "Send it: [you know.] Call Paul.", "Send it: Call Paul."),
    ("a cut of everything is not made", "[Never mind.]", "Never mind."),
]
bad = 0
for name, marked, want in CASES:
    text, spans, at = "", [], None
    for c in marked:
        if c == "[": at = len(text)
        elif c == "]": spans.append((at, len(text)))
        else: text += c
    removals = [{"at": a + m.start(), "len": len(m.group())} for a, b in spans for m in re.finditer(r"\S+", text[a:b])]
    envelope = {"text": text, "ctx": {"language": "en"}, "tokens": [], "aligned": False, "removals": removals}
    done = subprocess.run([sys.executable, sys.argv[1]], input=json.dumps(envelope), capture_output=True, text=True,
                          env=dict(os.environ, PARROTFLOW_PROTOCOL="json"))
    got = json.loads(done.stdout)["text"] if done.returncode == 0 else done.stderr
    print(f"  {'✓' if got == want else '✗'} {name}" + ("" if got == want else f"\n      got  {got}\n      want {want}"))
    bad += got != want
sys.exit(bad > 0)
PY

config() {  # config <tagger line> -> run.yaml
  cat > "$WORK/config/run.yaml" <<YAML
languages: [en, fr]
transforms:
  - name: disfluency
    description: delete repeats
    command: $SCRIPT
    $1
pipeline:
  - transform: disfluency
YAML
}
config "tagger: $WORK/nowhere"
check "no tagger in the folder: the script's rules run" \
  "$("$BIN" --pipeline "$WORK/config/run.yaml" "Send the the note." --quiet 2>/dev/null)" "Send the note."
check "and the log says so" "$(grep -c 'runs without its tagger' "$WORK/config/logs/"*.log)" "1"

# A folder named by the language answers for that language only.
mkdir -p "$WORK/two/fr"
echo '{"threshold": 2, "languages": ["fr"], "words": 60}' > "$WORK/two/fr/tagger.json"
config "tagger: $WORK/two"
rm -f "$WORK/config/logs/"*.log
check "a tagger that does not load: the script's rules run" \
  "$("$BIN" --pipeline "$WORK/config/run.yaml" "Envoie le le mot à Paul demain matin." --quiet 2>/dev/null)" "Envoie le mot à Paul demain matin."
check "and the log names the French folder" "$(grep -c 'two/fr does not load' "$WORK/config/logs/"*.log)" "1"
config "tagger: relative/folder"
check "a path that is not full is refused" \
  "$("$BIN" --pipeline "$WORK/config/run.yaml" "Send the the note." --quiet 2>/dev/null | tail -1)" "Send the the note."

# The app's own taggers, not fetched by a check.
needs() { CFFIXED_USER_HOME="$WORK/home" "$BIN" --check-config 2>/dev/null | grep 'returns json (script)' | grep -o 'tagger .*' || echo none; }
settings() {  # settings <languages> <tagger line>
  config "$2"
  { echo "transcription: { languages: [$1] }"; grep -v '^languages' "$WORK/config/run.yaml"; } > "$WORK/config/config.yaml"
}
settings "en, fr" ""
check "the script declares built-in, one per language" "$(needs)" "tagger built-in (script) — not downloaded yet: en fr"
settings "en, de" "tagger: built-in"
check "only for the languages in the config" "$(needs)" "tagger built-in (config) — not downloaded yet: en"
settings "en" "tagger: false"
check "tagger: false turns it off" "$(needs)" "none"

# The launch prune, on a support folder of its own.
T="$WORK/support/models/parrotflow-disfluency"
left() { for l in en fr; do [ -d "$T/$l" ] && printf '%s ' "$l"; done; true; }
prune() { "$BIN" --prune-retired "$WORK/support" --languages "$1" 2>/dev/null | tail -1; }
mkdir -p "$T/en" "$T/fr"
check "both languages: nothing is removed" "$(prune en,fr) / $(left)" "disfluency models removed: none / en fr "
check "a language taken out loses its model" "$(prune en) / $(left)" "disfluency models removed: fr / en "
mkdir -p "$T/fr"
prune --sentence-model-loaded >/dev/null || true
check "an option is not a language" "$(left)" "en fr "
python3 -c '
import fcntl, sys, time
f = open(sys.argv[1], "w"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(20)
' "$T/fr.lock" "$WORK/held" &
holder=$!
for _ in $(seq 1 50); do [ -e "$WORK/held" ] && break; sleep 0.1; done
check "a model being fetched is left" "$(prune en) / $(left)" "disfluency models removed: none / en fr "
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null || true
exit $failed
