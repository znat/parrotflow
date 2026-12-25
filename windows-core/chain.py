#!/usr/bin/env python3
"""From a sound file to the final text, with every model on ONNX Runtime.

    chain.py parity BIN                       the parser against tests/parser-parity.json
    chain.py clips DIR                        chain-cases.json spoken by macOS `say`, and the
                                              FLEURS clips when DIR has them
    chain.py run BIN ITEMS.json OUT.jsonl     PARROTFLOW_MODELS and PARROTFLOW_ONNXRUNTIME must be set
    chain.py compare A.jsonl B.jsonl

`run` uses the configuration the app ships.
"""
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
VOICES = {"en": "Samantha", "fr": "Thomas"}
# As scripts/check-syrinx-onnx.py: a few close calls go the other way than in Core ML.
FLOOR = 125


def launch(binary, *args):
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        work = Path(work)
        shutil.copytree(ROOT / "built-in/transforms", work / "transforms/built-in")
        shutil.copy(ROOT / "built-in/config.example.yaml", work / "config.yaml")
        env = dict(os.environ, PARROTFLOW_CONFIG_DIR=str(work))
        env.pop("PYTHONUTF8", None)
        done = subprocess.run([str(Path(binary).resolve()), *map(str, args)], env=env, stdin=subprocess.DEVNULL, capture_output=True)
        out = done.stdout.decode("utf-8", "replace").replace("\r\n", "\n")
        logged = "".join(p.read_text(encoding="utf-8", errors="replace") for p in (work / "logs").glob("*") if p.is_file())
    if done.returncode:
        raise SystemExit(f"exit {done.returncode}\n{out[-1500:]}\n{done.stderr.decode('utf-8', 'replace')[-1500:]}")
    return [json.loads(line) for line in out.split("\n") if line.startswith("{")], logged


def parity(binary):
    want = json.loads((ROOT / "tests/parser-parity.json").read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory() as work:
        items = Path(work) / "items.json"
        items.write_text(json.dumps([row["input"] for row in want]), encoding="utf-8")
        rows, _ = launch(binary, "--parse", "--batch", items)
    summary = rows.pop()["summary"]
    got = {row["id"]: row for row in rows}
    passed, ids, gap, wrong = 0, 0, 0.0, []
    for case in want:
        row = got.get(case["id"], {})
        if "abstain" in case or "abstain" in row:
            same = ("abstain" in case) == ("abstain" in row)
            ids += same
        else:
            ids += all([w[k] for w in row["windows"]] == [w[k] for w in case["windows"]] for k in ("ids", "ner_ids"))
            keys = ("text", "at", "len", "upos", "feats", "head", "deprel", "ner")
            same = [[w[k] for k in keys] for w in row["words"]] == [[w[k] for k in keys] for w in case["words"]]
            for a, b in zip(case["words"], row["words"]):
                gap = max(gap, *(abs(x - y) for x, y in zip(a["tags"], b["tags"])))
        passed += same
        if not same:
            wrong.append(case["id"])
    print(f"parser: {passed}/{len(want)} as Core ML on a Mac (floor {FLOOR}), token ids {ids}/{len(want)}, tag gap {gap:.4f}")
    print(f"  differ: {', '.join(wrong)}")
    print(f"  load {summary['load_s']:.2f} s, median {summary['median_ms']:.1f} ms, slowest {summary['max_ms']:.1f} ms,"
          f" peak {summary['peak_mb']:.0f} MB")
    return passed < FLOOR


def clips(folder):
    folder.mkdir(parents=True, exist_ok=True)
    items = []
    for case in json.loads((HERE / "chain-cases.json").read_text(encoding="utf-8")):
        wav = f"{case['id']}.wav"
        subprocess.run(["say", "-v", VOICES[case["id"][:2]], "-o", str(folder / wav), "--file-format=WAVE",
                        "--data-format=LEI16@16000", case["say"]], check=True)
        items.append({"id": case["id"], "wav": wav})
    if (folder / "clips.json").exists():
        fleurs = json.loads((folder / "clips.json").read_text(encoding="utf-8"))
        items += [{"id": Path(c["file"]).stem, "wav": c["file"]} for c in fleurs]
    (folder / "items.json").write_text(json.dumps(items), encoding="utf-8")
    print(len(items), "clips")


def run(binary, items, out):
    rows, logged = launch(binary, "--dictate", items.resolve())
    out.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows), encoding="utf-8")
    print(json.dumps(rows[0]))
    some = rows[1:]
    if some[0]["speechMs"]:
        print("median ms: mel, encoder, decoder", [round(statistics.median(r["speechMs"][i] for r in some)) for i in range(3)])
    print("median ms: raw text to final", round(statistics.median(r["textMs"] for r in some)),
          "slowest", round(max(r["textMs"] for r in some)))
    print(f"{sum(r['heard'] != r['final'] for r in some)}/{len(some)} texts changed after the recogniser")
    odd = [line for line in logged.split("\n") if "without the parse" in line or "kept the transcript" in line or "could not run" in line]
    print(f"{len(odd)} complaints", *sorted({line.split("] ")[-1][20:200] for line in odd})[:8], sep="\n  ")


def compare(a, b):
    left, right = ({r["id"]: r for r in map(json.loads, p.read_text(encoding="utf-8").splitlines()) if "id" in r} for p in (a, b))
    assert left.keys() == right.keys()
    heard = [i for i in left if left[i]["heard"] == right[i]["heard"]]
    final = [i for i in left if left[i]["final"] == right[i]["final"]]
    strayed = [i for i in heard if i not in final]
    print(f"{a.stem} / {b.stem}: same heard {len(heard)}/{len(left)}, same final {len(final)}/{len(left)},"
          f" same heard but another final {len(strayed)}")
    for i in left:
        for key in ("heard", "final"):
            if left[i][key] != right[i][key]:
                print(f"  {i} {key}\n      {left[i][key]}\n      {right[i][key]}")


if __name__ == "__main__":
    what, *rest = sys.argv[1:]
    if what == "parity":
        sys.exit(parity(rest[0]))
    if what == "clips":
        clips(Path(rest[0]))
    elif what == "run":
        run(rest[0], Path(rest[1]), Path(rest[2]))
    elif what == "compare":
        compare(Path(rest[0]), Path(rest[1]))
    else:
        sys.exit(__doc__)
