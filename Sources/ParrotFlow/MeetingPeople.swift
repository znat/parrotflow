import Foundation
import Yams

/// Puts names on a meeting's speakers: from the voices this Mac knows after a
/// meeting, and by hand with `--meeting-name`.
enum MeetingPeople {

    static let usage = """
        usage: ParrotFlow --meeting-speakers <meeting folder>
               ParrotFlow --meeting-name <meeting folder> <S2> <name> [--email <address>]
               ParrotFlow --meeting-match <meeting folder>
        """

    /// Names each speaker that has no name yet. A sure match is named and its
    /// voice learned; a likely one is kept as a guess. Returns what it did.
    static func identify(
        _ result: inout MeetingTranscript.Result, meeting: String, people: People, voices: inout Voiceprints
    ) -> [String] {
        var said: [String] = []
        for index in result.speakers.indices where result.speakers[index].person == nil {
            result.speakers[index].guess = nil
            result.speakers[index].score = nil
            let speaker = result.speakers[index]
            if result.hasMine, speaker.label == MeetingTranscript.mine {
                result.speakers[index].person = people.me
                continue
            }
            guard let voiceprint = speaker.voiceprint,
                  let best = voices.matches(voiceprint).first(where: { people.person($0.person) != nil })
            else { continue }
            let shown = result.name(speaker.label, people: people)
            let name = people.name(best.person) ?? best.person
            if best.score >= Voiceprints.sure {
                result.speakers[index].person = best.person
                result.speakers[index].guess = nil
                result.speakers[index].score = best.score
                said.append(String(format: "%@ is %@ (%.2f)", shown, name, best.score))
                if speaker.seconds >= Voiceprints.learnSeconds {
                    voices.learn(sample(of: speaker, person: best.person, meeting: meeting, voiceprint: voiceprint))
                }
            } else if best.score >= Voiceprints.likely {
                result.speakers[index].guess = best.person
                result.speakers[index].score = best.score
                said.append(String(format: "%@ may be %@ (%.2f)", shown, name, best.score))
            }
        }
        return said
    }

    static func sample(
        of speaker: MeetingTranscript.Speaker, person: String, meeting: String, voiceprint: [Float]
    ) -> Voiceprints.Sample {
        Voiceprints.Sample(
            person: person, meeting: meeting, speaker: speaker.label, seconds: speaker.seconds,
            added: Date(), embedding: voiceprint
        )
    }

    // MARK: - Commands

    static func speakers(folder path: String) -> Int32 {
        let folder = url(path)
        guard let segments = read(folder) else { return 1 }
        let (people, problems) = People.load(config: try? ConfigStore.load())
        problems.forEach { print("! people: \($0)") }
        let result = segments.result
        for speaker in result.speakers {
            var line = String(format: "%@  %@  %.0fs", speaker.label, result.name(speaker.label, people: people),
                              speaker.seconds)
            if let guess = speaker.guess, let score = speaker.score {
                line += String(format: "  · may be %@ (%.2f)", people.name(guess) ?? guess, score)
            } else if speaker.person != nil, let score = speaker.score {
                line += String(format: "  · matched %.2f", score)
            }
            if speaker.voiceprint == nil, speaker.label != MeetingTranscript.mine || !result.hasMine {
                line += "  · no voiceprint"
            }
            print(line)
        }
        return 0
    }

    static func name(folder path: String, label: String, as text: String, email: String?) -> Int32 {
        let folder = url(path)
        guard let segments = read(folder) else { return 1 }
        var result = segments.result
        guard let index = result.speakers.firstIndex(where: { $0.label == label }) else {
            print("✗ no speaker \(label) in this meeting: \(result.speakers.map(\.label).joined(separator: ", "))")
            return 1
        }
        let config = try? ConfigStore.load()
        var (people, problems) = People.load(config: config)
        problems.forEach { print("! people: \($0)") }
        guard !people.files.isEmpty else {
            print("✗ \(People.personalURL.path) could not be read; fix it before naming anyone")
            return 1
        }
        var voices: Voiceprints
        do {
            voices = try Voiceprints.load()
        } catch {
            print("✗ \(Voiceprints.url.path): \(error.localizedDescription)")
            return 1
        }

        let isMe = result.hasMine && label == MeetingTranscript.mine
        var changed: [Int] = []
        var added: Int?
        let key: String
        let byName = people.find(text)
        let byEmail = email.flatMap { people.find($0) }
        if let byEmail, let person = people.person(byEmail), !People.answers(person, to: text) {
            print("✗ \(email ?? "") is \(person.name) in the people files, not \(text)")
            return 1
        }
        if byEmail == nil, let email, let byName, let other = people.person(byName)?.email {
            print("✗ \(text) is \(other) in the people files, not \(email)")
            return 1
        }
        if let found = byEmail ?? byName {
            key = found
        } else {
            let new = people.add(name: text, email: email)
            key = new.key
            added = new.file
            changed.append(new.file)
        }
        if isMe { changed += people.setMe(key).filter { !changed.contains($0) } }
        for file in changed {
            do {
                try people.save(file)
            } catch {
                print("✗ \(people.files[file].url.path): \(error.localizedDescription)")
                return 1
            }
        }
        if let added { print("+ \(text) in \(people.files[added].url.path)") }

        result.speakers[index].person = key
        result.speakers[index].guess = nil
        result.speakers[index].score = nil
        let meeting = folder.lastPathComponent
        if let voiceprint = result.speakers[index].voiceprint {
            voices.learn(sample(of: result.speakers[index], person: key, meeting: meeting, voiceprint: voiceprint))
        }
        let said = identify(&result, meeting: meeting, people: people, voices: &voices)
        do {
            try voices.save()
            try MeetingTranscript.write(result, into: folder, audio: segments.audio ?? frontMatterAudio(folder),
                                        people: people)
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
        print("✓ \(label) is \(people.name(key) ?? key)")
        said.forEach { print("  \($0)") }
        return 0
    }

    static func match(folder path: String) -> Int32 {
        let folder = url(path)
        guard let segments = read(folder) else { return 1 }
        var result = segments.result
        let (people, problems) = People.load(config: try? ConfigStore.load())
        problems.forEach { print("! people: \($0)") }
        var voices: Voiceprints
        do {
            voices = try Voiceprints.load()
        } catch {
            print("✗ \(Voiceprints.url.path): \(error.localizedDescription)")
            return 1
        }
        let said = identify(&result, meeting: folder.lastPathComponent, people: people, voices: &voices)
        do {
            if !said.isEmpty { try voices.save() }
            try MeetingTranscript.write(result, into: folder, audio: segments.audio ?? frontMatterAudio(folder),
                                        people: people)
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
        said.forEach { print("  \($0)") }
        print("✓ \(said.isEmpty ? "no voice matched" : "\(said.count) matched")")
        return 0
    }

    private static func url(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    private static func read(_ folder: URL) -> MeetingTranscript.Segments? {
        do {
            var segments = try MeetingTranscript.Segments.read(from: folder)
            if segments.hasMine == nil { segments.hasMine = frontMatter(folder)?.speakers?["S1"] == "me" }
            return segments
        } catch {
            print("✗ \(folder.appendingPathComponent("segments.json").path): \(error.localizedDescription)")
            return nil
        }
    }

    /// Files written before `segments.json` kept `hasMine` and the audio path
    /// have them only in the front matter.
    private static func frontMatterAudio(_ folder: URL) -> String? { frontMatter(folder)?.audio }

    private struct FrontMatter: Decodable {
        let audio: String?
        let speakers: [String: String?]?
    }

    private static func frontMatter(_ folder: URL) -> FrontMatter? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        return try? YAMLDecoder().decode(FrontMatter.self, from: lines[1..<end].joined(separator: "\n"))
    }
}
