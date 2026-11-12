"""The reference the Swift path is checked against.

Same weights, same runtime: mlx-lm's own Qwen3 blocks, run to block 24 with
`<|endoftext|>` in front, then the bundled centre of the case's language
subtracted. A disagreement is
Swift's packing and nothing else.

    python scripts/word-vector-reference.py <qwen3-1.7b-base-4bit folder> > tests/word-vector-cases.json
"""
import json
import pathlib
import sys

import mlx.core as mx
import numpy as np
from mlx_lm import load
from mlx_lm.models.base import create_attention_mask
from transformers import AutoTokenizer

LAYER = 24
SINK = 151643
CASES = [
    ("I deploy my app on Vercel.", "Vercel", "en"),
    ("The old house looked ghostly in the fog.", "ghostly", "en"),
    ("I gave to the Red Cross again last year.", "Red Cross", "en"),
    ("Mik is reviewing the pull request this afternoon.", "Mik", "en"),
    ("Zylbersztejn is hard for any decoder to hear.", "Zylbersztejn", "en"),
    ("Let us praise the team for shipping on time.", "praise", "en"),
    ("Nous avons déployé le site sur Vercel ce matin.", "Vercel", "fr"),
]
folder = sys.argv[1]
root = pathlib.Path(__file__).resolve().parent.parent
centres = {lang: np.fromfile(root / f"built-in/data/portrait-centre-{lang}.f32", dtype=np.float32)
           for lang in ("en", "fr")}
m, _ = load(folder)
hf = AutoTokenizer.from_pretrained(folder)
assert hf.convert_tokens_to_ids("<|endoftext|>") == SINK
out = []
for text, word, lang in CASES:
    enc = hf(text, add_special_tokens=False, return_offsets_mapping=True)
    a = text.index(word); b = a + len(word)
    inw = [i for i, (s, e) in enumerate(enc["offset_mapping"]) if s < b and e > a and e > s]
    outw = [i for i in range(len(enc["input_ids"])) if i not in inw]
    h = m.model.embed_tokens(mx.array([[SINK] + enc["input_ids"]]))
    mask = create_attention_mask(h, None)
    for block in m.model.layers[:LAYER]:
        h = block(h, mask, None)
    row = {"sentence": text, "word": word, "lang": lang, "tokens": len(enc["input_ids"])}
    for name, p in (("inside", inw), ("around", outw)):
        v = np.array(h[0, [i + 1 for i in p], :].mean(0).astype(mx.float32)) - centres[lang]
        v = v / np.linalg.norm(v)
        row[name] = {"taken": p, "head": [round(float(x), 4) for x in v[:8]]}
    out.append(row)
print(json.dumps({"model": "bluevisor/Qwen3-1.7B-Base-4bit-mlx", "layer": LAYER, "cases": out}, indent=2))
