#!/usr/bin/env python3
"""Runs the ONNX syrinx parser with numpy and ONNX Runtime alone, on any system.

    python scripts/check-syrinx-onnx.py MODEL_FOLDER [--threads N]

MODEL_FOLDER holds znaat/parrotflow-syrinx-onnx. Compares every decision with
tests/parser-parity.json, recorded from the Core ML package on a Mac, then
times the three graphs. The token ids come from the fixture: no tokenizer here.
"""
import argparse
import json
import math
import os
import platform
import statistics
import struct
import sys
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort

ROOT = Path(__file__).resolve().parent.parent
BOS, EOS = 2, 1
# Core ML computes in fp16 on the GPU, so a few close calls go the other way.
# 126 on an M2 Pro.
FLOOR = 125


def read_heads(path):
    raw = path.read_bytes()
    size = struct.unpack("<Q", raw[:8])[0]
    header = json.loads(raw[8:8 + size])
    meta = header.pop("__metadata__")
    kinds = {"F32": "<f4", "F16": "<f2"}
    tensors = {}
    for name, entry in header.items():
        a, b = entry["data_offsets"]
        data = np.frombuffer(raw[8 + size + a:8 + size + b], dtype=kinds[entry["dtype"]])
        tensors[name] = data.reshape(entry["shape"]).astype(np.float32)
    return tensors, meta


def softmax(x):
    x = np.exp(x - x.max(-1, keepdims=True))
    return x / x.sum(-1, keepdims=True)


def elu(x):
    return np.where(x > 0, x, np.expm1(np.minimum(x, 0)))


ERF = np.vectorize(math.erf, otypes=[np.float32])


def pool(hidden, spans):
    rows = np.stack([hidden[a:b].mean(0) for a, b in spans])
    return rows.astype(np.float16).astype(np.float32)


def chu_liu_edmonds(scores):
    """The best tree. Row = dependent, column = head, 0 = root."""
    n = len(scores)
    scores = scores.copy()
    np.fill_diagonal(scores, -np.inf)
    heads = scores.argmax(1)
    heads[0] = 0
    cycle = None
    for start in range(1, n):
        path, at = [], start
        while at != 0 and at not in path:
            path.append(at)
            at = int(heads[at])
        if at != 0:
            cycle = path[path.index(at):]
            break
    if cycle is None:
        return heads
    rest = [i for i in range(n) if i not in cycle]
    c = len(rest)
    small = np.full((c + 1, c + 1), -np.inf)
    small[:c, :c] = scores[np.ix_(rest, rest)]
    kept = scores[cycle, heads[cycle]]
    enter = scores[np.ix_(cycle, rest)] - kept[:, None] + kept.sum()
    small[c, :c] = enter.max(0)
    leave = scores[np.ix_(rest, cycle)]
    small[:c, c] = leave.max(1)
    inner = chu_liu_edmonds(small)
    out = heads.copy()
    for i, node in enumerate(rest):
        if i:
            out[node] = cycle[int(leave[i].argmax())] if inner[i] == c else rest[inner[i]]
    broken = cycle[int(enter[:, inner[c]].argmax())]
    out[broken] = rest[inner[c]]
    return out


def tree(arcs):
    arcs = arcs.astype(np.float64)
    np.fill_diagonal(arcs, -np.inf)
    arcs[0] = 0
    top = arcs.max(1, keepdims=True)
    scores = arcs - top - np.log(np.exp(arcs - top).sum(1, keepdims=True))
    # A second root costs more than any other arc can win back.
    scores[:, 0] += scores[np.isfinite(scores)].min() * len(scores)
    return chu_liu_edmonds(scores)[1:]


class Syrinx:
    def __init__(self, folder, threads):
        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        self.load = {}
        self.sessions = {}
        for name in ("parse", "ner", "mask"):
            start = time.perf_counter()
            self.sessions[name] = ort.InferenceSession(
                str(folder / f"{name}.onnx"), options, providers=["CPUExecutionProvider"])
            self.load[name] = time.perf_counter() - start
        self.t, meta = read_heads(ROOT / "built-in/data/syrinx-heads.safetensors")
        self.layout = json.loads(meta["inventories"])
        self.relations = json.loads(meta["relations"])
        self.types = json.loads(meta["ner_types"])
        self.threshold = float(meta["ner_threshold"])
        self.width = int(meta["ner_width"])

    def run(self, name, ids, **extra):
        ids = np.array([ids], dtype=np.int64)
        return self.sessions[name].run(None, dict(input_ids=ids, attention_mask=np.ones_like(ids), **extra))

    def linear(self, name, x):
        return x @ self.t[f"{name}.weight"].T + self.t[f"{name}.bias"]

    def parse(self, ids, spans):
        g, s, _ = (x[0] for x in self.run("parse", ids))
        logits = [self.linear(f"head.layers.{x['key']}", pool(g, spans)) for x in self.layout]
        probs = np.concatenate([softmax(z) for z in logits], -1)
        x = np.concatenate([self.t["parser.root"][None], pool(s, spans) + probs @ self.t["fusion.weight"].T])
        one = lambda name: np.pad(elu(self.linear(f"parser.{name}.0", x)), ((0, 0), (0, 1)), constant_values=1)
        heads = tree(one("arc_dep") @ self.t["parser.arc.weight"][0] @ one("arc_head").T)
        dep, head = one("rel_dep"), one("rel_head")
        tags = softmax(self.linear("tags.net.3", elu(self.linear("tags.net.0", x[1:]))))
        out = []
        for i, h in enumerate(heads):
            picked = {x["key"]: x["values"][int(z[i].argmax())] for x, z in zip(self.layout, logits)}
            label = "root" if h == 0 else self.relations[int(
                np.einsum("i,oij,j->o", dep[i + 1], self.t["parser.rel.weight"], head[h]).argmax())]
            out.append(dict(upos=picked.pop("upos"), head=int(h), deprel=label, tags=tags[i],
                            feats={k: v for k, v in picked.items() if v != "<ABSENT>"}))
        return out

    def block(self, name, x):
        x = self.linear(f"ner.{name}.0", x)
        x = x * 0.5 * (1 + ERF(x / math.sqrt(2)))
        x = (x - x.mean(-1, keepdims=True)) / np.sqrt(x.var(-1, keepdims=True) + 1e-5)
        return self.linear(f"ner.{name}.3", x * self.t[f"ner.{name}.2.weight"] + self.t[f"ner.{name}.2.bias"])

    def ner(self, ids, spans, labels, start):
        w = pool(self.run("ner", ids)[0][0], spans)
        queries = np.stack([w[a:b].mean(0) for a, b in labels])
        words = w[start:]
        n = len(words)
        places = [(a, b) for a in range(n) for b in range(a, min(n, a + self.width))]
        x = np.stack([np.concatenate([words[a], words[b], words[a:b + 1].mean(0)]) for a, b in places])
        p = 1 / (1 + np.exp(-(self.block("span", x) @ self.block("label", queries).T / math.sqrt(128)
                              + self.t["ner.bias"])))
        found = [(-p[i].max(), a, b, int(p[i].argmax())) for i, (a, b) in enumerate(places)
                 if p[i].max() >= self.threshold]
        out = [None] * n
        for _, a, b, k in sorted(found):
            if not any(out[a:b + 1]):
                out[a:b + 1] = [self.types[k]] * (b - a + 1)
        return out


def split(ids, pieces):
    """The subword range of each word, from the number of subwords of each."""
    out, at = [], 1
    for count in pieces:
        out.append((at, at + count))
        at += count
    assert at == len(ids) - 1, "the subword counts do not cover the ids"
    return out


def check(model, rows):
    exact = ("upos", "feats", "head", "deprel", "ner")
    passed, words, wrong, gap = 0, 0, {}, 0.0
    for case in rows:
        if "abstain" in case:
            passed += 1
            continue
        got = []
        for window, counts in zip(case["windows"], case["pieces"]):
            base = len(got)
            parsed = model.parse(window["ids"], split(window["ids"], counts["parse"]))
            kinds = []
            for ids, chunk in zip(window["ner_ids"], counts["ner"]):
                kinds += model.ner(ids, split(ids, chunk["words"]), chunk["labels"], chunk["start"])
            for word, kind in zip(parsed, kinds):
                word["ner"] = kind
                word["head"] += base if word["head"] else 0
            got += parsed
        assert len(got) == len(case["words"])
        bad = set()
        for want, word in zip(case["words"], got):
            words += 1
            bad |= {k for k in exact if want[k] != word[k]}
            gap = max(gap, float(np.abs(np.array(want["tags"]) - word["tags"]).max()))
        passed += not bad
        if bad:
            wrong[case["id"]] = sorted(bad)
    return dict(rows=len(rows), passed=passed, words=words, differing=wrong, tag_gap=round(gap, 4))


def with_pieces(rows, folder):
    """Subword counts per word, from the tokenizer. Written once, so the check needs no tokenizer."""
    from tokenizers import Tokenizer
    encode = Tokenizer.from_file(str(folder)).encode
    size = lambda word: len(encode(word, add_special_tokens=False).ids)
    header = read_heads(ROOT / "built-in/data/syrinx-heads.safetensors")[1]
    types = json.loads(header["ner_types"])
    out = {}
    for case in rows:
        if "abstain" in case:
            continue
        at, windows = 0, []
        sizes = [size(w["text"]) for w in case["words"]]
        for window in case["windows"]:
            total, end = 0, at
            while total < len(window["ids"]) - 2:
                total += sizes[end]
                end += 1
            chunks, left = [], sizes[at:end]
            for ids in window["ner_ids"]:
                counts, labels = [], []
                for kind in types:
                    counts.append(1)
                    labels.append([len(counts), len(counts) + len(kind.split())])
                    counts += [size(w) for w in kind.split()]
                counts.append(1)
                start = len(counts)
                while sum(counts) < len(ids) - 2:
                    counts.append(left.pop(0))
                chunks.append(dict(words=counts, labels=labels, start=start))
            assert not left
            windows.append(dict(parse=sizes[at:end], ner=chunks))
            at = end
        out[case["id"]] = windows
    return out


def bench(model, rows):
    pool_ids = [i for r in rows for w in r.get("windows", []) for i in w["ids"][1:-1]]
    out = {}
    for name, lengths in (("parse", (32, 64, 128, 256)), ("ner", (64, 128, 256)), ("mask", (64,))):
        for n in lengths:
            ids = [BOS] + pool_ids[:n - 2] + [EOS]
            extra = dict(positions=np.array([20], dtype=np.int64)) if name == "mask" else {}
            model.run(name, ids, **extra)
            times = []
            for _ in range(20):
                start = time.perf_counter()
                model.run(name, ids, **extra)
                times.append(1000 * (time.perf_counter() - start))
            out[f"{name} {n}"] = round(statistics.median(times), 1)
    return out


def main():
    args = argparse.ArgumentParser()
    args.add_argument("folder", type=Path)
    args.add_argument("--threads", type=int, default=0)
    args.add_argument("--write-pieces", type=Path, metavar="TOKENIZER_JSON")
    args = args.parse_args()
    rows = json.loads((ROOT / "tests/parser-parity.json").read_text(encoding="utf-8"))
    pieces = ROOT / "tests/parser-parity-pieces.json"
    if args.write_pieces:
        pieces.write_text(json.dumps(with_pieces(rows, args.write_pieces), separators=(",", ":")) + "\n")
        return 0
    counts = json.loads(pieces.read_text(encoding="utf-8"))
    for case in rows:
        case["pieces"] = counts.get(case["id"])
    model = Syrinx(args.folder, args.threads)
    result = check(model, rows)
    print(json.dumps(dict(system=platform.platform(), machine=platform.machine(),
                          processor=platform.processor(), cores=os.cpu_count(), onnxruntime=ort.__version__,
                          threads=args.threads or "default"), indent=1))
    print(json.dumps(result, indent=1))
    print("load, s  ", {k: round(v, 2) for k, v in model.load.items()})
    print("median ms", bench(model, rows))
    print(f"\n  {result['passed']}/{result['rows']}  (floor {FLOOR})")
    return 0 if result["passed"] >= FLOOR else 1


if __name__ == "__main__":
    sys.exit(main())
