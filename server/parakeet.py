#!/usr/bin/env python3
"""Parakeet in ONNX with the numbers the Mac app runs.

    parakeet.py COREML GRAPHS OUT

COREML is the app's model (Preprocessor, Encoder, Decoder and JointDecisionv3
`.mlmodelc`). GRAPHS holds the ONNX export's `encoder-model.onnx`, without its
weights, and `decoder.onnx` and `joint.onnx`. The app's encoder has 64 values per
layer and its sound features are made in 16-bit numbers. Both change words, so
the export's own weights and features are not used.
"""
import re
import sys
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

FLOAT = {"fp16": np.float16, "fp32": np.float32, "int8": np.int8, "uint8": np.uint8}
PLACE = r'offset = tensor<uint64, \[\]>\((\d+)\)'


class Package:
    """The constants of one compiled Core ML model."""

    def __init__(self, folder):
        self.text = (folder / "model.mil").read_text()
        self.data = np.memmap(folder / "weights/weight.bin", np.uint8, "r")
        self.lines = {m[1]: m[0] for m in re.finditer(r"tensor<\w+, \[[^\]]*\]> (\w+) = [^\n]*BLOBFILE[^\n]*", self.text)}

    def blob(self, at, kind):
        head = self.data[at:at + 64].tobytes()
        if int.from_bytes(head[:4], "little") != 0xDEADBEEF:
            raise SystemExit(f"parakeet: no constant at {at}")
        size, start = (int.from_bytes(head[a:a + 8], "little") for a in (8, 16))
        return np.frombuffer(self.data[start:start + size].tobytes(), FLOAT[kind])

    def get(self, name):
        line = self.lines[name]
        kind, shape = re.match(r"tensor<(\w+), \[([\d, ]*)\]>", line).groups()
        shape = [int(n) for n in shape.split(",")]
        places = [int(n) for n in re.findall(PLACE, line)]
        if "constexpr_lut_to_dense" in line:
            packed, table = self.blob(places[0], "uint8"), self.blob(places[1], "fp16")
            bits = int(np.log2(len(table)))
            each = np.unpackbits(packed, bitorder="little")[:int(np.prod(shape)) * bits].reshape(-1, bits)
            return table[(each << np.arange(bits, dtype=np.uint8)).sum(1, dtype=np.uint8)].reshape(shape)
        if "constexpr_affine_dequantize" in line:
            # Names come in the order quantized_data, scale, zero_point.
            data, scale, zero = (self.blob(p, k) for p, k in zip(places, ("int8", "fp16", "int8")))
            axis = int(re.search(r"axis = tensor<int32, \[\]>\((\d+)\)", line)[1])
            wide = [-1 if i == axis else 1 for i in range(len(shape))]
            return ((data.reshape(shape).astype(np.float32) - zero.reshape(wide)) * scale.reshape(wide)).astype(np.float16)
        return self.blob(places[0], kind).reshape(shape)


def features(package, out):
    """The Preprocessor, step by step, rounded to 16 bits after each step."""
    nodes, constants, count = [], [], [0]

    def constant(value, kind=np.float32):
        name = f"c{len(constants)}"
        constants.append(numpy_helper.from_array(np.asarray(value, kind), name))
        return name

    def make(op, *inputs, half=True, **more):
        count[0] += 1
        name = f"n{count[0]}"
        nodes.append(helper.make_node(op, list(inputs), [name], **more))
        if not half:
            return name
        nodes.append(helper.make_node("Cast", [name], [name + "h"], to=TensorProto.FLOAT16))
        nodes.append(helper.make_node("Cast", [name + "h"], [name + "r"], to=TensorProto.FLOAT))
        return name + "r"

    ints = lambda *v: constant(v, np.int64)  # noqa: E731
    sound = make("Identity", "waveforms")
    first = make("Slice", sound, ints(0), ints(1), ints(1), half=False)
    now, before = make("Slice", sound, ints(1), ints(1 << 40), ints(1), half=False), make("Slice", sound, ints(0), ints(-1), ints(1), half=False)
    sharp = make("Sub", now, make("Mul", before, constant(np.float16(float.fromhex("0x1.f0cp-1")))))
    wave = make("Unsqueeze", make("Concat", first, sharp, half=False, axis=1), ints(1), half=False)
    wave = make("Pad", wave, ints(0, 0, 256, 0, 0, 256), half=False)
    power = None
    for name in ("expand_dims_3_to_fp16_quantized", "expand_dims_4_to_fp16_quantized"):
        part = make("Conv", wave, constant(package.get(name)), strides=[160])
        part = make("Mul", part, part)
        power = part if power is None else make("Add", power, part)
    # The app rounds each product, not only their sum. Faint sounds are below the smallest 16-bit number, so this moves whole bands.
    filters = package.get("const_6_to_fp16_quantized")[0].astype(np.float32)
    band, tone = np.nonzero(filters)
    parts = make("Mul", make("Gather", power, ints(*tone), half=False, axis=1), constant(filters[band, tone][None, :, None]))
    mel = make("MatMul", constant((band[None] == np.arange(128)[:, None])[None]), parts)
    mel = make("Add", mel, constant(2.0 ** -24))
    mel = make("Log", mel)
    length = make("Add", make("Div", "waveforms_lens", ints(160), half=False), ints(1), half=False)
    frames = make("Squeeze", make("Slice", make("Shape", mel, half=False), ints(2), ints(3), half=False), half=False)
    steps = make("Range", constant(0, np.int64), frames, constant(1, np.int64), half=False)
    real = make("Unsqueeze", make("Less", steps, length, half=False), ints(0, 1), half=False)
    zero, each = constant(0.0), make("Unsqueeze", make("Cast", length, half=False, to=TensorProto.FLOAT), ints(0, 1), half=False)
    mean = make("Div", make("ReduceSum", make("Where", real, mel, zero, half=False), ints(2), keepdims=1), each)
    apart = make("Sub", mel, mean)
    inside = make("Where", real, apart, zero, half=False)
    spread = make("ReduceSum", make("Mul", inside, inside), ints(2), keepdims=1)
    spread = make("Sqrt", make("Div", spread, make("Sub", each, constant(1.0))))
    made = make("Div", apart, make("Add", spread, constant(np.float16(float.fromhex("0x1.5p-17")))))
    nodes.append(helper.make_node("Where", [real, made, zero], ["features"]))
    nodes.append(helper.make_node("Identity", [length], ["features_lens"]))
    value = helper.make_tensor_value_info
    graph = helper.make_graph(
        nodes, "features", [value("waveforms", TensorProto.FLOAT, [1, "samples"]), value("waveforms_lens", TensorProto.INT64, [1])],
        [value("features", TensorProto.FLOAT, [1, 128, "frames"]), value("features_lens", TensorProto.INT64, [1])], constants)
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 17)], ir_version=8)
    onnx.checker.check_model(model)
    onnx.save(model, out)


def encoder(package, graph_file, out):
    model = onnx.load(graph_file, load_external_data=False)
    graph = model.graph
    named = {i.name: i for i in graph.initializer}
    made = {}
    for name in named:
        if not name.startswith("encoder.") or name == "encoder.pos_enc.pe":
            continue
        if "depthwise_conv" in name:
            layer = int(name.split(".")[2])
            made[name] = package.get(f"const_{249 + 2 * layer}_to_fp16" if name.endswith("_bias") else f"const_{248 + 2 * layer}_to_fp16_palettized")
        else:
            here = "module_" + name.removeprefix("encoder.").replace(".", "_") + "_to_fp16"
            made[name] = package.get(here if here in package.lines else here + "_palettized")
    # Nine products by a weight per layer, in the order the layer runs them.
    products = [n for n in graph.node if n.op_type == "MatMul" and n.input[1] in named]
    order = ["feed_forward1_linear1", "feed_forward1_linear2", *(f"self_attn_linear_{x}" for x in ("q", "k", "v", "pos", "out")),
             "feed_forward2_linear1", "feed_forward2_linear2"]
    assert len(products) == 1 + 24 * 9
    made[products[0].input[1]] = package.get("module_pre_encode_out_weight_to_fp16_palettized").T
    positions = re.findall(r"y = (op_\d+_to_fp16_palettized)", package.text)
    assert len(positions) == 24
    drop, first = [], None
    for k, node in enumerate(products[1:]):
        layer, name = k // 9, order[k % 9]
        if name.endswith("_pos"):
            drop.append((layer, node))
        else:
            made[node.input[1]] = package.get(f"module_layers_{layer}_{name}_weight_to_fp16_palettized").T
    # The app keeps the 375 position vectors of its window ready, per layer. A shorter sound takes the middle ones.
    after = {i: n for n in graph.node for i in n.input}
    steps = products[1].input[0]
    extra = [("w_axis", [3]), ("w_all", [188]), ("w_two", [187]), ("w_one", [1])]
    graph.initializer.extend(numpy_helper.from_array(np.array(v, np.int64), n) for n, v in extra)
    sizes = [helper.make_node("Shape", [steps], ["w_steps"], start=1, end=2),
             helper.make_node("Sub", ["w_all", "w_steps"], ["w_from"]), helper.make_node("Add", ["w_two", "w_steps"], ["w_to"])]
    gone = set()
    for layer, node in drop:
        view = after[node.output[0]]
        turn = after[view.output[0]]
        assert (view.op_type, turn.op_type) == ("Reshape", "Transpose")
        graph.initializer.append(numpy_helper.from_array(package.get(positions[layer]).astype(np.float32), f"w_{layer}"))
        sizes.append(helper.make_node("Slice", [f"w_{layer}", "w_from", "w_to", "w_axis", "w_one"], [turn.output[0]], name=f"positions_{layer}"))
        gone |= {node.name, view.name, turn.name}
        del named[node.input[1]]
        graph.initializer.remove(next(i for i in graph.initializer if i.name == node.input[1]))
    kept = [n for n in graph.node if n.name not in gone]
    at = next(i for i, n in enumerate(kept) if steps in n.output) + 1
    del graph.node[:]
    graph.node.extend(kept[:at] + sizes + kept[at:])
    # What only the dropped nodes read.
    while True:
        read = {i for n in graph.node for i in n.input} | {o.name for o in graph.output}
        idle = [n for n in graph.node if not any(o in read for o in n.output)]
        if not idle:
            break
        for node in idle:
            graph.node.remove(node)
    for each in [i for i in graph.initializer if i.name not in read]:
        graph.initializer.remove(each)
    for each in graph.initializer:
        if each.name in made:
            value = made[each.name]
            assert list(value.shape) == list(each.dims), (each.name, value.shape, list(each.dims))
            each.CopyFrom(numpy_helper.from_array(np.ascontiguousarray(value, np.float32), each.name))
        elif each.data_location == TensorProto.EXTERNAL:
            raise SystemExit(f"parakeet: the app's model has nothing for {each.name}")
    del graph.value_info[:]
    # onnx adds to a file that is there.
    out.with_name("encoder.bin").unlink(missing_ok=True)
    onnx.save(model, out, save_as_external_data=True, location="encoder.bin", size_threshold=1024)


def small(package, graph_file, out):
    """Decoder and joint: the app's numbers are the export's, rounded to 16 bits."""
    model = onnx.load(graph_file)
    ours = np.sort(np.concatenate([package.get(name).ravel() for name in package.lines if "fp16" in package.lines[name][:12]]).astype(np.float32))
    for each in model.graph.initializer:
        value = numpy_helper.to_array(each)
        if value.dtype == np.float32 and value.size > 64:
            half = value.astype(np.float16).astype(np.float32)
            at = np.clip(np.searchsorted(ours, half.ravel()), 0, len(ours) - 1)
            if (same := (ours[at] == half.ravel()).mean()) < 0.99:
                raise SystemExit(f"parakeet: {each.name} is not the app's ({same:.0%})")
            each.CopyFrom(numpy_helper.from_array(half, each.name))
    onnx.save(model, out)


def convert(coreml, graphs, out):
    out.mkdir(parents=True, exist_ok=True)
    features(Package(coreml / "Preprocessor.mlmodelc"), out / "nemo128.onnx")
    encoder(Package(coreml / "Encoder.mlmodelc"), graphs / "encoder-model.onnx", out / "encoder.onnx")
    small(Package(coreml / "Decoder.mlmodelc"), graphs / "decoder.onnx", out / "decoder.onnx")
    small(Package(coreml / "JointDecisionv3.mlmodelc"), graphs / "joint.onnx", out / "joint.onnx")


if __name__ == "__main__":
    convert(*map(Path, sys.argv[1:4]))
