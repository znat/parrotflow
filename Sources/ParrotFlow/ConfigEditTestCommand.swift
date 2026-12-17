import Foundation

/// `--config-edit-test <file.yaml> <op> <a.b.c> [value]`: one `ConfigEdit`
/// change on a copy of the file, printed. Writes nothing.
///
/// Ops: `set` (value written as is), `remove`, `rename` (value is the new
/// name), `copy` (value is the new name), `add` (value is `k: v;k: v`),
/// `steps` (lists the pipeline), `move-step <i> <+1|-1>`, `move-step-to <i> <j>`,
/// `insert-step <i> <text>`, `remove-step <i>`, `switch-step <i> on|off`,
/// `add-transform <name> prompt|replace|script`, `step-key <i> <key> <value|->`
/// (value written as is), `transform-lines <name>.<key> <text, \n for lines>`,
/// `transform <name>.<key> <value|->`, `transform-block <name>.<key> <text, \n for lines>`,
/// `use <a.b> <value>` and `transform-use <name> <value>` (the `use:` inside a mapping).
/// `transform-text <name>.<key>` prints what the settings window shows for that key.
/// With `--check`, prints `ok` or why the settings window would refuse the change.
enum ConfigEditTestCommand {
    static func run(_ args: [String]) -> Int32 {
        func usage() -> Int32 {
            print("usage: ParrotFlow --config-edit-test <file.yaml> <op> <a.b.c> [value]")
            return 2
        }
        guard args.count >= 3, let text = try? String(contentsOfFile: args[0], encoding: .utf8) else { return usage() }
        let path = args[2].split(separator: ".").map(String.init)
        let value = args.count > 3 ? args[3] : ""
        let change: ConfigEdit.Change
        switch args[1] {
        case "set": change = .set(path, value)
        case "remove": change = .remove(path)
        case "rename": change = .rename(path, to: value)
        case "copy": change = .copy(path, as: value)
        case "add": change = .add(path, lines: value.split(separator: ";").map(String.init))
        case "move-step":
            guard let index = Int(args[2]), index >= 0, index < ConfigEdit.steps(in: text).count,
                  value == "+1" || value == "-1" else { return usage() }
            change = .moveStep(index, by: value == "+1" ? 1 : -1)
        case "move-step-to":
            let count = ConfigEdit.steps(in: text).count
            guard let index = Int(args[2]), let target = Int(value),
                  (0..<count).contains(index), (0..<count).contains(target) else { return usage() }
            change = .moveStepTo(index, to: target)
        case "insert-step":
            guard let index = Int(args[2]), index >= 0, !value.isEmpty else { return usage() }
            change = .insertStep(value, at: index)
        case "add-transform":
            guard let body = ConfigEdit.Body(rawValue: value) else { return usage() }
            change = .addTransform(lines: ConfigEdit.newTransform(args[2], body))
        case "step-key":
            guard let index = Int(args[2]), args.count > 4 else { return usage() }
            change = .stepKey(index, key: args[3], value: args[4] == "-" ? nil : args[4])
        case "transform-lines":
            change = .transformLines(path.first ?? "", key: path.dropFirst().joined(separator: "."),
                                     lines: value.components(separatedBy: "\\n"))
        case "remove-step":
            guard let index = Int(args[2]), index >= 0, index < ConfigEdit.steps(in: text).count else { return usage() }
            change = .removeStep(index)
        case "switch-step":
            guard let index = Int(args[2]), index >= 0, index < ConfigEdit.steps(in: text).count,
                  value == "on" || value == "off" else { return usage() }
            change = .switchStep(index, on: value == "on")
        case "transform":
            change = .transform(path.first ?? "", key: path.dropFirst().joined(separator: "."),
                                value: value == "-" ? nil : value)
        case "transform-block":
            change = .transformBlock(path.first ?? "", key: path.dropFirst().joined(separator: "."),
                                     text: value.replacingOccurrences(of: "\\n", with: "\n"))
        case "use": change = .use(path, value: value)
        case "transform-use": change = .transformUse(path.first ?? "", value: value)
        case "transform-text":
            print(ConfigEdit.transformText(path.first ?? "", key: path.dropFirst().joined(separator: "."), in: text) ?? "(none)")
            return 0
        case "steps":
            for step in ConfigEdit.steps(in: text) {
                print("\(step.on ? "on " : "off") \(step.text)\(step.condition.isEmpty ? "" : "  [\(step.condition)]")")
            }
            return 0
        default:
            print("unknown op \(args[1])")
            return 2
        }
        if CommandLine.arguments.contains("--check") {
            print(ConfigEdit.refusal(of: [change], in: text).map { "refused: \($0)" } ?? "ok")
            return 0
        }
        print(ConfigEdit.applying([change], to: text), terminator: "")
        return 0
    }
}
