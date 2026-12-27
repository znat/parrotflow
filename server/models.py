"""Fetch the public models the server needs, at pinned versions.

    models.py OUT [--parakeet app|int8]

Leaves OUT/{parakeet,syrinx}/, OUT/silero_vad.onnx, OUT/qwen.gguf and
OUT/judge.gguf. `app` has the numbers the Mac app runs and takes 4 GB. `int8`
takes 2 GB, is a little faster, and hears a few words differently.
"""
import argparse
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

HUB = "https://huggingface.co/{}/resolve/{}/{}"
PARAKEET = ("istupakov/parakeet-tdt-0.6b-v3-onnx", "14bad591109f9512ad41f964d38c55b3c5d4a67e")
PARAKEET_APP = ("FluidInference/parakeet-tdt-0.6b-v3-coreml", "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe")
SYRINX = ("znaat/parrotflow-syrinx-onnx", "f9a11de1f782417ee9acd9cee03ad80b09d8ba33")
TOKENIZER = ("znaat/parrotflow-syrinx-coreml", "fcf309cf35dad30cbbb92ddfb3f3c09a5961fd87")
# The revision v0.21.0 pins.
JUDGE = ("znaat/parrotflow-term-judge", "36b95c4ada566556cd1a39e16be285c5eba30a80")
QWEN = ("bluevisor/Qwen3-1.7B-Base-4bit-mlx", "d12621072e81eb70d6ba1f01583141785c74fa6a")
SILERO = "https://raw.githubusercontent.com/snakers4/silero-vad/v6.2.1/src/silero_vad/data/silero_vad.onnx"


def fetch(url, to):
    if not to.exists():
        to.parent.mkdir(parents=True, exist_ok=True)
        part = to.with_name(to.name + ".part")
        for wait in (5, 20, 60, None):
            try:
                urllib.request.urlretrieve(url, part)
                break
            except OSError:
                if wait is None:
                    raise
                time.sleep(wait)
        part.rename(to)
    return to


def split_decoder(path, out):
    """The export has decoder and joint in one graph. The app calls them apart."""
    import onnx
    from onnx.utils import Extractor

    model = onnx.load(path)
    state = next(n.input[0] for n in model.graph.node if n.name == "/joint/Transpose_1")
    model.graph.value_info.append(onnx.helper.make_tensor_value_info(state, onnx.TensorProto.FLOAT, ["time", "batch", 640]))
    parts = Extractor(model)
    for name, inputs, outputs in (
        ("decoder", ["targets", "input_states_1", "input_states_2"], [state, "output_states_1", "output_states_2"]),
        ("joint", ["encoder_outputs", state], ["outputs"]),
    ):
        graph = parts.extract_model(inputs, outputs)
        for node in graph.graph.node:
            node.input[:] = ["decoder" if n == state else n for n in node.input]
            node.output[:] = ["decoder" if n == state else n for n in node.output]
        for each in [*graph.graph.input, *graph.graph.output]:
            each.name = "decoder" if each.name == state else each.name
        onnx.checker.check_model(graph)
        onnx.save(graph, out / f"{name}.onnx")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--parakeet", choices=["app", "int8"], default="app")
    args = parser.parse_args()
    out, speech = args.out, args.out / "parakeet"
    tail = ".int8.onnx" if args.parakeet == "int8" else ".onnx"
    hub = lambda model, name: HUB.format(*model, name)  # noqa: E731

    fetch(hub(PARAKEET, "vocab.txt"), speech / "vocab.txt")
    if not (speech / "joint.onnx").exists():
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            graphs = folder / "graphs" if args.parakeet == "app" else speech
            graphs.mkdir(parents=True, exist_ok=True)
            if args.parakeet == "app":
                import parakeet

                fetch(hub(PARAKEET, "encoder-model.onnx"), graphs / "encoder-model.onnx")
                for part in ("Preprocessor", "Encoder", "Decoder", "JointDecisionv3"):
                    for name in ("model.mil", "weights/weight.bin"):
                        fetch(hub(PARAKEET_APP, f"{part}.mlmodelc/{name}"), folder / f"app/{part}.mlmodelc" / name)
            else:
                fetch(hub(PARAKEET, "nemo128.onnx"), speech / "nemo128.onnx")
                fetch(hub(PARAKEET, "encoder-model.int8.onnx"), speech / "encoder.onnx")
            split_decoder(fetch(hub(PARAKEET, "decoder_joint-model" + tail), folder / "both.onnx"), graphs)
            if args.parakeet == "app":
                parakeet.convert(folder / "app", graphs, speech)

    for name in ("parse.onnx", "ner.onnx", "weights.bin"):
        fetch(hub(SYRINX, name), out / "syrinx" / name)
    fetch(hub(TOKENIZER, "tokenizer.json"), out / "syrinx/tokenizer.json")
    fetch(SILERO, out / "silero_vad.onnx")
    if not (out / "qwen.gguf").exists():
        with tempfile.TemporaryDirectory() as folder:
            for name in ("config.json", "model.safetensors", "tokenizer.json"):
                fetch(hub(QWEN, name), Path(folder) / name)
            subprocess.run([sys.executable, Path(__file__).with_name("qwen_gguf.py"), folder, out / "qwen.gguf"], check=True)
    if not (out / "judge.gguf").exists():
        with tempfile.TemporaryDirectory() as folder:
            weights = fetch(hub(JUDGE, "adapters.safetensors"), Path(folder) / "adapters.safetensors")
            subprocess.run([sys.executable, Path(__file__).with_name("judge_gguf.py"), weights, out / "judge.gguf"], check=True)
    for each in sorted(out.rglob("*")):
        if each.is_file():
            print(f"{each.stat().st_size / 1e6:8.1f} MB  {each.relative_to(out)}")


if __name__ == "__main__":
    main()
