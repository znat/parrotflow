#!/usr/bin/env python3
"""Parakeet v3 in ONNX: the same words as the app's Core ML model, and how fast.

    check-parakeet-onnx.py clips OUT
    check-parakeet-onnx.py run MODEL_DIR CLIPS OUT.json [--precision int8] [--threads N]
    check-parakeet-onnx.py compare CLIPS APP_DIR RESULT.json...

`clips` streams the first short FLEURS clips (CC-BY 4.0), English and French.
APP_DIR holds what `fluidaudiocli transcribe --output-json` wrote.
"""
import argparse
import json
import platform
import re
import statistics
import struct
import tarfile
import time
import unicodedata
import urllib.request
import wave
from pathlib import Path

import numpy as np

FLEURS = "https://huggingface.co/datasets/google/fleurs/resolve/70bb2e84b976b7e960aa89f1c648e09c59f894dd/data"
RATE = 16000
BLANK = 8192
MAX_SYMBOLS = 10
FRAME = 0.08
# The app reads the model's other candidates under this score (TopKPlaces.doubtful).
DOUBTFUL = 0.95


def float_wav(data):
    """FLEURS stores 32-bit float WAV, which `wave` cannot open."""
    at = 12
    while at < len(data):
        name, size = data[at:at + 4], struct.unpack("<I", data[at + 4:at + 8])[0]
        if name == b"data":
            return np.frombuffer(data[at + 8:at + 8 + size], "<f4")
        at += 8 + size + size % 2
    raise ValueError("no data chunk")


def clips(out, count):
    out.mkdir(parents=True, exist_ok=True)
    listed = []
    for lang in ("en_us", "fr_fr"):
        with urllib.request.urlopen(f"{FLEURS}/{lang}/dev.tsv", timeout=60) as page:
            rows = [line.split("\t") for line in page.read().decode().splitlines()]
        said = {row[1]: row[2] for row in rows}
        kept = 0
        with urllib.request.urlopen(f"{FLEURS}/{lang}/audio/dev.tar.gz", timeout=60) as stream:
            with tarfile.open(fileobj=stream, mode="r|gz") as tar:
                for member in tar:
                    name = Path(member.name).name
                    if not member.isfile() or name not in said:
                        continue
                    audio = float_wav(tar.extractfile(member).read())
                    # Over 15 s the app cuts the clip into windows.
                    if not 3 <= len(audio) / RATE < 14.9:
                        continue
                    target = f"{lang}-{kept:02d}.wav"
                    with wave.open(str(out / target), "wb") as file:
                        file.setnchannels(1)
                        file.setsampwidth(2)
                        file.setframerate(RATE)
                        file.writeframes((np.clip(audio, -1, 1) * 32767).astype("<i2").tobytes())
                    listed.append({"file": target, "lang": lang, "seconds": round(len(audio) / RATE, 2),
                                   "said": said[name]})
                    kept += 1
                    if kept == count:
                        break
    (out / "clips.json").write_text(json.dumps(listed, ensure_ascii=False, indent=1), encoding="utf-8")
    (out / "files.txt").write_text("".join(f"{(out / c['file']).resolve()}\n" for c in listed), encoding="utf-8")
    print(len(listed), "clips,", round(sum(c["seconds"] for c in listed)), "s")


def softmax(x):
    x = np.exp(x - x.max())
    return x / x.sum()


class Parakeet:
    def __init__(self, folder, precision, threads):
        import onnxruntime as ort
        options = ort.SessionOptions()
        if threads:
            options.intra_op_num_threads = threads
        suffix = f".{precision}" if precision != "fp32" else ""

        def load(name):
            return ort.InferenceSession(str(folder / name), options, providers=["CPUExecutionProvider"])

        self.mel = load("nemo128.onnx")
        self.encoder = load(f"encoder-model{suffix}.onnx")
        self.joint = load(f"decoder_joint-model{suffix}.onnx")
        self.pieces = [line.rsplit(" ", 1)[0]
                       for line in (folder / "vocab.txt").read_text(encoding="utf-8").splitlines()]

    def step(self, frame, last, state):
        out, _, a, b = self.joint.run(None, {
            "encoder_outputs": frame, "targets": np.array([[last]], np.int32),
            "target_length": np.array([1], np.int32), "input_states_1": state[0], "input_states_2": state[1]})
        return out.reshape(-1), (a, b)

    def __call__(self, audio):
        times = [time.perf_counter()]
        mel, length = self.mel.run(None, {"waveforms": audio[None], "waveforms_lens": np.array([len(audio)], np.int64)})
        times.append(time.perf_counter())
        frames, count = self.encoder.run(None, dict(zip([i.name for i in self.encoder.get_inputs()], (mel, length))))[:2]
        times.append(time.perf_counter())
        state = (np.zeros((2, 1, 640), np.float32),) * 2
        last, at, here, tokens = BLANK, 0, 0, []
        while at < int(count[0]):
            out, after = self.step(frames[:, :, at:at + 1], last, state)
            scores = softmax(out[:BLANK + 1])
            token, skip = int(scores.argmax()), int(out[BLANK + 1:].argmax())
            if token != BLANK:
                best = np.argsort(-scores)[:5]
                tokens.append({"piece": self.pieces[token], "at": at, "score": round(float(scores[token]), 4),
                               "others": [[self.pieces[i], round(float(scores[i]), 4)] for i in best if i != token]})
                last, state, here = token, after, here + 1
            if skip == 0 and (token == BLANK or here >= MAX_SYMBOLS):
                skip = 1
            if skip:
                at, here = at + skip, 0
        times.append(time.perf_counter())
        return tokens, [round(1000 * (b - a), 1) for a, b in zip(times, times[1:])]


def words(tokens):
    """Whole words. `low` is the app's score (the worst piece), `mean` is fluidaudiocli's."""
    grouped = []
    for token in tokens:
        if token["piece"].startswith("\u2581") or not grouped:
            grouped.append([])
        grouped[-1].append(token)
    return [{"word": "".join(t["piece"] for t in g).replace("\u2581", ""), "start": round(g[0]["at"] * FRAME, 2),
             "low": min(t["score"] for t in g), "mean": round(statistics.mean(t["score"] for t in g), 4)}
            for g in grouped]


def read_wav(path):
    with wave.open(str(path), "rb") as file:
        return np.frombuffer(file.readframes(file.getnframes()), "<i2").astype(np.float32) / 32768


def run(folder, clip_dir, out, precision, threads):
    import onnxruntime as ort
    import psutil
    listed = json.loads((clip_dir / "clips.json").read_text(encoding="utf-8"))
    began = time.perf_counter()
    model = Parakeet(folder, precision, threads)
    load = time.perf_counter() - began
    model(read_wav(clip_dir / listed[0]["file"]))
    rows = []
    for clip in listed:
        tokens, ms = model(read_wav(clip_dir / clip["file"]))
        rows.append({"file": clip["file"], "seconds": clip["seconds"], "ms": ms, "words": words(tokens),
                     "text": " ".join(w["word"] for w in words(tokens)), "tokens": tokens})
    memory = psutil.Process().memory_info()
    report = {"system": platform.platform(), "machine": platform.machine(), "onnxruntime": ort.__version__,
              "precision": precision, "threads": threads or "default", "load_s": round(load, 2),
              "peak_mb": round(getattr(memory, "peak_wset", memory.rss) / 1e6)}
    out.write_text(json.dumps({"report": report, "rows": rows}, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report))
    for low, high in ((3, 6), (6, 9), (9, 12), (12, 15)):
        some = [r for r in rows if low <= r["seconds"] < high]
        if some:
            stages = [round(statistics.median(r["ms"][i] for r in some)) for i in range(3)]
            print(f"{low:>2}-{high} s, {len(some):>2} clips: median {statistics.median(sum(r['ms']) for r in some):.0f} ms"
                  f"  (mel {stages[0]}, encoder {stages[1]}, decoder {stages[2]})")
    print(f"{sum(r['seconds'] for r in rows) / (sum(sum(r['ms']) for r in rows) / 1000):.1f}x real time")


def plain(text):
    text = unicodedata.normalize("NFC", text).lower().replace("\u2019", "'")
    return re.sub(r"[^\w' ]+", " ", text).split()


def edits(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        previous, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (x != y))
    return row[-1]


def compare(clip_dir, app_dir, results):
    listed = json.loads((clip_dir / "clips.json").read_text(encoding="utf-8"))
    app = {}
    for clip in listed:
        row = json.loads((app_dir / Path(clip["file"]).with_suffix(".json").name).read_text(encoding="utf-8"))
        app[clip["file"]] = {"text": row["text"], "words": [
            {"word": w["word"], "start": w["startTime"], "mean": w["confidence"]} for w in row["wordTimings"]]}
    texts = {"app": app}
    for path in results:
        data = json.loads(path.read_text(encoding="utf-8"))
        texts[path.stem] = {r["file"]: r for r in data["rows"]}
    print(f"{'':<28}{'WER en':>8}{'WER fr':>8}{'same text as app':>18}{'words changed':>15}")
    for name, rows in texts.items():
        wer = []
        for lang in ("en_us", "fr_fr"):
            some = [c for c in listed if c["lang"] == lang]
            wrong = sum(edits(plain(c["said"]), plain(rows[c["file"]]["text"])) for c in some)
            wer.append(100 * wrong / sum(len(plain(c["said"])) for c in some))
        same = sum(rows[c["file"]]["text"].split() == app[c["file"]]["text"].split() for c in listed)
        changed = sum(edits(plain(app[c["file"]]["text"]), plain(rows[c["file"]]["text"])) for c in listed)
        print(f"{name:<28}{wer[0]:>8.1f}{wer[1]:>8.1f}{same:>12}/{len(listed)}{changed:>15}")
    for name, rows in list(texts.items())[1:]:
        pairs = []
        for clip in listed:
            mine, theirs = rows[clip["file"]]["words"], app[clip["file"]]["words"]
            if [w["word"] for w in mine] == [w["word"] for w in theirs]:
                pairs += zip(mine, theirs)
        if not pairs:
            continue
        gap = [abs(a["mean"] - b["mean"]) for a, b in pairs]
        shift = [a["start"] - b["start"] for a, b in pairs]
        both = [(a["mean"] < DOUBTFUL, b["mean"] < DOUBTFUL) for a, b in pairs]
        print(f"\n{name}: {len(pairs)} words in clips with the same words")
        print(f"  score gap: median {statistics.median(gap):.4f}, 95% {np.percentile(gap, 95):.3f}, max {max(gap):.3f}"
              f"; correlation {np.corrcoef([a['mean'] for a, _ in pairs], [b['mean'] for _, b in pairs])[0, 1]:.3f}")
        print(f"  under {DOUBTFUL}: both {sum(x and y for x, y in both)}, ONNX only {sum(x and not y for x, y in both)}, "
              f"app only {sum(y and not x for x, y in both)}")
        print(f"  start: median {statistics.median(shift):+.2f} s, 95% within {np.percentile(np.abs(shift), 95):.2f} s")
    first = next(iter(list(texts.items())[1:]), None)
    if first:
        for clip in listed:
            a, b = app[clip["file"]]["text"], first[1][clip["file"]]["text"]
            if plain(a) != plain(b):
                print(f"\n{clip['file']}\n  said {clip['said']}\n  app  {a}\n  onnx {b}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    a = sub.add_parser("clips")
    a.add_argument("out", type=Path)
    a.add_argument("--count", type=int, default=30)
    b = sub.add_parser("run")
    b.add_argument("model", type=Path)
    b.add_argument("clips", type=Path)
    b.add_argument("out", type=Path)
    b.add_argument("--precision", choices=("fp32", "fp16", "int8"), default="int8")
    b.add_argument("--threads", type=int, default=0)
    c = sub.add_parser("compare")
    c.add_argument("clips", type=Path)
    c.add_argument("app", type=Path)
    c.add_argument("results", type=Path, nargs="+")
    args = parser.parse_args()
    if args.command == "clips":
        clips(args.out, args.count)
    elif args.command == "run":
        run(args.model, args.clips, args.out, args.precision, args.threads)
    else:
        compare(args.clips, args.app, args.results)


if __name__ == "__main__":
    main()
