import SwiftUI

struct ModelsPage: View {
    @EnvironmentObject var model: SettingsModel
    @State private var selected: String?
    @State private var confirming = false
    @State private var nameError = ""

    private var models: [String: ModelSpec] { model.config.models }

    private var names: [String] {
        models.keys.sorted { a, b in
            let da = isDefault(a), db = isDefault(b)
            return da != db ? da : a < b
        }
    }

    private var defaultName: String { models.isEmpty ? "the default" : model.config.defaultModelName }

    /// A lone model is the default without the flag, as `Config.defaultModelName` reads it.
    private func isDefault(_ name: String) -> Bool {
        models[name]?.isDefault == true || models.count == 1
    }

    /// Before a second model exists, the lone one gets its flag written down.
    private var claimDefault: [ConfigEdit.Change] {
        guard models.count == 1, let only = models.first, !only.value.isDefault else { return [] }
        return [.set(["models", only.key, "default"], "true")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle(title: "Models", subtitle: "Every model this config can reach, under a name you pick. The default runs whatever names no model.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(names, id: \.self) { name in
                    if let spec = models[name] { card(name, spec) }
                }
                addTile
            }
            if let name = selected, let spec = models[name] {
                editor(name, spec).id(name)
            }
            commands
        }
        .onAppear { if selected == nil { selected = names.first } }
        .onChange(of: names) { _, now in
            if selected.map({ !now.contains($0) }) ?? true { selected = now.first }
            confirming = false
        }
    }

    // MARK: Cards

    private func card(_ name: String, _ spec: ModelSpec) -> some View {
        let on = selected == name
        return Button {
            selected = name
            confirming = false
            nameError = ""
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(name).font(.system(size: 14, weight: .semibold, design: .monospaced))
                    Spacer(minLength: 0)
                    if isDefault(name) {
                        Text("Default").font(.system(size: 11.5)).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.accent))
                    }
                }
                Text("\(spec.api.rawValue) · \(spec.model.isEmpty ? "no model id yet" : spec.model)")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary).lineLimit(1)
                Text(spec.api.isLocal ? "On this Mac" : "Sends dictation to \(spec.host)")
                    .font(.system(size: 12)).foregroundStyle(spec.api.isLocal ? Ink.okText : Ink.warnText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Ink.accentSoft : Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Ink.accent : Ink.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var addTile: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("Add a model").font(.system(size: 14, weight: .semibold))
                Tip(text: "Adds an entry under `models:` with that protocol’s usual endpoint. Rename it, then set the model id. To change one setting "
                    + "of a model you have, such as reasoning, use Duplicate instead.")
            }
            FlowLayout(spacing: 6) {
                ForEach(ModelSpec.API.allCases, id: \.self) { api in
                    Button("+ \(api.rawValue)") { add(api) }
                        .buttonStyle(PFButton(kind: .outlineAccent, height: 30))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Ink.aside))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.field, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: Editor

    private func editor(_ name: String, _ spec: ModelSpec) -> some View {
        let base = ["models", name]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                (Text("Edit ") + Text(name).font(.system(size: 15, weight: .semibold, design: .monospaced)))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Duplicate") { duplicate(name) }.buttonStyle(PFButton(kind: .normal))
                Tip(text: "The default runs whatever names no model: commands, prompts and the voice. One model carries it. Written to `models.NAME.default`.")
                Button(isDefault(name) ? "Default model" : "Make default") { makeDefault(name) }
                    .buttonStyle(PFButton(kind: .soft))
                    .disabled(isDefault(name))
                Button("Delete") { confirming = true }
                    .buttonStyle(PFButton(kind: .danger))
                    .disabled(isDefault(name))
                    .help(isDefault(name) ? "Make another model the default first." : "Delete this model.")
            }
            if isDefault(name) {
                Text("The default can’t be deleted. Make another model the default first.")
                    .font(.system(size: 12.5)).foregroundStyle(Ink.tertiary).padding(.top, -4)
            }
            if confirming && !isDefault(name) { deleteConfirm(name, spec) }

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Name", tip: "The name commands and transforms use to pick this model, and the keychain account of its API key. "
                        + "Renaming updates the commands and transforms that name it, and copies its key. "
                        + "Letters, digits, - and _. Written as the key under `models:`.")
                    InputField(value: name, mono: true, invalid: !nameError.isEmpty) { rename(name, to: $0) }
                    if !nameError.isEmpty { Text(nameError).font(.system(size: 12.5)).foregroundStyle(Ink.danger) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Protocol", tip: "The protocol, not the vendor. ollama runs on this Mac. openai and anthropic send dictation to "
                        + "the endpoint, and other providers work through one. Written to `models.NAME.api`.")
                    Segmented(options: ModelSpec.API.allCases.map { ($0.rawValue, $0) }, selection: spec.api) { api in
                        guard api != spec.api else { return }
                        let written = spec.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
                        let stale = written == spec.api.defaultEndpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        model.write([.set(base + ["api"], api.rawValue)] + (stale ? [.remove(base + ["endpoint"])] : []))
                    }
                    .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Model", tip: "The model’s id, as the provider names it. Written to `models.NAME.model`.")
                    InputField(value: spec.model, prompt: "the provider’s model id", mono: true, invalid: spec.model.isEmpty) {
                        guard models[name] != nil else { return }
                        model.write([.set(base + ["model"], ConfigEdit.scalar($0))])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(title: "Endpoint", tip: "Where requests go. Left out, the provider’s own address. Written to `models.NAME.endpoint`.")
                    InputField(value: spec.endpoint, prompt: spec.api.defaultEndpoint, mono: true) {
                        guard models[name] != nil else { return }
                        model.write([$0.isEmpty ? .remove(base + ["endpoint"]) : .set(base + ["endpoint"], ConfigEdit.scalar($0))])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(title: "Reasoning", tip: "One ladder for every provider. Higher thinks longer and answers slower. Written to "
                    + "`models.NAME.reasoning`. Default `off`.")
                Segmented(options: ModelSpec.Reasoning.allCases.map { ($0.rawValue, $0) }, selection: spec.reasoning) {
                    model.write([.set(base + ["reasoning"], $0.rawValue)])
                }
            }
            if spec.api.isLocal {
                SwitchRow(title: "Keep loaded", help: "Otherwise Ollama drops it after 5 minutes idle, and the next command waits 7 to 10 s.",
                          tip: "Ollama only. Keeps the model in memory, so the next command does not wait to reload it. Written to "
                              + "`models.NAME.keep_loaded`. Default `true`.",
                          on: spec.keepLoaded) { model.write([.set(base + ["keep_loaded"], spec.keepLoaded ? "false" : "true")]) }
            } else {
                keyPanel(spec)
            }
        }
        .padding(20)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line))
    }

    private func deleteConfirm(_ name: String, _ spec: ModelSpec) -> some View {
        let users = [model.config.commands.router == name ? "Router" : nil,
                     model.config.commands.spelling == name ? "Spelling" : nil,
                     model.config.commands.catchAll?.use == name ? "Catch-all" : nil].compactMap { $0 }
        let note = (users.isEmpty ? "" : users.joined(separator: " and ") + " go back to the default. ")
            + (spec.api.isLocal ? "Ollama keeps the model on disk." : "Its API key stays in the keychain.")
            + " A transform that names it falls back to the default, and a warning says so."
        return HStack(spacing: 10) {
            (Text("Delete ") + Text(name).font(.system(size: 13, design: .monospaced)) + Text(" from config.yaml? \(note)"))
                .font(.system(size: 13))
                .foregroundStyle(Ink.dangerText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Cancel") { confirming = false }.buttonStyle(PFButton(kind: .normal, height: 30))
            Button("Delete") { remove(name) }.buttonStyle(PFButton(kind: .dangerFill, height: 30))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.dangerSoft))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.dangerLine))
    }

    private func keyPanel(_ spec: ModelSpec) -> some View {
        let has = spec.key.resolve() != nil
        return VStack(alignment: .leading, spacing: 6) {
            FieldLabel(title: "API key", tip: "Left out, the key comes from the keychain. It can also be file:~/path, env:NAME (terminal only) or the "
                + "key written in full. Written to `models.NAME.api_key`.")
            HStack(spacing: 10) {
                Label(has ? (spec.key.kind == .keychain ? "In the keychain" : spec.key.described) : "No key yet",
                      systemImage: has ? "lock" : "lock.open")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(has ? Ink.okText : Ink.warnText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(has ? Ink.okSoft : Ink.warnSoft))
                if !has {
                    Button("Add key") { model.askForKeys() }.buttonStyle(PFButton(kind: .normal))
                }
                Text("The key is never written to config.yaml.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
            Note(text: "Dictation goes to \(spec.host) when this model runs.").padding(.top, 4)
        }
    }

    // MARK: Commands

    private var commands: some View {
        let commands = model.config.commands
        let catchAll = !commands.catchAllEnabled ? "\u{0}refuse" : (commands.catchAll?.use ?? "")
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    Text("Commands").font(.system(size: 15, weight: .semibold))
                    Tip(text: "Which model handles each part of “hey parrot, …”. A part left on Default uses the default model. Written to `commands`.")
                }
                Text("Which model runs each part of “hey parrot, …”. Left on default, each uses \(defaultName).")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            commandRow("Router", help: "Matches what you said to a capability. Runs on every “hey parrot”: keep it local and fast.",
                       tip: "Runs on every “hey parrot” to pick what you meant, so a slow model here slows every command. Written to `commands.router`.",
                       options: [("Default", "")] + names.map { ($0, $0) }, selection: commands.router) { value in
                model.write([value.isEmpty ? .remove(["commands", "router"]) : .set(["commands", "router"], ConfigEdit.scalar(value))])
            }
            commandRow("Catch-all", help: "An instruction no capability covers.",
                       tip: "Handles an instruction no transform covers, like “use the 24 hour clock”. Refuse goes back to the fixed list of "
                           + "transforms. Written to `commands.catch_all`.",
                       options: [("Default", "")] + names.map { ($0, $0) } + [("Refuse", "\u{0}refuse")], selection: catchAll) { value in
                switch value {
                case "": model.write([.remove(["commands", "catch_all"])])
                case "\u{0}refuse": model.set("commands.catch_all", "false")
                default: model.write([.set(["commands", "catch_all"], ConfigEdit.scalar(value))])
                }
            }
        }
    }

    private func commandRow(_ title: String, help: String, tip: String, options: [(String, String)],
                            selection: String, pick: @escaping (String) -> Void) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    Tip(text: tip)
                }
                Text(help).font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            .frame(width: 240, alignment: .leading)
            Segmented(options: options, selection: selection, wrap: true, pick: pick)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    // MARK: Writes

    private func unique(_ base: String) -> String {
        var name = base
        var n = 2
        while models[name] != nil { name = "\(base)-\(n)"; n += 1 }
        return name
    }

    private func add(_ api: ModelSpec.API) {
        let name = unique(api == .ollama ? "local" : api.rawValue)
        var lines = ["api: \(api.rawValue)", "model: \"\""]
        if api.isLocal { lines.append("keep_loaded: true") }
        if models.isEmpty { lines.append("default: true") }
        model.write(claimDefault + [.add(["models", name], lines: lines)])
        selected = name
    }

    private func duplicate(_ name: String) {
        let copy = unique(name + "-copy")
        if let failure = copyKey(name, to: copy) { model.writeError = failure; return }
        model.write(claimDefault + [.copy(["models", name], as: copy), .remove(["models", copy, "default"])])
        selected = copy
    }

    private func remove(_ name: String) {
        var changes: [ConfigEdit.Change] = [.remove(["models", name])]
        if model.config.commands.router == name { changes.append(.remove(["commands", "router"])) }
        if model.config.commands.catchAll?.use == name { changes.append(.remove(["commands", "catch_all"])) }
        if model.config.commands.spelling == name { changes.append(.remove(["commands", "spelling"])) }
        if model.config.voice.model == name { changes.append(.remove(["voice", "model"])) }
        model.write(changes)
        confirming = false
    }

    private func rename(_ old: String, to new: String) {
        guard new != old else { nameError = ""; return }
        guard new.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
            nameError = new.isEmpty ? "A model needs a name." : "Use letters, digits, - and _ only."
            return
        }
        guard models[new] == nil else { nameError = "“\(new)” is taken."; return }
        if let failure = copyKey(old, to: new) { nameError = failure; return }
        nameError = ""
        let value = ConfigEdit.scalar(new)
        let commands = model.config.commands
        var changes: [ConfigEdit.Change] = [.rename(["models", old], to: new)]
        if commands.router == old { changes.append(.set(["commands", "router"], value)) }
        if commands.spelling == old { changes.append(.set(["commands", "spelling"], value)) }
        if model.config.voice.model == old { changes.append(.set(["voice", "model"], value)) }
        if let ref = commands.catchAll, ref.use == old {
            changes.append(ref.isPlain ? .set(["commands", "catch_all"], value) : .use(["commands", "catch_all"], value: value))
        }
        for transform in model.config.transforms {
            guard let ref = transform.model, ref.use == old else { continue }
            changes.append(ref.isPlain ? .transform(transform.name, key: "model", value: value)
                                       : .transformUse(transform.name, value: value))
        }
        model.write(changes)
        selected = new
    }

    /// A key kept under the model's own name has to follow a new name. The old one stays.
    private func copyKey(_ from: String, to: String) -> String? {
        guard let spec = models[from], spec.key.kind == .keychain, spec.key.value == from else { return nil }
        do {
            guard let key = try Keychain.readOrThrow(from) else { return nil }
            try Keychain.write(key, account: to)
            return nil
        } catch {
            return "Could not copy the API key of “\(from)” to “\(to)”: \(error.localizedDescription)"
        }
    }

    private func makeDefault(_ name: String) {
        let others = models.filter { $0.value.isDefault && $0.key != name }.map(\.key)
        model.write(others.map { .remove(["models", $0, "default"]) } + [.set(["models", name, "default"], "true")])
    }
}

extension ModelRef {
    /// Only a model name, so it is written as `model: name` and not as a mapping.
    var isPlain: Bool {
        reasoning == nil && temperature == nil && maxTokens == nil && timeout == nil && params.isEmpty
    }
}
