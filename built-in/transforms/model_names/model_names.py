#!/usr/bin/env python3
# parrotflow: {returns: json, runner: python}
"""AI model names with their version and size, written the way the lab does.

    Quinn 3.52 billion          -> Qwen 3.5 2B
    Gemma two nine B            -> Gemma 2 9B
    GPT OS 120B                 -> gpt-oss 120b
    Gemini deux virgule cinq    -> Gemini 2.5

Only the numbers right after a name in FAMILIES are read, so "3.5 days" stays.
When they split more than one way, the family's known form wins. With none
known, a reading is written only when the words say where the version ends, and
only after the name as spelled here. A heard spelling ("Quinn") becomes the name
only in front of a known form, so "Quinn" the person stays Quinn.

Runs above `dates_en`: `numbers_en` turns "three point three eight billion" into
"3.38 billion", and the split is gone.

    - name: model_names
      description: AI model names with their version and size
      command: built-in/model_names/model_names.py
      tests: { path: built-in/model_names/cases.yaml }
"""
from __future__ import annotations

import json
import os
import re
import sys
from dataclasses import dataclass, field
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from envelope import Envelope, Reply


@dataclass(frozen=True)
class Form:
    version: str
    size: str
    suffix: str = ""


@dataclass(frozen=True)
class Family:
    name: str
    forms: tuple[Form, ...]
    heard: tuple[str, ...] = ()
    unit: str = "B"
    versions: frozenset[str] = field(init=False)
    sizes: frozenset[str] = field(init=False)

    def __post_init__(self) -> None:
        object.__setattr__(self, "versions", frozenset(f.version for f in self.forms if f.version))
        object.__setattr__(self, "sizes", frozenset(f.size for f in self.forms if f.size))

    def knows(self, version: str, size: str) -> bool:
        return (not version or version in self.versions) and (not size or size in self.sizes)

    def suffixed(self, version: str, word: str) -> bool:
        return any(f.version == version and f.suffix == word for f in self.forms)


SIZE_FORM = re.compile(r"(?:\d+x)?\d+(?:\.\d+)?[bB]")


def forms(*written: str) -> tuple[Form, ...]:
    out = []
    for text in written:
        version = size = ""
        suffix = []
        for part in text.split():
            if SIZE_FORM.fullmatch(part):
                size = part[:-1]
            elif not version and not size and re.fullmatch(r"\d+(?:\.\d+)?", part):
                version = part
            else:
                suffix.append(part.lower())
        out.append(Form(version, size, " ".join(suffix)))
    return tuple(out)


FAMILIES = [
    Family("gpt-oss", forms("120b", "20b"), ("gpt oss", "gpt os", "g p t oss", "gpt o s s"), unit="b"),
    Family("Claude", forms("3.7", "4"), ("cloud", "claud")),
    Family("Claude Opus", forms("5.5", "4.1", "5"), ("claudopus", "cloud opus", "claud opus")),
    Family("Claude Sonnet", forms("4.5", "5"), ("cloud sonnet", "claud sonnet")),
    Family("Opus", forms("4.1", "5.5")),
    Family("Gemini", forms("2.5 Pro", "2.5 Flash", "3 Pro", "2.0 Flash")),
    Family("Gemma", forms("3 1B", "3 4B", "3 27B", "3 12B", "2 9B")),
    Family("Llama", forms("3.1 8B", "3.3 70B", "3.2 1B", "3.1 405B", "4 Scout", "4 Maverick"), ("lama",)),
    Family("Mixtral", forms("8x7B", "8x22B"), ("mix tral", "mixrel")),
    Family("Ministral", forms("8B", "3B")),
    Family("Mistral Small", forms("3.1", "3.2"), ("mistrol small",)),
    Family("Mistral Medium", forms("3"), ("mistrol medium",)),
    Family("Qwen", forms("3.5 2B", "3 8B", "3 0.6B", "2.5 7B", "3 32B", "2.5 72B", "3 235B", "3 4B", "3 1.7B"),
           ("kwen", "chwen", "q wen", "quen", "quinn", "quan", "queen")),
    Family("Grok", forms("4", "3")),
    Family("LFM2", forms("1.2B"), ("lfm two", "l f m two")),
    Family("Granite", forms("3.3 8B")),
]

UNITS = {
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
    "seven": 7, "eight": 8, "nine": 9,
    "zéro": 0, "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
    "sept": 7, "huit": 8, "neuf": 9,
}
TEENS = {
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
    "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    "dix": 10, "onze": 11, "douze": 12, "treize": 13, "quatorze": 14, "quinze": 15, "seize": 16,
}
TENS = {
    "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60,
    "seventy": 70, "eighty": 80, "ninety": 90,
    "vingt": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60,
    "quatre-vingt": 80, "quatre-vingts": 80,
}
HUNDRED = {"hundred", "cent", "cents"}
AND = {"and", "et"}
POINT = {"point", "virgule", "dot"}
TIMES = {"x", "times", "by", "fois"}
BILLION = {"b", "billion", "billions", "milliard", "milliards"}

VERSION = re.compile(r"[1-9]\d?(?:\.\d{1,2})?")
SIZE = re.compile(r"(?:[1-9]\d?x)?(?:[1-9]\d{0,3}|0\.\d)(?:\.\d{1,2})?")
DIGITS = re.compile(r"(\d+(?:[.,]\d+)?)(?:(x)(\d+))?([bB])?(?![^\W_])")
WORD = re.compile(r"[^\W\d_]+(?:[-‑][^\W\d_]+)*")
DECIMAL_TAIL = re.compile(r"\.(\d+)(?:([bB])(?![^\W_]))?")
GAP = re.compile(r"\s*")
# "Qwen3-Coder", "Qwen/Qwen3-8B", "Llama-3.1-8B": an identifier, written as it is.
IDENTIFIER = re.compile(r"[-_/]|\.\w")
# A plural after a number with no size counts things: "ask Claude four questions",
# "give Quinn 2.5 days".
NOT_PLURAL = {"is", "was", "has", "does", "its", "this", "us", "as", "plus", "versus"}


def fold(text: str) -> str:
    return re.sub(r"[\s\-.]", "", text.lower())


def spelling(text: str) -> str:
    return r"[\s-]?".join(re.escape(part) for part in re.split(r"[\s-]+", text))


SPELLINGS = sorted(
    ((s, f) for f in FAMILIES for s in (f.name, *f.heard)),
    key=lambda pair: -len(pair[0]),
)
NAMES = re.compile(
    r"(?<![\w./-])(?:" + "|".join(f"({spelling(s)})" for s, _ in SPELLINGS) + r")(?![^\W\d_])",
    re.IGNORECASE,
)


@dataclass
class Piece:
    kind: str  # num, point, times, hundred, and, unit
    text: str
    end: int
    word: bool = False


def lex(text: str, at: int) -> list[Piece]:
    """Number-like pieces from `at`, up to the first piece that is not one."""
    pieces: list[Piece] = []
    pos = at
    while True:
        tail = DECIMAL_TAIL.match(text, pos) if pieces and pieces[-1].kind == "num" else None
        if tail:
            pieces.append(Piece("point", ".", pos + 1))
            pieces.append(Piece("num", tail.group(1), pos + 1 + len(tail.group(1))))
            if tail.group(2):
                pieces.append(Piece("unit", tail.group(2), tail.end()))
            pos = tail.end()
            continue
        start = GAP.match(text, pos).end()  # type: ignore[union-attr]
        if pieces and start == pos:
            break
        digits = DIGITS.match(text, start)
        if digits:
            pieces.extend(numerals(digits, start))
            pos = digits.end()
            continue
        word = WORD.match(text, start)
        added = spoken(word.group(0), start) if word else []
        if not added:
            break
        pieces.extend(added)
        pos = added[-1].end
        if word and pos < word.end():
            break
    return trim(pieces)


def numerals(digits: re.Match[str], start: int) -> list[Piece]:
    number, times, factor, unit = digits.groups()
    whole, _, frac = number.replace(",", ".").partition(".")
    out = [Piece("num", whole, start + len(whole))]
    end = start + len(number)
    if frac:
        out += [Piece("point", ".", end - len(frac)), Piece("num", frac, end)]
    if times:
        end += 1 + len(factor)
        out += [Piece("times", "x", end - len(factor)), Piece("num", factor, end)]
    if unit:
        out.append(Piece("unit", unit, end + 1))
    return out


KINDS = [(UNITS, "num"), (TEENS, "num"), (TENS, "num"), (HUNDRED, "hundred"), (AND, "and"),
         (POINT, "point"), (TIMES, "times"), (BILLION, "unit")]


def spoken(token: str, start: int) -> list[Piece]:
    """One spoken token as pieces: "soixante-dix" is two, "quatre-vingt" one."""
    lower = token.lower()
    parts = [(lower, 0)] if lower in TENS else [(m.group(0), m.start()) for m in re.finditer(r"[^-‑]+", lower)]
    out: list[Piece] = []
    for part, offset in parts:
        kind = next((k for table, k in KINDS if part in table), None)
        if kind is None:
            break
        out.append(Piece(kind, part, start + offset + len(part), word=True))
    return out


def trim(pieces: list[Piece]) -> list[Piece]:
    """Cut at the first unit, and drop connectors left hanging at the end."""
    for i, piece in enumerate(pieces):
        if piece.kind == "unit":
            pieces = pieces[:i + 1]
            break
    while pieces and pieces[-1].kind in ("point", "times", "and", "hundred"):
        pieces.pop()
    if pieces and pieces[0].kind not in ("num",):
        return []
    return pieces


def value(word: str) -> int:
    return UNITS.get(word, TEENS.get(word, TENS.get(word, 0)))


def skeleton(pieces: list[Piece], drop_hundreds: bool) -> str | None:
    """Digits, "." and "x" as said, "|" between numbers said apart.

    `drop_hundreds` reads "three hundred thirty-two" as 3 | 32: the decoder
    writes "hundred" into "Qwen three thirty-two B".
    """
    out: list[str] = []
    group: list[int] | None = None  # hundreds, tens, units of a spoken number

    def close() -> None:
        nonlocal group
        if group is not None:
            out.append(str(sum(group)))
            group = None

    def separate() -> None:
        if out and out[-1] not in (".", "x", "|"):
            out.append("|")

    for i, piece in enumerate(pieces):
        nxt = pieces[i + 1] if i + 1 < len(pieces) else None
        if piece.kind == "num" and not piece.word:
            close()
            separate()
            out.append(piece.text)
        elif piece.kind == "num":
            n = value(piece.text)
            if group is not None and can_add(group, n):
                group.append(n)
            else:
                close()
                separate()
                group = [n]
        elif piece.kind == "hundred":
            if drop_hundreds and group is not None and len(group) == 1 and group[0] < 10 \
                    and nxt is not None and nxt.kind == "num":
                close()
                continue
            if group is not None and len(group) == 1 and group[0] < 10:
                group = [group[0] * 100]
            else:
                close()
                separate()
                group = [100]
        elif piece.kind == "and":
            if group is None or nxt is None or nxt.kind != "num":
                return None
        elif piece.kind in ("point", "times"):
            close()
            if not out or out[-1] in (".", "x", "|"):
                return None
            out.append("." if piece.kind == "point" else "x")
        elif piece.kind == "unit":
            close()
    close()
    return "".join(out)


def can_add(group: list[int], n: int) -> bool:
    last = group[-1]
    if n >= 100:
        return False
    if last >= 100 and len(group) == 1:
        return True
    if last in (20, 30, 40, 50, 60, 70, 80, 90) and n < 10 and n > 0:
        return True
    if last in (60, 80) and 10 <= n < 20:
        return True
    return last == 10 and 7 <= n <= 9


@dataclass(frozen=True)
class Reading:
    version: str
    size: str
    natural: bool


def readings(shape: str, sized: bool) -> set[Reading]:
    """Every split of the digits into a version and a size."""
    found: set[Reading] = set()
    for i in range(len(shape) + 1):
        if i < len(shape) and shape[i] == "|":
            version, size, natural = shape[:i], shape[i + 1:], True
        elif i in (0, len(shape)):
            version, size, natural = shape[:i], shape[i:], True
        elif shape[i - 1].isdigit() and shape[i].isdigit():
            version, size, natural = shape[:i], shape[i:], False
        else:
            continue
        if "|" in version or "|" in size:
            continue
        if sized and not (size and SIZE.fullmatch(size) and (not version or VERSION.fullmatch(version))):
            continue
        if not sized and (size or not VERSION.fullmatch(version)):
            continue
        found.add(Reading(version, size, natural))
    return found


def choose(family: Family, found: set[Reading]) -> tuple[Reading, bool] | None:
    """The one reading the family knows, else the one the words allow."""
    hits = [r for r in found if family.knows(r.version, r.size)]
    if len(hits) > 1:
        hits = [r for r in hits if r.natural]
    if hits:
        return (hits[0], True) if len(hits) == 1 else None
    natural = [r for r in found if r.natural]
    return (natural[0], False) if len(natural) == 1 else None


def render(family: Family, reading: Reading) -> str:
    parts = [family.name]
    if reading.version:
        parts.append(reading.version)
    if reading.size:
        parts.append(reading.size + family.unit)
    return " ".join(parts)


def rewrite(text: str) -> tuple[str, list[str], int]:
    """The text, every name it recognised as written there, and how many it changed."""
    out: list[str] = []
    names: list[str] = []
    edits = 0
    done = 0
    for match in NAMES.finditer(text):
        if match.start() < done:
            continue
        family = SPELLINGS[next(i for i, g in enumerate(match.groups()) if g is not None)][1]
        written = decide(text, match, family)
        if written is None:
            continue
        new, end = written
        edits += text[match.start():end] != new
        out.append(text[done:match.start()] + new)
        done = end
        names.append(new)
    out.append(text[done:])
    return "".join(out), names, edits


def decide(text: str, match: re.Match[str], family: Family) -> tuple[str, int] | None:
    heard = match.group(0)
    pieces = lex(text, match.end())
    found: set[Reading] = set()
    while pieces:
        sized = pieces[-1].kind == "unit"
        for drop in (False, True):
            shape = skeleton(pieces, drop)
            if shape:
                found |= readings(shape, sized)
        if found:
            break
        pieces = trim(pieces[:-1])
    if not found:
        return None
    end = pieces[-1].end
    if IDENTIFIER.match(text, match.end()) or IDENTIFIER.match(text, end):
        return None
    after = re.match(r"\s+([^\W\d_]+)", text[end:])
    next_word = after.group(1) if after else ""
    choice = choose(family, found)
    if choice is None:
        return None
    reading, known = choice
    bare = not reading.size and "." not in reading.version
    if heard != family.name:
        if not known:
            return None
        if bare and fold(heard) != fold(family.name) and not family.suffixed(reading.version, next_word.lower()):
            return None
    elif bare and not known:
        return None
    said = any(p.word for p in pieces if p.kind == "num")
    counts = next_word.islower() and next_word.endswith("s") and next_word not in NOT_PLURAL
    if counts and not reading.size and (heard != family.name or (bare and said)):
        return None
    return render(family, reading), end


def run(envelope: Envelope) -> Reply:
    text, names, edits = rewrite(envelope["text"])
    # `join` would write "Gpt-oss" at the start of a sentence otherwise, even
    # when the name came in already spelled right.
    return {"text": text, "vars": {"count": edits, "protected": "; ".join(names)}}


def main() -> None:
    if os.environ.get("PARROTFLOW_PROTOCOL") == "json":
        envelope: Envelope = json.loads(sys.stdin.read())
        print(json.dumps(run(envelope)))
        return
    sys.stdout.write(rewrite(sys.stdin.read())[0])


if __name__ == "__main__":
    main()
