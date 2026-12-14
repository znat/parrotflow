import AppKit
import SwiftUI

/// A pipeline step or a transform, as the Transcription page shows it.
private struct StepInfo {
    let id: String
    let transform: Config.Transform?

    /// `prompt:` is another spelling of `transform:`.
    init(_ text: String, in config: Config) {
        let target = ConfigEdit.stepTarget(text)
        let name = target.name
        id = name
        transform = ["transform", "prompt", ""].contains(target.kind) ? config.transforms.first { $0.name == name } : nil
    }

    init(transform: Config.Transform) {
        id = transform.name
        self.transform = transform
    }

    var kind: String {
        guard let transform else { return id == "input" ? "Reads the field" : "Built-in" }
        switch transform.body {
        case .prompt: return "Prompt"
        case .replace: return "Replace"
        case .command: return "Script"
        }
    }
}

struct TranscriptionPage: View {
    @EnvironmentObject var model: SettingsModel
    @Binding var selected: String
    @State private var adding = false
    @State private var phrase = ""

    private var languages: [String] { model.config.transcription.languages }
    private var phrases: [String] { model.config.transcription.activationPhrases }
    private var steps: [ConfigEdit.Step] { ConfigEdit.steps(in: model.text) }

    private var pipelineState: String {
        guard let pipeline = model.config.transcription.pipeline else {
            return "No `transcription.pipeline` in config.yaml: the built-in steps run."
        }
        if pipeline.steps.isEmpty {
            return "The pipeline is empty: only vocabulary matching and the passes turned on elsewhere run."
        }
        return "The pipeline is written on one line. Edit it in config.yaml, or write it as a list to edit it here."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Transcription").font(.system(size: 22, weight: .semibold))
            HStack(alignment: .top, spacing: 20) {
                languageField.frame(maxWidth: .infinity, alignment: .leading)
                phraseField.frame(maxWidth: .infinity, alignment: .leading)
            }
            pipeline
            offers
        }
        .onAppear {
            if selected.isEmpty { selected = steps.lazy.map { StepInfo($0.text, in: model.config) }.first { $0.transform != nil }?.id ?? "" }
        }
    }

    // MARK: Languages and phrases

    private var languageField: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(title: "Languages, most spoken first", tip: "en and fr are supported. One entry turns off language detection. Click a language "
                + "to put it first. Written to `transcription.languages`. Default `[en]`.")
            FlowLayout(spacing: 6) {
                ForEach(Array(languages.enumerated()), id: \.element) { index, code in
                    Chip(label: "\(index + 1) · \(Self.name(code))", removable: languages.count > 1) {
                        setLanguages(languages.filter { $0 != code })
                    } tap: {
                        if index > 0 { setLanguages([code] + languages.filter { $0 != code }) }
                    }
                }
                ForEach(DictationLanguage.supported.filter { !languages.contains($0) }, id: \.self) { code in
                    Button("+ \(Self.name(code))") { setLanguages(languages + [code]) }
                        .buttonStyle(PFButton(kind: .outlineAccent, height: 30))
                }
            }
        }
    }

    private var phraseField: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(title: "Activation phrase", tip: "Say it before an instruction: “hey parrot, make it shorter”. You can have more than one. "
                + "Written to `transcription.activation_phrases`. Default `[hey parrot]`.")
            FlowLayout(spacing: 6) {
                ForEach(phrases, id: \.self) { item in
                    Chip(label: item, removable: phrases.count > 1) { setPhrases(phrases.filter { $0 != item }) }
                }
                if adding {
                    TextField("", text: $phrase, prompt: Text("hey parrot"))
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 8)
                        .frame(width: 140, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.accent))
                        .onSubmit(addPhrase)
                        .onExitCommand { adding = false; phrase = "" }
                } else {
                    Button("Add") { adding = true }.buttonStyle(PFButton(kind: .normal, height: 30))
                }
            }
        }
    }

    // MARK: Pipeline

    private var pipeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    Text("Pipeline").font(.system(size: 15, weight: .semibold))
                    Tip(text: "Each step rewrites the text in turn, so order matters: dates before numbers, or numbers eats the dates’ words. A step "
                        + "with when: or app: runs only sometimes. Written to `transcription.pipeline`.")
                }
                Text("Every transcript runs through these, top to bottom. Vocabulary matching always runs first.")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            if steps.isEmpty {
                Text(pipelineState)
                    .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
            VStack(spacing: 4) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in stepRow(index, step) }
            }
            Text("A step switched off stays in the file as a comment, so its place and notes survive.")
                .font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func stepRow(_ index: Int, _ step: ConfigEdit.Step) -> some View {
        let info = StepInfo(step.text, in: model.config)
        let on = info.id == selected
        return HStack(spacing: 8) {
            Button { selected = info.id } label: {
                HStack(spacing: 10) {
                    Text("\(index + 1)").monospacedDigit().font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
                        .frame(width: 20, alignment: .trailing)
                    Text(info.id).font(.system(size: 13.5, weight: .medium, design: .monospaced))
                    Badge(text: info.kind)
                    if !step.condition.isEmpty {
                        Text(step.condition).font(.system(size: 12, design: .monospaced)).foregroundStyle(Ink.accentText)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.accentSoft))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Tip(text: tip(info, step))
            arrow("chevron.up", "Move \(info.id) up") { model.write([.moveStep(index, by: -1)]) }.disabled(index == 0)
            arrow("chevron.down", "Move \(info.id) down") { model.write([.moveStep(index, by: 1)]) }.disabled(index == steps.count - 1)
            PFSwitch(on: step.on, label: "Run \(info.id)", small: true) { model.write([.switchStep(index, on: !step.on)]) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Ink.accentSoft : Ink.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Ink.accentBorder : .clear))
        .opacity(step.on ? 1 : 0.55)
    }

    private func tip(_ info: StepInfo, _ step: ConfigEdit.Step) -> String {
        let job = info.transform.map { $0.description.isEmpty
            ? "No description in the file: it runs from the pipeline only, so there is nothing to ask for out loud."
            : "Its job: \($0.description)." } ?? (info.id == "input"
            ? "Reads what the field holds either side of the caret. Changes nothing."
            : "A built-in step.")
        let when = step.condition.hasPrefix("when:") ? " Runs only \(step.condition)."
            : step.condition.hasPrefix("app:") ? " Runs only in apps matching \(step.condition.dropFirst(4).trimmingCharacters(in: .whitespaces))."
            : " Runs on every dictation."
        return job + when + (step.on ? "" : " Off: kept in the file as a comment.")
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(DimWhenDisabled())
        .accessibilityLabel(label)
    }

    // MARK: Offers

    private var offers: some View {
        let offered = model.config.transforms.filter(\.offer)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Text("On the pill after a dictation").font(.system(size: 15, weight: .semibold))
                Tip(text: "Transforms with offer: true get a chip on the pill. Press its letter to run it on what you just said. Written to "
                    + "`transforms[].offer` and `key`.")
            }
            if offered.isEmpty {
                Text("None. Turn on “Offer on the pill” for a transform.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
            FlowLayout(spacing: 8) {
                ForEach(offered, id: \.name) { transform in
                    let on = transform.name == selected
                    Button { selected = transform.name } label: {
                        HStack(spacing: 8) {
                            Text(transform.offerKey.isEmpty ? "·" : transform.offerKey)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Ink.inkText)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Ink.ink))
                            Text(transform.display.isEmpty ? transform.name : transform.display).font(.system(size: 13))
                        }
                        .padding(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 12))
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Ink.accentSoft : Ink.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Ink.accentBorder : Ink.line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    // MARK: Writes

    static func name(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    private func setLanguages(_ list: [String]) {
        guard !list.isEmpty else { return }
        model.set("transcription.languages", ConfigEdit.flowList(list))
    }

    private func setPhrases(_ list: [String]) {
        model.set("transcription.activation_phrases", ConfigEdit.flowList(list))
    }

    private func addPhrase() {
        let item = phrase.trimmingCharacters(in: .whitespaces).lowercased()
        adding = false
        phrase = ""
        guard !item.isEmpty, !phrases.contains(item) else { return }
        setPhrases(phrases + [item])
    }
}

private struct Chip: View {
    let label: String
    var removable = false
    let remove: () -> Void
    var tap: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Button(action: tap) { Text(label).font(.system(size: 13)) }.buttonStyle(.plain)
            if removable {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityLabel("Remove \(label)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Ink.well))
    }
}

private struct Badge: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.well))
    }
}

// MARK: - The selected transform

struct TransformAside: View {
    @EnvironmentObject var model: SettingsModel
    let id: String

    private var info: StepInfo? {
        guard !id.isEmpty else { return nil }
        if let transform = model.config.transforms.first(where: { $0.name == id }) { return StepInfo(transform: transform) }
        return StepInfo(id, in: model.config)
    }

    private var itemLines: Range<Int>? { ConfigEdit.transformLines(id, in: model.text) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let info {
                    header(info)
                    if let transform = info.transform {
                        if itemLines != nil {
                            VStack(alignment: .leading, spacing: 16) { fields(transform) }.id(transform.name)
                        } else {
                            Text(transform.description.isEmpty ? "No description." : transform.description)
                                .font(.system(size: 14))
                            Note(text: "Defined in its own folder, not in config.yaml. Edit it there.")
                        }
                    } else {
                        Text(info.id == "input"
                             ? "Reads what the field holds either side of the caret, at the press. Publishes `input.*` and changes nothing."
                             : "A step built into the app. Nothing to set here.")
                            .font(.system(size: 13)).foregroundStyle(Ink.secondary)
                    }
                } else {
                    Text("Pick a step or a chip to see its transform.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(_ info: StepInfo) -> some View {
        HStack(spacing: 10) {
            Text(info.id).font(.system(size: 16, weight: .semibold, design: .monospaced))
            Badge(text: info.kind)
            Spacer()
            if let folder = info.transform?.folder?.url, FileManager.default.fileExists(atPath: folder.path) {
                Button("Open folder") { NSWorkspace.shared.open(folder) }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Ink.accent)
            }
        }
    }

    @ViewBuilder
    private func fields(_ transform: Config.Transform) -> some View {
        let name = transform.name
        field("Description, matched against what you say",
              tip: "Matched against what you say after the activation phrase. Write it the way you would say it. Written to `transforms[].description`.") {
            InputField(value: transform.description, prompt: "None. Not offered to “hey parrot”.") {
                model.write([.transform(name, key: "description", value: $0.isEmpty ? nil : ConfigEdit.scalar($0))])
            }
        }
        field("Shown while it runs", tip: "Shown on the menu bar while it runs. Written to `transforms[].display`.") {
            InputField(value: transform.display) {
                model.write([.transform(name, key: "display", value: $0.isEmpty ? nil : ConfigEdit.scalar($0))])
            }
        }
        switch transform.body {
        case .prompt(let text):
            field("Prompt", tip: "Sent to the model with the text. A long one can live in a file in transforms/NAME/. Written to `transforms[].prompt`.") {
                if transform.source == nil {
                    BlockEditor(value: text) { model.write([.transformBlock(name, key: "prompt", text: $0)]) }
                } else {
                    Text("Read from \(transform.source?.url.lastPathComponent ?? "its file"). Edit it there.")
                        .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                }
            }
            field("Model", tip: "A name from `models:`. Left out, the default model runs it. Written to `transforms[].model`.") {
                let names = model.config.models.keys.sorted()
                Segmented(options: [("Default", "")] + names.map { ($0, $0) }, selection: transform.model?.use ?? "", wrap: true) {
                    model.write([.transform(name, key: "model", value: $0.isEmpty ? nil : ConfigEdit.scalar($0))])
                }
                .disabled(transform.model.map { !$0.isPlain } ?? false)
            }
        case .command(let command):
            field("Command, run in transforms/\(name)/", tip: "A program of yours: the text in on stdin, the rewrite out on stdout. It runs in the "
                + "transform’s own folder. Written to `transforms[].command`.") {
                InputField(value: command, mono: true) {
                    model.write([.transform(name, key: "command", value: ConfigEdit.scalar($0))])
                }
            }
        case .replace:
            field("Replace table", tip: "A substitution table. It costs nothing to run. `{{name}}` pulls in a list from `lists:`. Written to "
                + "`transforms[].replace`.") {
                Text("Edit the table in config.yaml.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
        }
        SwitchRow(title: "Offer on the pill",
                  help: transform.offer
                    ? "Chip key: \(transform.offerKey). Press it on the pill to run this on the last dictation."
                    : "Not offered. Turn on to add a chip with its own key.",
                  tip: "Adds a chip to the pill after each dictation, with `key:` as its letter. Written to `transforms[].offer`. Default `false`.",
                  on: transform.offer) {
            var changes: [ConfigEdit.Change] = [.transform(name, key: "offer", value: transform.offer ? "false" : "true")]
            if !transform.offer, transform.offerKey.isEmpty, let first = name.first {
                changes.append(.transform(name, key: "key", value: ConfigEdit.scalar(String(first).lowercased())))
            }
            model.write(changes)
        }
    }

    private func field<Content: View>(_ title: String, tip: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(title: title, tip: tip)
            content()
        }
    }
}

/// A multi-line field that writes when it loses focus.
private struct BlockEditor: View {
    let value: String
    let commit: (String) -> Void
    @EnvironmentObject private var settings: SettingsModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12.5, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: 150)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Ink.accent : Ink.field))
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, now in if !focused { text = now } }
            .onChange(of: settings.revision) { _, _ in text = value }
            .onChange(of: focused) { _, now in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !now, trimmed != value.trimmingCharacters(in: .whitespacesAndNewlines) { commit(trimmed) }
            }
    }
}
