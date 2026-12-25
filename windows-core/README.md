# The text code on Windows

This is a test, not a product. It answers one question: does ParrotFlow's text
code run on Windows without a rewrite?

- `assemble.py OUT` copies the app's files into their own package. It adds the
  few Windows changes, listed in `WINDOWS` and in `Shims/Windows.swift`.
- `check.py run BIN OUT.json` runs the repository's text cases on a build.
- `check.py compare A.json B.json` compares two runs, output by output.

`.github/workflows/swift-core.yml` does the first two on Windows x64 and ARM.

Stand-ins, on every system: the models, the tagger, the spell checker and the
language guess. Scores that need them are low on the Mac too.

## From sound to text

`chain.py` checks the whole path in one program: Parakeet, the text code and
the syrinx parser, all on ONNX Runtime. `.github/workflows/chain.yml` runs it on
Windows x64, Windows ARM and a Mac, on the same clips.

`Parser.swift` is the app's own file, unchanged. `Modules/CoreML` and
`Modules/Accelerate` give it the calls it makes, over ONNX Runtime.

Not in it: the voice detector, clips over 15 s, the second opinion, the
vocabulary's sound match, and the two Qwen models.
