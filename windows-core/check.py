#!/usr/bin/env python3
"""Run the repository's text cases through a core binary, then compare two machines.

    check.py run BIN OUT.json
    check.py compare MAC.json WINDOWS.json
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "tests"


def cases():
    """(id, arguments, what the test set wants or None, how to read the answer)"""
    import yaml

    def load(name):
        return yaml.safe_load((TESTS / name).read_text(encoding="utf-8"))

    def shown(value):
        if isinstance(value, bool):
            return "true" if value else "false"
        return f'"{value}"' if isinstance(value, str) else str(value)

    out = []
    pipelines = load("pipeline-cases.yaml")
    for i, c in enumerate(pipelines["cases"]):
        args = ["--pipeline", str(TESTS / "pipelines" / f"{c['pipeline']}.yaml"), str(c["input"]),
                "--app", str(c.get("app") or "")] + (["--no-prompts"] if c.get("no_prompts") else []) + ["--quiet", "--vars"]
        want = {"last": str(c["input"] if c["expect"] == "unchanged" else c["expect"]),
                "lines": [f"var   {k} = {shown(v)}" for k, v in (c.get("expect_vars") or {}).items()]}
        out.append((f"pipeline/{i:03d} {c['name']}", args, want))
    for i, c in enumerate(pipelines["refused"]):
        out.append((f"refused/{i:03d} {c['name']}",
                    ["--pipeline", str(TESTS / "pipelines" / "refused" / f"{c['pipeline']}.yaml"), "anything at all",
                     "--app", "", "--quiet"], {"fails": True, "has": str(c.get("expect_problem") or "\0")}))
    for i, line in enumerate((TESTS / "replacement-cases.txt").read_text(encoding="utf-8").splitlines()):
        if line and not line.startswith("#"):
            text, want = line.split("|", 1)
            out.append((f"replacement/{i:03d}", ["--pipeline", str(TESTS / "pipelines" / "replacements.yaml"), text, "--quiet"],
                        {"last": want}))
    for i, c in enumerate(load("dates-cases.yaml")["cases"]):
        out.append((f"dates/{i:03d} {c['name']}",
                    ["--dates", str(c["instruction"]), str(c["input"]), "--quiet", "--lang", "en,fr", "--locale", "en_GB"],
                    None if c.get("known") else {"last": str(c["input"] if c["expect"] == "unchanged" else c["expect"])}))
    for i, c in enumerate(load("word-gate-cases.yaml")["cases"]):
        out.append((f"word-gate/{i:03d} {c['word']}", ["--word-gate", c["word"]] + ([c["term"]] if c.get("term") else []),
                    {"fields": {k: c[k] for k in ("spell", "wordpiece", "possessive", "gate") if c.get(k)}}))
    for i, c in enumerate(json.loads((TESTS / "sentence-case-cases.json").read_text(encoding="utf-8"))):
        out.append((f"sentence-case/{i:03d}", ["--sentence-case", c["text"]], None))
    for name, args in {
        "fusion": ["--fuse-test", "--cases", str(TESTS / "fusion-cases.json")],
        "invented-tail": ["--invented-tail", "--cases", str(TESTS / "invented-tail-cases.yaml")],
        "term-judge v1": ["--term-judge", str(TESTS / "term-judge-prompts.jsonl")],
        "term-judge v2": ["--term-judge", str(TESTS / "term-judge-v2-prompts.jsonl")],
        "term-judge clause cut": ["--term-judge", str(TESTS / "term-judge-clause-cut.jsonl")],
        "judge-memory": ["--judge-memory-replay", str(TESTS / "judge-memory-cases.jsonl")],
        "schema": ["--schema"],
        "envelope-schema": ["--envelope-schema"],
    }.items():
        out.append((f"set/{name}", args, {}))
    out.append(("prompts/term-judge v1", ["--term-judge", str(TESTS / "term-judge-prompts.jsonl"), "--prompts"], None))
    return out


def passed(want, code, out, err):
    if want is None:
        return None
    if want.get("fails"):
        return code != 0 and want["has"] in out + err
    lines = out.split("\n")
    if code != 0:
        return False
    if "last" in want and out.rstrip("\n").split("\n")[-1] != want["last"]:
        return False
    if any(line not in lines for line in want.get("lines", [])):
        return False
    fields = {parts[0]: parts[1] for parts in (line.split() for line in lines) if len(parts) > 1}
    return all(fields.get(k) == v for k, v in want.get("fields", {}).items())


def run(binary, out):
    work = Path(tempfile.mkdtemp(prefix="parrotflow-core-"))
    (work / "clips").mkdir()
    (work / "config.yaml").write_text(
        f"audio:\n  output_dir: '{(work / 'clips').as_posix()}'\ntranscription:\n  enabled: false\n", encoding="utf-8")
    env = dict(os.environ, PARROTFLOW_CONFIG_DIR=str(work))
    # A person's machine does not set it: the app has to.
    env.pop("PYTHONUTF8", None)

    def clean(raw):
        text = raw.decode("utf-8", "replace").replace("\r\n", "\n")
        for path, name in ((ROOT, "<root>"), (work, "<work>")):
            for form in (str(path), path.as_posix(), str(path).replace("\\", "\\\\")):
                text = text.replace(form, name)
        return text

    def call(args, directory=None):
        began = time.perf_counter()
        try:
            done = subprocess.run([str(binary), *args], env=dict(env, PARROTFLOW_CONFIG_DIR=str(directory or work)),
                                  cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
            code, said, err = done.returncode, clean(done.stdout), clean(done.stderr)
        except subprocess.TimeoutExpired:
            code, said, err = "timeout", "", ""
        return code, said, err, round(1000 * (time.perf_counter() - began))

    def one(case):
        name, args, want = case
        code, said, err, ms = call(args)
        return {"id": name, "code": code, "out": said, "err": err[-1500:], "ms": ms, "ok": passed(want, code, said, err)}

    def upgrade(before):
        directory = work / f"upgrade-{before.stem}"
        directory.mkdir()
        shutil.copy(before, directory / "config.yaml")
        wanted = before.with_name(f"{before.stem}.want.yaml")
        code, said, err, ms = call(["--upgrade-config", "--write"], directory)
        got = (directory / "config.yaml").read_bytes()
        want = (wanted if wanted.exists() else before).read_bytes()
        return {"id": f"upgrade-config/{before.stem}", "code": code, "out": got.decode("utf-8", "replace"),
                "err": err[-1500:], "ms": ms, "ok": got == want}

    call(["--schema"])
    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        rows = list(pool.map(one, cases()))
        rows += pool.map(upgrade, sorted(p for p in (TESTS / "upgrade-config").glob("*.yaml") if ".want" not in p.name))
    logged = [clean(p.read_bytes()) for p in (work / "logs").glob("*") if p.is_file()]
    said = Counter(line.split("command: ", 1)[1] for text in logged for line in text.split("\n") if "command: " in line)
    shutil.rmtree(work, ignore_errors=True)
    out.write_text(json.dumps(rows, ensure_ascii=False, indent=1), encoding="utf-8")
    groups = {}
    for row in rows:
        groups.setdefault(row["id"].split("/")[0], []).append(row)
    for name, some in groups.items():
        scored = [r for r in some if r["ok"] is not None]
        print(f"{name:<16}{sum(r['ok'] for r in scored):>4}/{len(scored):<4} as the test set wants"
              + (f", {len(some) - len(scored)} not scored" if len(some) > len(scored) else ""))
    for row in [r for r in rows if r["ok"] is False][:60]:
        tail = (row["err"].strip() or row["out"].strip()).split("\n")[-1]
        print(f"  x {row['id'][:90]} [{row['code']}] {tail[:160]}")
    for line, times in said.most_common(12):
        print(f"  log {times}x {line[:220]}")


def timeless(row):
    return dict(row, out=re.sub(r"(ms = )[\d.]+", r"\1…", row["out"]))


def compare(a, b):
    left, right = ({r["id"]: timeless(r) for r in json.loads(p.read_text(encoding="utf-8"))} for p in (a, b))
    same = [i for i in left if i in right and (left[i]["code"], left[i]["out"]) == (right[i]["code"], right[i]["out"])]
    print(f"{len(same)}/{len(left)} cases: same exit code and same output, byte for byte after line ends")
    for i in left:
        if i in same:
            continue
        if i not in right:
            print(f"  missing {i}")
            continue
        one, two = left[i], right[i]
        print(f"  {i[:100]}: exit {one['code']} / {two['code']}")
        for x, y in list(zip((one["out"] + "\n").split("\n"), (two["out"] + "\n").split("\n"))):
            if x != y:
                print(f"      {a.stem}: {x[:170]}\n      {b.stem}: {y[:170]}")
                break
    sys.exit(len(same) != len(left))


if __name__ == "__main__":
    if sys.argv[1] == "run":
        run(Path(sys.argv[2]).resolve(), Path(sys.argv[3]))
    else:
        compare(Path(sys.argv[2]), Path(sys.argv[3]))
