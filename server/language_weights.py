#!/usr/bin/env python3
"""Train the French/English guess that stands in for Apple's NLLanguageRecognizer.

    language_weights.py FOLDER > Modules/NaturalLanguage/Weights.swift

FOLDER holds Tatoeba's `eng.bz2` and `fra.bz2` (CC-BY 2.0) and the `train.tsv` of
FLEURS (CC-BY 4.0) as `en_us-train.tsv` and `fr_fr-train.tsv`. Same answer as
Apple's on 818 of 822 texts from the transforms' test cases, and on 6,682 of
6,683 other sentences of four words or more.
"""
import bz2
import collections
import math
import random
import re
import sys
from pathlib import Path


def grams(text):
    out = []
    for word in re.findall(r"[^\W\d_]+", text.lower()):
        padded = f"_{word}_"
        if len(word) <= 8:
            out.append(padded)
        out += [padded[i:i + n] for n in (2, 3, 4) for i in range(len(padded) - n + 1) if n != len(padded)]
    return out


def main():
    folder = Path(sys.argv[1])
    random.seed(0)
    seen = {}
    for name, fleurs in (("eng", "en_us"), ("fra", "fr_fr")):
        with bz2.open(folder / f"{name}.bz2", "rt", encoding="utf-8") as file:
            texts = [line.split("\t")[2] for line in file.read().splitlines()]
        random.shuffle(texts)
        texts = texts[:80000] + 3 * [
            line.split("\t")[2] for line in (folder / f"{fleurs}-train.tsv").read_text(encoding="utf-8").splitlines()]
        seen[name] = collections.Counter(gram for text in texts for gram in grams(text))
    every = sorted(set(seen["eng"]) | set(seen["fra"]))
    whole = {name: sum(counts.values()) + 0.5 * len(every) for name, counts in seen.items()}
    scores = {}
    for gram in every:
        english, french = seen["eng"][gram], seen["fra"][gram]
        score = math.log((english + 0.5) / whole["eng"]) - math.log((french + 0.5) / whole["fra"])
        if english + french >= 40 and abs(score) >= 0.4:
            scores[gram] = (score, english + french)
    kept = sorted(scores, key=lambda g: -abs(scores[g][0]) * scores[g][1] ** 0.5)[:6000]
    print("// Made by language_weights.py. Above zero is English, below is French.\nlet languageWeights = \"\"\"")
    print("\n".join(f"{gram} {round(scores[gram][0] * 10)}" for gram in sorted(kept)))
    print('"""')


if __name__ == "__main__":
    main()
