#!/usr/bin/env python3
"""Score `model_names` against cases.yaml, from the tree.

    ./score.py
    ./score.py --verbose      # and show the passing cases

`ParrotFlow --eval model_names` scores the copy the app resolves from the
config. No model call in this file.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit("pip install pyyaml")

from model_names import rewrite

HERE = Path(__file__).resolve().parent


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verbose", action="store_true", help="show passing cases")
    args = parser.parse_args()

    cases = yaml.safe_load((HERE / "cases.yaml").read_text())["cases"]
    keeps = [c for c in cases if "expect" not in c]
    changed = kept = 0
    for case in cases:
        want = case.get("expect", case["input"])
        got, names, _ = rewrite(case["input"])
        if got != want:
            print(f"  ✗ {case['input']}\n      got   {got}\n      want  {want}")
            continue
        if "protected" in case and "; ".join(names) != case["protected"]:
            print(f"  ✗ {case['input']}\n      protected  {'; '.join(names)!r}\n      want       {case['protected']!r}")
            continue
        changed += "expect" in case
        kept += "expect" not in case
        if args.verbose:
            print(f"  ✓ {case['input']}")

    print(f"  model_names   {changed + kept}/{len(cases)}   change {changed}/{len(cases) - len(keeps)}"
          f"   keep {kept}/{len(keeps)}")
    sys.exit(0 if changed + kept == len(cases) else 1)


if __name__ == "__main__":
    main()
