import Foundation
#if os(Windows)
import _FoundationICU

struct TextUnits: OptionSet {
    let rawValue: Int
    static let bySentences = TextUnits(rawValue: 1)
    static let byWords = TextUnits(rawValue: 2)
    static let substringNotRequired = TextUnits(rawValue: 4)
}

extension String {
    /// Sentences and words from the ICU that ships with Swift. Foundation there has neither.
    /// The `swift_` names are the real ones: Swift does not import the C macros that hide them.
    func enumerateSubstrings(
        in range: Range<String.Index>, options: TextUnits,
        _ body: (String?, Range<String.Index>, Range<String.Index>, inout Bool) -> Void
    ) {
        let piece = String(self[range])
        let units = Array(piece.utf16)
        guard !units.isEmpty else { return }
        var status = U_ZERO_ERROR
        units.withUnsafeBufferPointer { buffer in
            let kind = options.contains(.bySentences) ? UBRK_SENTENCE : UBRK_WORD
            guard let breaks = swift_ubrk_open(kind, Locale.current.identifier, buffer.baseAddress, Int32(units.count), &status),
                  status.rawValue <= U_ZERO_ERROR.rawValue
            else { return }
            defer { swift_ubrk_close(breaks) }
            var stop = false
            var from = swift_ubrk_first(breaks)
            while !stop {
                let upto = swift_ubrk_next(breaks)
                guard upto != -1 else { return }
                defer { from = upto }
                // Below 100 is a run of spaces or punctuation, not a word.
                if kind == UBRK_WORD, swift_ubrk_getRuleStatus(breaks) < 100 { continue }
                let start = utf16.index(range.lowerBound, offsetBy: Int(from))
                let end = utf16.index(range.lowerBound, offsetBy: Int(upto))
                body(String(self[start ..< end]), start ..< end, start ..< end, &stop)
            }
        }
    }
}
#endif

#if os(Windows) || PORTABLE_DATES
/// The dates people dictate, in English and French. Apple's detector knows many more shapes.
final class NSDataDetector {
    struct Match {
        let range: NSRange
        let date: Date?
    }

    private static let months: [String: Int] = {
        let names = [
            ["january", "jan", "janvier", "janv"], ["february", "feb", "février", "fevrier", "févr"], ["march", "mar", "mars"],
            ["april", "apr", "avril", "avr"], ["may", "mai"], ["june", "jun", "juin"],
            ["july", "jul", "juillet", "juil"], ["august", "aug", "août", "aout"], ["september", "sep", "sept", "septembre"],
            ["october", "oct", "octobre"], ["november", "nov", "novembre"], ["december", "dec", "décembre", "decembre", "déc"],
        ]
        return Dictionary(uniqueKeysWithValues: names.enumerated().flatMap { at, all in all.map { ($0, at + 1) } })
    }()

    private static let pattern: NSRegularExpression = {
        let month = "(" + months.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ")\\.?"
        let time = #"(?:\s*(?:at|à|,)?\s*\d{1,2}(?:\s*[:h]\s*\d{2}\s*(?:[ap]\.?m\.?)?|\s*[ap]\.?m\.?))?"#
        let forms = [
            #"(\d{4})-(\d{1,2})-(\d{1,2})"#,
            #"(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4}|\d{2})"#,
            #"(\d{1,2})/(\d{1,2})"#,
            #"(\d{1,2})(?:st|nd|rd|th|er)?\s+(?:of\s+)?"# + month + #"(?:,?\s+(\d{4}))?"#,
            month + #"\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?"#,
        ]
        return try! NSRegularExpression(
            pattern: "(?<![\\w/.\\-])(?:" + forms.joined(separator: "|") + ")(?!\\w|[/\\-]\\d)" + time, options: .caseInsensitive)
    }()

    init(types: UInt64) throws {}

    func matches(in text: String, range: NSRange) -> [Match] {
        Self.pattern.matches(in: text, range: range).compactMap { found in
            func said(_ group: Int) -> String? {
                Range(found.range(at: group), in: text).map { text[$0].lowercased() }
            }
            func number(_ group: Int) -> Int? { said(group).flatMap(Int.init) }
            let date: Date?
            if let year = number(1), let month = number(2), let day = number(3) {
                date = Self.day(year, month, day)
            } else if let one = number(4), let two = number(5), let year = number(6) {
                date = Self.numeric(one, two, year < 100 ? 2000 + year : year)
            } else if let one = number(7), let two = number(8) {
                date = Self.numeric(one, two, nil)
            } else if let day = number(9), let month = said(10).flatMap({ Self.months[$0] }) {
                date = Self.day(number(11), month, day)
            } else if let month = said(12).flatMap({ Self.months[$0] }), let day = number(13) {
                date = Self.day(number(14), month, day)
            } else {
                date = nil
            }
            return date.map { Match(range: found.range, date: $0) }
        }
    }

    private static let monthLeads: Bool = {
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "M/d"
        return (order.firstIndex(of: "M") ?? order.startIndex) < (order.firstIndex(of: "d") ?? order.endIndex)
    }()

    private static func numeric(_ one: Int, _ two: Int, _ year: Int?) -> Date? {
        monthLeads ? day(year, one, two) ?? day(year, two, one) : day(year, two, one) ?? day(year, one, two)
    }

    /// No year said: the next time that day comes.
    private static func day(_ year: Int?, _ month: Int, _ day: Int) -> Date? {
        let calendar = Calendar.current
        let this = calendar.component(.year, from: Date())
        for each in year.map({ [$0] }) ?? [this, this + 1] {
            let parts = DateComponents(year: each, month: month, day: day, hour: 12)
            guard let date = calendar.date(from: parts),
                  calendar.dateComponents([.month, .day], from: date) == DateComponents(month: month, day: day)
            else { return nil }
            if year != nil || date >= calendar.startOfDay(for: Date()) { return date }
        }
        return nil
    }
}
#endif
