#!/usr/bin/env python3
"""Put one released version of the app's own code into a package that builds on Linux.

    server/assemble.py APP_SOURCE OUT

APP_SOURCE is a checkout of this repository at the version to serve. The text
code comes from it as `windows-core/assemble.py` cuts it, and `Transcriber.swift`
comes whole but for what fetches models. FluidAudio's Parakeet code is fetched at
the version that release was built with. `Modules/` and `Shims/` stand in for
Apple's frameworks.
"""
import hashlib
import io
import json
import re
import shutil
import sys
import tarfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "windows-core"))
import assemble as core  # noqa: E402

LLAMA = "b13733"
LLAMA_HEADERS = {
    "include/llama.h": "4d2c00a800b151d3a34c0103a13a20c21f884b5fa22cd6df9b44a1f9e9bb4914",
    "ggml/include/ggml.h": "08e576b8622d7b44f1c790ff0b64caa986c557e977c350a9e9df999ecd1ac159",
    "ggml/include/ggml-alloc.h": "d759012aa9a7ec0bc9b23a690d17bb42d56d839b2131d7ac3e65d45f764eac84",
    "ggml/include/ggml-backend.h": "9c6ae50c00c698b4433166dc2e938863c84245a57ab2db4c99601466d8b80482",
    "ggml/include/ggml-cpu.h": "316279e004cdeb8e6ef78599acb602bf79a8abdf897fed9fd1914808c1518c6e",
    "ggml/include/ggml-opt.h": "3586de1bc8a934b5c72339e2b6937b0641e8f149b512231e666f67de0736eea2",
    "ggml/include/gguf.h": "108cb431b4e2c04e1ff1f1f21a8588a019da7d1f24ceca610d0d1ff0e24769fa",
}

# sha256 of each FluidAudio archive this has been checked with.
FLUID = {"0.18.2": "62dc71fece377a5ac59a3746cd2b5415860922bdd03fe090ae545a629d2c83e7"}
FLUID_FILES = """
ASR/Parakeet/AsrTypes ASR/Parakeet/SlidingWindow/TDT/AsrManager ASR/Parakeet/SlidingWindow/TDT/AsrManager+Pipeline
ASR/Parakeet/SlidingWindow/TDT/AsrManager+TokenProcessing ASR/Parakeet/SlidingWindow/TDT/AsrManager+Transcription
ASR/Parakeet/SlidingWindow/TDT/ChunkProcessor ASR/Parakeet/SlidingWindow/TDT/DualDecodeArbitration
ASR/Parakeet/SlidingWindow/TDT/Decoder/* Shared/ASRConstants Shared/AudioSampleSource Shared/MLArrayCache
Shared/MLMultiArray+Extensions Shared/PerformanceMetrics Shared/ProgressEmitter Shared/TokenLanguageFilter
VAD/VadTypes VAD/VadManager+SpeechSegmentation ASR/Parakeet/TokenDeduplication/*
""".split()

# Declarations of Transcriber.swift that fetch a model or need Core Audio. Shims/Models.swift has the few that are called.
FETCHES = """
speechDownload voiceDownload loadingModels loadModels discardSpeechModel discardVoiceDetector loadVad
lastReportedPercent reportDownload soundModelFetch warmSoundModel reportSoundModel finishSoundModel
restoreStatusIfIdle read
""".split()

# (file, text in the app, text on the server). `signal` in `serve` stands for F_SETNOSIGPIPE.
CHANGES = [
    ("TopKPlaces", """        let file = try AVAudioFile(forReading: audio)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
""", """        let samples = Wav.samples(audio) ?? []
        let seconds = Double(samples.count) / 16_000
"""),
    ("TopKPlaces", "        let samples = try AudioConverter().resampleAudioFile(audio)\n", ""),
    ("PythonRunner", "            _ = fcntl(requests.fileDescriptor, F_SETNOSIGPIPE, 1)\n", ""),
    ("PythonRunner", "Darwin.kill(pid, signal)", "_ = PosixKill.send(pid, signal)"),
]
# (file, declaration, what stands for it on Linux)
LINUX = [
    ("Config", "FileWatcher", ""),
    ("ParserCommand", "memory", "    private static func memory() -> (footprint: Double, peak: Double) { LinuxMemory.now() }"),
    ("PythonRunner", "residentBytes", "        var residentBytes: UInt64 { LinuxMemory.resident(of: pid) }"),
]


def without(text, name):
    """`text` minus one declaration and the comment above it. A type that ends in
    `?` takes the next line along."""
    piece, end = core.cut(text, name)
    start = text.index(piece)
    while True:
        above = text.rfind("\n", 0, start - 1) + 1
        if not text[above:start].strip().startswith(("///", "//", "@")):
            break
        start = above
    return text[:start] + text[text.index(piece) + len(piece):]


def swap(text, old, new, where):
    if text.count(old) != 1:
        raise SystemExit(f"assemble: {where} no longer has: {old.strip().splitlines()[0]}")
    return text.replace(old, new)


def get(url, digest):
    with urllib.request.urlopen(url, timeout=120) as page:
        data = page.read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"assemble: {url} is not the file this was written for")
    return data


def transcriber(app):
    text = (app / "Transcriber.swift").read_text(encoding="utf-8").replace("import AVFoundation\n", "")
    for name in FETCHES:
        text = without(text, name)
    return text


def fluid(version, out):
    if version not in FLUID:
        raise SystemExit(f"assemble: FluidAudio {version} has not been checked; add it to FLUID")
    data = get(f"https://github.com/FluidInference/FluidAudio/archive/refs/tags/v{version}.tar.gz", FLUID[version])
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for each in archive:
            path = each.name.split("/", 1)[-1]
            if each.isfile() and (path.startswith("Sources/FluidAudio/") or path == "LICENSE"):
                files[path] = archive.extractfile(each).read()
    prefix = "Sources/FluidAudio/"
    wanted = []
    for name in FLUID_FILES:
        found = [p for p in files if re.fullmatch(re.escape(prefix + name).replace(r"\*", "[^/]*") + r"\.swift", p)]
        if not found:
            raise SystemExit(f"assemble: FluidAudio {version} has no {name}")
        wanted += found
    for path in wanted:
        text = files[path].decode()
        for module in ("AVFoundation", "OSLog"):
            text = re.sub(rf"^import {module}$", "", text, flags=re.M)
        if path.endswith("/AsrManager.swift"):
            text = without(text, "audioConverter")
            at = text.index("        _ audioBuffer: AVAudioPCMBuffer")
            start = text.rfind("    public func transcribe(", 0, at)
            text = text[:start] + text[core.end_of(text, start):]
            at = text.index("        _ url: URL, decoderState")
            start = text.rfind("    public func transcribe(", 0, at)
            text = text[:start] + text[core.end_of(text, start):]
            text = without(text, "transcribeDiskBacked")
        (out / f"{Path(path).stem}.swift").write_text(text, encoding="utf-8")
    models = files[prefix + "ASR/Parakeet/SlidingWindow/TDT/AsrModels.swift"].decode()
    pieces = [without(core.cut(models, "AsrModelVersion")[0], "repo")]
    cut = core.cut(models, "AsrModels")[0]
    pieces += [without(without(cut, "requiredModelNames"), "logger"), core.cut(models, "EncoderLadderFunction")[0]]
    words = files[prefix + "ASR/Parakeet/SlidingWindow/CustomVocabulary/Rescorer/VocabularyRescorer+Utilities.swift"].decode()
    pieces += [core.cut(words, name)[0] for name in ("isWordBoundary", "stripWordBoundaryPrefix")]
    (out / "AsrModels+cut.swift").write_text("@preconcurrency import CoreML\nimport Foundation\n\n" + "\n\n".join(pieces) + "\n")
    (out / "LICENSE.FluidAudio").write_bytes(files["LICENSE"])
    return len(wanted)


def main():
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    app = source / "Sources/ParrotFlow"
    core.ROOT, core.APP = source, app
    # A release older or newer than the Windows list has files it lacks.
    core.FILES = [name for name in core.FILES if (app / f"{name}.swift").exists()]
    core.FILES += [name for name in ("PythonRunner", "TopKPlaces") if (app / f"{name}.swift").exists()]
    core.SLICES = {name: parts for name, parts in core.SLICES.items()
                   if (app / f"{name}.swift").exists() and name not in ("Transcriber", "TopKPlaces")}
    core.DROP_IMPORTS = {"AppKit", "Darwin", "AVFoundation"}
    if "static func name(" not in (app / "KeyCodes.swift").read_text(encoding="utf-8"):
        core.SLICES["KeyCodes"] = [(core.SLICES["KeyCodes"][0][0], "table code carbonModifiers displayString")]
    core.WINDOWS = []
    core.MAC_ONLY = {}
    core.HERE = HERE
    # Shims and modules shared with Windows are copied in first, so that both builds keep one copy.
    stage = out / "stage"
    if stage.exists():
        shutil.rmtree(stage)
    shutil.copytree(HERE / "Shims", stage / "Shims")
    windows = HERE.parent / "windows-core"
    for name in ("Platform", "Text", "KeyConstants"):
        shutil.copy(windows / f"Shims/{name}.swift", stage / "Shims")
    # Foundation on Linux lacks the same two things: splitting into sentences, and finding dates.
    text = stage / "Shims/Text.swift"
    text.write_text(text.read_text(encoding="utf-8").replace("#if os(Windows)", "#if os(Linux)"), encoding="utf-8")
    shutil.copytree(HERE / "Modules", stage / "Modules")
    for name in ("COrt", "OnnxRuntime", "CryptoKit", "MLXLMCommon", "Accelerate"):
        shutil.copytree(windows / "Modules" / name, stage / "Modules" / name, dirs_exist_ok=True)
    shutil.copy(HERE / "Package.swift", stage / "Package.swift")
    version = next(each["state"]["version"] for each in json.loads((source / "Package.resolved").read_text())["pins"]
                   if each["identity"] == "fluidaudio")
    count = fluid(version, stage / "Modules/FluidAudio")
    for name, digest in LLAMA_HEADERS.items():
        data = get(f"https://raw.githubusercontent.com/ggml-org/llama.cpp/{LLAMA}/{name}", digest)
        (stage / "Modules/CLlama" / Path(name).name).write_bytes(data)
    core.HERE = stage
    if (out / "built-in").exists():
        shutil.rmtree(out / "built-in")
    sys.argv = ["assemble", str(out)]
    core.main()

    target = out / "Sources/ParrotFlow"
    (target / "Transcriber.swift").write_text(transcriber(app), encoding="utf-8")
    for name, old, new in CHANGES:
        file = target / f"{name}.swift"
        file.write_text(swap(file.read_text(encoding="utf-8"), old, new, name), encoding="utf-8")
    for name, declaration, instead in LINUX:
        file = target / f"{name}.swift"
        text = file.read_text(encoding="utf-8")
        piece, _ = core.cut(text, declaration)
        file.write_text(text.replace(piece, f"#if os(Linux)\n{instead}\n#else\n{piece}\n#endif"), encoding="utf-8")
    start = target / "main.swift"
    text = start.read_text(encoding="utf-8")
    at = text.index("if let at = arguments.firstIndex(of: \"--dictate\")")
    text = text[:at] + 'if arguments.contains("--serve") { exit(ServeCommand.run()) }\n\n' + text[text.index("print(\"not in this build"):]
    start.write_text(text, encoding="utf-8")
    shutil.rmtree(stage)
    print(f"FluidAudio {version}: {count} files whole")


if __name__ == "__main__":
    main()
