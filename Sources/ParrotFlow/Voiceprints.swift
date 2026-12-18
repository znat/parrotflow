import Foundation

/// The voices of named people, on this Mac only: `<config>/voices/index.json`.
/// Never in a people file, which may be committed and shared.
struct Voiceprints: Codable {

    struct Sample: Codable {
        let person: String
        let meeting: String
        let speaker: String
        let seconds: Double
        let added: Date
        let embedding: [Float]
    }

    struct Match {
        let person: String
        let score: Float
    }

    var model = "fluidaudio-offline"
    var samples: [Sample] = []

    /// Measured on six meetings: the same voice in two recordings scored 0.90
    /// to 0.96, two different voices at most 0.46, and 0.09 typically.
    static let sure: Float = 0.75
    static let likely: Float = 0.55
    /// A cluster with less speech than this has a voiceprint too noisy to learn from.
    static let learnSeconds = 15.0
    static let keptPerPerson = 20

    static var url: URL {
        ConfigStore.directory.appendingPathComponent("voices", isDirectory: true)
            .appendingPathComponent("index.json")
    }

    /// Empty when there is no file yet. Throws on a file it cannot read, so it
    /// is never overwritten with nothing.
    static func load() throws -> Voiceprints {
        guard FileManager.default.fileExists(atPath: url.path) else { return Voiceprints() }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Voiceprints.self, from: data)
    }

    func save() throws {
        let folder = Self.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }

    /// Each person's best score against `voiceprint`, best first.
    func matches(_ voiceprint: [Float]) -> [Match] {
        var best: [String: Float] = [:]
        for sample in samples where sample.embedding.count == voiceprint.count {
            let score = Self.cosine(sample.embedding, voiceprint)
            if score > best[sample.person] ?? -1 { best[sample.person] = score }
        }
        return best.map { Match(person: $0.key, score: $0.value) }.sorted { $0.score > $1.score }
    }

    /// Replaces this meeting's earlier sample of the same speaker, and keeps
    /// the newest `keptPerPerson` per person.
    mutating func learn(_ sample: Sample) {
        samples.removeAll { $0.meeting == sample.meeting && $0.speaker == sample.speaker }
        samples.append(sample)
        let theirs = samples.enumerated().filter { $0.element.person == sample.person }
        if theirs.count > Self.keptPerPerson {
            let oldest = theirs.sorted { $0.element.added < $1.element.added }
                .prefix(theirs.count - Self.keptPerPerson).map(\.offset)
            for index in oldest.sorted(by: >) { samples.remove(at: index) }
        }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0, left: Float = 0, right: Float = 0
        for index in a.indices {
            dot += a[index] * b[index]
            left += a[index] * a[index]
            right += b[index] * b[index]
        }
        let norm = (left * right).squareRoot()
        return norm > 0 ? dot / norm : 0
    }
}
