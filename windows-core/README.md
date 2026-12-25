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
