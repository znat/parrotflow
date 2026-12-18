import Foundation

/// `--suggest "<sentence>"` — the rows the correction panel would propose.
///
/// One word per line, nothing when it proposes nothing.
enum SuggestCommand {
    static func run(text: String, language: String?) -> Int32 {
        for row in VocabularySuggest.rows(in: text, language: language) {
            print(row.heard)
        }
        return 0
    }
}
