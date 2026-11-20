#!/usr/bin/env bash
# Checks that `--learn` writes into vocabulary.yaml, not config.yaml.
#
#   scripts/check-learn.sh
#
# The correction panel and the "hey parrot, <name> spells ..." voice command
# call the same code this does. A name is a pronunciation, not a pattern, so
# it belongs beside the pronunciations the acoustic pass finds on its own —
# `config.yaml`'s `transcription.replacements` stays for patterns and
# deletions, which `--learn` never touches.
#
# `vocabulary.yaml` has been written by hand five different ways over time —
# a bare term, a legacy `floor:` number, a shorthand list, and a block with or
# without `pronunciations:` already in it — and every one of those has to
# still be valid YAML with the new rendering spliced in, not just the shape a
# fresh install starts with.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/ParrotFlow"
[ -x "$BIN" ] || { echo "build first: swift build -c release"; exit 1; }

WORK="$(mktemp -d -t parrotflow-learn)"
trap 'rm -rf "$WORK"' EXIT
printf 'transcription:\n  languages: [en]\n' > "$WORK/config.yaml"

pass=0; total=0; failed=""

wants() {
  total=$((total + 1))
  if printf '%s' "$2" | grep -qF -- "$3"; then
    pass=$((pass + 1))
    printf '  ✓ %s\n' "$1"
  else
    failed="$failed
      $1"
    printf '  ✗ %s\n      want  %s\n      got   %s\n' "$1" "$3" "$2"
  fi
}

rejects() {
  total=$((total + 1))
  if printf '%s' "$2" | grep -qF -- "$3"; then
    failed="$failed
      $1"
    printf '  ✗ %s\n      unwanted  %s\n      got       %s\n' "$1" "$3" "$2"
  else
    pass=$((pass + 1))
    printf '  ✓ %s\n' "$1"
  fi
}

same() {
  total=$((total + 1))
  if [ "$2" = "$3" ]; then
    pass=$((pass + 1))
    printf '  ✓ %s\n' "$1"
  else
    failed="$failed
      $1"
    printf '  ✗ %s\n      want  %s\n      got   %s\n' "$1" "$3" "$2"
  fi
}

learn() {
  PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --learn "$1" "$2" ${3+"$3"} >/dev/null 2>&1
}
vocab() { cat "$WORK/vocabulary.yaml"; }
config() { cat "$WORK/config.yaml"; }

# --- a fresh install: `terms: {}` becomes a block ---------------------------
printf 'terms: {}\n' > "$WORK/vocabulary.yaml"
learn "super base" Supabase
wants "a new term is added"          "$(vocab)" "Supabase:"
wants "with its rendering"           "$(vocab)" "heard: super base"
wants "and its provenance"           "$(vocab)" "from: correction"
rejects "config.yaml is untouched"   "$(config)" "replacements"

# --- a second rendering of the same term appends, does not duplicate -------
learn superbees Supabase
wants "a second rendering is added"  "$(vocab)" "heard: superbees"
n="$(grep -c 'heard: super base' "$WORK/vocabulary.yaml")"
total=$((total + 1))
if [ "$n" = "1" ]; then
  pass=$((pass + 1)); printf '  ✓ the first rendering is still there once\n'
else
  failed="$failed
      the first rendering is still there once"
  printf '  ✗ the first rendering is still there once\n      got %s\n' "$n"
fi

# --- learning the same rendering again is a no-op ---------------------------
before="$(vocab)"
learn superbees Supabase
total=$((total + 1))
if [ "$(vocab)" = "$before" ]; then
  pass=$((pass + 1)); printf '  ✓ a repeated rendering changes nothing\n'
else
  failed="$failed
      a repeated rendering changes nothing"
  printf '  ✗ a repeated rendering changes nothing\n'
fi

# --- an existing shorthand list gets appended to, not replaced --------------
printf 'terms:\n  Redcrawl: [Redcroll, red crawl]\n' > "$WORK/vocabulary.yaml"
learn "Red Croll" Redcrawl
wants "the old renderings survive"   "$(vocab)" "Redcroll, red crawl, Red Croll"

# --- a rendering that is a substring of an existing one is not a duplicate --
# Greptile found this one: "Press" is not "Pressy", and a bare `contains`
# over the joined list text said it was, so the write was silently skipped.
printf 'terms:\n  Praisy: [Prissy, Pressy]\n' > "$WORK/vocabulary.yaml"
learn Press Praisy
wants "the shorter rendering is still added" "$(vocab)" "Prissy, Pressy, Press"
before="$(vocab)"
learn Pressy Praisy
total=$((total + 1))
if [ "$(vocab)" = "$before" ]; then
  pass=$((pass + 1)); printf '  ✓ the exact rendering it is a substring of still no-ops\n'
else
  failed="$failed
      the exact rendering it is a substring of still no-ops"
  printf '  ✗ the exact rendering it is a substring of still no-ops\n'
fi

# --- a commented-out term at column 0 does not hide the terms below it ------
# The writer stopped at `#  Old:` and added a second `Claude:` key above it.
# Two keys make the whole file unreadable, so the app ran with no vocabulary.
printf 'terms:\n  Linear:\n#  Old:\n  "Claude": {definition: "Anthropic AI assistant"}\n' > "$WORK/vocabulary.yaml"
learn cloud Claude
claude_entry() { vocab | awk '/^  "?Claude"?:/ {f=1; print; next} /^[^ ]|^  [^ ]/ {f=0} f'; }
wants "the term below the comment gets the rendering" "$(claude_entry)" "heard: cloud"
total=$((total + 1))
if [ "$(vocab | grep -c 'Claude')" = 1 ]; then
  pass=$((pass + 1)); printf '  ✓ no second Claude key\n'
else
  failed="$failed
      no second Claude key"
  printf '  ✗ no second Claude key\n%s\n' "$(vocab)"
fi
learn "lynn ear" Wrangler
wants "a new term goes below the comment" \
  "$(vocab | awk '/^#  Old:/ {c=NR} /^  "?Wrangler"?:/ {w=NR} END {print (c && w > c) ? "below" : "above"}')" "below"

# A column-0 comment inside a term's body does not end the body.
printf 'terms:\n# disabled term\n  Claude:\n# pronunciation notes\n    pronunciations:\n      - heard: cloud\n' > "$WORK/vocabulary.yaml"
learn clowd Claude
wants "the rendering joins the existing list" "$(vocab)" "heard: clowd"
total=$((total + 1))
if [ "$(vocab | grep -c 'pronunciations:')" = 1 ]; then
  pass=$((pass + 1)); printf '  ✓ no second pronunciations key\n'
else
  failed="$failed
      no second pronunciations key"
  printf '  ✗ no second pronunciations key\n%s\n' "$(vocab)"
fi

# An indented "#" line inside a block scalar is text, not a comment.
printf 'terms:\n  Claude:\n    definition: |\n      # heading\n' > "$WORK/vocabulary.yaml"
learn "rang ler" Wrangler
wants "a block scalar keeps its # line" "$(vocab | sed -n 4p)" "      # heading"
wants "and the new term goes after it" "$(vocab | sed -n 5p)" "  Wrangler:"
got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
wants "and the file reads back as two terms" "$got" "2 terms in vocabulary.yaml"

# --- a single-line flow mapping keeps its `heard:` list -------------------
# Greptile found this one too: the writer did not recognise `{...}` on the
# term's own line, fell through to the legacy-floor branch, and shoved the
# whole mapping under a `floor:` key — which the decoder cannot read back as
# pronunciations, so the old renderings were reachable only by their raw
# text, not as terms the sound search or the exact pass would ever find.
printf 'terms:\n  Claude: {floor: off, heard: [cloud]}\n' > "$WORK/vocabulary.yaml"
learn cloude Claude
wants "floor: off survives the rewrite"   "$(vocab)" "floor: off"
wants "the old heard: list survives"      "$(vocab)" "heard: [cloud]"
wants "the new rendering is added beside it" "$(vocab)" "heard: cloude"
got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
wants "and both renderings are read back" "$got" "1 terms in vocabulary.yaml, 0 matched by sound, 2 by rule"
before="$(vocab)"
learn cloud Claude
total=$((total + 1))
if [ "$(vocab)" = "$before" ]; then
  pass=$((pass + 1)); printf '  ✓ a duplicate inside the old heard: list still no-ops\n'
else
  failed="$failed
      a duplicate inside the old heard: list still no-ops"
  printf '  ✗ a duplicate inside the old heard: list still no-ops\n'
fi

# --- a block-style (not flow-mapping) `heard:` list is also recognised -----
printf 'terms:\n  Praisy:\n    heard: [Prissy, Pressy]\n' > "$WORK/vocabulary.yaml"
before="$(vocab)"
learn Pressy Praisy
total=$((total + 1))
if [ "$(vocab)" = "$before" ]; then
  pass=$((pass + 1)); printf '  ✓ a duplicate inside a block heard: list no-ops\n'
else
  failed="$failed
      a duplicate inside a block heard: list no-ops"
  printf '  ✗ a duplicate inside a block heard: list no-ops\n'
fi
learn Prezi Praisy
wants "a new rendering still gets a pronunciations block" "$(vocab)" "heard: Prezi"
wants "beside the old heard: list, not instead of it"     "$(vocab)" "heard: [Prissy, Pressy]"

# --- a bare term (nothing known yet) grows a pronunciations block ----------
printf 'terms:\n  Tasmeen:\n' > "$WORK/vocabulary.yaml"
learn Tasmid Tasmeen
wants "a bare term gets pronunciations" "$(vocab)" "pronunciations:"
wants "with the new rendering"          "$(vocab)" "heard: Tasmid"

# --- a legacy floor number moves under its own key, not overwritten --------
printf 'terms:\n  Mirza: 0.85\n' > "$WORK/vocabulary.yaml"
learn Mirsa Mirza
wants "the floor number is kept"        "$(vocab)" "floor: 0.85"
wants "with a pronunciations block added" "$(vocab)" "heard: Mirsa"

# --- a block with `floor:` but no `pronunciations:` yet ---------------------
printf 'terms:\n  Vercel:\n    floor: off\n' > "$WORK/vocabulary.yaml"
learn Versailles Vercel
wants "floor: off is kept"              "$(vocab)" "floor: off"
wants "pronunciations are added beside it" "$(vocab)" "heard: Versailles"

# --- a term found case-insensitively, and one with punctuation -------------
printf 'terms:\n  gpt-4o: [gpt four o]\n' > "$WORK/vocabulary.yaml"
learn "gpt 4 oh" "GPT-4o"
n="$(grep -c '^  gpt-4o' "$WORK/vocabulary.yaml")"
total=$((total + 1))
if [ "$n" = "1" ]; then
  pass=$((pass + 1)); printf '  ✓ a case-insensitive match reuses the existing term\n'
else
  failed="$failed
      a case-insensitive match reuses the existing term"
  printf '  ✗ a case-insensitive match reuses the existing term\n      got %s\n' "$n"
fi

# --- the word kind, which only the correction panel fills in ----------------
printf 'terms:\n  Tasmeen:\n' > "$WORK/vocabulary.yaml"
learn Tasmin Tasmeen person
wants "a bare term takes a kind"           "$(vocab)" "kind: person"
wants "and keeps its pronunciations"       "$(vocab)" "heard: Tasmin"

learn Tasmeene Tasmeen organization
wants "a second correction replaces it"    "$(vocab)" "kind: organization"
rejects "and does not leave the old one"   "$(vocab)" "kind: person"
n="$(grep -c 'kind:' "$WORK/vocabulary.yaml")"
total=$((total + 1))
if [ "$n" = "1" ]; then
  pass=$((pass + 1)); printf '  ✓ one kind line, not two\n'
else
  failed="$failed
      one kind line, not two"
  printf '  ✗ one kind line, not two\n      got %s\n' "$n"
fi

learn Tasmeena Tasmeen
rejects "no kind given leaves it alone"    "$(vocab)" "kind: person"
wants "the existing kind survives"         "$(vocab)" "kind: organization"

# A shorthand list is left as it is. Expanding it would duplicate what
# insertVocabulary does, and `kind` is a label nothing reads yet.
printf 'terms:\n  Praisy: [Prissy]\n' > "$WORK/vocabulary.yaml"
learn Pressy Praisy person
wants "a shorthand list still takes the rendering" "$(vocab)" "Pressy"
rejects "and is not rewritten for a kind"          "$(vocab)" "kind:"

# --- a term whose own name carries a colon ----------------------------------
# Greptile found this one. A term with a colon in it is written as a quoted
# key, so the first colon on the line is inside the quotes. The writer split
# there, looked for a term called `"ACME`, and found none: the kind was
# dropped on the way in, and the next rendering appended the term again
# instead of joining the one already there.
printf 'terms: {}\n' > "$WORK/vocabulary.yaml"
learn "acme cloud" "ACME: Cloud" organization
wants "a term with a colon is quoted"      "$(vocab)" '"ACME: Cloud":'
wants "and it takes its kind"              "$(vocab)" "kind: organization"
learn "acmi cloud" "ACME: Cloud"
wants "a second rendering is added"        "$(vocab)" "heard: acmi cloud"
n="$(grep -c 'ACME: Cloud' "$WORK/vocabulary.yaml")"
total=$((total + 1))
if [ "$n" = "1" ]; then
  pass=$((pass + 1)); printf '  ✓ the term is written once, not twice\n'
else
  failed="$failed
      the term is written once, not twice"
  printf '  ✗ the term is written once, not twice\n      got %s\n' "$n"
fi
got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
wants "and the file reads back as one term" "$got" "1 terms in vocabulary.yaml"

# --- a plain key that carries a quote character -----------------------------
# The fix above went too far on its first try, and Greptile found that too. A
# scanner that treated every quote as a delimiter lost the colon of `O'Brien:`
# — a plain key whose apostrophe is an ordinary letter. Only a key that opens
# with a quote is a quoted one.
printf 'terms:\n  %s:\n    kind: person\n    pronunciations:\n      - heard: tass meen\n' \
  "Tas'meen" > "$WORK/vocabulary.yaml"
learn "tass mean" "Tas'meen" organization
wants "an apostrophe key still takes the rendering" "$(vocab)" "heard: tass mean"
wants "and its kind is replaced"                    "$(vocab)" "kind: organization"
rejects "not written beside the old one"            "$(vocab)" "kind: person"
n="$(grep -c "Tas'meen" "$WORK/vocabulary.yaml")"
total=$((total + 1))
if [ "$n" = "1" ]; then
  pass=$((pass + 1)); printf '  ✓ the apostrophe term is not duplicated\n'
else
  failed="$failed
      the apostrophe term is not duplicated"
  printf '  ✗ the apostrophe term is not duplicated\n      got %s\n' "$n"
fi

printf 'terms:\n  %s: [tas meen]\n' 'Tas"meen' > "$WORK/vocabulary.yaml"
learn tasmeen 'Tas"meen'
wants "a double quote in a plain key is a letter too" "$(vocab)" "tas meen, tasmeen"

# --- a term with expect: keeps it -------------------------------------------
# `expect:` is never written by the app. Learning writes `heard:` beside it, in
# each shape the key can be written.
for shape in flow block map; do
  case "$shape" in
    flow)  printf 'terms:\n  Gin: {expect: [jin, djin]}\n' ;;
    block) printf 'terms:\n  Gin:\n    expect:\n      - jin\n      - djin\n' ;;
    map)   printf 'terms:\n  Gin:\n    expect:\n      en: [jin]\n      fr: [djin]\n' ;;
  esac > "$WORK/vocabulary.yaml"
  learn "gin tonic" Gin
  wants "$shape expect: takes a heard: rendering" "$(vocab)" "heard: gin tonic"
  got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
  wants "and keeps both expected spellings"     "$got" "1 terms in vocabulary.yaml, 1 matched by sound, 1 by rule, 2 expected spelling(s)"
done

# --- the developer pack takes learnt spellings -------------------------------
# The pack is copied in as vocabulary.yaml. Learning adds `heard:` to a plain
# key, a quoted key, a term with `also_a_word:` and the last term, and never a
# second key: one duplicate stops the whole file loading.
cp "$ROOT/built-in/vocabulary/developer.yaml" "$WORK/vocabulary.yaml"
pack_counts() {
  PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1 \
    | sed -n 's/^.*vocabulary: \([0-9]* terms in vocabulary.yaml\),.* by rule\(.*\)$/\1\2/p'
}
before="$(pack_counts)"
last="$(grep -E '^  [A-Za-z0-9]' "$WORK/vocabulary.yaml" | tail -1 | sed 's/^  //; s/:$//')"
learn versailles Vercel
learn "see sharp" "C#"
learn "pie thon" Python
learn "the last one" "$last"
for heard in versailles "see sharp" "pie thon" "the last one"; do
  wants "the pack takes \"$heard\"" "$(vocab)" "heard: $heard"
done
same_pack="$(pack_counts)"
total=$((total + 1))
if [ -n "$before" ] && [ "$same_pack" = "$before" ]; then
  pass=$((pass + 1)); printf '  ✓ the pack keeps its terms, definitions, words and spellings\n'
else
  failed="$failed
      the pack keeps its terms, definitions, words and spellings"
  printf '  ✗ the pack keeps its terms, definitions, words and spellings\n      before %s\n      after  %s\n' \
    "$before" "$same_pack"
fi

# --- with `packs: [developer]`, learning writes only to vocabulary.yaml ------
# The pack file is read and never written. A term typed in another case is
# written under the pack's spelling, as the copied-in pack above does.
pack_file="$ROOT/built-in/vocabulary/developer.yaml"
pack_sum="$(shasum "$pack_file")"
printf 'transcription:\n  languages: [en]\n  vocabulary:\n    packs: [developer]\n' > "$WORK/config.yaml"
printf 'terms: {}\n' > "$WORK/vocabulary.yaml"
learn versailles vercel
learn "see sharp" "C#"
got="$(vocab)"
wants "a pack term is learnt in vocabulary.yaml" "$got" "heard: versailles"
wants "under the pack's spelling"                "$got" "Vercel:"
rejects "and not a second spelling"              "$got" "vercel:"
rejects "no pack entry is copied in"             "$got" "definition:"
same "only the learnt terms are written" "$(grep -cE '^  [^ ]' "$WORK/vocabulary.yaml")" "2"
same "the pack file is unchanged" "$(shasum "$pack_file")" "$pack_sum"
got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
wants "and both merge with the pack"   "$got" "pack developer: 546 terms, 2 of them also in vocabulary.yaml"
wants "keeping every definition"       "$got" "546 terms in vocabulary.yaml and 1 pack, 546 matched by sound, 2 by rule, 546 with a definition"
printf 'transcription:\n  languages: [en]\n' > "$WORK/config.yaml"

# --- the result always parses -----------------------------------------------
got="$(PARROTFLOW_CONFIG_DIR="$WORK" "$BIN" --check-config 2>&1)"
rejects "the last file written still parses" "$got" "could not be read"

printf '\n  %d/%d\n' "$pass" "$total"
if [ -n "$failed" ]; then
  printf '  failed:%s\n' "$failed"
  exit 1
fi
