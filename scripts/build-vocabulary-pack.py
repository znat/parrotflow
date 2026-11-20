#!/usr/bin/env python3
"""Builds built-in/vocabulary/developer.yaml from the dev-pack data, which is not in git.

    scripts/build-vocabulary-pack.py --artifacts DIR [--app .build/release/ParrotFlow] [--report FILE]

DIR holds vocab-dev-pack/ (terms.yaml, definitions.jsonl), parakeet-terms/results/ (fingerprints.jsonl,
clips.jsonl, decodes.jsonl) and term-skill-pilot/judge-v2/data/writers/gloss/glosses.json. With --app, the
binary's `--check-config` refusals are dropped too, under a scratch config. After a build the file is the
source: edit it by hand, and rebuild only to start again from the data.

An alias becomes its own term, defined as "<parent's definition>, same as <parent>", unless it is how the term
is said (`C sharp`) or one ordinary word (common-words lists, or lowercase in /usr/share/dict/words). Its clips
then count for the parent. An `expect:` spelling is what plain Parakeet wrote for a term in one language, heard
from at least MIN_VOICES voices once normalised the way the app matches. It is dropped when it is the term with
other spaces or capitals, when a neutral or plain-word clip of that language holds it, or when every word of it
is a common word of that language.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable

import yaml

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'built-in/vocabulary/developer.yaml'
LANGS = ('en', 'fr')
MIN_VOICES = 2


@dataclass
class Entry:
    term: str
    definition: str
    also_a_word: dict[str, str] = field(default_factory=dict)
    expect: dict[str, list[str]] = field(default_factory=dict)


@dataclass
class Candidate:
    owner: str
    lang: str
    key: str
    raw: Counter = field(default_factory=Counter)
    voices: set = field(default_factory=set)

    @property
    def clips(self) -> int:
        return sum(self.raw.values())

    @property
    def spelling(self) -> str:
        return self.raw.most_common(1)[0][0]


def normalised(text: str, plural: bool = True) -> list[str]:
    """`ExpectedSpelling.normalised`: what the app matches."""
    s = text.lower().replace('’', "'").strip(' \t\n.,;:!?"()[]{}\'-')
    for prefix in ("l'", "d'"):
        if s.startswith(prefix) and len(s) > len(prefix):
            s = s[len(prefix):]
    if s.endswith("'s"):
        s = s[:-2]
    return (singular(s) if plural else s).split()


def singular(s: str) -> str:
    """A final plural `s` dropped, as the app does: "jins" is "jin", "bus" and "class" stay."""
    return s[:-1] if len(s) >= 4 and s.endswith('s') and s[-2].isalpha() and s[-2] != 's' else s


def glued(text: str) -> str:
    return ''.join(ch for ch in text.lower() if ch.isalnum())


def aliases(terms: list[dict], ordinary: set[str]) -> list[tuple[str, str, str]]:
    """(parent, alias, why) for each alias: why is '' when it becomes its own term."""
    out = []
    for t in terms:
        spoken = (t['say'].get(t['term']) or '').lower()
        for alias in t['aliases']:
            word = alias.lower()
            if word == spoken:
                why = 'how the term is said, not written'
            elif ' ' not in word and {word, singular(word)} & ordinary:
                why = 'one ordinary word, and no gloss for it'
            else:
                why = ''
            out.append((t['term'], alias, why))
    return out


def windows(words: list[str], longest: int) -> Iterable[str]:
    for k in range(len(words)):
        for m in range(1, longest + 1):
            if k + m <= len(words):
                yield ' '.join(normalised(' '.join(words[k:k + m])))


def false_places(results: Path, longest: int) -> dict[tuple[str, str], Counter]:
    """(lang, key) -> clips per kind: neutral sentences, and counter sentences that say the plain word."""
    clips = {}
    for line in (results / 'clips.jsonl').read_text().splitlines():
        c = json.loads(line)
        if c['kind'] in ('neutral', 'counter'):
            clips[c['rid']] = c
    seen: dict[tuple[str, str], Counter] = defaultdict(Counter)
    for line in (results / 'decodes.jsonl').read_text().splitlines():
        d = json.loads(line)
        c = clips.get(d['rid'])
        if c is None:
            continue
        for key in set(windows([w[0] for w in d['arms']['base']['words']], longest)):
            seen[(c['lang'], key)][c['kind']] += 1
    return seen


def candidates(fingerprints: list[dict], owner_of: dict[tuple[str, str], str]) -> tuple[dict, Counter]:
    found: dict[tuple[str, str, str], Candidate] = {}
    skipped: Counter = Counter()
    for r in fingerprints:
        heard, form = r['heard'], r['form']
        owner = owner_of[(r['term'], form)]
        if not heard:
            skipped['empty span'] += 1
        elif len(heard) > 3 * len(form) + 6:
            skipped['span far longer than the term'] += 1
        elif glued(heard) == glued(owner):
            skipped['the term, spaced or cased differently'] += 1
        else:
            key = ' '.join(normalised(heard))
            one = found.setdefault((owner, r['lang'], key), Candidate(owner, r['lang'], key))
            one.raw[' '.join(normalised(heard, plural=False))] += 1
            one.voices.add(r['voice'])
    return found, skipped


def scalar(s: str, flow: bool = False) -> str:
    """`s` unquoted where YAML reads it back as the same string, in a block value or a flow list."""
    try:
        plain = yaml.safe_load(f'[{s}]') == [s] if flow else yaml.safe_load(f'{s}: {s}') == {s: s}
    except yaml.YAMLError:
        plain = False
    return s if plain and s == s.strip() else json.dumps(s, ensure_ascii=False)


def render(entries: list[Entry], sources: list[str]) -> str:
    head = [
        '# ParrotFlow developer vocabulary: public tech terms, each with a definition.',
        '#',
        '# The same format as vocabulary.yaml. To use it, write `packs: [developer]`',
        '# under `transcription: vocabulary:` in config.yaml. The app reads this file',
        '# and never writes to it. A term must not be listed twice here: one duplicate',
        '# key stops the whole pack loading.',
        '#',
        '#   definition    what the term is, for the term judge',
        '#   also_a_word   what the word means when it is not the term, by language.',
        '#                 Loaded and checked; nothing reads it yet',
        '#   expect        what the recogniser wrote for the term when text-to-speech',
        '#                 voices said it, by language. Each spelling opens a place for',
        '#                 the term judge and never writes by itself',
        '#',
        '# Built by scripts/build-vocabulary-pack.py, then edited by hand. Terms from:',
    ] + [f'#   {s}' for s in sources] + ['', 'terms:']
    lines = list(head)
    for e in entries:
        lines.append(f'  {scalar(e.term)}:')
        lines.append(f'    definition: {scalar(e.definition)}')
        if e.also_a_word:
            lines.append('    also_a_word:')
            lines += [f'      {lang}: {scalar(e.also_a_word[lang])}' for lang in LANGS if lang in e.also_a_word]
        if e.expect:
            lines.append('    expect:')
            lines += [f'      {lang}: [{", ".join(scalar(s, flow=True) for s in e.expect[lang])}]'
                      for lang in LANGS if lang in e.expect]
    return '\n'.join(lines) + '\n'


def refused_by(app: str, text: str, names: list[str]) -> tuple[list[tuple[str, str, str]], str]:
    """The `expect:` spellings `--check-config` refuses, as (term, spelling, why), and its vocabulary lines."""
    with tempfile.TemporaryDirectory() as cfg:
        Path(cfg, 'config.yaml').write_text('transcription:\n  languages: [en, fr]\n')
        Path(cfg, 'vocabulary.yaml').write_text(text)
        run = subprocess.run([app, '--check-config'], env=dict(os.environ, PARROTFLOW_CONFIG_DIR=cfg),
                             capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
    out = run.stdout
    if run.returncode != 0 or 'terms in vocabulary.yaml' not in out:
        raise SystemExit(f'--check-config did not read the pack (exit {run.returncode}):\n{out}{run.stderr}')
    said = '\n'.join(line for line in out.splitlines() if 'vocabulary' in line)
    marker = '`expect:` spellings refused, never matched: '
    found = []
    longest = sorted(names, key=len, reverse=True)
    for line in out.splitlines():
        if marker not in line:
            continue
        for item in re.findall(r'(.+?) \(([^()]*)\)(?:, |$)', line.split(marker, 1)[1]):
            term = next(n for n in longest if item[0].startswith(n + '/'))
            found.append((term, item[0][len(term) + 1:], item[1]))
    return found, said


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--artifacts', type=Path, required=True)
    ap.add_argument('--app', help='a ParrotFlow binary, to drop what --check-config refuses')
    ap.add_argument('--report', type=Path, help='write every choice made here as JSON')
    ap.add_argument('--out', type=Path, default=OUT)
    args = ap.parse_args()
    a = args.artifacts
    terms = yaml.safe_load((a / 'vocab-dev-pack/terms.yaml').read_text())['terms']
    defs = {json.loads(x)['term']: json.loads(x)['definition']
            for x in (a / 'vocab-dev-pack/definitions.jsonl').read_text().splitlines()}
    glosses = json.loads((a / 'term-skill-pilot/judge-v2/data/writers/gloss/glosses.json').read_text())
    results = a / 'parakeet-terms/results'
    fingerprints = [json.loads(x) for x in (results / 'fingerprints.jsonl').read_text().splitlines()]
    common = {lang: set((ROOT / f'built-in/data/common-words-{lang}.txt').read_text().split()) for lang in LANGS}
    dictionary = set(Path('/usr/share/dict/words').read_text().split())
    ordinary = common['en'] | common['fr'] | dictionary

    table = aliases(terms, ordinary)
    entries: dict[str, Entry] = {}
    owner_of: dict[tuple[str, str], str] = {}
    undefined = [t['term'] for t in terms if not defs.get(t['term'])]
    if undefined:
        print(f'every term needs a definition: {undefined}', file=sys.stderr)
        return 1
    for t in terms:
        owner_of[(t['term'], t['term'])] = t['term']
        entries[t['term']] = Entry(t['term'], defs[t['term']])
        for parent, alias, why in table:
            if parent == t['term']:
                owner_of[(parent, alias)] = parent if why else alias
                if not why:
                    entries[alias] = Entry(alias, f'{defs[parent]}, same as {parent}')
    word_too = {(t['term'], lang) for t in terms if t['word_too'] for lang in t['word_langs']}
    for g in glosses:
        if (g['term'], g['lang']) in word_too:
            entries[g['term']].also_a_word[g['lang']] = re.sub(r' \(French\)$', '', g['gloss'])
    unglossed = sorted(f'{t}/{lang}' for t, lang in word_too if lang not in entries[t].also_a_word)

    found, skipped = candidates(fingerprints, owner_of)
    places = false_places(results, max((len(c.key.split()) for c in found.values()), default=1))
    kept, dropped = [], []
    for one in sorted(found.values(), key=lambda c: (c.owner, c.lang, c.key)):
        seen = places.get((one.lang, one.key), Counter())
        if len(one.voices) < MIN_VOICES:
            continue
        if seen:
            why = 'heard in ' + ', '.join(f'{n} {kind} clip(s)' for kind, n in sorted(seen.items()))
        elif all(word in common[one.lang] for word in one.key.split()):
            why = f'common {one.lang} words only'
        else:
            kept.append(one)
            continue
        dropped.append((one, why))
    for one in kept:
        entries[one.owner].expect.setdefault(one.lang, []).append(one.spelling)

    sources = sorted({t['source'] for t in terms})
    names = list(entries)
    refused: list[tuple[str, str, str]] = []
    checked = ''
    if args.app:
        refused, _ = refused_by(args.app, render(list(entries.values()), sources), names)
        for term, spelling, _ in refused:
            for lang in list(entries[term].expect):
                entries[term].expect[lang] = [s for s in entries[term].expect[lang] if s != spelling]
                if not entries[term].expect[lang]:
                    del entries[term].expect[lang]
        again, checked = refused_by(args.app, render(list(entries.values()), sources), names)
        if again:
            print(f'still refused after one pass: {again}', file=sys.stderr)
            return 1

    text = render(list(entries.values()), sources)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(text)

    spellings = sum(len(v) for e in entries.values() for v in e.expect.values())
    by_lang = Counter(lang for e in entries.values() for lang, v in e.expect.items() for _ in v)
    print(f'{len(entries)} terms ({len(terms)} listed, '
          f'{sum(1 for *_, why in table if not why)} from aliases), '
          f'{sum(1 for e in entries.values() if e.also_a_word)} also a word, '
          f'{spellings} expected spellings {dict(by_lang)}')
    print(f'word_too without a gloss: {unglossed or "none"}')
    print(f'expect candidates heard from {MIN_VOICES}+ voices: {len(kept) + len(dropped)}, '
          f'kept {len(kept)}, dropped {len(dropped)} for false places, refused by the app {len(refused)}')
    if checked:
        print(checked)
    if args.report:
        args.report.write_text(json.dumps({
            'aliases': [{'parent': p, 'alias': al, 'own_term': not why, 'why': why} for p, al, why in table],
            'unglossed': unglossed, 'skipped_clips': dict(skipped),
            'kept': [{'term': c.owner, 'lang': c.lang, 'spelling': c.spelling, 'clips': c.clips,
                      'voices': len(c.voices)} for c in kept],
            'dropped': [{'term': c.owner, 'lang': c.lang, 'spelling': c.spelling, 'clips': c.clips,
                         'voices': len(c.voices), 'why': why} for c, why in dropped],
            'refused': [{'term': t, 'spelling': s, 'why': w} for t, s, w in refused],
        }, ensure_ascii=False, indent=1))
    return 0


if __name__ == '__main__':
    sys.exit(main())
