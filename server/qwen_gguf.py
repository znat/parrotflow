"""Rewrite the app's Qwen3 1.7B 4-bit file for llama.cpp. No value changes.

    qwen_gguf.py MLX_FOLDER OUT.gguf

MLX keeps 4-bit numbers in groups of 64 with a scale and an offset. GGUF's Q4_1
keeps them in groups of 32 with the same two, so each group is written twice.
"""
import json
import sys
from pathlib import Path

import gguf
import numpy as np

folder, out = Path(sys.argv[1]), sys.argv[2]
config = json.loads((folder / "config.json").read_text())
assert config["quantization"] == {"group_size": 64, "bits": 4, "mode": "affine"}

raw = np.memmap(folder / "model.safetensors", mode="r", dtype=np.uint8)
size = int(raw[:8].view("<u8")[0])
heads = json.loads(bytes(raw[8:8 + size]))
heads.pop("__metadata__", None)


def tensor(name):
    head = heads[name]
    start, end = (8 + size + at for at in head["data_offsets"])
    data = np.array(raw[start:end])
    if head["dtype"] == "BF16":
        return (data.view("<u2").astype(np.uint32) << 16).view(np.float32).reshape(head["shape"])
    return data.view({"F16": "<f2", "F32": "<f4", "U32": "<u4"}[head["dtype"]]).reshape(head["shape"])


lost = {"scales": 0.0, "biases": 0.0}


def q4_1(name):
    packed = tensor(f"{name}.weight").view(np.uint8)
    rows = packed.shape[0]
    values = np.stack([packed & 15, packed >> 4], -1).reshape(rows, -1, 32)
    block = np.zeros((rows, values.shape[1]), dtype=[("d", "<f2"), ("m", "<f2"), ("q", "u1", 16)])
    for field, part in (("d", "scales"), ("m", "biases")):
        exact = np.repeat(tensor(f"{name}.{part}").astype(np.float32), 2, axis=1)
        block[field] = exact
        lost[part] = max(lost[part], float(np.abs(block[field] - exact).max()))
    block["q"] = values[..., :16] | values[..., 16:] << 4
    return block.view(np.uint8).reshape(rows, -1)


w = gguf.GGUFWriter(out, "qwen3")
w.add_block_count(config["num_hidden_layers"])
w.add_context_length(config["max_position_embeddings"])
w.add_embedding_length(config["hidden_size"])
w.add_feed_forward_length(config["intermediate_size"])
w.add_head_count(config["num_attention_heads"])
w.add_head_count_kv(config["num_key_value_heads"])
w.add_key_length(config["head_dim"])
w.add_value_length(config["head_dim"])
w.add_rope_freq_base(config["rope_theta"])
w.add_layer_norm_rms_eps(config["rms_norm_eps"])
w.add_file_type(gguf.LlamaFileType.MOSTLY_Q4_1)

vocab = json.loads((folder / "tokenizer.json").read_text())
words = {at: word for word, at in vocab["model"]["vocab"].items()}
added = {each["id"]: each for each in vocab["added_tokens"]}
names, kinds = [], []
for at in range(config["vocab_size"]):
    if at in added:
        names.append(added[at]["content"])
        kinds.append(gguf.TokenType.CONTROL if added[at]["special"] else gguf.TokenType.USER_DEFINED)
    else:
        names.append(words.get(at, f"[PAD{at}]"))
        kinds.append(gguf.TokenType.NORMAL if at in words else gguf.TokenType.UNUSED)
merges = [each if isinstance(each, str) else " ".join(each) for each in vocab["model"]["merges"]]
w.add_tokenizer_model("gpt2")
w.add_tokenizer_pre("qwen2")
w.add_token_list(names)
w.add_token_types(kinds)
w.add_token_merges(merges)
w.add_eos_token_id(config["eos_token_id"])
w.add_add_bos_token(False)

PARTS = {
    "self_attn.q_proj": "attn_q", "self_attn.k_proj": "attn_k", "self_attn.v_proj": "attn_v",
    "self_attn.o_proj": "attn_output", "self_attn.q_norm": "attn_q_norm", "self_attn.k_norm": "attn_k_norm",
    "mlp.gate_proj": "ffn_gate", "mlp.up_proj": "ffn_up", "mlp.down_proj": "ffn_down",
    "input_layernorm": "attn_norm", "post_attention_layernorm": "ffn_norm",
}
places = {"model.embed_tokens": "token_embd", "model.norm": "output_norm"}
for layer in range(config["num_hidden_layers"]):
    places |= {f"model.layers.{layer}.{a}": f"blk.{layer}.{b}" for a, b in PARTS.items()}
left = set(heads)
for source, target in places.items():
    left -= {f"{source}.{part}" for part in ("weight", "scales", "biases")}
    if f"{source}.scales" in heads:
        w.add_tensor(f"{target}.weight", q4_1(source), raw_dtype=gguf.GGMLQuantizationType.Q4_1)
    else:
        w.add_tensor(f"{target}.weight", tensor(f"{source}.weight").astype(np.float32))
assert not left, f"not written: {sorted(left)[:5]}"
w.write_header_to_file()
w.write_kv_data_to_file()
w.write_tensors_to_file()
w.close()
print(out, Path(out).stat().st_size, "largest rounding", lost)
