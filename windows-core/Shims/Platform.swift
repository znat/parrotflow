import Foundation

enum ContextAppearance: String, Codable, CaseIterable { case dark, light, system }

enum CodingAgent: String, CaseIterable { case claude, codex, mini }

enum Keychain {
    static func read(_ account: String) -> String? { nil }
}

enum Permissions {
    static var isRunningFromBuildDirectory: Bool { true }
}

extension Context {
    typealias Settings = Config.Transcription.ContextRead
    struct Press {
        let outcome: Result<Capture, Declined>
        let ms: Double
        let run: Int
    }
    static func settledPress(run: Int?) async -> (press: Press?, late: Bool) { (nil, false) }
}

enum ModifierKey: String, CaseIterable {
    case rightOption, leftOption, rightCommand, leftCommand, rightControl, leftControl, rightShift, leftShift, function

    init?(name: String) {
        let key = name.lowercased().filter(\.isLetter)
        guard let found = Self.allCases.first(where: { $0.rawValue.lowercased() == key || (key == "fn" && $0 == .function) })
        else { return nil }
        self = found
    }
    var displayName: String { rawValue }
}

/// Every word is a real word: what the app concludes when the spelling service times out.
final class NSSpellChecker {
    nonisolated(unsafe) static let shared = NSSpellChecker()
    func checkSpelling(
        of word: String, startingAt: Int, language: String?, wrap: Bool,
        inSpellDocumentWithTag: Int, wordCount: UnsafeMutablePointer<Int>?
    ) -> NSRange { NSRange(location: NSNotFound, length: 0) }
}
