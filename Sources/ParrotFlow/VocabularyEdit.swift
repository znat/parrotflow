import Foundation
import Yams

/// Edits to `vocabulary.yaml` from the settings window, line by line so the
/// header and every comment stay. A candidate is decoded before it is written,
/// and refused unless it says what the edit meant.
enum VocabularyEdit {
    enum Change: Equatable {
        case addTerm(String)
        case removeTerm(String)
        case renameTerm(String, to: String)
        /// `kind`, `definition` or `floor`. Nil removes the key.
        case termKey(String, key: String, value: String?)
        case addHeard(String, heard: String)
        case removeHeard(String, heard: String)
    }

    static func decode(_ text: String) throws -> Config.Vocabulary {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Config.Vocabulary() }
        return try YAMLDecoder().decode(Config.Vocabulary.self, from: VocabularyPacks.node(of: text))
    }

    static func applying(_ changes: [Change], to yaml: String) -> String {
        var text = yaml
        for change in changes {
            switch change {
            case .addTerm(let name):
                text = ConfigEdit.applying([.add(["terms", key(name, in: text)], lines: [])], to: text)
            case .removeTerm(let name):
                text = ConfigEdit.applying([.remove(["terms", key(name, in: text)])], to: text)
            case .renameTerm(let name, let new):
                text = ConfigEdit.applying([.rename(["terms", key(name, in: text)], to: new)], to: text)
            case .termKey(let name, let field, let value):
                let path = ["terms", key(name, in: text), field]
                text = ConfigEdit.applying([value.map { .set(path, $0) } ?? .remove(path)], to: text)
            case .addHeard(let name, let heard):
                text = (try? ConfigWriter.insertVocabulary(term: name, heard: heard, from: nil, into: text)) ?? text
            case .removeHeard(let name, let heard):
                text = removing(heard, of: name, in: text)
            }
        }
        return text
    }

    /// Why `next` must not be written, or nil when it says what `changes` meant.
    static func refusal(of next: String, from yaml: String, changes: [Change]) -> String? {
        let old: Config.Vocabulary
        do { old = try decode(yaml) } catch {
            return "vocabulary.yaml does not load as it is. Fix it in the file first."
        }
        guard next != yaml else {
            return "Nothing was written: this term is in a form the window cannot edit. Edit vocabulary.yaml by hand."
        }
        let new: Config.Vocabulary
        do { new = try decode(next) } catch {
            return "Nothing was written: the edit would stop vocabulary.yaml from loading. Edit this term by hand."
        }
        var names = Set(old.terms.keys.map { $0.lowercased() })
        for change in changes {
            switch change {
            case .addTerm(let name): names.insert(name.lowercased())
            case .removeTerm(let name): names.remove(name.lowercased())
            case .renameTerm(let name, let to): names.remove(name.lowercased()); names.insert(to.lowercased())
            default: break
            }
        }
        guard Set(new.terms.keys.map { $0.lowercased() }) == names else {
            return "Nothing was written: the edit would change other terms. Edit vocabulary.yaml by hand."
        }
        var touched = Set<String>()
        for change in changes {
            switch change {
            case .addTerm(let name), .removeTerm(let name), .termKey(let name, _, _),
                 .addHeard(let name, _), .removeHeard(let name, _):
                touched.insert(name.lowercased())
            case .renameTerm(let name, let to):
                touched.formUnion([name.lowercased(), to.lowercased()])
            }
        }
        for (name, before) in old.terms where !touched.contains(name.lowercased()) {
            guard term(name, in: new) == before else {
                return "Nothing was written: the edit would change other terms. Edit vocabulary.yaml by hand."
            }
        }
        for change in changes {
            if let wrong = check(change, in: new, was: old) { return wrong }
        }
        return nil
    }

    private static func check(_ change: Change, in vocabulary: Config.Vocabulary, was old: Config.Vocabulary) -> String? {
        let cannot = "Nothing was written: this term is in a form the window cannot edit. Edit vocabulary.yaml by hand."
        switch change {
        case .addTerm, .removeTerm, .renameTerm:
            return nil
        case .termKey(let name, let field, let value):
            guard let term = term(name, in: vocabulary) else { return cannot }
            switch field {
            case "definition":
                if term.unreadableDefinition != nil {
                    return "A definition cannot hold “ — ”, a line break or square brackets."
                }
                return term.definition == value.map(unquoted) ? nil : cannot
            case "kind": return term.kind?.rawValue == value ? nil : cannot
            case "floor": return term.never == (value == "off") ? nil : cannot
            default: return nil
            }
        case .addHeard(let name, let heard):
            let before = Set(term(name, in: old)?.heard ?? [])
            return term(name, in: vocabulary).map { Set($0.heard) == before.union([heard]) } == true ? nil : cannot
        case .removeHeard(let name, let heard):
            let before = Set(term(name, in: old)?.heard ?? [])
            return term(name, in: vocabulary).map { Set($0.heard) == before.subtracting([heard]) } == true ? nil : cannot
        }
    }

    static func term(_ name: String, in vocabulary: Config.Vocabulary) -> Config.Vocabulary.Term? {
        vocabulary.terms.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The terms in the order the file lists them.
    static func order(in yaml: String) -> [String] {
        var out: [String] = []
        var inside = false
        var indent: Int?
        for line in yaml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let depth = line.prefix(while: { $0 == " " }).count
            if depth == 0 { inside = trimmed.hasPrefix("terms:"); continue }
            guard inside else { continue }
            if indent == nil { indent = depth }
            guard depth == indent, !trimmed.hasPrefix("- "), let name = keyName(trimmed) else { continue }
            out.append(name)
        }
        return out
    }

    /// The term's key as the file spells it, so a change in case still finds it.
    private static func key(_ name: String, in yaml: String) -> String {
        order(in: yaml).first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    /// One `pronunciations:` entry taken out, and the key too when it was the last.
    static func removing(_ heard: String, of name: String, in yaml: String) -> String {
        var lines = yaml.components(separatedBy: "\n")
        func depth(_ i: Int) -> Int { lines[i].prefix(while: { $0 == " " }).count }
        func content(_ i: Int) -> Bool {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#")
        }
        guard let terms = lines.firstIndex(where: { $0.hasPrefix("terms:") }) else { return yaml }
        var start: Int?
        for i in (terms + 1)..<lines.count where content(i) {
            if depth(i) == 0 { break }
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if !trimmed.hasPrefix("- "), let key = keyName(trimmed), key.caseInsensitiveCompare(name) == .orderedSame,
               start.map({ depth(i) <= depth($0) }) ?? true {
                start = i
                break
            }
        }
        guard let start else { return yaml }
        let termDepth = depth(start)
        var list: Int?
        var i = start + 1
        while i < lines.count {
            if content(i) {
                if depth(i) <= termDepth { break }
                if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("pronunciations:") { list = i; break }
            }
            i += 1
        }
        guard let list else { return yaml }
        let listDepth = depth(list)
        var items: [Range<Int>] = []
        var itemDepth: Int?
        i = list + 1
        while i < lines.count {
            if content(i) {
                let d = depth(i)
                let dash = lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("-")
                if d < listDepth || (d == listDepth && !dash) { break }
                if dash, itemDepth == nil || d == itemDepth {
                    itemDepth = d
                    items.append(i..<(i + 1))
                } else if let last = items.popLast() {
                    items.append(last.lowerBound..<(i + 1))
                }
            }
            i += 1
        }
        guard let hit = items.firstIndex(where: { item in heardValue(Array(lines[item])) == heard }) else { return yaml }
        let item = items[hit]
        lines.removeSubrange(item)
        if items.count == 1 { lines.remove(at: list) }
        return lines.joined(separator: "\n")
    }

    private static func heardValue(_ item: [String]) -> String? {
        for (index, line) in item.enumerated() {
            var body = line.trimmingCharacters(in: .whitespaces)
            if index == 0 { body = String(body.drop(while: { $0 == "-" || $0 == " " })) }
            if body.hasPrefix("heard:") { return unquoted(String(body.dropFirst("heard:".count))) }
            if index == 0, !body.contains(": ") { return unquoted(body) }
        }
        return nil
    }

    private static func keyName(_ trimmed: String) -> String? {
        if let quote = trimmed.first, quote == "\"" || quote == "'" {
            var escaped = false
            for index in trimmed.indices.dropFirst() {
                let char = trimmed[index]
                if escaped { escaped = false; continue }
                if char == "\\", quote == "\"" { escaped = true; continue }
                if char == quote {
                    let after = trimmed.index(after: index)
                    guard after < trimmed.endIndex, trimmed[after] == ":" else { return nil }
                    return unquoted(String(trimmed[...index]))
                }
            }
            return nil
        }
        guard let colon = trimmed.range(of: ":") else { return nil }
        let after = colon.upperBound
        guard after == trimmed.endIndex || trimmed[after] == " " else { return nil }
        return String(trimmed[..<colon.lowerBound])
    }

    static func unquoted(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespaces)
        if let hash = text.range(of: " #"), !text.hasPrefix("\""), !text.hasPrefix("'") {
            text = String(text[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            return String(text.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        if text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") {
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return text
    }
}
