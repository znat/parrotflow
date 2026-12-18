import Foundation
import Yams

/// `transcription.vocabulary.packs`: vocabulary files read beside
/// `vocabulary.yaml` and never written to.
///
/// Merged as YAML, before decoding, so a pack term reads exactly as it would
/// copied into `vocabulary.yaml`. A term is one entry whatever its case, under
/// the person's spelling. Per term, a key the person's entry writes wins, a key
/// it leaves out or empty comes from the pack, and renderings from both are kept. That
/// is what keeps learning working: a correction writes `pronunciations:` into
/// `vocabulary.yaml`, and the pack's `definition:` and `expect:` stay.
enum VocabularyPacks {
    struct Loaded: Equatable {
        var name: String
        var outcome: Outcome

        var refusal: String? {
            if case .refused(let why) = outcome { why } else { nil }
        }
    }

    enum Outcome: Equatable {
        /// `overridden`: pack terms `vocabulary.yaml` also has an entry for.
        case added(terms: Int, overridden: Int)
        case refused(String)
    }

    private struct Refusal: Error {
        let why: String
    }

    static var directory: URL {
        ConfigStore.builtInDirectory.appendingPathComponent("vocabulary", isDirectory: true)
    }

    static var builtIn: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".yaml") }.map { String($0.dropLast(".yaml".count)) }.sorted()
    }

    /// The same parser `YAMLDecoder` uses on a string, so a merged node decodes
    /// the way the text would have.
    static func node(of text: String) throws -> Node {
        let parser = try Yams.Parser(yaml: text, resolver: Resolver.basic.appending(.merge))
        return try parser.singleRoot() ?? Node("")
    }

    /// `own` is the root of `vocabulary.yaml`, nil when there is none.
    static func vocabulary(own: Node?, packs: [String]) -> Config.Vocabulary {
        var root = own?.mapping ?? [:]
        var terms = Array(root["terms"]?.mapping ?? [:]).map { ($0.key, $0.value) }
        var at: [String: Int] = [:]
        for (index, term) in terms.enumerated() {
            guard let word = term.0.string?.lowercased(), at[word] == nil else { continue }
            at[word] = index
        }
        let mine = Set(at.keys)

        var loaded: [Loaded] = []
        var builtIn: Set<String> = [], listed: Set<String> = mine
        for name in packs {
            let pack: Node.Mapping
            do { pack = try self.terms(of: name) } catch {
                let why = (error as? Refusal)?.why ?? CheckConfigCommand.describe(error)
                loaded.append(Loaded(name: name, outcome: .refused(why)))
                continue
            }
            var overridden = 0
            for (key, entry) in pack {
                guard let word = key.string?.lowercased() else { continue }
                if mine.contains(word) { overridden += 1 }
                if isPath(name) { listed.insert(word) } else { builtIn.insert(word) }
                if let index = at[word] {
                    terms[index].1 = .mapping(merged(terms[index].1, under: entry))
                } else {
                    at[word] = terms.count
                    terms.append((key, entry))
                }
            }
            loaded.append(Loaded(name: name, outcome: .added(terms: pack.count, overridden: overridden)))
        }

        root["terms"] = .mapping(Node.Mapping(terms))
        var vocabulary: Config.Vocabulary
        do {
            vocabulary = try YAMLDecoder().decode(Config.Vocabulary.self, from: .mapping(root))
        } catch {
            Log.write("vocabulary packs could not be merged (\(error)); reading vocabulary.yaml alone")
            vocabulary = own.flatMap { try? YAMLDecoder().decode(Config.Vocabulary.self, from: $0) }
                ?? Config.Vocabulary()
        }
        vocabulary.packs = loaded
        vocabulary.builtInOnly = builtIn.subtracting(listed)
        return vocabulary
    }

    /// The lowercased names a pack lists, or none when it cannot be read.
    static func termNames(of name: String) -> Set<String> {
        Set(((try? terms(of: name)) ?? [:]).keys.compactMap { $0.string?.lowercased() })
    }

    private static func terms(of name: String) throws -> Node.Mapping {
        let url: URL
        if isPath(name) {
            url = URL(fileURLWithPath: (name as NSString).expandingTildeInPath)
        } else if builtIn.contains(name) {
            url = directory.appendingPathComponent(name + ".yaml")
        } else {
            throw Refusal(why: "not a built-in pack (have: \(builtIn.joined(separator: ", ")))."
                + " A pack file of your own is a path starting with / or ~")
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw Refusal(why: "\(url.path) could not be read")
        }
        let root = try node(of: text)
        _ = try YAMLDecoder().decode(Config.Vocabulary.self, from: root)
        return root.mapping?["terms"]?.mapping ?? [:]
    }

    private static func isPath(_ name: String) -> Bool {
        name.hasPrefix("/") || name.hasPrefix("~")
    }

    private static let renderings = ["pronunciations", "heard"]

    /// Renderings go into one `pronunciations:` list, yours first, because the
    /// decoder keeps the first entry of a spelling and reads that list first.
    private static func merged(_ own: Node, under pack: Node) -> Node.Mapping {
        let mine = entry(own), theirs = entry(pack)
        var out = mine
        for (key, value) in theirs where !renderings.contains(key.string ?? "") {
            if out[key] == nil || out[key]?.null != nil { out[key] = value }
        }
        let said = [mine, theirs].flatMap { keys in
            renderings.flatMap { keys[$0]?.sequence.map(Array.init) ?? [] }
        }
        if !said.isEmpty { out["pronunciations"] = .sequence(Node.Sequence(said)) }
        return out
    }

    /// A term's entry as keys, whichever of the shorthands it was written in.
    private static func entry(_ node: Node) -> Node.Mapping {
        switch node {
        case .mapping(let keys): return keys
        case .sequence: return ["heard": node]
        case .scalar where node.null != nil: return [:]
        case .scalar: return ["floor": node]
        default: return [:]
        }
    }
}
