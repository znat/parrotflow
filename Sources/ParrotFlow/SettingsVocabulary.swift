import AppKit
import SwiftUI

// MARK: - Reading and writing the two vocabulary files

extension SettingsModel {
    /// "" when the file is missing, nil when it is there but is not UTF-8 text.
    private static func readVocabulary() -> String? {
        let url = ConfigStore.vocabularyURL
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func refreshVocabulary() {
        let text = Self.readVocabulary()
        packNames = [:]
        vocabularyText = text ?? ""
        ownVocabulary = text.flatMap { try? VocabularyEdit.decode($0) }
        do {
            uses = try TermUses.read()
            usesUnreadable = false
        } catch {
            uses = [:]
            usesUnreadable = true
        }
    }

    /// The terms of `vocabulary.yaml`, in file order, spelled as the file keys them.
    var termNames: [String] {
        guard let own = ownVocabulary else { return [] }
        var out: [String] = []
        for name in VocabularyEdit.order(in: vocabularyText) {
            if let key = own.terms.keys.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }),
               !out.contains(key) { out.append(key) }
        }
        return out + own.terms.keys.filter { !out.contains($0) }.sorted()
    }

    func ownTerm(_ name: String) -> Config.Vocabulary.Term? {
        ownVocabulary.flatMap { VocabularyEdit.term(name, in: $0) }
    }

    func uses(of term: String) -> [TermUses.Use] {
        keyedUses(of: term).map(\.use)
    }

    /// Each row with the key it is stored under, which can differ in case from the term.
    func keyedUses(of term: String) -> [(key: String, use: TermUses.Use)] {
        uses.keys.sorted().filter { $0.caseInsensitiveCompare(term) == .orderedSame }
            .flatMap { key in (uses[key] ?? []).map { (key: key, use: $0) } }
    }

    /// The packs in `transcription.vocabulary.packs` that also list this term.
    func packs(listing term: String) -> [String] {
        config.transcription.vocabulary.packs.filter { pack in
            if packNames[pack] == nil { packNames[pack] = VocabularyPacks.termNames(of: pack) }
            return packNames[pack]?.contains(term.lowercased()) == true
        }
    }

    /// Nil when written, otherwise why not.
    func writeVocabulary(_ changes: [VocabularyEdit.Change]) -> String? {
        let url = ConfigStore.vocabularyURL
        try? ConfigStore.createIfMissing()
        let shown = vocabularyText
        guard let current = Self.readVocabulary() else {
            refreshVocabulary()
            return "vocabulary.yaml cannot be read as text. Nothing was written."
        }
        guard current == shown else {
            refreshVocabulary()
            return "vocabulary.yaml changed while the window was open. Nothing was written. Look again, then retry."
        }
        let next = VocabularyEdit.applying(changes, to: shown)
        if let refusal = VocabularyEdit.refusal(of: next, from: shown, changes: changes) { return refusal }
        do {
            try next.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return error.localizedDescription
        }
        refreshVocabulary()
        return nil
    }

    func termProblem(_ name: String, except current: String? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "A term needs a spelling." }
        if trimmed.contains(where: \.isNewline) { return "A term is one line." }
        if let taken = termNames.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }),
           current.map({ taken.caseInsensitiveCompare($0) != .orderedSame }) ?? true {
            return "\(taken) is already a term."
        }
        return nil
    }

    func renameTerm(_ name: String, to new: String) -> String? {
        let trimmed = new.trimmingCharacters(in: .whitespaces)
        if let problem = termProblem(trimmed, except: name) { return problem }
        if let refusal = writeVocabulary([.renameTerm(name, to: trimmed)]) { return refusal }
        do {
            try TermUses.rename(name, to: trimmed)
        } catch {
            return "Renamed, but its sentences stayed under \(name): \(error.localizedDescription)"
        }
        refreshVocabulary()
        return nil
    }

    func deleteTerm(_ name: String) -> String? {
        if let refusal = writeVocabulary([.removeTerm(name)]) { return refusal }
        var failed: [String] = []
        do { try TermUses.forget(name) } catch { failed.append("its sentences: \(error.localizedDescription)") }
        do { _ = try VoiceStore.forget(name) } catch { failed.append("its audio: \(error.localizedDescription)") }
        refreshVocabulary()
        return failed.isEmpty ? nil : "\(name) is deleted, but some of it stayed. " + failed.joined(separator: "; ")
    }

    func forgetUse(_ use: TermUses.Use, under key: String) -> String? {
        do {
            try TermUses.forget(use, under: key)
        } catch {
            return error.localizedDescription
        }
        refreshVocabulary()
        return nil
    }

    func addUse(to term: String, said: String, word: String, belongs: Bool) -> String? {
        let sentence = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.isEmpty else { return "Type a sentence first." }
        guard !usesUnreadable else { return "vocabulary-uses.yaml cannot be read. Fix it in the file first." }
        var span = word.trimmingCharacters(in: .whitespaces)
        if belongs {
            var found: Range<String.Index>?
            var from = sentence.startIndex
            while found == nil, let hit = sentence.range(of: term, options: .caseInsensitive, range: from ..< sentence.endIndex) {
                if TermUses.occurrences(of: String(sentence[hit]), in: sentence).contains(hit) { found = hit }
                from = sentence.index(after: hit.lowerBound)
            }
            guard let found else { return "The sentence must hold \(term) as a whole word." }
            span = String(sentence[found])
        } else {
            guard !span.isEmpty else { return "Type the word that stands where \(term) would go." }
            guard span.caseInsensitiveCompare(term) != .orderedSame else {
                return "Type the ordinary word that stands there, not \(term)."
            }
        }
        guard TermUses.occurrence(of: span, in: sentence) != nil else {
            return "“\(span)” is not a whole word of that sentence."
        }
        let key = uses.keys.first { $0.caseInsensitiveCompare(term) == .orderedSame } ?? term
        let before = uses[key] ?? []
        let narrowed = TermUses.narrowed(sentence, to: span)
        if let stored = before.first(where: { $0.said == narrowed && $0.span == span }) {
            return stored.counter == !belongs ? "That sentence is already there."
                : "That sentence is already there with the other answer. Forget it first, then add it again."
        }
        do {
            try TermUses.record(term: key, said: sentence, span: span, from: .seeded, counter: !belongs)
        } catch {
            return error.localizedDescription
        }
        refreshVocabulary()
        let after = uses[key] ?? []
        if after == before, after.map(\.counter) == before.map(\.counter) {
            return "That sentence is already there."
        }
        return nil
    }

    func setPacks(_ packs: [String]) {
        let path = ["transcription", "vocabulary", "packs"]
        checkedWrite([packs.isEmpty ? .remove(path) : .set(path, ConfigEdit.flowList(packs))])
    }
}

// MARK: - The page

struct VocabularyPage: View {
    @EnvironmentObject var model: SettingsModel
    @Binding var selected: String
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var adding = false
    @State private var newName = ""
    @State private var advanced = false
    @State private var addProblem: String?
    @FocusState private var nameFocused: Bool

    enum Filter: Hashable { case all, heard, bare, undefined }

    private var settings: Config.Transcription.Vocabulary { model.config.transcription.vocabulary }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PageTitle(title: "Vocabulary", subtitle: "Names and words the recogniser gets wrong. "
                + "The app learns them when you correct a dictation. Edit with care.")
            if model.ownVocabulary == nil {
                Note(text: "vocabulary.yaml does not load, so the app runs without it. Fix it in the file.")
            } else if !settings.enabled {
                Note(text: "Vocabulary matching is off, so none of these terms is used. Turn it on under Advanced.")
            }
            terms
            packs
            advancedGroup
        }
        .onAppear {
            if model.ownTerm(selected) == nil { selected = model.termNames.first ?? "" }
        }
    }

    // MARK: Advanced

    private var advancedGroup: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.15)) { advanced.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(advanced ? 90 : 0))
                    Text("Advanced").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Ink.accentText)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(advanced ? "Expanded" : "Collapsed")
            if advanced { matching }
        }
    }

    private var matching: some View {
        VStack(alignment: .leading, spacing: 4) {
            SwitchRow(title: "Vocabulary matching",
                      help: "Looks for words that may be one of your terms, and a small model decides if the term goes there. "
                          + "Off, the transcript is typed as the recogniser wrote it.",
                      tip: "Off also stops the `heard:` renderings. Written to `transcription.vocabulary.enabled`.", on: settings.enabled) {
                model.checkedWrite([.set(["transcription", "vocabulary", "enabled"], settings.enabled ? "false" : "true")])
            }
            let lineSound = model.config.transcription.pipeline?.steps.first { $0.stage == .vocabulary }?.vocabulary.bySound
            SwitchRow(title: "Match by sound",
                      help: lineSound == nil
                          ? "Also looks at words that sound like a term but are spelled differently, such as “cloth code” for Claude Code."
                          : "Set by the vocabulary line in `transcription.pipeline`. Change it there.",
                      tip: "How close the sound must be is `sound_below`. Needs espeak-ng. "
                          + "Written to `transcription.vocabulary.by_sound`.", on: lineSound ?? settings.options.bySound ?? true,
                      disabled: !settings.enabled || lineSound != nil) {
                model.checkedWrite([.set(["transcription", "vocabulary", "by_sound"], (settings.options.bySound ?? true) ? "false" : "true")])
            }
            SwitchRow(title: "Ask when unsure",
                      help: "When the model cannot decide, the pill shows the choices and waits before typing. "
                          + "Off, the word that was heard is typed.",
                      tip: "Written to `transcription.vocabulary.asks`.", on: model.config.asksBeforeTyping,
                      disabled: !settings.enabled) {
                model.checkedWrite([.set(["transcription", "vocabulary", "asks"], model.config.asksBeforeTyping ? "false" : "true")])
            }
            HStack(spacing: 8) {
                Badge(text: "sound_below \(String(format: "%.2f", model.config.soundBelow))")
                Text("Measured, not picked. Change it in config.yaml.").font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
            }
            .font(.system(size: 11.5, design: .monospaced))
            .padding(.top, 4)
        }
    }

    // MARK: Terms

    private var names: [String] { model.termNames }

    private func heardCount(_ name: String) -> Int { model.ownTerm(name)?.pronunciations.count ?? 0 }

    /// No definition of its own, and none from a pack.
    private func undefined(_ name: String) -> Bool {
        model.ownTerm(name)?.definition == nil
            && model.config.vocabulary.terms.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value.definition == nil
    }

    private var shown: [String] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return names.filter { name in
            switch filter {
            case .all: break
            case .heard: if heardCount(name) == 0 { return false }
            case .bare: if heardCount(name) > 0 { return false }
            case .undefined: if !undefined(name) { return false }
            }
            guard !needle.isEmpty else { return true }
            return name.lowercased().contains(needle)
                || (model.ownTerm(name)?.heard.contains { $0.lowercased().contains(needle) } ?? false)
        }
    }

    private var terms: some View {
        SettingsSection(title: "Terms  \(names.count)", tip: "Written to the `terms:` map of vocabulary.yaml. "
            + "Its header asks you not to edit it by hand: this page keeps its comments and order.") {
            Text("Pick one to see how it is heard and the sentences it was confirmed in.")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            HStack(spacing: 10) {
                SearchField(text: $query, prompt: "Find a term or a rendering")
                let heard = names.filter { heardCount($0) > 0 }.count
                Segmented(options: [("All \(names.count)", Filter.all), ("Heard wrong \(heard)", .heard),
                                    ("Spelling only \(names.count - heard)", .bare),
                                    ("No definition \(names.filter(undefined).count)", .undefined)],
                          selection: filter, wrap: true) { filter = $0 }
                    .fixedSize()
            }
            VStack(spacing: 4) {
                ForEach(shown, id: \.self) { row($0) }
                if shown.isEmpty {
                    Text(names.isEmpty ? "No terms yet. Add one, or correct a dictation." : "No term or rendering matches.")
                        .font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
            }
            newTerm
        }
    }

    private func row(_ name: String) -> some View {
        let term = model.ownTerm(name)
        let on = name == selected
        let all = model.uses(of: name)
        let no = all.filter(\.counter).count
        return Button { selected = name } label: {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 13.5, weight: .medium))
                Spacer(minLength: 8)
                if let heard = term?.heard, !heard.isEmpty {
                    Text(heard.joined(separator: ", ")).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Ink.tertiary).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 240, alignment: .trailing)
                }
                if !all.isEmpty { Badge(text: "\(all.count - no) yes · \(no) no") }
                ForEach(model.packs(listing: name), id: \.self) { pack in
                    Text((pack as NSString).lastPathComponent).font(.system(size: 11.5)).foregroundStyle(Ink.accentText)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Ink.accentSoft))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Ink.accentSoft : Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Ink.accentBorder : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private var newTerm: some View {
        if adding {
            let problem = newName.isEmpty ? nil : model.termProblem(newName)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("", text: $newName, prompt: Text("The term as it should be written"))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 8)
                        .frame(width: 260, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(problem == nil ? Ink.accent : Ink.danger))
                        .focused($nameFocused)
                        .onSubmit(create)
                        .onExitCommand(perform: cancel)
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancel).buttonStyle(PFButton(kind: .soft, height: 30))
                    Button("Add", action: create).buttonStyle(PFButton(kind: .outlineAccent, height: 30))
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || problem != nil)
                }
                Text(addProblem ?? problem ?? "Then add how it comes out, or let your corrections teach it.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(addProblem ?? problem != nil ? Ink.danger : Ink.tertiary)
            }
        } else {
            Button("New Term…") {
                adding = true
                nameFocused = true
            }
            .buttonStyle(PFButton(kind: .normal, height: 30))
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        if let problem = model.termProblem(name) { addProblem = problem; return }
        if let refusal = model.writeVocabulary([.addTerm(name)]) { addProblem = refusal; return }
        selected = model.termNames.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
        filter = .all
        query = ""
        cancel()
    }

    private func cancel() {
        adding = false
        newName = ""
        addProblem = nil
    }

    // MARK: Packs

    private var packs: some View {
        let listed = settings.packs
        let builtIn = VocabularyPacks.builtIn
        let own = listed.filter { !builtIn.contains($0) }
        return SettingsSection(title: "Packs", tip: "Written to `transcription.vocabulary.packs` in config.yaml. "
            + "A pack term you also list in vocabulary.yaml is one term: your entry wins, key by key.") {
            Text("Vocabulary files read beside yours. The app never writes to a pack.")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            VStack(spacing: 4) {
                ForEach(builtIn + own, id: \.self) { pack in
                    let on = listed.contains(pack)
                    HStack(spacing: 12) {
                        Text(builtIn.contains(pack) ? pack : (pack as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 13.5, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Badge(text: builtIn.contains(pack) ? "built in" : "your file")
                        Text(status(pack, on: on)).font(.system(size: 13))
                            .foregroundStyle(loaded(pack)?.refusal != nil ? Ink.danger : Ink.secondary).lineLimit(2)
                        Spacer(minLength: 0)
                        if builtIn.contains(pack) {
                            PFSwitch(on: on, label: "Read the \(pack) pack", small: true) {
                                model.setPacks(on ? listed.filter { $0 != pack } : listed + [pack])
                            }
                        } else {
                            Button { model.setPacks(listed.filter { $0 != pack }) } label: {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.tertiary)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Stop reading this pack. The file stays.")
                            .accessibilityLabel("Stop reading \(pack)")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Ink.panel))
                }
            }
            Button("Add a Pack File…", action: pickPack).buttonStyle(PFButton(kind: .normal, height: 30))
        }
    }

    private func loaded(_ pack: String) -> VocabularyPacks.Loaded? {
        model.config.vocabulary.packs.first { $0.name == pack }
    }

    private func status(_ pack: String, on: Bool) -> String {
        guard on else { return pack == "developer" ? "About 550 public tech terms, with definitions." : "Off." }
        switch loaded(pack)?.outcome {
        case .added(let terms, let overridden)?:
            return "\(terms) terms" + (overridden > 0 ? ", \(overridden) also in yours" : "")
        case .refused(let why)?: return why
        case nil: return "Read at the next reload."
        }
    }

    private func pickPack() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.yaml]
        panel.allowsMultipleSelection = false
        panel.message = "A vocabulary file in the same format as vocabulary.yaml. Only its terms are read."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        guard !settings.packs.contains(path) else { return }
        model.setPacks(settings.packs + [path])
    }
}

private struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Ink.tertiary)
            TextField("", text: $text, prompt: Text(prompt)).textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.tertiary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Ink.accent : Ink.field, lineWidth: focused ? 1.5 : 1))
    }
}

// MARK: - The selected term

struct TermAside: View {
    @EnvironmentObject var model: SettingsModel
    @Binding var name: String
    @State private var tab = Tab.term
    @State private var message: String?
    @State private var keepMessage = false
    @State private var confirmDelete = false
    @State private var heardDraft = ""
    @State private var sentence = ""
    @State private var word = ""

    enum Tab: Hashable { case term, uses }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let term = model.ownTerm(name) {
                    header(term)
                    Segmented(options: [("Term", Tab.term), ("Uses \(model.uses(of: name).count)", .uses)], selection: tab) { tab = $0 }
                    if let message { Note(text: message) }
                    if tab == .term {
                        VStack(alignment: .leading, spacing: 16) { termFields(term) }.id(name)
                    } else {
                        usesList
                    }
                    Text("Saved when a field loses focus. The comments and order of vocabulary.yaml stay.")
                        .font(.system(size: 12.5)).foregroundStyle(Ink.tertiary)
                } else {
                    if let message { Note(text: message) }
                    Text("Pick a term to see how it is heard.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: name) { _, _ in
            if keepMessage { keepMessage = false } else { message = nil }
            heardDraft = ""
            sentence = ""
            word = ""
        }
    }

    private func run(_ write: () -> String?) {
        message = write()
    }

    private func select(_ next: String, saying problem: String?) {
        message = problem
        if next != name {
            keepMessage = problem != nil
            name = next
        }
    }

    private func header(_ term: Config.Vocabulary.Term) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            ForEach(model.packs(listing: name), id: \.self) { pack in
                Text("also in \((pack as NSString).lastPathComponent)").font(.system(size: 11.5)).foregroundStyle(Ink.accentText)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Ink.accentSoft))
            }
            Spacer()
            Button("Delete Term") { confirmDelete = true }
                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Ink.danger)
                .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) {
                        let gone = name
                        let next = model.termNames.first { $0 != gone } ?? ""
                        let problem = model.deleteTerm(gone)
                        select(model.ownTerm(gone) == nil ? next : gone, saying: problem)
                    }
                } message: {
                    let uses = model.uses(of: name).count
                    Text("Its \(term.pronunciations.count) rendering(s), \(uses) sentence(s) and any recorded audio go too. This cannot be undone.")
                }
        }
    }

    // MARK: Term

    @ViewBuilder
    private func termFields(_ term: Config.Vocabulary.Term) -> some View {
        let current = name
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(title: "Spelling", tip: "The term as it is written. Renaming it moves its sentences in vocabulary-uses.yaml too.")
            InputField(value: current) { typed in
                let new = typed.trimmingCharacters(in: .whitespaces)
                let problem = model.renameTerm(current, to: new)
                let renamed = model.ownTerm(current) == nil || current.caseInsensitiveCompare(new) == .orderedSame
                let next = model.termNames.first { $0.caseInsensitiveCompare(new) == .orderedSame }
                select(renamed ? next ?? current : current, saying: problem)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(title: "Definition", tip: "What it is, in a few words. The term judge reads it to tell the term from an ordinary word. "
                + "Written to `definition:`.")
            let packDefinition = model.config.vocabulary.terms.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value.definition
            InputField(value: term.definition ?? "",
                       prompt: term.definition == nil ? packDefinition.map { "From a pack: \($0)" } ?? "None" : "None") { text in
                run { model.writeVocabulary([.termKey(current, key: "definition", value: text.isEmpty ? nil : ConfigEdit.scalar(text))]) }
            }
        }
        SwitchRow(title: "Match by spelling",
                  help: term.never ? "Only the renderings below find it. For a term spelled like a common word."
                      : "A word spelled close to it is offered as the term.",
                  tip: "Off writes `floor: off`. Use it when the recogniser writes the term and an ordinary word the same way.",
                  on: !term.never) {
            run { model.writeVocabulary([.termKey(name, key: "floor", value: term.never ? nil : "off")]) }
        }
        heardList(term)
    }

    private func heardList(_ term: Config.Vocabulary.Term) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(title: "Heard as", tip: "How this term comes out of the recogniser. Each one is an exact rule, and its sound is searched for too. "
                + "Written to `pronunciations:`.")
            ForEach(term.pronunciations, id: \.heard) { said in
                HStack(spacing: 8) {
                    Text(said.heard).font(.system(size: 12.5, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                    if let lang = said.lang { Badge(text: lang) }
                    if said.from != .legacy {
                        Text(said.from.rawValue).font(.system(size: 12)).foregroundStyle(Ink.tertiary)
                    }
                    RemoveButton(label: "Remove \(said.heard)") {
                        run { model.writeVocabulary([.removeHeard(name, heard: said.heard)]) }
                    }
                }
                .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ink.panel))
            }
            if term.pronunciations.isEmpty {
                Text("Not heard wrong yet. Its spelling alone finds it.").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
            HStack(spacing: 8) {
                TextField("", text: $heardDraft, prompt: Text("Add how it comes out"))
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.field))
                    .onSubmit { addHeard(term) }
                Button("Add") { addHeard(term) }.buttonStyle(PFButton(kind: .normal, height: 32))
                    .disabled(heardDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.top, 16)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func addHeard(_ term: Config.Vocabulary.Term) {
        let heard = heardDraft.trimmingCharacters(in: .whitespaces)
        guard !heard.isEmpty else { return }
        if heard.caseInsensitiveCompare(name) == .orderedSame {
            message = "That is the term itself. A rendering is a spelling the recogniser writes instead."
            return
        }
        if term.heard.contains(where: { $0.caseInsensitiveCompare(heard) == .orderedSame }) {
            message = "\(heard) is already there."
            return
        }
        message = model.writeVocabulary([.addHeard(name, heard: heard)])
        if message == nil { heardDraft = "" }
    }

    // MARK: Uses

    private var usesList: some View {
        let all = model.keyedUses(of: name)
        return VStack(alignment: .leading, spacing: 16) {
            Text("Sentences where you said yes or no to \(name), on the pill or by a correction. "
                + "The judge reads your answers, and they give the term its portrait.")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            if model.usesUnreadable {
                Note(text: "vocabulary-uses.yaml cannot be read. Fix it in the file first.")
            }
            group("It was \(name)", dot: Ink.accentText, rows: all.filter { !$0.use.counter },
                  empty: "None yet. Each correction to \(name) adds one.")
            group("It was the plain word", dot: Ink.danger, rows: all.filter(\.use.counter),
                  empty: "None. Putting the plain word back over \(name) adds one.")
            addExample
        }
    }

    private func group(_ title: String, dot: InkStyle, rows: [(key: String, use: TermUses.Use)], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(title).font(.system(size: 13)).foregroundStyle(Ink.secondary)
                Text("\(rows.count)").font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let use = row.use
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        sentenceText(use, color: dot).font(.system(size: 13)).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(meta(use)).font(.system(size: 12)).foregroundStyle(Ink.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    RemoveButton(label: "Forget this sentence") {
                        run { model.forgetUse(use, under: row.key) }
                    }
                }
                .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Ink.panel))
            }
            if rows.isEmpty {
                Text(empty).font(.system(size: 13)).foregroundStyle(Ink.tertiary)
            }
        }
    }

    private func sentenceText(_ use: TermUses.Use, color: InkStyle) -> Text {
        guard let range = TermUses.occurrence(of: use.span, in: use.said) else { return Text(use.said) }
        return Text(use.said[..<range.lowerBound])
            + Text(use.said[range]).fontWeight(.semibold).foregroundStyle(color)
            + Text(use.said[range.upperBound...])
    }

    private func meta(_ use: TermUses.Use) -> String {
        let from: String
        switch use.from {
        case .correction: from = "Corrected"
        case .chosen: from = "Answered on the pill"
        case .seeded: from = "Typed, not counted as an answer"
        }
        return from + (use.heard.map { " · heard \($0)" } ?? "")
    }

    private var addExample: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(title: "Add an example", tip: "Written to vocabulary-uses.yaml with `from: seeded`. "
                + "A typed sentence shapes the portrait. The judge does not count it as one of your answers.")
            plainField($sentence, prompt: "A sentence, as you would say it")
            HStack(spacing: 8) {
                plainField($word, prompt: "The word in its place", mono: true)
                Button("It Belongs") { addUse(belongs: true) }.buttonStyle(PFButton(kind: .soft, height: 32))
                Button("It Doesn’t") { addUse(belongs: false) }.buttonStyle(PFButton(kind: .normal, height: 32))
            }
            .disabled(sentence.trimmingCharacters(in: .whitespaces).isEmpty)
            Text("It Belongs needs \(name) in the sentence. It Doesn’t needs the ordinary word that stands where \(name) would go.")
                .font(.system(size: 12.5)).foregroundStyle(Ink.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 16)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func plainField(_ text: Binding<String>, prompt: String, mono: Bool = false) -> some View {
        TextField("", text: text, prompt: Text(prompt))
            .textFieldStyle(.plain).font(.system(size: 13, design: mono ? .monospaced : .default))
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.field))
    }

    private func addUse(belongs: Bool) {
        message = model.addUse(to: name, said: sentence, word: word, belongs: belongs)
        if message == nil {
            sentence = ""
            word = ""
        }
    }
}

private struct RemoveButton: View {
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hover ? Ink.danger : Ink.tertiary)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
