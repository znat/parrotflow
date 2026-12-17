import Foundation

/// Line-level edits to `config.yaml` that keep every comment, blank line and
/// key order. Yams would drop the comments, which hold most of the file.
///
/// A path names nested mapping keys, `["feedback", "theme"]`. Only block
/// mappings are walked; a flow mapping on one line is replaced whole.
enum ConfigEdit {

    enum Change: Equatable {
        /// The key with this value, written as is: quote with `scalar`.
        case set([String], String)
        /// The key and everything under it gone, so its default applies.
        case remove([String])
        /// A mapping key renamed in place.
        case rename([String], to: String)
        /// A mapping appended under the parent, built from `lines` (indented
        /// two spaces per level below the new key).
        case add([String], lines: [String])
        /// The block copied, under a new name, right after itself.
        case copy([String], as: String)
        /// A `transcription.pipeline` step swapped with its neighbour, with
        /// the comments above each.
        case moveStep(Int, by: Int)
        /// A step moved, with the comments above it, to this place in the list.
        case moveStepTo(Int, to: Int)
        /// A step written at this place, `count` for the end. `text` is the
        /// item without its dash: `transform: dates_fr`.
        case insertStep(String, at: Int)
        /// A step deleted, with the comments above it.
        case removeStep(Int)
        /// A step commented out, or back in.
        case switchStep(Int, on: Bool)
        /// A key of a pipeline step, such as `when:`, written as is. Nil
        /// removes it. A bare step like `- input` becomes `- stage: input`, and
        /// a bare transform name `- transform: name`.
        case stepKey(Int, key: String, value: String?)
        /// An item appended to `transforms:`, the list made if it is missing.
        /// `lines` start with `- name:` and carry no indent of their own.
        case addTransform(lines: [String])
        /// A key of the `transforms:` item with this name. Nil removes it.
        case transform(String, key: String, value: String?)
        /// A key of a transform with these lines under it, as written.
        case transformLines(String, key: String, lines: [String])
        /// A key of a transform written as a literal block (`prompt: |`).
        case transformBlock(String, key: String, text: String)
        /// `use:` inside the mapping at `path`, block or `{use: x, …}` flow.
        case use([String], value: String)
        /// `use:` inside the `model:` mapping of the transform with this name.
        case transformUse(String, value: String)
    }

    /// A pipeline step as the file has it, switched off when commented out.
    struct Step: Equatable {
        let text: String
        let condition: String
        let on: Bool
        /// The item's lines, without the comments above it.
        let lines: Range<Int>
    }

    /// What a pipeline step names, its comment dropped: `transform: x` gives
    /// ("transform", "x"), `{stage: vocabulary, …}` ("stage", "vocabulary"), a bare `input` ("", "input").
    static func stepTarget(_ text: String) -> (kind: String, name: String) {
        let body = String(text.dropLast(Doc.trailingComment(text).count)).trimmingCharacters(in: .whitespaces)
        let unquote = { (value: Substring) in value.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        if body.hasPrefix("{") {
            for kind in ["transform", "stage", "prompt"] {
                if let match = body.range(of: #"(?<=[{,]\s{0,8})"# + kind + #":\s*[^,}]*"#, options: .regularExpression) {
                    return (kind, unquote(body[match].dropFirst(kind.count + 1)))
                }
            }
            return ("", body)
        }
        guard let colon = body.range(of: ": ") ?? (body.hasSuffix(":") ? body.range(of: ":", options: .backwards) : nil)
        else { return ("", unquote(Substring(body))) }
        return (String(body[..<colon.lowerBound]), unquote(body[colon.upperBound...]))
    }

    /// What a new transform starts with, by body.
    enum Body: String, CaseIterable {
        case prompt, replace, script
    }

    /// The `transforms:` item for a new transform. A script one names
    /// `NAME.py`, which the caller writes into the transform's folder.
    static func newTransform(_ name: String, _ body: Body) -> [String] {
        let head = "- name: \(scalar(name))"
        switch body {
        case .prompt:
            return [head, "  prompt: |", "    Rewrite the text. Return only the text."]
        case .replace:
            return [head, "  replace:", "    ParrotFlow: [parrot flow]"]
        case .script:
            return [head, "  command: \(scalar(name + ".py"))"]
        }
    }

    /// The script a new `script` transform starts with: the text back unchanged.
    static let starterScript = """
        #!/usr/bin/env python3
        # The dictation arrives on stdin. Print the rewrite on stdout.
        import sys

        text = sys.stdin.read()
        sys.stdout.write(text)

        """

    /// The value of `key` on step `index`, unquoted. Nil when it is not written.
    static func stepValue(_ index: Int, key: String, in yaml: String) -> String? {
        let doc = Doc(yaml)
        return doc.stepKeyLine(index, key: key).map { doc.value(at: $0, key: key) }
    }

    /// Whether `stepKey` can write to this step: on, and not a `{…}` flow mapping.
    static func stepTakesKeys(_ index: Int, in yaml: String) -> Bool {
        Doc(yaml).stepTakesKeys(index)
    }

    /// What is written under `key` in the transform, outdented. A value on the
    /// key's own line comes back as one line.
    static func transformText(_ name: String, key: String, in yaml: String) -> String? {
        Doc(yaml).transformText(name, key: key)
    }

    /// A value for a block line: plain when YAML reads it back as written,
    /// single-quoted otherwise.
    static func plainOrQuoted(_ value: String) -> String {
        let risky = value.isEmpty || value != value.trimmingCharacters(in: .whitespaces)
            || value.contains(": ") || value.contains(" #") || value.hasSuffix(":")
            || "-?:,[]{}#&*!|>'\"%@`".contains(value.first!)
            || ["true", "false", "yes", "no", "on", "off", "null", "~"].contains(value.lowercased())
            || Double(value) != nil
        return risky ? "'" + value.replacingOccurrences(of: "'", with: "''") + "'" : value
    }

    static func steps(in yaml: String) -> [Step] {
        Doc(yaml).steps().map { $0.step }
    }

    /// The lines of the `transforms:` item with this name.
    static func transformLines(_ name: String, in yaml: String) -> Range<Int>? {
        Doc(yaml).transformItem(name)?.range
    }

    static func apply(_ changes: [Change]) throws {
        try ConfigStore.createIfMissing()
        let url = ConfigStore.fileURL
        let original = try String(contentsOf: url, encoding: .utf8)
        let updated = applying(changes, to: original)
        guard updated != original else { return }
        try updated.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Why these changes must not be written: they change nothing, or the file
    /// they make does not load, has a problem the current one has not, or adds
    /// a regular expression that does not compile. Nil when they can be written.
    static func refusal(of changes: [Change], in yaml: String) -> String? {
        refusal(of: applying(changes, to: yaml), from: yaml)
    }

    /// `refusal(of:in:)` for a candidate already made from `yaml`.
    static func refusal(of next: String, from yaml: String) -> String? {
        guard next != yaml else {
            return "Nothing was written: this part of config.yaml is in a form the window cannot edit. Edit it in the file."
        }
        let loaded: Config
        do {
            loaded = try ConfigStore.decode(next)
        } catch {
            return describe(error)
        }
        let old = try? ConfigStore.decode(yaml)
        if let lost = old?.transforms.first(where: { was in !loaded.transforms.contains { $0.name == was.name } }) {
            return "\(lost.name) would no longer load. A transform needs a prompt, a command or a replace table with something in it."
        }
        let before = Set(old?.problems() ?? [])
        if let new = loaded.problems().first(where: { !before.contains($0) }) { return new }
        let oldRules = Set(old?.transforms.flatMap(\.rules).map(\.source) ?? [])
        for rule in loaded.transforms.flatMap(\.rules) where !oldRules.contains(rule.source) {
            guard let pattern = loaded.expanded(rule.pattern) else { continue }
            if (try? NSRegularExpression(pattern: pattern)) == nil {
                return "\(rule.source) is not a valid regular expression."
            }
        }
        let oldApps = Set(old?.transcription.pipeline?.steps.compactMap(\.app) ?? [])
        for app in loaded.transcription.pipeline?.steps.compactMap(\.app) ?? []
        where !oldApps.contains(app) && Pipeline.Step.isPattern(app) {
            if (try? NSRegularExpression(pattern: Pipeline.Step.pattern(for: app))) == nil {
                return "app: \(app) is not a valid regular expression."
            }
        }
        return nil
    }

    /// The load error as `--check-config` says it, without Swift's words.
    private static func describe(_ error: Error) -> String {
        var text = CheckConfigCommand.describe(error).replacingOccurrences(
            of: #"Index \d+\."#, with: "", options: .regularExpression)
        let shapes = ["Mapping": "lines of `key: value`", "Dictionary": "lines of `key: value`",
                      "Sequence": "a list", "Array": "a list", "String": "text"]
        if let match = text.range(of: #"Expected to decode (\w+) but found (\w+) instead\.?"#, options: .regularExpression) {
            let wanted = text[match].split(separator: " ").dropFirst(3).first.map(String.init) ?? ""
            text.replaceSubrange(match, with: "expected \(shapes[wanted] ?? wanted.lowercased()) here.")
        }
        return text
    }

    static func applying(_ changes: [Change], to yaml: String) -> String {
        var doc = Doc(yaml)
        for change in changes {
            switch change {
            case .set(let path, let value): doc.set(path, value)
            case .remove(let path): doc.remove(path)
            case .rename(let path, let name): doc.rename(path, to: name)
            case .add(let path, let lines): doc.add(path, lines: lines)
            case .copy(let path, let name): doc.copy(path, as: name)
            case .moveStep(let index, let step): doc.moveStep(index, by: step)
            case .moveStepTo(let index, let target): doc.moveStep(index, to: target)
            case .insertStep(let text, let index): doc.insertStep(text, at: index)
            case .removeStep(let index): doc.removeStep(index)
            case .switchStep(let index, let on): doc.switchStep(index, on: on)
            case .addTransform(let block): doc.addTransform(block)
            case .stepKey(let index, let key, let value): doc.setStepKey(index, key: key, value: value)
            case .transformLines(let name, let key, let body): doc.setTransformLines(name, key: key, body: body)
            case .transform(let name, let key, let value): doc.setTransform(name, key: key, value: value)
            case .transformBlock(let name, let key, let text): doc.setTransformBlock(name, key: key, text: text)
            case .use(let path, let value):
                if let at = doc.find(path) { doc.setUse(at, end: doc.end(of: at), value: value) }
            case .transformUse(let name, let value): doc.setTransformUse(name, value: value)
            }
        }
        return doc.text
    }

    // MARK: - Values

    /// A string as a YAML scalar: plain when that reads back as the same
    /// string, double-quoted otherwise.
    static func scalar(_ value: String) -> String {
        let reserved: Set = ["true", "false", "yes", "no", "on", "off", "null", "~", ""]
        let plain = value.range(of: #"^[A-Za-z_][A-Za-z0-9_./@+-]*(:[A-Za-z0-9_./@+-]+)*$"#,
                                options: .regularExpression) != nil
            || value.range(of: #"^https?://[^\s#,\[\]{}"']+$"#, options: .regularExpression) != nil
        if plain, !reserved.contains(value.lowercased()) { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func flowList(_ items: [String]) -> String {
        "[" + items.map(scalar).joined(separator: ", ") + "]"
    }

    static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(format: "%.1f", rounded) : String(rounded)
    }

    // MARK: - The document

    private struct Doc {
        var lines: [String]

        init(_ text: String) { lines = text.components(separatedBy: "\n") }

        var text: String { lines.joined(separator: "\n") }

        mutating func set(_ path: [String], _ value: String) {
            guard let key = path.last else { return }
            // Parents first: a key inside a flow mapping is only found once it is a block.
            let parent = ensure(Array(path.dropLast()))
            if let at = find(path) {
                let indent = Self.indent(lines[at])
                let comment = Self.trailingComment(lines[at])
                lines.replaceSubrange(at..<end(of: at), with: [
                    String(repeating: " ", count: indent) + "\(key): \(value)" + comment,
                ])
                return
            }
            let indent = childIndent(of: parent)
            if let commented = commentedKey(key, indent: indent, in: reach(of: parent)) {
                lines[commented] = String(repeating: " ", count: indent) + "\(key): \(value)"
                return
            }
            lines.insert(String(repeating: " ", count: indent) + "\(key): \(value)",
                         at: insertionPoint(in: parent))
        }

        mutating func remove(_ path: [String]) {
            guard let at = find(path) else { return }
            lines.removeSubrange(at..<end(of: at))
        }

        mutating func rename(_ path: [String], to name: String) {
            guard let at = find(path), let key = path.last,
                  let colon = Self.keyRange(lines[at], key: key)
            else { return }
            lines[at].replaceSubrange(colon, with: ConfigEdit.scalar(name))
        }

        mutating func add(_ path: [String], lines block: [String]) {
            guard let key = path.last else { return }
            let parent = ensure(Array(path.dropLast()))
            guard find(path) == nil else { return }
            let pad = String(repeating: " ", count: childIndent(of: parent))
            let inserted = ["\(pad)\(ConfigEdit.scalar(key)):"] + block.map { pad + "  " + $0 }
            lines.insert(contentsOf: inserted, at: insertionPoint(in: parent))
        }

        mutating func copy(_ path: [String], as name: String) {
            guard let at = find(path), let key = path.last,
                  let range = Self.keyRange(lines[at], key: key)
            else { return }
            var head = lines[at]
            let stop = end(of: at)
            head.replaceSubrange(range, with: ConfigEdit.scalar(name))
            lines.insert(contentsOf: [head] + lines[(at + 1)..<stop], at: stop)
        }

        // MARK: Pipeline steps

        struct Span {
            let step: Step
            /// The comments above the item and the item.
            let full: Range<Int>
        }

        func steps() -> [Span] {
            guard let at = find(["transcription", "pipeline"]) else { return [] }
            let range = reach(of: at)
            guard let indent = range.lazy.compactMap({ i -> Int? in
                let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
                return trimmed.hasPrefix("- ") || trimmed.hasPrefix("# - ") ? Self.indent(lines[i]) : nil
            }).first else { return [] }
            var spans: [Span] = []
            var lead: Int?
            var i = range.lowerBound
            while i < range.upperBound {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let own = Self.indent(line) == indent
                if own, Self.isContent(line), trimmed.hasPrefix("- ") {
                    // Comments and blank lines inside the item belong to it; those after its
                    // last option lead the next one.
                    var end = i + 1
                    var j = end
                    while j < range.upperBound {
                        if Self.isContent(lines[j]) {
                            guard Self.indent(lines[j]) > indent else { break }
                            end = j + 1
                        }
                        j += 1
                    }
                    spans.append(span(i..<end, lead: lead ?? i, indent: indent, on: true))
                    lead = nil
                    i = end
                } else if own, trimmed.hasPrefix("# - ") {
                    var end = i + 1
                    var j = end
                    while j < range.upperBound, Self.indent(lines[j]) == indent {
                        let rest = lines[j].trimmingCharacters(in: .whitespaces)
                        if rest.range(of: #"^#  +[^\s-]"#, options: .regularExpression) != nil {
                            end = j + 1
                        } else if rest != "#", !rest.hasPrefix("# #") {
                            break
                        }
                        j += 1
                    }
                    spans.append(span(i..<end, lead: lead ?? i, indent: indent, on: false))
                    lead = nil
                    i = end
                } else {
                    let prose = trimmed.isEmpty || (trimmed.hasPrefix("#") && Self.indent(line) >= indent)
                    lead = prose ? (lead ?? i) : nil
                    i += 1
                }
            }
            return spans
        }

        private func span(_ item: Range<Int>, lead: Int, indent: Int, on: Bool) -> Span {
            let body = item.map { i -> String in
                var text = Self.outdent(lines[i], by: indent)
                if !on, text.hasPrefix("# ") { text.removeFirst(2) }
                return text
            }
            var first = body.first.map { String($0.dropFirst(2)) } ?? ""
            var rest = Array(body.dropFirst())
            let targets = ["transform", "stage", "prompt"]
            // `- app: /x/` then `  transform: y`: the step is named by its second line.
            if !first.hasPrefix("{"), !["", "transform", "stage", "prompt"].contains(ConfigEdit.stepTarget(first).kind),
               let at = rest.firstIndex(where: { line in
                   Self.indent(line) == 2 && targets.contains(ConfigEdit.stepTarget(line.trimmingCharacters(in: .whitespaces)).kind)
               }) {
                let named = rest.remove(at: at).trimmingCharacters(in: .whitespaces)
                rest.insert(first, at: 0)
                first = named
            }
            let condition = rest.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }.joined(separator: " ")
            return Span(step: Step(text: first, condition: condition, on: on, lines: item), full: lead..<item.upperBound)
        }

        /// `line` without up to `count` leading spaces. A comment written further left than
        /// its step keeps its text.
        static func outdent(_ line: String, by count: Int) -> String {
            String(line.dropFirst(min(count, indent(line))))
        }

        mutating func moveStep(_ index: Int, by offset: Int) {
            let spans = steps()
            guard offset != 0, spans.indices.contains(index) else { return }
            let (other, overflow) = index.addingReportingOverflow(offset)
            guard !overflow, spans.indices.contains(other) else { return }
            let (a, b) = index < other ? (spans[index], spans[other]) : (spans[other], spans[index])
            let between = Array(lines[a.full.upperBound..<b.full.lowerBound])
            let swapped = Array(lines[b.full]) + between + Array(lines[a.full])
            lines.replaceSubrange(a.full.lowerBound..<b.full.upperBound, with: swapped)
        }

        mutating func moveStep(_ index: Int, to target: Int) {
            let spans = steps()
            guard index != target, spans.indices.contains(index), spans.indices.contains(target) else { return }
            let block = Array(lines[spans[index].full])
            lines.removeSubrange(spans[index].full)
            let rest = steps()
            let at = target < rest.count ? rest[target].full.lowerBound : rest[rest.count - 1].step.lines.upperBound
            lines.insert(contentsOf: block, at: at)
        }

        mutating func insertStep(_ text: String, at index: Int) {
            guard let key = find(["transcription", "pipeline"]) else { return }
            let spans = steps()
            if let first = spans.first {
                guard openPipeline(key) else { return }
                let pad = String(repeating: " ", count: Self.indent(lines[first.step.lines.lowerBound]))
                let at = index < spans.count ? spans[max(index, 0)].full.lowerBound : spans[spans.count - 1].step.lines.upperBound
                lines.insert(pad + "- " + text, at: at)
                return
            }
            guard openPipeline(key) else { return }
            let pad = String(repeating: " ", count: Self.indent(lines[key]) + 2)
            lines.insert(pad + "- " + text, at: key + 1)
        }

        mutating func removeStep(_ index: Int) {
            let spans = steps()
            guard spans.indices.contains(index), let key = find(["transcription", "pipeline"]) else { return }
            lines.removeSubrange(spans[index].full)
            closeIfEmpty(key)
        }

        /// `pipeline: []` back to a block. False when the value is something
        /// else on the key's line, such as a flow list with steps in it.
        @discardableResult
        private mutating func openPipeline(_ key: Int) -> Bool {
            let line = lines[key]
            let comment = Self.trailingComment(line)
            let value = line.dropLast(comment.count).drop(while: { $0 != ":" }).dropFirst()
                .trimmingCharacters(in: .whitespaces)
            guard value.isEmpty || value == "[]" else { return false }
            lines[key] = String(repeating: " ", count: Self.indent(line)) + "pipeline:" + comment
            return true
        }

        /// A pipeline with no step left written as `[]`: an empty `pipeline:`
        /// reads as null, and null runs the built-in steps instead.
        private mutating func closeIfEmpty(_ key: Int) {
            let live = reach(of: key).contains { Self.isContent(lines[$0]) }
            let comment = Self.trailingComment(lines[key])
            let head = String(lines[key].dropLast(comment.count))
            guard !live, head.trimmingCharacters(in: .whitespaces) == "pipeline:" else { return }
            lines[key] = head.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) + " []" + comment
        }

        mutating func switchStep(_ index: Int, on: Bool) {
            let spans = steps()
            guard spans.indices.contains(index), spans[index].step.on != on,
                  let indent = spans[index].step.lines.first.map({ Self.indent(lines[$0]) }),
                  let key = find(["transcription", "pipeline"])
            else { return }
            if on, !openPipeline(key) { return }
            let pad = String(repeating: " ", count: indent)
            for i in spans[index].step.lines {
                let rest = Self.outdent(lines[i], by: indent)
                if on {
                    lines[i] = rest == "#" ? "" : pad + (rest.hasPrefix("# ") ? String(rest.dropFirst(2)) : String(rest))
                } else {
                    lines[i] = pad + (lines[i].trimmingCharacters(in: .whitespaces).isEmpty ? "#" : "# " + rest)
                }
            }
            if !on { closeIfEmpty(key) }
        }

        // MARK: Step keys

        func stepTakesKeys(_ index: Int) -> Bool {
            let spans = steps()
            guard spans.indices.contains(index), spans[index].step.on else { return false }
            return !stepHead(spans[index].step.lines.lowerBound).body.hasPrefix("{")
        }

        /// The first line of a step after its dash: what it names, and its comment.
        private func stepHead(_ first: Int) -> (body: String, comment: String) {
            let head = String(lines[first].dropFirst(Self.indent(lines[first]) + 2))
            let comment = Self.trailingComment(head)
            return (head.dropLast(comment.count).trimmingCharacters(in: .whitespaces), comment)
        }

        func stepKeyLine(_ index: Int, key: String) -> Int? {
            let spans = steps()
            guard spans.indices.contains(index) else { return nil }
            let item = spans[index].step.lines
            let indent = Self.indent(lines[item.lowerBound])
            if Self.keyRange(String(lines[item.lowerBound].dropFirst(indent + 2)), key: key) != nil { return item.lowerBound }
            return item.dropFirst().first {
                Self.isContent(lines[$0]) && Self.indent(lines[$0]) == indent + 2 && Self.keyRange(lines[$0], key: key) != nil
            }
        }

        /// The scalar after `key:` on this line, its quotes and comment taken off.
        func value(at line: Int, key: String) -> String {
            var text = lines[line]
            if text.trimmingCharacters(in: .whitespaces).hasPrefix("- ") { text = String(text.dropFirst(Self.indent(text) + 2)) }
            guard let range = Self.keyRange(text, key: key) else { return "" }
            var raw = String(text[range.upperBound...].dropFirst())
            raw = String(raw.dropLast(Self.trailingComment(raw).count)).trimmingCharacters(in: .whitespaces)
            if raw.count >= 2, raw.hasPrefix("'"), raw.hasSuffix("'") {
                return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            }
            if raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") {
                return String(raw.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
            return raw
        }

        mutating func setStepKey(_ index: Int, key: String, value: String?) {
            guard stepTakesKeys(index) else { return }
            let item = steps()[index].step.lines
            let first = item.lowerBound
            let indent = Self.indent(lines[first])
            let pad = String(repeating: " ", count: indent + 2)
            if let at = stepKeyLine(index, key: key), at == first {
                let dash = String(repeating: " ", count: indent) + "- "
                if let value {
                    lines[first] = dash + "\(key): \(value)" + Self.trailingComment(lines[first])
                } else if let next = item.dropFirst().first(where: {
                    Self.isContent(lines[$0]) && Self.indent(lines[$0]) == indent + 2
                }) {
                    lines[next] = dash + lines[next].trimmingCharacters(in: .whitespaces)
                    lines.remove(at: first)
                }
                return
            }
            if let at = stepKeyLine(index, key: key) {
                var end = at + 1
                while end < item.upperBound, Self.isContent(lines[end]), Self.indent(lines[end]) > indent + 2 { end += 1 }
                let kept = value.map { [pad + "\(key): \($0)" + Self.trailingComment(lines[at])] } ?? []
                lines.replaceSubrange(at..<end, with: kept)
                return
            }
            guard let value else { return }
            let head = stepHead(first)
            if !head.body.contains(":") {
                let name = head.body.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                let kind = Pipeline.stage(named: name) == nil ? "transform" : "stage"
                lines[first] = String(repeating: " ", count: indent) + "- \(kind): \(head.body)" + head.comment
            }
            let last = item.last { Self.isContent(lines[$0]) } ?? first
            lines.insert(pad + "\(key): \(value)", at: last + 1)
        }

        // MARK: Transforms

        func transformText(_ name: String, key: String) -> String? {
            guard let item = transformItem(name), let at = keyLine(key, in: item) else { return nil }
            let line = at == item.range.lowerBound ? String(lines[at].dropFirst(item.indent + 2)) : lines[at]
            guard let range = Self.keyRange(line, key: key) else { return nil }
            let inline = String(line[range.upperBound...].dropFirst()).trimmingCharacters(in: .whitespaces)
            if !inline.isEmpty, !inline.hasPrefix("#") { return inline }
            let body = Array(lines[(at + 1)..<keyEnd(at, in: item)])
            let cut = body.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(Self.indent).min() ?? 0
            return body.map { String($0.dropFirst(min(cut, Self.indent($0)))) }.joined(separator: "\n")
        }

        mutating func setTransformLines(_ name: String, key: String, body: [String]) {
            guard let item = transformItem(name), let at = keyLine(key, in: item) else { return }
            let opens = at == item.range.lowerBound
            let pad = String(repeating: " ", count: opens ? item.indent + 2 : Self.indent(lines[at]))
            let head = (opens ? String(repeating: " ", count: item.indent) + "- \(key):" : "\(pad)\(key):")
                + Self.trailingComment(lines[at])
            lines.replaceSubrange(at..<keyEnd(at, in: item), with: [head]
                + body.map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "" : pad + "  " + $0 })
        }

        mutating func addTransform(_ block: [String]) {
            guard let at = find(["transforms"]) else {
                while lines.last?.isEmpty == true { lines.removeLast() }
                lines += ["", "transforms:"] + block.map { "  " + $0 } + [""]
                return
            }
            let comment = Self.trailingComment(lines[at])
            let value = lines[at].dropLast(comment.count).drop(while: { $0 != ":" }).dropFirst()
                .trimmingCharacters(in: .whitespaces)
            guard value.isEmpty || value == "[]" else { return }
            lines[at] = String(repeating: " ", count: Self.indent(lines[at])) + "transforms:" + comment
            let first = children(of: at).first {
                Self.isContent(lines[$0]) && lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("- ")
            }
            let pad = String(repeating: " ", count: first.map { Self.indent(lines[$0]) } ?? Self.indent(lines[at]) + 2)
            let end = end(of: at)
            lines.insert(contentsOf: (first == nil ? [] : [""]) + block.map { pad + $0 }, at: end)
        }

        struct Item {
            let range: Range<Int>
            let indent: Int
        }

        func transformItem(_ name: String) -> Item? {
            guard let at = find(["transforms"]) else { return nil }
            let range = children(of: at)
            guard let indent = range.first(where: {
                Self.isContent(lines[$0]) && lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("- ")
            }).map({ Self.indent(lines[$0]) }) else { return nil }
            var i = range.lowerBound
            while i < range.upperBound {
                let line = lines[i]
                guard Self.isContent(line), Self.indent(line) == indent,
                      line.trimmingCharacters(in: .whitespaces).hasPrefix("- ") else { i += 1; continue }
                var last = i
                var j = i + 1
                while j < range.upperBound {
                    if Self.isContent(lines[j]) {
                        if Self.indent(lines[j]) <= indent { break }
                        last = j
                    }
                    j += 1
                }
                let item = i..<(last + 1)
                let named = item.contains { k in
                    var text = k == i ? String(lines[k].dropFirst(indent + 2)) : lines[k]
                    text = String(text.dropLast(Self.trailingComment(text).count))
                    let flat = text.trimmingCharacters(in: .whitespaces)
                    return (k == i || Self.indent(lines[k]) == indent + 2)
                        && ["name: \(name)", "name: \"\(name)\"", "name: '\(name)'"].contains(flat)
                }
                if named { return Item(range: item, indent: indent) }
                i = last + 1
            }
            return nil
        }

        /// The line of `key` directly in the item, the first line included.
        private func keyLine(_ key: String, in item: Item) -> Int? {
            item.range.first { i in
                if i == item.range.lowerBound {
                    let rest = String(lines[i].dropFirst(item.indent + 2))
                    return Self.keyRange(rest, key: key) != nil
                }
                return Self.isContent(lines[i]) && Self.indent(lines[i]) == item.indent + 2
                    && Self.keyRange(lines[i], key: key) != nil
            }
        }

        private func keyEnd(_ at: Int, in item: Item) -> Int {
            var last = at
            var i = at + 1
            while i < item.range.upperBound {
                if Self.isContent(lines[i]) {
                    if Self.indent(lines[i]) <= item.indent + 2 { break }
                    last = i
                }
                i += 1
            }
            return last + 1
        }

        mutating func setTransform(_ name: String, key: String, value: String?) {
            guard let item = transformItem(name) else { return }
            let pad = String(repeating: " ", count: item.indent + 2)
            if let at = keyLine(key, in: item) {
                let first = at == item.range.lowerBound
                let lead = first ? String(lines[at].prefix(item.indent + 2)) : pad
                let stop = keyEnd(at, in: item)
                if let value {
                    lines.replaceSubrange(at..<stop, with: ["\(lead)\(key): \(value)" + Self.trailingComment(lines[at])])
                } else if first {
                    // The next key takes the `- `, or the item would lose it.
                    guard let next = (stop..<item.range.upperBound).first(where: { Self.isContent(lines[$0]) }),
                          Self.indent(lines[next]) == item.indent + 2 else { return }
                    lines[next] = lead + lines[next].dropFirst(item.indent + 2)
                    lines.removeSubrange(at..<stop)
                } else {
                    lines.removeSubrange(at..<stop)
                }
            } else if let value {
                lines.insert("\(pad)\(key): \(value)", at: item.range.upperBound)
            }
        }

        mutating func setTransformBlock(_ name: String, key: String, text: String) {
            guard let item = transformItem(name) else { return }
            let pad = String(repeating: " ", count: item.indent + 2)
            let body = text.components(separatedBy: "\n").map { $0.isEmpty ? "" : pad + "  " + $0 }
            if let at = keyLine(key, in: item) {
                let lead = at == item.range.lowerBound ? String(lines[at].prefix(item.indent + 2)) : pad
                lines.replaceSubrange(at..<keyEnd(at, in: item), with: ["\(lead)\(key): |"] + body)
            } else {
                lines.insert(contentsOf: ["\(pad)\(key): |"] + body, at: item.range.upperBound)
            }
        }

        mutating func setTransformUse(_ name: String, value: String) {
            guard let item = transformItem(name), let at = keyLine("model", in: item) else { return }
            setUse(at, end: keyEnd(at, in: item), value: value)
        }

        /// Sets `use:` in the mapping that starts on line `at` and ends before `end`.
        mutating func setUse(_ at: Int, end: Int, value: String) {
            let line = lines[at]
            if line.contains("{"),
               let match = line.range(of: #"(?<=[{,]\s{0,8})use:\s*[^,}]*?(?=\s*[,}])"#, options: .regularExpression) {
                lines[at].replaceSubrange(match, with: "use: \(value)")
                return
            }
            for i in (at + 1)..<max(at + 1, end) where Self.isContent(lines[i]) {
                guard let range = Self.keyRange(lines[i], key: "use") else { continue }
                lines[i] = String(lines[i][..<range.upperBound]) + ": \(value)" + Self.trailingComment(lines[i])
                return
            }
        }

        // MARK: Finding

        /// The line of the key at `path`, commented-out lines not counted.
        func find(_ path: [String]) -> Int? {
            var range = 0..<lines.count
            var indent = 0
            var found: Int?
            for (depth, key) in path.enumerated() {
                if depth > 0 {
                    guard let parent = found else { return nil }
                    range = children(of: parent)
                    indent = childIndent(of: parent)
                }
                found = range.first { i in
                    let line = lines[i]
                    return Self.isContent(line) && Self.indent(line) == indent
                        && Self.keyRange(line, key: key) != nil
                }
                if found == nil { return nil }
            }
            return found
        }

        /// The line of `path`, made if missing. -1 stands for the file itself.
        mutating func ensure(_ path: [String]) -> Int {
            guard let key = path.last else { return -1 }
            if let at = find(path) {
                blockify(at)
                return at
            }
            let parent = ensure(Array(path.dropLast()))
            if let at = find(path) {
                blockify(at)
                return at
            }
            if parent == -1 {
                while lines.last?.isEmpty == true { lines.removeLast() }
                lines.append(contentsOf: ["", "\(key):", ""])
                return lines.count - 2
            }
            let pad = String(repeating: " ", count: childIndent(of: parent))
            let at = insertionPoint(in: parent)
            lines.insert("\(pad)\(key):", at: at)
            return at
        }

        /// `key: {a: 1, b: [x, y]}` on one line becomes a block, so children can go under it.
        /// A flow mapping over several lines is left alone.
        mutating func blockify(_ at: Int) {
            let line = lines[at]
            let comment = Self.trailingComment(line)
            let body = String(line.dropLast(comment.count))
            guard let colon = body.firstIndex(of: ":") else { return }
            let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("{"), value.hasSuffix("}") else { return }
            var items: [String] = []
            var depth = 0
            var quote: Character?
            var escaped = false
            var current = ""
            for char in value.dropFirst().dropLast() {
                if let open = quote {
                    if escaped {
                        escaped = false
                    } else if char == "\\", open == "\"" {
                        escaped = true
                    } else if char == open {
                        quote = nil
                    }
                } else if char == "\"" || char == "'" {
                    quote = char
                } else if char == "[" || char == "{" {
                    depth += 1
                } else if char == "]" || char == "}" {
                    depth -= 1
                } else if char == ",", depth == 0 {
                    items.append(current)
                    current = ""
                    continue
                }
                current.append(char)
            }
            items.append(current)
            let pairs = items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard pairs.allSatisfy({ $0.contains(": ") || $0.hasSuffix(":") }) else { return }
            let pad = String(repeating: " ", count: Self.indent(line) + 2)
            lines[at] = String(body[...colon]) + comment
            lines.insert(contentsOf: pairs.map { pad + $0 }, at: at + 1)
        }

        /// The lines under `parent`, up to its last content line.
        func children(of parent: Int) -> Range<Int> {
            parent == -1 ? 0..<lines.count : (parent + 1)..<end(of: parent)
        }

        /// One past the last line that belongs to the key at `at`.
        func end(of at: Int) -> Int {
            let indent = Self.indent(lines[at])
            var last = at
            var i = at + 1
            while i < lines.count {
                let line = lines[i]
                if Self.isContent(line) {
                    let deeper = Self.indent(line) > indent
                    let item = Self.indent(line) == indent
                        && line.trimmingCharacters(in: .whitespaces).hasPrefix("- ")
                    if !deeper && !item { break }
                    last = i
                }
                i += 1
            }
            return last + 1
        }

        /// The lines under `parent` including the comments after its last
        /// content line, up to the next key at its level or above.
        func reach(of parent: Int) -> Range<Int> {
            if parent == -1 { return 0..<lines.count }
            let indent = Self.indent(lines[parent])
            var i = parent + 1
            while i < lines.count {
                let line = lines[i]
                if Self.isContent(line), Self.indent(line) < indent
                    || (Self.indent(line) == indent && !line.trimmingCharacters(in: .whitespaces).hasPrefix("- ")) { break }
                i += 1
            }
            return (parent + 1)..<i
        }

        func childIndent(of parent: Int) -> Int {
            if parent == -1 { return 0 }
            let base = Self.indent(lines[parent])
            for i in children(of: parent) where Self.isContent(lines[i]) {
                return max(base + 1, Self.indent(lines[i]))
            }
            return base + 2
        }

        /// After the last content line under `parent`, so a comment above the
        /// next key keeps its key.
        func insertionPoint(in parent: Int) -> Int {
            if parent == -1 { return lines.count }
            return end(of: parent)
        }

        /// `# key: value` sitting where the key would, as the example config
        /// ships its optional settings.
        func commentedKey(_ key: String, indent: Int, in range: Range<Int>) -> Int? {
            range.first { i in
                let line = lines[i]
                guard Self.indent(line) == indent else { return false }
                var rest = line.trimmingCharacters(in: .whitespaces)
                guard rest.hasPrefix("#") else { return false }
                rest.removeFirst()
                let body = rest.drop(while: { $0 == " " })
                return rest.count - body.count == 1 && body.hasPrefix("\(key): ")
            }
        }

        // MARK: Line reading

        static func indent(_ line: String) -> Int { line.prefix(while: { $0 == " " }).count }

        static func isContent(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }

        /// Where `key` sits on the line, when the line is `key:` plain,
        /// single- or double-quoted.
        static func keyRange(_ line: String, key: String) -> Range<String.Index>? {
            let start = line.index(line.startIndex, offsetBy: indent(line))
            let rest = line[start...]
            for written in [key, "\"\(key)\"", "'\(key)'"] where rest.hasPrefix(written + ":") {
                let after = rest.index(start, offsetBy: written.count + 1)
                guard after == line.endIndex || line[after] == " " else { continue }
                return start..<rest.index(start, offsetBy: written.count)
            }
            return nil
        }

        /// `  # why`, kept when the value before it changes.
        static func trailingComment(_ line: String) -> String {
            var quote: Character?
            var previous: Character = " "
            for (offset, char) in line.enumerated() {
                if let open = quote {
                    if char == open { quote = nil }
                } else if char == "\"" || char == "'" {
                    quote = char
                } else if char == "#", previous == " " {
                    let index = line.index(line.startIndex, offsetBy: offset)
                    let before = line[..<index]
                    let spaces = before.reversed().prefix(while: { $0 == " " }).count
                    return String(repeating: " ", count: max(spaces, 1)) + line[index...]
                }
                previous = char
            }
            return ""
        }
    }
}
