import Foundation
import Yams

/// The people meeting notes can name, from `people.yaml` files. Names only:
/// voices stay on this Mac, in `Voiceprints`.
///
/// The personal file is always read first. `meetings.people` adds more, such
/// as one committed in a repo. A person's key is their email, else
/// `<file>/<id>`. The first file to hold a key wins.
struct People {

    struct Person: Codable, Equatable {
        var id: String
        var name: String
        var aliases: [String] = []
        var email: String?
        var me = false

        init(id: String, name: String, email: String? = nil, me: Bool = false) {
            self.id = id
            self.name = name
            self.email = email
            self.me = me
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
            aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
            email = try c.decodeIfPresent(String.self, forKey: .email).flatMap { $0.isEmpty ? nil : $0 }
            me = try c.decodeIfPresent(Bool.self, forKey: .me) ?? false
        }
    }

    struct File {
        let url: URL
        var label: String
        var domains: [String] = []
        var people: [Person] = []

        func key(_ person: Person) -> String {
            person.email.map { $0.lowercased() } ?? "\(label)/\(person.id)"
        }
    }

    private struct Written: Decodable {
        var name: String?
        var domains: [String]?
        var people: [Person]?
    }

    var files: [File]

    static let personalLabel = "personal"

    static var personalURL: URL { ConfigStore.directory.appendingPathComponent("people.yaml") }

    /// Every file, personal first. A missing personal file is empty. A personal
    /// file that cannot be read loads nothing, so it is never saved over.
    static func load(config: Config?) -> (People, [String]) {
        var problems: [String] = []
        var files: [File] = []
        let paths = [personalURL] + (config?.meetings.people ?? []).map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
        }
        for url in paths where !files.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            let personal = files.isEmpty
            var file = File(url: url, label: personal ? personalLabel : defaultLabel(url))
            if FileManager.default.fileExists(atPath: url.path) {
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    let written = try YAMLDecoder().decode(Written.self, from: text)
                    if !personal, let name = written.name, !name.isEmpty { file.label = name }
                    file.domains = (written.domains ?? []).map { $0.lowercased() }
                    file.people = written.people ?? []
                } catch {
                    problems.append("\(url.path): \(error.localizedDescription)")
                    if personal { return (People(files: []), problems) }
                    continue
                }
            } else if !personal {
                problems.append("\(url.path): not found")
                continue
            }
            files.append(file)
        }
        return (People(files: files), problems)
    }

    /// `~/code/acme-api/.parrotflow/people.yaml` is `acme-api`.
    static func defaultLabel(_ url: URL) -> String {
        let folder = url.deletingLastPathComponent()
        return folder.lastPathComponent == ".parrotflow"
            ? folder.deletingLastPathComponent().lastPathComponent
            : url.deletingPathExtension().lastPathComponent
    }

    func person(_ key: String) -> Person? {
        for file in files {
            if let person = file.people.first(where: { file.key($0) == key }) { return person }
        }
        return nil
    }

    func name(_ key: String) -> String? { person(key)?.name }

    var me: String? {
        for file in files {
            if let person = file.people.first(where: \.me) { return file.key(person) }
        }
        return nil
    }

    /// A key by name, other name or email, any case.
    func find(_ text: String) -> String? {
        for file in files {
            for person in file.people where Self.answers(person, to: text) { return file.key(person) }
        }
        return nil
    }

    /// Whether `text` is this person's name, other name or email, any case.
    static func answers(_ person: Person, to text: String) -> Bool {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return false }
        let names = [person.name] + person.aliases + (person.email.map { [$0] } ?? [])
        return names.contains { $0.lowercased() == wanted }
    }

    /// Marks one person as you and nobody else. Returns the files to save.
    mutating func setMe(_ key: String) -> [Int] {
        guard let owner = files.firstIndex(where: { file in file.people.contains { file.key($0) == key } })
        else { return [] }
        var changed: [Int] = []
        for index in files.indices {
            for slot in files[index].people.indices {
                let wanted = index == owner && files[index].key(files[index].people[slot]) == key
                if files[index].people[slot].me != wanted {
                    files[index].people[slot].me = wanted
                    if !changed.contains(index) { changed.append(index) }
                }
            }
        }
        return changed
    }

    /// Adds a person to the file whose `domains` hold their email, else to
    /// the personal file. Returns their key and the file to save.
    mutating func add(name: String, email: String?, me: Bool = false) -> (key: String, file: Int) {
        let email = email.flatMap { $0.isEmpty ? nil : $0.lowercased() }
        let domain = email.flatMap { $0.split(separator: "@").last.map(String.init) }
        let index = domain.flatMap { domain in files.firstIndex { $0.domains.contains(domain) } } ?? 0
        let base = Self.slug(name)
        var id = base
        var number = 2
        while files[index].people.contains(where: { $0.id == id }) {
            id = "\(base)-\(number)"
            number += 1
        }
        let person = Person(id: id, name: name, email: email, me: me)
        files[index].people.append(person)
        return (files[index].key(person), index)
    }

    static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? "person" : words.joined(separator: "-")
    }

    /// Written by hand, so a teammate reads the same layout they committed.
    func save(_ index: Int) throws {
        let file = files[index]
        var lines: [String] = []
        if file.label != Self.personalLabel { lines.append("name: \(quoted(file.label))") }
        if !file.domains.isEmpty { lines.append("domains: [\(file.domains.map(quoted).joined(separator: ", "))]") }
        if !lines.isEmpty { lines.append("") }
        lines.append(file.people.isEmpty ? "people: []" : "people:")
        for person in file.people {
            lines.append("  - id: \(quoted(person.id))")
            lines.append("    name: \(quoted(person.name))")
            if !person.aliases.isEmpty {
                lines.append("    aliases: [\(person.aliases.map(quoted).joined(separator: ", "))]")
            }
            if let email = person.email { lines.append("    email: \(quoted(email))") }
            if person.me { lines.append("    me: true") }
        }
        try FileManager.default.createDirectory(
            at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try (lines.joined(separator: "\n") + "\n").write(to: file.url, atomically: true, encoding: .utf8)
    }

    private func quoted(_ text: String) -> String {
        let plain = text.allSatisfy { $0.isLetter || $0.isNumber || " -_.@".contains($0) }
            && text.first.map { $0.isLetter || $0.isNumber } == true
            && text.contains(where: \.isLetter) && text.last != " "
            && !["true", "false", "null", "yes", "no", "on", "off"].contains(text.lowercased())
        return plain ? text : MeetingTranscript.yamlString(text)
    }

    /// Held across a whole read, change and write of the people files and the
    /// voices, so two commands at once do not drop each other's additions.
    static func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: ConfigStore.directory, withIntermediateDirectories: true)
        let path = ConfigStore.directory.appendingPathComponent(".people.lock").path
        let lock = open(path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { flock(lock, LOCK_UN) }
        return try body()
    }
}
