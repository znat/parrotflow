import Foundation
import SwiftUI

/// One thing the panel taught: what was heard and what it should be.
struct TaughtRule: Equatable {
    var heard: String
    var corrected: String
    /// What the term is, typed in the panel when this rule creates it.
    var definition: String?
}

/// One row of the panel.
struct CorrectionRow: Identifiable, Equatable {
    let id = UUID()
    /// The words as the decoder wrote them. Editable, so a name the decoder
    /// split in two can be widened by typing — "red" into "red crawl". That is
    /// the whole reason it is a field and not a label.
    var heard: String
    var corrected: String = ""
    /// Proposed by the spell check rather than typed. Only used to decide
    /// where the caret starts.
    var suggested: Bool = false
}

final class CorrectionModel: ObservableObject {
    @Published var rows: [CorrectionRow] = []
    /// The live Context appearance shared with the pill and launch panel.
    @Published var theme: ContextAppearance = .system
    /// The live `feedback.primary_color` used by fields and primary actions.
    @Published var primaryColor = ContextIdentity.defaultPrimary

    /// The sentence the panel opened on, kept so the corrected text can be
    /// built by applying the rules to it. The rows are not the sentence — they
    /// are the words that looked wrong — so nothing can be reassembled from
    /// them.
    private(set) var sentence = ""

    /// Whether the app proposed these rows or you summoned the panel.
    /// Summoned it is a form; proposed it is a question, so it says what it
    /// would learn and where, and answers yes or no.
    private(set) var proposed = false

    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    /// Would saving (heard, corrected) create a term. The app sets the same test
    /// the pill uses.
    var createsTerm: (String, String) -> Bool = { _, _ in true }
    /// What each new term is, keyed by the row it was typed on, so fixing the
    /// spelling keeps it. Read across every row that names the term.
    @Published var definitions: [UUID: String] = [:]

    /// The rows that would be written. A row is a rule when both halves are
    /// filled in and they differ.
    func rules() -> [TaughtRule] {
        let fresh = Set(newTerms().map { $0.term.lowercased() })
        return rows.compactMap { row in
            let heard = row.heard.trimmingCharacters(in: .whitespacesAndNewlines)
            let corrected = row.corrected.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty, !corrected.isEmpty, heard != corrected else { return nil }
            return TaughtRule(heard: heard, corrected: corrected,
                              definition: fresh.contains(corrected.lowercased()) ? typed(for: corrected) : nil)
        }
    }

    /// Terms the rows would create, once each, with the first row that names it.
    func newTerms() -> [(row: UUID, term: String)] {
        var seen = Set<String>()
        return rows.compactMap { row in
            let heard = row.heard.trimmingCharacters(in: .whitespacesAndNewlines)
            let corrected = row.corrected.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty, !corrected.isEmpty, heard != corrected,
                  createsTerm(heard, corrected),
                  seen.insert(corrected.lowercased()).inserted else { return nil }
            return (row.id, corrected)
        }
    }

    func definition(of row: UUID, term: String) -> Binding<String> {
        Binding(get: { self.typed(for: term) ?? "" },
                set: { self.definitions[row] = $0 })
    }

    private func typed(for term: String) -> String? {
        rows.filter { $0.corrected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == term.lowercased() }
            .compactMap { definitions[$0.id] }
            .first { !$0.isEmpty }
    }

    /// The sentence with what the panel taught applied to it.
    ///
    /// `applyExact` rather than a string replace, so the panel and the pipeline
    /// agree on what a rule does to a sentence — word boundaries and case
    /// included. See `Replacements.exact`.
    func correctedText() -> String {
        let taught = rules()
        guard !taught.isEmpty else { return sentence }
        return Replacements.applyExact(
            to: sentence,
            rules: taught.map {
                Config.Transcription.Rule(source: $0.heard, replacement: $0.corrected)
            }
        )
    }

    // MARK: - Loading

    /// Open on a sentence: a row per word the dictionary does not know.
    ///
    /// A sentence with nothing suspect in it gets one blank row rather than no
    /// rows. You came here to teach a word; the panel has to have somewhere to
    /// type it. That is 33 of the 56 sentences measured — see
    /// `VocabularySuggest`.
    func load(sentence: String, language: String? = nil) {
        definitions = [:]
        self.sentence = sentence
        self.proposed = false
        rows = VocabularySuggest.rows(in: sentence, language: language).map {
            CorrectionRow(heard: $0.heard, suggested: true)
        }
        if rows.isEmpty { rows = [CorrectionRow(heard: "")] }
        focusFirstRow()
    }

    /// Open with the rules already filled in — a model proposed them, you
    /// confirm them.
    ///
    /// More than one row when the utterance carried more than one correction:
    /// "Tasmeen spells T A S M E E N and Mick spells M I K" is two rules, and
    /// splitting them across two panels would mean saying it twice.
    func load(rules proposed: [(heard: String, corrected: String)], over sentence: String = "") {
        definitions = [:]
        self.sentence = sentence
        self.proposed = true
        rows = proposed.map { proposal in
            // The possessive belongs to the sentence, not to the name. Saved as
            // it stands, `Precey's -> Praizy's` teaches a term called `Praizy's`
            // beside the one called `Praizy`, and a vocabulary that holds both
            // is worse than one that holds neither.
            var rule = proposal
            if let mine = Vocabulary.possessive(in: rule.corrected),
               let theirs = Vocabulary.possessive(in: rule.heard) {
                rule.corrected = String(rule.corrected.dropLast(mine.suffix.count))
                rule.heard = String(rule.heard.dropLast(theirs.suffix.count))
            }
            return CorrectionRow(heard: rule.heard, corrected: rule.corrected)
        }
        if rows.isEmpty { rows = [CorrectionRow(heard: "")] }
        focusFirstRow()
    }

    // MARK: - Editing

    /// Drop a row. The last one is emptied rather than removed, so the panel is
    /// never a window with no fields in it.
    func remove(_ id: UUID) {
        guard rows.count > 1 else {
            rows = [CorrectionRow(heard: "")]
            focusFirstRow()
            return
        }
        if let text = definitions.removeValue(forKey: id),
           let gone = rows.first(where: { $0.id == id }) {
            let term = gone.corrected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let heir = rows.first(where: {
                $0.id != id && $0.corrected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == term
            }), definitions[heir.id] == nil {
                definitions[heir.id] = text
            }
        }
        rows.removeAll { $0.id == id }
        if focus?.row == id { focusFirstRow() }
    }

    /// A row to type a pair into that the spell check did not propose. The
    /// caret goes to it — you pressed the button because you have a word.
    func addRow() {
        let row = CorrectionRow(heard: "")
        rows.append(row)
        focus = Cell(row: row.id, column: .heard)
    }

    // MARK: - Focus

    enum Column: Hashable { case heard, corrected, definition }

    /// One editable thing on the panel.
    struct Cell: Hashable {
        let row: UUID
        let column: Column
    }

    /// Where the caret is. Published rather than owned by the view, because Tab
    /// is caught on the panel — a text field swallows it before SwiftUI sees
    /// it — and the panel can only move focus by writing it here.
    @Published var focus: Cell?

    /// The cells Tab walks, in the order it walks them: across a row, then down
    /// to the next.
    private var ring: [Cell] {
        rows.flatMap { row in
            [Cell(row: row.id, column: .heard),
             Cell(row: row.id, column: .corrected)]
        } + newTerms().map { Cell(row: $0.row, column: .definition) }
    }

    /// One cell on, or back with Shift. Wraps, so Tab off the end of the last
    /// row returns to the first rather than dropping focus out of the panel.
    func moveFocus(by step: Int) {
        let ring = self.ring
        guard !ring.isEmpty else { return }
        guard let focus, let index = ring.firstIndex(of: focus) else {
            self.focus = ring.first
            return
        }
        self.focus = ring[(index + step + ring.count) % ring.count]
    }

    /// Where the caret starts: the right-hand side of the first proposed row,
    /// because the left-hand side is already right. With nothing proposed there
    /// is one blank row and the left side is the only thing to fill in.
    private func focusFirstRow() {
        guard let first = rows.first else { return focus = nil }
        focus = Cell(row: first.id, column: first.suggested ? .corrected : .heard)
    }
}
