#!/usr/bin/env python3
"""Builds built-in/data/ordinary-<lang>.txt, the words `term_judge_ordinary_leave` treats as ordinary.

    pip install wordfreq==3.1.1
    scripts/build-ordinary-words.py [--languages en,fr] [--zipf 3.0]

A word is kept when wordfreq gives it a Zipf frequency of 3.0 or more in that language (about once per
million words) and it has a letter and no digit. wordfreq stores digits as 0, so a word with a digit could
never match what was heard. Lowercase, one word per line, sorted. The lists hold the elided clitics
(`qu`, `l`, `d`) and the words wordfreq keeps whole (`aujourd'hui`, `don't`).

The data is wordfreq's, under CC BY-SA 4.0: see built-in/data/README.md.
"""
from __future__ import annotations

import argparse
import re
from pathlib import Path

import wordfreq

ROOT = Path(__file__).resolve().parent.parent
CLITICS = {'fr': ['c', 'd', 'j', 'l', 'm', 'n', 'qu', 's', 't']}


def words(language: str, zipf: float) -> list[str]:
    kept = {
        word for word in wordfreq.iter_wordlist(language)
        if any(c.isalpha() for c in word) and not re.search(r'\d', word)
        and wordfreq.zipf_frequency(word, language) >= zipf
    }
    missing = [c for c in CLITICS.get(language, []) if c not in kept]
    if missing:
        raise SystemExit(f'{language}: clitics below zipf {zipf}: {missing}')
    return sorted(kept)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--languages', default='en,fr')
    parser.add_argument('--zipf', type=float, default=3.0)
    args = parser.parse_args()
    for language in args.languages.split(','):
        out = ROOT / f'built-in/data/ordinary-{language}.txt'
        kept = words(language, args.zipf)
        out.write_text('\n'.join(kept) + '\n', encoding='utf-8')
        print(f'{out.relative_to(ROOT)}: {len(kept)} words, {out.stat().st_size} bytes')


if __name__ == '__main__':
    main()
