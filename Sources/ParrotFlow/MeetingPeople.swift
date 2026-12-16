import Foundation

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
        var key = people.find(text) ?? email.flatMap { people.find($0) }
        if key == nil {
            let added = people.add(name: text, email: email, me: isMe && people.me == nil)
            do {
                try people.save(added.file)
            } catch {
                print("✗ \(people.files[added.file].url.path): \(error.localizedDescription)")
                return 1
            }
            print("+ \(text) in \(people.files[added.file].url.path)")
            key = added.key
        }
        guard let key else { return 1 }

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
            return try MeetingTranscript.Segments.read(from: folder)
        } catch {
            print("✗ \(folder.appendingPathComponent("segments.json").path): \(error.localizedDescription)")
            return nil
        }
    }

    /// Files written before `segments.json` kept the audio path have it only here.
    private static func frontMatterAudio(_ folder: URL) -> String? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        else { return nil }
        for line in text.split(separator: "\n").prefix(40) where line.hasPrefix("audio: ") {
            let value = line.dropFirst("audio: ".count)
            return String(value.hasPrefix("\"") && value.hasSuffix("\"") ? value.dropFirst().dropLast() : value)
        }
        return nil
    }
}
