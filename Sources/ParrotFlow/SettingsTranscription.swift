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
        transform = ["transform", "prompt", ""].contains(target.kind) ? config.transform(named: name) : nil
        id = transform?.name ?? name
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
    @State private var dropTarget: Int?
    @State private var outsideTargeted = false
    @State private var dragging: Dragged?
    @State private var creating = false
    @State private var newName = ""
    @State private var newBody = ConfigEdit.Body.prompt
    @FocusState private var nameFocused: Bool
    @State private var dragWatch: Timer?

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
            notInPipeline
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

    /// What a row carries while it is dragged.
    private enum Dragged: Equatable {
        case step(Int)
        case transform(String)

        var payload: String {
            switch self {
            case .step(let index): return "step:\(index)"
            case .transform(let name): return "transform:\(name)"
            }
        }

        init?(_ text: String) {
            if text.hasPrefix("step:"), let index = Int(text.dropFirst(5)) { self = .step(index) }
            else if text.hasPrefix("transform:") { self = .transform(String(text.dropFirst(10))) }
            else { return nil }
        }
    }

    /// The transform a step runs, nil for `input` and the other built-in steps.
    private func transformName(_ step: ConfigEdit.Step) -> String? {
        let target = ConfigEdit.stepTarget(step.text)
        if ["transform", "prompt"].contains(target.kind) { return model.config.transform(named: target.name)?.name ?? target.name }
        guard target.kind.isEmpty, Pipeline.stage(named: target.name) == nil else { return nil }
        return model.config.transform(named: target.name)?.name
    }

    private var outside: [Config.Transform] {
        let used = Set(steps.compactMap(transformName).map { $0.lowercased() })
        return model.config.transforms.filter { !used.contains($0.name.lowercased()) }
    }

    /// A pipeline written as a block list, or `[]`. A one-line list with steps
    /// in it, or no `pipeline:` at all, is edited in the file.
    private var editable: Bool {
        !steps.isEmpty || model.config.transcription.pipeline?.steps.isEmpty == true
    }

    private var pipeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    Text("Pipeline").font(.system(size: 15, weight: .semibold))
                    Tip(text: "Each step rewrites the text in turn, so order matters: dates before numbers, or numbers eats the dates’ words. A step "
                        + "with when: or app: runs only sometimes. Dragging a step out of the pipeline deletes it and its condition; switching "
                        + "it off keeps both. Written to `transcription.pipeline`.")
                }
                Text("Every transcript runs through these, top to bottom. Vocabulary matching always runs first. Drag to reorder.")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            if steps.isEmpty {
                Text(editable ? "The pipeline is empty. Drag a transform here to run it on every dictation." : pipelineState)
                    .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                    .frame(maxWidth: .infinity, minHeight: editable ? 44 : nil, alignment: .leading)
                    .padding(.horizontal, editable ? 12 : 0)
                    .background(RoundedRectangle(cornerRadius: 8).fill(dropTarget == 0 ? Ink.accentSoft : .clear))
                    .overlay {
                        if editable {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line, style: StrokeStyle(lineWidth: 1, dash: [4]))
                        }
                    }
                    .dropDestination(for: String.self) { items, _ in editable && drop(items, at: 0) } isTargeted: { target(0, $0) }
            }
            VStack(spacing: 4) {
                ForEach(rows, id: \.id) { row in stepRow(row.index, row.step) }
                if !steps.isEmpty {
                    VStack(spacing: 0) {
                        if showsSlot(steps.count) { slot }
                        Color.clear.frame(height: 10)
                    }
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in drop(items, at: steps.count) } isTargeted: { target(steps.count, $0) }
                }
            }
            .animation(.snappy(duration: 0.2), value: dropTarget)
            .animation(.snappy(duration: 0.3), value: steps)
            Text("A step switched off stays in the file as a comment, so its place and notes survive.")
                .font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func stepRow(_ index: Int, _ step: ConfigEdit.Step) -> some View {
        let info = StepInfo(step.text, in: model.config)
        let on = info.id == selected
        let removable = transformName(step) != nil
        let content = HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(Ink.tertiary)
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
            Tip(text: tip(info, step))
            PFSwitch(on: step.on, label: "Run \(info.id)", small: true) { model.checkedWrite([.switchStep(index, on: !step.on)]) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Ink.accentSoft : Ink.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Ink.accentBorder : .clear))
        .opacity(dragging == .step(index) ? 0.35 : step.on ? 1 : 0.55)
        .contentShape(Rectangle())
        .onTapGesture { selected = info.id }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Select") { selected = info.id }
        .onDrag { startDrag(.step(index)) } preview: { dragPreview(info.id) }
        .contextMenu {
            Button("Move Up") { model.checkedWrite([.moveStepTo(index, to: index - 1)]) }.disabled(index == 0)
            Button("Move Down") { model.checkedWrite([.moveStepTo(index, to: index + 1)]) }.disabled(index == steps.count - 1)
            if removable {
                Divider()
                Button("Remove from Pipeline") { model.checkedWrite([.removeStep(index)]) }
            }
        }
        return VStack(spacing: 4) {
            if showsSlot(index) { slot }
            content
        }
        .dropDestination(for: String.self) { items, _ in drop(items, at: index) } isTargeted: { target(index, $0) }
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

    // MARK: Not in the pipeline

    private var notInPipeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    Text("Not in the pipeline").font(.system(size: 15, weight: .semibold))
                    Tip(text: "Transforms from `transforms:` and from their own folders that no step names. They run when you ask for them "
                        + "after the activation phrase, or press their chip on the pill.")
                }
                Text("Run only when you ask for them or press their chip. Drag one into the pipeline to run it on every dictation.")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            VStack(spacing: 4) {
                if outside.isEmpty {
                    Text("Every transform is in the pipeline.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
                ForEach(outside, id: \.name) { transform in
                    outsideRow(transform).transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(.snappy(duration: 0.3), value: outside.map(\.name))
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 10).fill(outsideTargeted && leaving ? Ink.accentSoft : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(outsideTargeted && leaving ? Ink.accentBorder : .clear))
            .padding(-4)
            .dropDestination(for: String.self) { items, _ in removeDropped(items) } isTargeted: { outsideTargeted = $0 }
            newTransform
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func outsideRow(_ transform: Config.Transform) -> some View {
        let info = StepInfo(transform: transform)
        let on = info.id == selected
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(Ink.tertiary)
            Text(info.id).font(.system(size: 13.5, weight: .medium, design: .monospaced))
            Badge(text: info.kind)
            Spacer(minLength: 0)
            if transform.offer, !transform.offerKey.isEmpty {
                Text(transform.offerKey.uppercased())
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Ink.inkText)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Ink.ink))
                    .help("Its chip on the pill")
            }
            Tip(text: transform.description.isEmpty
                ? "No description: nothing to ask for out loud, so it runs only from its chip or the pipeline."
                : "Its job: \(transform.description).")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Ink.accentSoft : Ink.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Ink.accentBorder : .clear))
        .contentShape(Rectangle())
        .onTapGesture { selected = info.id }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Select") { selected = info.id }
        .opacity(dragging == .transform(transform.name) ? 0.35 : 1)
        .onDrag { startDrag(.transform(transform.name)) } preview: { dragPreview(info.id) }
        .contextMenu {
            Button("Add to Pipeline") {
                model.checkedWrite([.insertStep("transform: \(ConfigEdit.scalar(transform.name))", at: steps.count)])
            }
            .disabled(!editable)
        }
    }

    // MARK: New transform

    @ViewBuilder
    private var newTransform: some View {
        if creating {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("", text: $newName, prompt: Text("name, like shorter"))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .padding(.horizontal, 8)
                        .frame(width: 200, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(nameProblem == nil || newName.isEmpty ? Ink.accent : Ink.danger))
                        .focused($nameFocused)
                        .onSubmit(createTransform)
                        .onExitCommand(perform: cancelCreate)
                    Segmented(options: [("Prompt", ConfigEdit.Body.prompt), ("Replace", .replace), ("Script", .script)],
                              selection: newBody) { newBody = $0 }
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancelCreate).buttonStyle(PFButton(kind: .soft, height: 30))
                    Button("Create", action: createTransform).buttonStyle(PFButton(kind: .outlineAccent, height: 30))
                        .disabled(nameProblem != nil)
                }
                Text(newName.isEmpty ? bodyHelp : nameProblem ?? bodyHelp)
                    .font(.system(size: 12.5))
                    .foregroundStyle(nameProblem != nil && !newName.isEmpty ? Ink.danger : Ink.tertiary)
            }
            .transition(.opacity)
        } else {
            Button("New Transform…") {
                creating = true
                nameFocused = true
            }
            .buttonStyle(PFButton(kind: .normal, height: 30))
        }
    }

    private var bodyHelp: String {
        switch newBody {
        case .prompt: return "Asks the local model. You write the prompt in the panel on the right."
        case .replace: return "A substitution table. You edit it in the panel on the right."
        case .script: return "A program of yours. Writes transforms/NAME/NAME.py, which returns the text unchanged."
        }
    }

    private var nameProblem: String? {
        let name = newName.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "Give it a name." }
        if name.range(of: #"^[a-z][a-z0-9_]*$"#, options: .regularExpression) == nil {
            return "Lowercase letters, digits and _, starting with a letter."
        }
        if let taken = model.config.transforms.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return "There is already a transform called \(taken.name)."
        }
        if Pipeline.stage(named: name) != nil { return "\(name) is a built-in step." }
        if Scope.reserved.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return "\(name) is a name conditions already read. Pick another."
        }
        return nil
    }

    private func createTransform() {
        guard nameProblem == nil else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        let changes: [ConfigEdit.Change] = [.addTransform(lines: ConfigEdit.newTransform(name, newBody))]
        guard ConfigEdit.applying(changes, to: model.text) != model.text else {
            model.writeError = "`transforms:` is written on one line. Add \(name) in config.yaml, or write the list as a block."
            return
        }
        // The script goes first: the check refuses a command that is not there.
        var wrote: URL?
        if newBody == .script {
            let folder = ConfigStore.directory.appendingPathComponent("transforms/\(name)", isDirectory: true)
            let script = folder.appendingPathComponent("\(name).py")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: script.path) {
                    try ConfigEdit.starterScript.write(to: script, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
                    wrote = script
                }
            } catch {
                model.writeError = "could not write \(script.path): \(error.localizedDescription)"
                return
            }
        }
        withAnimation(.snappy(duration: 0.3)) {
            if let problem = model.tryWrite(changes) {
                if let wrote { try? FileManager.default.removeItem(at: wrote) }
                model.writeError = problem
                return
            }
            selected = name
            cancelCreate()
        }
    }

    private func cancelCreate() {
        creating = false
        newName = ""
        newBody = .prompt
    }

    // MARK: Dragging

    private func dragPreview(_ name: String) -> some View {
        Text(name).font(.system(size: 13.5, weight: .medium, design: .monospaced))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.accentSoft))
    }

    /// The gap a dragged row will land in.
    private var slot: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Ink.accentSoft)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.accentBorder, style: StrokeStyle(lineWidth: 1, dash: [4])))
            .frame(height: 34)
            .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            .allowsHitTesting(false)
    }

    /// Steps keyed by their text, so a row slides to its new place instead of
    /// every row redrawing. A repeated step gets its count.
    private var rows: [(id: String, index: Int, step: ConfigEdit.Step)] {
        var seen: [String: Int] = [:]
        return steps.enumerated().map { index, step in
            let count = seen[step.text, default: 0]
            seen[step.text] = count + 1
            return ("\(step.text)#\(count)", index, step)
        }
    }

    private func target(_ index: Int, _ entered: Bool) {
        if entered { dropTarget = index } else if dropTarget == index { dropTarget = nil }
    }

    /// SwiftUI says when a drag starts but not when it ends, so the button is
    /// watched until it is up.
    private func startDrag(_ item: Dragged) -> NSItemProvider {
        dragging = item
        dragWatch?.invalidate()
        dragWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            DispatchQueue.main.async { dragging = nil; dropTarget = nil; outsideTargeted = false }
        }
        return NSItemProvider(object: item.payload as NSString)
    }

    /// No gap where the dragged step already is: dropping there changes nothing.
    private func showsSlot(_ index: Int) -> Bool {
        guard dropTarget == index else { return false }
        if case .step(let from)? = dragging { return index != from && index != from + 1 }
        return true
    }

    /// A transform step is being dragged, so the list below can take it.
    private var leaving: Bool {
        guard case .step(let index)? = dragging, steps.indices.contains(index) else { return false }
        return transformName(steps[index]) != nil
    }

    /// A step moved to just above row `index`, or a transform written there.
    private func drop(_ items: [String], at index: Int) -> Bool {
        dropTarget = nil
        guard let item = items.first.flatMap(Dragged.init) else { return false }
        switch item {
        case .step(let from):
            let to = from < index ? index - 1 : index
            guard steps.indices.contains(from), to != from else { return false }
            return model.checkedWrite([.moveStepTo(from, to: to)])
        case .transform(let name):
            guard editable else { return false }
            guard model.checkedWrite([.insertStep("transform: \(ConfigEdit.scalar(name))", at: index)]) else { return false }
            selected = name
        }
        return true
    }

    /// A transform step dragged out of the pipeline. Built-in steps stay.
    private func removeDropped(_ items: [String]) -> Bool {
        outsideTargeted = false
        guard case .step(let index)? = items.first.flatMap(Dragged.init),
              steps.indices.contains(index), transformName(steps[index]) != nil else { return false }
        return model.checkedWrite([.removeStep(index)])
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
                             : "A step built into the app.")
                            .font(.system(size: 13)).foregroundStyle(Ink.secondary)
                    }
                    condition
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
            field("Replace table", tip: "One line per output: `wanted: [heard, heard]`. A heard form in slashes is a regular expression, "
                + "and then `$1` in the output is what it captured. `{{name}}` pulls in a list from `lists:`. It costs nothing to run. "
                + "Written to `transforms[].replace`.") {
                if transform.source != nil {
                    Text("Read from \(transform.source?.url.lastPathComponent ?? "its file"). Edit it there.")
                        .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                } else {
                    CheckedField(value: ConfigEdit.transformText(name, key: "replace", in: model.text) ?? "", multiline: true) {
                        model.tryWrite([.transformLines(name, key: "replace", lines: $0.components(separatedBy: "\n"))])
                    }
                }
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

    // MARK: The step's condition

    /// The pipeline steps this transform or built-in step runs as. Usually one.
    private var stepIndices: [Int] {
        let steps = ConfigEdit.steps(in: model.text)
        return steps.indices.filter { ConfigEdit.stepTarget(steps[$0].text).name.caseInsensitiveCompare(id) == .orderedSame }
    }

    private var condition: some View {
        let indices = stepIndices
        let steps = ConfigEdit.steps(in: model.text)
        let fixed = [.vocabulary, .contextSpelling].contains(Pipeline.stage(named: id))
        return ForEach(indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 16) {
                Text(indices.count > 1 ? "In the pipeline, step \(index + 1)" : "In the pipeline")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.secondary)
                if fixed {
                    Note(text: "This pass always runs in its own place, so a condition here would be ignored. Turn it on or off in its own settings.")
                } else if ConfigEdit.stepTakesKeys(index, in: model.text) {
                    field("Only when", tip: "An expression over what the stages above published: `language == \"fr\"`, `input.ok`, "
                        + "`text.matches(/^ok/)`. Empty, the step runs on every dictation. Checked before it is written. Written to the "
                        + "step’s `when:`.") {
                        CheckedField(value: ConfigEdit.stepValue(index, key: "when", in: model.text) ?? "", prompt: "Every dictation",
                                     stamp: steps[index].condition) {
                            model.tryWrite([.stepKey(index, key: "when", value: $0.isEmpty ? nil : ConfigEdit.plainOrQuoted($0))])
                        }
                    }
                    field("Only in apps", tip: "A regular expression in slashes, matched against the name and bundle id of the app "
                        + "you dictate into, as one string and ignoring case: `/slack/`, `/term|ghostty|iterm/`. To leave apps out, anchor a "
                        + "lookahead: `/^(?!.*mail)/`. Empty, it runs in every app. Written to the step’s `app:`.") {
                        CheckedField(value: ConfigEdit.stepValue(index, key: "app", in: model.text) ?? "", prompt: "Every app, or /slack/",
                                     stamp: steps[index].condition) {
                            model.tryWrite([.stepKey(index, key: "app", value: $0.isEmpty ? nil : ConfigEdit.plainOrQuoted($0))])
                        }
                    }
                    if let unless = ConfigEdit.stepValue(index, key: "unless", in: model.text) {
                        Note(text: "Also skipped when \(unless) (`unless:`). Edit that in config.yaml.")
                    }
                } else {
                    Note(text: "Switched off, or written on one line. Switch it on, or edit its condition in config.yaml.")
                }
            }
            .id("condition-\(id)-\(index)-\(steps[index].text)")
            .padding(.top, 16)
            .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
    }

    private func field<Content: View>(_ title: String, tip: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(title: title, tip: tip)
            content()
        }
    }
}

/// A field that checks what you typed before writing it. A refused value
/// stays in the field with the reason under it, and the file keeps the last
/// good one. Esc or Restore puts the saved value back.
private struct CheckedField: View {
    let value: String
    var prompt = ""
    var multiline = false
    /// Anything else the value belongs with, such as the step's other conditions.
    /// If it changes during an edit, the edit is a conflict.
    var stamp = ""
    /// Writes the value, or returns why it cannot.
    let commit: (String) -> String?
    @EnvironmentObject private var settings: SettingsModel
    @State private var text = ""
    /// The saved value `text` started from.
    @State private var base = ""
    @State private var baseStamp = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if multiline {
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 120)
                } else {
                    TextField("", text: $text, prompt: Text(prompt))
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .onSubmit(save)
                }
            }
            .font(.system(size: 12.5, design: .monospaced))
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(problem != nil ? Ink.danger : focused ? Ink.accent : Ink.field))
            .focused($focused)
            .onExitCommand(perform: restore)
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(problem).font(.system(size: 12)).foregroundStyle(Ink.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Restore", action: restore)
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Ink.accent)
                }
                Text("Not saved. The file still has the last value that worked.")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.tertiary)
            } else if multiline, focused {
                Text("Saved when you leave the field. Esc puts back the saved table.")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.tertiary)
            }
        }
        .onAppear(perform: restore)
        .onChange(of: value) { _, _ in if !edited, problem == nil { restore() } }
        .onChange(of: stamp) { _, _ in if !edited, problem == nil { restore() } }
        .onChange(of: settings.revision) { _, _ in restore() }
        .onChange(of: focused) { _, now in if !now { save() } }
    }

    private func trimmed(_ string: String) -> String {
        string.trimmingCharacters(in: multiline ? .newlines : .whitespaces)
    }

    private var edited: Bool { trimmed(text) != trimmed(base) }

    private func save() {
        guard edited else { restore(); return }
        guard trimmed(value) == trimmed(base), stamp == baseStamp else {
            base = value
            baseStamp = stamp
            problem = "config.yaml changed while you were editing. Restore shows the new value. Save again to keep yours."
            return
        }
        let draft = trimmed(text)
        guard draft != trimmed(value) else { problem = nil; return }
        problem = commit(draft)
        if problem == nil { base = draft; text = draft }
    }

    private func restore() {
        text = value
        base = value
        baseStamp = stamp
        problem = nil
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
