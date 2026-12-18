import Foundation

/// `--vocabulary-edit-test <vocabulary.yaml> <op> <term> [value]`: one
/// settings-window edit on a copy of the file, printed, or why it is refused.
/// Writes nothing.
///
/// Ops: `add`, `remove`, `rename <term> <new>`, `set <term> <key> <value|->`,
/// `add-heard <term> <heard>`, `remove-heard <term> <heard>`, `order`.
/// `uses-forget <term> <said>` and `uses-rename <term> <new>` do write: they
/// edit vocabulary-uses.yaml in the config folder, and the first argument is ignored.
enum VocabularyEditTestCommand {
    static func run(_ args: [String]) -> Int32 {
        func usage() -> Int32 {
            print("usage: ParrotFlow --vocabulary-edit-test <vocabulary.yaml> <op> <term> [value]")
            return 2
        }
        guard args.count >= 2 else { return usage() }
        let usesOp = args[1] == "uses-forget" || args[1] == "uses-rename"
        var text = ""
        if !usesOp {
            do { text = try String(contentsOfFile: args[0], encoding: .utf8) } catch {
                print("✗ \(args[0]): \(error.localizedDescription)")
                return 1
            }
        }
        if args[1] == "order" {
            VocabularyEdit.order(in: text).forEach { print($0) }
            return 0
        }
        guard args.count >= 3 else { return usage() }
        if usesOp, args.count > 3 {
            do {
                if args[1] == "uses-rename" {
                    try TermUses.rename(args[2], to: args[3])
                } else {
                    let all = try TermUses.read()
                    let hits = all.filter { $0.key.caseInsensitiveCompare(args[2]) == .orderedSame }
                        .flatMap { key, rows in rows.filter { $0.said == args[3] }.map { (key, $0) } }
                    guard let hit = hits.first else { print("no such sentence"); return 1 }
                    guard hits.count == 1 else { print("refused: \(hits.count) rows hold that sentence"); return 1 }
                    try TermUses.forget(hit.1, under: hit.0)
                }
            } catch {
                print("refused: \(error.localizedDescription)")
                return 1
            }
            return 0
        }
        let term = args[2], value = args.count > 3 ? args[3] : ""
        let change: VocabularyEdit.Change
        switch args[1] {
        case "add": change = .addTerm(term)
        case "remove": change = .removeTerm(term)
        case "rename": change = .renameTerm(term, to: value)
        case "set":
            guard args.count > 4 else { return usage() }
            change = .termKey(term, key: value, value: args[4] == "-" ? nil : args[4])
        case "add-heard": change = .addHeard(term, heard: value)
        case "remove-heard": change = .removeHeard(term, heard: value)
        default: return usage()
        }
        let next = VocabularyEdit.applying([change], to: text)
        if let refusal = VocabularyEdit.refusal(of: next, from: text, changes: [change]) {
            print("refused: \(refusal)")
            return 1
        }
        print(next, terminator: "")
        return 0
    }
}
