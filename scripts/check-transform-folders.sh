#!/usr/bin/env bash
# Checks that a transform's folder is where its files are found and where its
# command runs.
#
#   scripts/check-transform-folders.sh
#
# A transform named X owns `transforms/X/` beside the config that declared it,
# and a bare name is looked for there and nowhere else. Four things follow, and
# each of them was a decision:
#
#   one place per spelling      `command: shout.py` is in the folder or it is
#                              nowhere — there is no second directory that
#                              could disagree about which file runs
#   either spelling            `transforms/X/shout.py` names the same file,
#                              because people write both. It is accepted only
#                              when it lands inside the folder
#   a path may reach            `built-in/shout/shout.py`, a directory in the
#   sideways under transforms/  path, may name a file elsewhere under
#                              `transforms/` — the built-in transforms share one
#                              copy this way instead of one per transform
#   the folder is the          so a script opens a sibling data file by a bare
#   working directory          relative path, and the whole transform is one
#                              directory you can copy to another machine —
#                              even a shared script, which finds its own
#                              sibling from `__file__` instead
#
# Everything is built in a temporary directory and run through `--pipeline`,
# which carries its own `transforms:` and resolves relative paths against the
# fixture's own directory — so this scores the same on any machine and touches
# no config.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

WORK="$(mktemp -d -t parrotflow-folders)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

pass=0; total=0; failed=""

check() {  # check <name> <got> <want>
  total=$((total + 1))
  if [ "$2" = "$3" ]; then
    pass=$((pass + 1))
    printf '  ✓ %s\n' "$1"
  else
    failed="$failed
      $1"
    printf '  ✗ %s\n      got   %s\n      want  %s\n' "$1" "$2" "$3"
  fi
}

# --- the folder ------------------------------------------------------------
#
# `shout.py` uppercases, and it reads the suffix it appends out of a sibling
# file by a bare relative path. That second half is the working directory being
# tested: without it the open fails, the script exits non-zero, and the
# transcript comes back unchanged — which is exactly what a wrong answer here
# looks like.
mkdir -p "$WORK/transforms/shout"
cat > "$WORK/transforms/shout/shout.py" <<'PY'
#!/usr/bin/env python3
import pathlib, sys
suffix = pathlib.Path("suffix.txt").read_text().strip()
print(sys.stdin.read().strip().upper() + suffix)
PY
chmod +x "$WORK/transforms/shout/shout.py"
printf '!\n' > "$WORK/transforms/shout/suffix.txt"

fixture() {  # fixture <file> <transform yaml> <name>
  cat > "$WORK/$1" <<YAML
transforms:
$2
pipeline:
  - transform: $3
YAML
}

fixture folder.yaml '  - name: shout
    description: everything in capitals
    command: shout.py' shout

fixture spelled-out.yaml '  - name: shout
    description: everything in capitals
    command: transforms/shout/shout.py' shout

fixture path.yaml '  - name: sed_transform
    description: a one-liner off PATH
    command: sed -e s/quick/slow/g' sed_transform

# 1 — the folder is searched, and is the working directory.
check "command: shout.py resolves in the folder" \
  "$("$BIN" --pipeline "$WORK/folder.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "KEEP IT DOWN!"

# 2 — and the spelled-out path names the same file. Both are things people
# write; neither may be the only one that works.
check "command: transforms/shout/shout.py resolves to the same file" \
  "$("$BIN" --pipeline "$WORK/spelled-out.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "KEEP IT DOWN!"

# 3 — a bare name that is not a file anywhere is left for the shell to find.
check "command: sed still works" \
  "$("$BIN" --pipeline "$WORK/path.yaml" "the quick brown fox" --quiet 2>/dev/null | tail -1)" \
  "the slow brown fox"

# 4 — a path that reaches outside the folder resolves to nothing. This is the
# fallback that used to exist, and its absence is the point: one place to look.
mkdir -p "$WORK/outside/transforms/stray"
cat > "$WORK/outside/config.yaml" <<'YAML'
transforms:
  - name: stray
    description: a script left beside config.yaml
    command: stray.py
YAML
printf '#!/usr/bin/env python3\nprint("nope")\n' > "$WORK/outside/stray.py"
chmod +x "$WORK/outside/stray.py"
stray="$(PARROTFLOW_CONFIG_DIR="$WORK/outside" "$BIN" --check-config 2>/dev/null)"

check "a command outside its folder is reported, not silently left to the shell" \
  "$(printf '%s\n' "$stray" | grep -c 'stray.py is not in transforms/stray/')" \
  "1"

check "and that is a fault, so --check-config exits 1" \
  "$(PARROTFLOW_CONFIG_DIR="$WORK/outside" "$BIN" --check-config > /dev/null 2>&1; echo $?)" \
  "1"

# --- a path with a slash may reach a shared script under transforms/ --------
#
# `command: built-in/shared/shared.py` is not this transform's own folder —
# `transforms/shared_user/` — so it is resolved against `transforms/` itself,
# which is how the built-in transforms are read from one copy rather than a copy
# per transform. The working directory does not move: it is still
# `transforms/shared_user/`, which is why the script reads its own sibling
# file from `__file__` instead of by bare name.
mkdir -p "$WORK/transforms/built-in/shared"
cat > "$WORK/transforms/built-in/shared/shared.py" <<'PY'
#!/usr/bin/env python3
import pathlib, sys
here = pathlib.Path(__file__).resolve().parent
suffix = (here / "suffix.txt").read_text().strip()
print(sys.stdin.read().strip().upper() + suffix)
PY
chmod +x "$WORK/transforms/built-in/shared/shared.py"
printf '?\n' > "$WORK/transforms/built-in/shared/suffix.txt"

fixture shared.yaml '  - name: shared_user
    description: shares a script under transforms/built-in
    command: built-in/shared/shared.py' shared_user

check "a slash path reaches a script shared under transforms/" \
  "$("$BIN" --pipeline "$WORK/shared.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "KEEP IT DOWN?"

# A bare name still means the transform's own folder and nothing else — the
# whole point of the rule is that `loose.py` can never mean two things.
# `transforms/loose.py`, sitting loose in `transforms/` rather than in any
# transform's own folder, is nowhere this ever looks, so the shell is left to
# find it and cannot: the pipeline fails open and hands the transcript back
# untouched.
printf '#!/usr/bin/env python3\nprint("nope")\n' > "$WORK/transforms/loose.py"
chmod +x "$WORK/transforms/loose.py"

fixture loose.yaml '  - name: loose_user
    description: a bare name cannot reach sideways
    command: loose.py' loose_user

check "a bare name loose in transforms/ does not resolve — fails open" \
  "$("$BIN" --pipeline "$WORK/loose.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "keep it down"

# --- a transform named after something the runner already publishes ---------
#
# Asked where the name is declared, not where a pipeline step spells it.
# `transform(named:)` resolves case-insensitively, so a step written `Lists`
# reaches a transform declared `lists` and files under `lists.*` regardless of
# how the step was spelled.
RESERVED="$WORK/reserved"
mkdir -p "$RESERVED"
cat > "$RESERVED/config.yaml" <<'YAML'
lists:
  determiners: ["the", "a", "an"]
transforms:
  - name: lists
    description: collides with the named word lists
    replace:
      hush: [shout]
transcription:
  pipeline:
    - transform: Lists
YAML
reserved="$(PARROTFLOW_CONFIG_DIR="$RESERVED" "$BIN" --check-config 2>/dev/null)"

check "a transform declared with a reserved name is dropped, and said so" \
  "$(printf '%s\n' "$reserved" | grep -c 'transforms: "lists" would file its variables')" \
  "1"

check "and that is a fault, whatever spelling the pipeline step used" \
  "$(PARROTFLOW_CONFIG_DIR="$RESERVED" "$BIN" --check-config > /dev/null 2>&1; echo $?)" \
  "1"

# Dropped, so the step naming it names nothing — which is the second half of
# the same message. Reported and kept, it would have run.
check "so the pipeline step that named it reaches nothing" \
  "$(printf '%s\n' "$reserved" | grep -c 'no transform named "Lists"')" \
  "1"

# And the same the other way round. `transform(named:)` resolves
# case-insensitively and `Pipeline.namespace` files a stage under the spelling
# the *step* wrote, so a transform declared `Lists` reached by a step spelled
# `lists` lands in `lists.*` all the same. Either casing is a way into the same
# namespace, so neither may be declared.
CASED="$WORK/cased"
mkdir -p "$CASED"
cat > "$CASED/config.yaml" <<'YAML'
lists:
  determiners: ["the", "a", "an"]
transforms:
  - name: Lists
    description: the same collision, spelled differently
    replace:
      hush: [shout]
transcription:
  pipeline:
    - transform: lists
YAML
cased="$(PARROTFLOW_CONFIG_DIR="$CASED" "$BIN" --check-config 2>/dev/null)"

check "a reserved name is taken whatever its casing" \
  "$(printf '%s\n' "$cased" | grep -c 'transforms: "Lists" would file its variables where lists')" \
  "1"

check "and the step spelled the other way reaches nothing" \
  "$(printf '%s\n' "$cased" | grep -c 'no transform named "lists"')" \
  "1"

# --- prompt: { path: }, through a whole config ------------------------------
#
# A prompt body cannot be scored without a model, so what is checked here is
# everything up to the call: that the file is read, that --check-config prints
# the resolved path, and that a sibling naming a file which is not there is
# reported as itself and takes nothing else with it.
BODIES="$WORK/bodies"
mkdir -p "$BODIES/transforms/shouty"
printf 'Return the text in capital letters. Return only the text.\n' \
  > "$BODIES/transforms/shouty/shouty.md"
cat > "$BODIES/config.yaml" <<'YAML'
transforms:
  - name: shouty
    description: everything in capitals
    prompt: { path: shouty.md }
  - name: broken
    description: points at a file that is not there
    prompt: { path: nowhere.md }
YAML
bodies="$(PARROTFLOW_CONFIG_DIR="$BODIES" "$BIN" --check-config 2>/dev/null)"

check "prompt: { path: } resolves, and its path is printed" \
  "$(printf '%s\n' "$bodies" | grep -c 'shouty *prompt.*transforms/shouty/shouty.md')" \
  "1"

check "a prompt file that is not there is reported as itself" \
  "$(printf '%s\n' "$bodies" | grep -c '✗ transforms: "broken" prompt: no file at nowhere.md')" \
  "1"

check "and takes only its own transform with it" \
  "$(printf '%s\n' "$bodies" | grep -E '^  · transforms ' | grep -c '1 defined')" \
  "1"

# --- what a first launch writes --------------------------------------------
#
# Against a config directory of its own, so this says nothing about — and does
# nothing to — the one on this machine.
FRESH="$WORK/fresh"
mkdir -p "$FRESH"
PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config >/dev/null 2>&1

# What is expected is read from `built-in/transforms/` itself rather than
# spelled out here, so a folder gaining a file — or the tree gaining a
# folder — does not make this check stale.
expected_built_in="$(cd "$ROOT/built-in/transforms" && find . -type f | sed 's|^\./|transforms/built-in/|')"
expected_voice="$(cd "$ROOT/built-in/voice" && find . -type f | sed 's|^\./|voice/built-in/|')"
# Plus the one script written once into the person's own folder.
expected="$(printf 'config.yaml\nvocabulary.yaml\ntransforms/slack_mentions/slack_mentions.py\n%s\n%s\n' \
  "$expected_built_in" "$expected_voice" | sort | tr '\n' ' ')"

# A run under PARROTFLOW_CONFIG_DIR writes its log to logs/ there.
check "a first launch copies the whole built-in/ tree" \
  "$(cd "$FRESH" && find . -type f -not -path './logs/*' | sed 's|^\./||' | sort | tr '\n' ' ')" \
  "$expected"

check "the seeded script is executable" \
  "$([ -x "$FRESH/transforms/built-in/disfluency/disfluency.py" ] && echo yes || echo no)" \
  "yes"

check "the seeded config resolves its command through transforms/built-in/" \
  "$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --check-config 2>/dev/null \
     | grep -c 'transforms/built-in/disfluency/disfluency.py')" \
  "1"

check "a seeded config is clean" \
  "$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --check-config > /dev/null 2>&1; echo $?)" \
  "0"

check "seeding twice writes no new file the second time" \
  "$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config 2>/dev/null | grep -c '✓')" \
  "0"

# --- transforms/built-in/ is refreshed, not preserved ------------------------
#
# It is the app's folder, not yours: an edit there does not survive the next
# `--seed-config`, the same as it would not survive the next launch. That is
# what buys one copy of a script instead of a copy per transform that a
# person has to notice has gone stale.
echo "# edited" >> "$FRESH/transforms/built-in/join/join.py"
refreshed_out="$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config 2>/dev/null)"

check "an edit under transforms/built-in/ does not survive a refresh" \
  "$(grep -c '# edited' "$FRESH/transforms/built-in/join/join.py")" \
  "0"

check "and the refresh is reported" \
  "$(printf '%s\n' "$refreshed_out" | grep -c 'transforms/built-in/join/join.py — refreshed')" \
  "1"

# --- a file the shipped tree drops is pruned, not left stale -----------------
#
# An example a past version installed and this one no longer ships must not
# keep resolving through a `built-in/...` path forever. `retired` is not a
# folder `built-in/transforms/` has, so the next refresh has nothing to copy
# there and removes what is left over from before.
mkdir -p "$FRESH/transforms/built-in/retired"
printf '#!/usr/bin/env python3\nprint("gone")\n' > "$FRESH/transforms/built-in/retired/retired.py"
pruned_out="$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config 2>/dev/null)"

check "a file the app no longer ships is removed from transforms/built-in/" \
  "$([ -e "$FRESH/transforms/built-in/retired/retired.py" ] && echo present || echo gone)" \
  "gone"

check "and the removal is reported" \
  "$(printf '%s\n' "$pruned_out" | grep -c 'transforms/built-in/retired/retired.py — removed, no longer shipped')" \
  "1"

# It stops resolving too. Written into `$FRESH` itself, not `$WORK` — a
# `--pipeline` fixture resolves `command:` against its own directory, and
# `transforms/built-in/` was just pruned under `$FRESH`.
cat > "$FRESH/retired.yaml" <<YAML
transforms:
  - name: retired_user
    description: points at a file the app no longer ships
    command: built-in/retired/retired.py
pipeline:
  - transform: retired_user
YAML

check "and a command pointed at it no longer resolves — fails open" \
  "$("$BIN" --pipeline "$FRESH/retired.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "keep it down"

# --- a removal that fails says so, rather than claiming success --------------
#
# The prune exists so a dropped example stops resolving. A removal that fails
# and reports "removed" says the opposite of what happened, and the stale path
# goes on working while the log says it cannot. Read back from disk rather than
# assumed, so the report cannot drift from the outcome.
#
# Skipped for root, which unlinks through a read-only directory anyway.
if [ "$(id -u)" != "0" ]; then
  mkdir -p "$FRESH/transforms/built-in/stuck"
  printf '#!/usr/bin/env python3\nprint("stuck")\n' > "$FRESH/transforms/built-in/stuck/stuck.py"
  chmod 500 "$FRESH/transforms/built-in/stuck"
  stuck_out="$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config 2>/dev/null)"
  chmod 700 "$FRESH/transforms/built-in/stuck"

  check "a stale file that cannot be removed is reported as left behind" \
    "$(printf '%s\n' "$stuck_out" | grep -c 'stuck/stuck.py — no longer shipped, and could not be removed')" \
    "1"

  check "and it is not also reported as removed" \
    "$(printf '%s\n' "$stuck_out" | grep -c 'stuck/stuck.py — removed')" \
    "0"

  check "and the file really is still there, so the report was true" \
    "$([ -e "$FRESH/transforms/built-in/stuck/stuck.py" ] && echo present || echo gone)" \
    "present"

  rm -rf "$FRESH/transforms/built-in/stuck"
fi

# --- an older install's own folder is never touched --------------------------
#
# `transforms/punctuation/` is what a version before this one seeded, and a
# config that still says `command: punctuation.py` finds it through the
# bare-name rule. Nothing here writes it, reads it, or reports on it.
mkdir -p "$FRESH/transforms/punctuation"
printf '#!/usr/bin/env python3\nprint("mine")\n' > "$FRESH/transforms/punctuation/punctuation.py"
chmod +x "$FRESH/transforms/punctuation/punctuation.py"
own_out="$(PARROTFLOW_CONFIG_DIR="$FRESH" "$BIN" --seed-config 2>/dev/null)"

check "an old install's own transforms/<name>/ is not mentioned" \
  "$(printf '%s\n' "$own_out" | grep -c 'transforms/punctuation/punctuation.py')" \
  "0"

check "and it is left exactly as it was" \
  "$(cat "$FRESH/transforms/punctuation/punctuation.py")" \
  "#!/usr/bin/env python3
print(\"mine\")"

# --- an install from before the rename ---------------------------------------
#
# `transforms/built-in/` was `transforms/examples/`, and configs said
# `command: examples/...`. An update moves the folder and keeps the old
# spelling working.
OLD="$WORK/old"
mkdir -p "$OLD"
PARROTFLOW_CONFIG_DIR="$OLD" "$BIN" --seed-config > /dev/null 2>&1
mv "$OLD/transforms/built-in" "$OLD/transforms/examples"
sed -i '' 's|built-in/|examples/|g' "$OLD/config.yaml"
PARROTFLOW_CONFIG_DIR="$OLD" "$BIN" --seed-config > /dev/null 2>&1

check "an update moves transforms/examples/ to transforms/built-in/" \
  "$([ -e "$OLD/transforms/examples" ] && echo old || echo gone) $([ -x "$OLD/transforms/built-in/disfluency/disfluency.py" ] && echo new || echo missing)" \
  "gone new"

check "an update rewrites examples/ paths in config.yaml" \
  "$(grep -cE '(command|tests|path): examples/' "$OLD/config.yaml") $(grep -c 'command: built-in/disfluency/disfluency.py' "$OLD/config.yaml")" \
  "0 1"

check "and the rewritten config is clean" \
  "$(PARROTFLOW_CONFIG_DIR="$OLD" "$BIN" --check-config > /dev/null 2>&1; echo $?)" \
  "0"

# A path that is not a shipped file is not ours to rename.
printf '# see examples/nothing-here.py\n' >> "$OLD/config.yaml"
PARROTFLOW_CONFIG_DIR="$OLD" "$BIN" --seed-config > /dev/null 2>&1

check "a path that names no shipped file is left alone" \
  "$(grep -c 'examples/nothing-here.py' "$OLD/config.yaml")" \
  "1"

# A fixture the app does not rewrite still resolves the old spelling.
fixture legacy.yaml '  - name: legacy_user
    description: the spelling from before the rename
    command: examples/shared/shared.py' legacy_user

check "a path that still says examples/ resolves through transforms/built-in/" \
  "$("$BIN" --pipeline "$WORK/legacy.yaml" "keep it down" --quiet 2>/dev/null | tail -1)" \
  "KEEP IT DOWN?"

mkdir -p "$OLD/transforms/examples/stale"
printf 'old\n' > "$OLD/transforms/examples/stale/stale.txt"
PARROTFLOW_CONFIG_DIR="$OLD" "$BIN" --seed-config > /dev/null 2>&1

check "if both folders exist, the old one is removed" \
  "$([ -e "$OLD/transforms/examples" ] && echo old || echo gone)" \
  "gone"

echo
echo "  $pass/$total$failed"
[ "$pass" = "$total" ]
