"""The app's term judge, a LoRA adapter, as llama.cpp reads one.

    judge_gguf.py ADAPTERS.safetensors OUT.gguf
"""
import json
import re
import sys

import gguf
import numpy as np

PARTS = {
    "self_attn.q_proj": "attn_q", "self_attn.k_proj": "attn_k", "self_attn.v_proj": "attn_v", "self_attn.o_proj": "attn_output",
    "mlp.gate_proj": "ffn_gate", "mlp.up_proj": "ffn_up", "mlp.down_proj": "ffn_down",
}
SCALE = 20.0

raw = open(sys.argv[1], "rb").read()
size = int.from_bytes(raw[:8], "little")
heads = json.loads(raw[8:8 + size])
heads.pop("__metadata__", None)
w = gguf.GGUFWriter(sys.argv[2], "qwen3")
w.add_type(gguf.GGUFType.ADAPTER)
w.add_string(gguf.Keys.Adapter.TYPE, "lora")
for name, head in sorted(heads.items()):
    layer, part, side = re.fullmatch(r"model\.layers\.(\d+)\.(.+)\.(lora_[ab])", name).groups()
    start, end = (8 + size + at for at in head["data_offsets"])
    # MLX multiplies from the other side.
    value = np.frombuffer(raw[start:end], np.float32).reshape(head["shape"]).T
    if side == "lora_a":
        rank = value.shape[0]
    w.add_tensor(f"blk.{layer}.{PARTS[part]}.weight.{side}", np.ascontiguousarray(value))
# llama.cpp divides by the rank, MLX does not.
w.add_float32(gguf.Keys.Adapter.LORA_ALPHA, SCALE * rank)
w.write_header_to_file()
w.write_kv_data_to_file()
w.write_tensors_to_file()
w.close()
