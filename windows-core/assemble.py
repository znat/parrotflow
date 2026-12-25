#!/usr/bin/env python3
"""Copy the app's portable text code into a package that builds without Apple frameworks.

    windows-core/assemble.py OUT

Whole files are copied as they are, minus the imports in DROP_IMPORTS. From a
Mac-only file only the declarations named in SLICES are taken. `Shims/` answers
for the rest: no model is loaded, no screen is read.
"""
import hashlib
import re
import shutil
import sys
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
APP = ROOT / "Sources" / "ParrotFlow"

FILES = """
Capability WordVectorCommand Router CommandRunner Condition Config ConfigEdit ConfigEditTestCommand ConfigMigration ConfigSchema
ConfigWriter ContextSpelling DateRewriter DatesCommand DictationLanguage EnvelopeSchema ExpectedSpelling
FuseTestCommand InventedTailCommand JudgeMemory JudgeMemoryReplayCommand LLM LocalLLM Log ModelSpec
OpenPlaces OrdinaryLeave OrdinaryLeaveCommand Parser ParserCommand ParserTree Phonemes Pipeline PipelineCommand PromptRunner
ReadingsField ReplaceCommand Replacements RouteTestCommand ScalarBPE SchemaCommand Scope SentenceCaseCommand
SentenceJoin SlotGate SoundGroup SyrinxParser Tagger Template TermJudge TermJudgeCommand TermPortrait TermUses Trace
TranscriptFusion TransformNeeds TransformFolder UpgradeConfigCommand Vocabulary VocabularyEdit VocabularyPacks VocabularyPass
VoicePrompt WordGateCommand WordKind WordPieces WordSplit WordVectors
""".split()

DROP_IMPORTS = {"AppKit", "Darwin"}

# file: [(type the declarations sit in, or None at top level, how the wrapper opens, names)]
SLICES = {
    "AppVariant": [("enum AppVariant", "isDev displayName configDirectory logFileName supportDirectory defaultHotkey buildStamp")],
    "CheckConfigCommand": [("enum CheckConfigCommand", "describe")],
    "ClaudeHooksCommand": [("enum ClaudeHooksCommand", "shown")],
    "ClaudeVoice": [("extension CodingAgent", "hookEvents defaultFolders")],
    "CohereOpinion": [("enum CohereOpinion", "Reading")],
    "Context": [("enum Context", "Capture Walked Declined maxChars")],
    "ContextIdentity": [("enum ContextIdentity", "defaultPrimary normalised")],
    "InputBox": [("enum InputBox", "Capture Declined Press pressLock presses capture beginPress forget")],
    "KeyCodes": [("enum KeyCodes", "table name code carbonModifiers displayString")],
    "SentenceProbeCommand": [("enum SentenceProbeCommand", "found")],
    "SentenceReadings": [("extension SentenceReadings", "join enders radius Reading Score readings build")],
    "SentenceReadings+Judge": [("extension SentenceReadings", "judgeFormat")],
    "SentenceReadings+Vectors": [("extension SentenceReadings", "Pooled")],
    "TopKPlaces": [("enum TopKPlaces", "Place heard ownTerms parts")],
    "Transcriber": [("enum Transcriber", "sampleRate SpeechGate inventedTailMargin inventedTailConfidence sameTimeSeconds"
                     " sameTime inventedTail withoutInventedTail trimmedText confidence() loneYeahConfidence decodedOnlyYeah decodedNothing")],
}

# What Windows does differently: (file, text in the app, text on Windows).
WINDOWS = [
    ("CommandRunner", """        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", shellCommand(for: command, in: folder)]
""", """        let started = WindowsShell.command(command, in: folder)
        process.executableURL = started.program
        process.arguments = started.arguments
"""),
    ("CommandRunner", """        probe.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        probe.arguments = ["python3", "-c", "import sys; print(sys.executable)"]
""", """        guard let python = WindowsShell.onPath("python3") ?? WindowsShell.onPath("python") else { return nil }
        probe.executableURL = python
        probe.arguments = ["-c", "import sys; print(sys.executable)"]
"""),
    ("CommandRunner", """            let existing = environment["PATH"] ?? ""
            if !existing.hasPrefix(directory + ":"), existing != directory {
                environment["PATH"] = existing.isEmpty ? directory : directory + ":" + existing
            }
""", """            let key = environment.keys.first { $0.uppercased() == "PATH" } ?? "PATH"
            environment[key] = directory + ";" + (environment[key] ?? "")
            environment["PYTHONUTF8"] = "1"
"""),
    # Python writes `\\r\\n`, which Swift reads as one character, not as "\\n".
    ("CommandRunner", """        var result = String(data: collected.value, encoding: .utf8) ?? ""
""", """        var result = (String(data: collected.value, encoding: .utf8) ?? "")
            .replacingOccurrences(of: "\\r\\n", with: "\\n")
"""),
    # No script is "executable" there: only .exe, .bat and the like are.
    ("CommandRunner", """        let (program, _, resolved) = parts(of: command, in: folder)
        let fm = FileManager.default
        guard resolved != nil, fm.fileExists(atPath: program),
              !fm.isExecutableFile(atPath: program) else { return nil }
        return "\\(program) is not executable — chmod +x it"
""", """        return nil
"""),
    ("ParserCommand", """        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let mb = 1024.0 * 1024.0
        return (Double(info.phys_footprint) / mb, Double(info.ledger_phys_footprint_peak) / mb)
""", """        return WindowsMemory.now()
"""),
    ("TransformFolder", """        if expanded.hasPrefix("/") {
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            guard fm.fileExists(atPath: url.path) else { return nil }
            return Resolved(url: url)
        }
""", """        if (expanded as NSString).isAbsolutePath {
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            guard fm.fileExists(atPath: url.path) else { return nil }
            return Resolved(url: url)
        }
"""),
    ("DateRewriter", """        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.date.rawValue
        ) else { return text }
""", """        guard let detector = try? NSDataDetector(types: 0) else { return text }
"""),
    ("CommandRunner", """        guard !name.isEmpty, !name.contains("/") else { return false }
""", """        guard !name.isEmpty, !name.contains("/") else { return false }
        if WindowsShell.onPath(name) != nil { return true }
"""),
]

# MIT, fetched rather than kept here. 1.20 is the oldest runtime it loads.
ORT = "https://raw.githubusercontent.com/microsoft/onnxruntime/v1.20.1/include/onnxruntime/core/session"
ORT_HEADERS = {"onnxruntime_c_api.h": "573a117ae6b83ead7f53da6cedaa0d7b7d9cdb45c0ba4726bac9081e67696a82"}

# Replaced whole on Windows, by Shims/Windows.swift.
MAC_ONLY = {"Config": ["final class FileWatcher"]}

WORD = r"(?:struct|enum|class|actor|func|var|let|typealias|extension)"


def end_of(text, at):
    """Where the declaration that starts at `at` ends. Skips strings and comments."""
    depth, index, opened = 0, at, False
    while index < len(text):
        rest = text[index:index + 3]
        if rest == '"""':
            index = text.index('"""', index + 3) + 3
            continue
        if rest[:2] == "//":
            index = text.index("\n", index)
            continue
        char = text[index]
        if char == '"':
            index += 1
            while text[index] != '"':
                index += 2 if text[index] == "\\" else 1
        elif char in "{([":
            depth += 1
            opened = opened or char == "{"
        elif char in "})]":
            depth -= 1
            if depth == 0 and char == "}" and not re.match(r"\s*(else|catch|\.)", text[index + 1:]):
                return index + 1
        elif char == "\n" and depth == 0:
            before, after = text[at:index].rstrip(), text[index:].lstrip()
            if not before.endswith(("=", ",", "->", "?", ":")) and not after.startswith((".", "?", ":", "{", "->", "&&", "||", "+")):
                return index
        index += 1
    raise ValueError("no end")


def cut(text, name, after=0):
    """`name()` means a function, when a property has the same name."""
    word = "func" if name.endswith("()") else WORD
    name = name.removesuffix("()")
    pattern = re.compile(
        rf"^[ \t]*(?:(?:@\w+(?:\([^)\n]*\))?|private|fileprivate|public|static|final|nonisolated(?:\(unsafe\))?|indirect)\s+)*"
        rf"{word}\s+{re.escape(name)}\b(?!\.)", re.M)
    found = pattern.search(text, after)
    if not found:
        raise SystemExit(f"assemble: no declaration named {name}")
    return text[found.start():end_of(text, found.start())], found.end()


def sliced(name, parts):
    text = (APP / f"{name}.swift").read_text(encoding="utf-8")
    out = [f"// Cut from Sources/ParrotFlow/{name}.swift by assemble.py.", "import FluidAudio", "import Foundation", "import Yams"]
    for wrapper, names in parts:
        pieces, seen = [], {}
        for each in names.split():
            piece, seen[each] = cut(text, each, seen.get(each, 0))
            pieces.append(piece)
        body = "\n\n".join(pieces)
        out.append(f"{wrapper} {{\n{body}\n}}" if wrapper else body)
    return "\n\n".join(out) + "\n"


def dispatcher(known):
    """main.swift without the commands whose types are not here."""
    text = (APP / "main.swift").read_text(encoding="utf-8")
    text = text[:text.index("let appFlags")]
    app_types = set()
    for path in APP.glob("*.swift"):
        app_types |= set(re.findall(r"^(?:final )?(?:struct|enum|class|actor) (\w+)", path.read_text(encoding="utf-8"), re.M))
    kept, dropped = [], 0
    for match in re.finditer(r"^(?=[^\s/}])", text, re.M):
        if kept and match.start() < kept[-1][1]:
            continue
        end = end_of(text, match.start())
        block = text[match.start():end]
        used = {w for w in re.findall(r"\b[A-Z]\w+", re.sub(r"//[^\n]*|\"[^\"\n]*\"", "", block)) if w in app_types}
        good = used <= known and not block.startswith(("import", "signal(", "atexit"))
        dropped += not good
        kept.append((match.start(), end, block if good else ""))
    print(f"main.swift: {len(kept) - dropped} blocks kept, {dropped} dropped")
    return ("import Foundation\n\natexit { Log.flush(); Trace.flush() }\n\n" + "\n".join(b for _, _, b in kept if b)
            + '\n\nif let at = arguments.firstIndex(of: "--dictate"), at + 1 < arguments.count {'
            + '\n    exit(DictateCommand.run(arguments[at + 1]))\n}'
            + '\n\nprint("not in this build: \\(arguments.dropFirst().joined(separator: " "))")\nexit(2)\n')


def main():
    out = Path(sys.argv[1]).resolve()
    sources = out / "Sources"
    if sources.exists():
        shutil.rmtree(sources)
    core = sources / "ParrotFlow"
    core.mkdir(parents=True)
    lines = 0
    for name in FILES:
        text = (APP / f"{name}.swift").read_text(encoding="utf-8")
        for module in DROP_IMPORTS:
            text = re.sub(rf"^import {module}$", "", text, flags=re.M)
        for file, app, windows in WINDOWS:
            if file == name:
                if text.count(app) != 1:
                    raise SystemExit(f"assemble: the Windows change to {name} no longer applies")
                text = text.replace(app, f"#if os(Windows)\n{windows}#else\n{app}#endif\n")
        for opening in MAC_ONLY.get(name, []):
            at = text.index(opening)
            end = end_of(text, at)
            text = f"{text[:at]}#if !os(Windows)\n{text[at:end]}\n#endif{text[end:]}"
        (core / f"{name}.swift").write_text(text, encoding="utf-8", newline="\n")
        lines += text.count("\n")
    cut_lines = 0
    for name, parts in SLICES.items():
        text = sliced(name, parts)
        (core / f"{name}+cut.swift").write_text(text, encoding="utf-8", newline="\n")
        cut_lines += text.count("\n")
    shims = 0
    for path in (HERE / "Shims").glob("*.swift"):
        shutil.copy(path, core / f"Shim{path.name}")
        shims += path.read_text(encoding="utf-8").count("\n")
    known = set()
    for path in (core / f"{name}.swift" for name in FILES):
        known |= set(re.findall(r"^(?:final )?(?:struct|enum|class|actor) (\w+)", path.read_text(encoding="utf-8"), re.M))
    (core / "main.swift").write_text(dispatcher(known), encoding="utf-8", newline="\n")
    shutil.copytree(HERE / "Modules", sources / "Modules")
    for name, digest in ORT_HEADERS.items():
        with urllib.request.urlopen(f"{ORT}/{name}", timeout=60) as page:
            header = page.read()
        if hashlib.sha256(header).hexdigest() != digest:
            raise SystemExit(f"assemble: {name} is not the file this was written for")
        (sources / "Modules/COrt" / name).write_bytes(header)
    shutil.copy(HERE / "Package.swift", out / "Package.swift")
    if not (out / "built-in").exists():
        shutil.copytree(ROOT / "built-in", out / "built-in")
    print(f"{len(FILES)} files whole ({lines} lines), {cut_lines} lines cut from {len(SLICES)} more, {shims} lines of shims")


if __name__ == "__main__":
    main()
