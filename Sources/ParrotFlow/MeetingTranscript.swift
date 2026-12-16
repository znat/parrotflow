import AVFoundation
import FluidAudio
import Foundation

/// Turns a meeting recording into a speaker-labelled transcript.
///
/// Two channels when we recorded the meeting ourselves: the microphone is you,
/// system audio is everyone else and is the only part diarized. One channel
/// when the file came from elsewhere, and then all of it is diarized.
@available(macOS 14, *)
enum MeetingTranscript {

    static let sampleRate = 16_000.0
    static let mine = "S1"

    struct Word: Codable {
        let text: String
        let start: Double
        let end: Double
        let confidence: Float
        var speaker: String
    }

    struct Turn: Codable {
        let speaker: String
        let start: Double
        let end: Double
        let text: String
    }

    struct Speaker: Codable {
        let label: String
        let seconds: Double
        let voiceprint: [Float]?
        /// A people key, once a voice is matched or named.
        var person: String?
        /// The closest known voice when it was not close enough to name.
        var guess: String?
        var score: Float?
    }

    struct Region: Codable {
        let speaker: String
        let start: Double
        let end: Double
    }

    struct Result {
        let title: String
        let startedAt: Date
        let duration: Double
        let hasMine: Bool
        let words: [Word]
        let turns: [Turn]
        var speakers: [Speaker]
        let regions: [Region]
        let echoDropped: Int

        func speaker(_ label: String) -> Speaker? { speakers.first { $0.label == label } }

        /// The name a speaker is shown under.
        func name(_ label: String, people: People?) -> String {
            if let key = speaker(label)?.person, let name = people?.name(key) { return name }
            return hasMine && label == MeetingTranscript.mine ? "Me" : "Speaker \(MeetingTranscript.number(label))"
        }
    }

    // MARK: - Reading

    /// Every channel of a file, each resampled to 16 kHz mono. Read in slices,
    /// so an hour of 48 kHz stereo never sits in memory at its own rate.
    static func channels(of url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let count = Int(format.channelCount)
        guard let mono = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false
        ), let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
        ) else { throw MeetingError.unreadable(url.lastPathComponent) }

        var converters: [AVAudioConverter] = []
        for _ in 0..<count {
            guard let converter = AVAudioConverter(from: mono, to: target) else {
                throw MeetingError.unreadable(url.lastPathComponent)
            }
            converters.append(converter)
        }
        var out = Array(repeating: [Float](), count: count)
        let slice: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: slice) else {
            throw MeetingError.unreadable(url.lastPathComponent)
        }
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: slice)
            if buffer.frameLength == 0 { break }
            for channel in 0..<count {
                guard let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
                      let source = buffer.floatChannelData?[channel],
                      let dest = one.floatChannelData?[0] else { continue }
                dest.update(from: source, count: Int(buffer.frameLength))
                one.frameLength = buffer.frameLength
                out[channel] += convert(one, with: converters[channel], to: target, last: false)
            }
        }
        for channel in 0..<count {
            out[channel] += convert(nil, with: converters[channel], to: target, last: true)
        }
        return out
    }

    private static func convert(
        _ input: AVAudioPCMBuffer?, with converter: AVAudioConverter, to target: AVAudioFormat, last: Bool
    ) -> [Float] {
        let ratio = target.sampleRate / converter.inputFormat.sampleRate
        let frames = AVAudioFrameCount(Double(input?.frameLength ?? 0) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: frames) else { return [] }
        var given = false
        var collected: [Float] = []
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if let input, !given {
                    given = true
                    state.pointee = .haveData
                    return input
                }
                state.pointee = last ? .endOfStream : .noDataNow
                return nil
            }
            if let data = output.floatChannelData?[0], output.frameLength > 0 {
                collected += Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
            }
            // A full buffer can mean the converter holds more for this input.
            if status == .haveData, output.frameLength == output.frameCapacity { continue }
            break
        }
        return collected
    }

    // MARK: - Transcribing

    /// `mine` is the microphone, already aligned to `others` (system audio, or
    /// the whole room for a one-channel file).
    static func transcribe(
        mine: [Float]?, others: [Float], title: String, startedAt: Date, threshold: Double? = nil,
        polish: ((String) async -> String)? = nil,
        report: @escaping (String) -> Void
    ) async throws -> Result {
        report("loading the speech model")
        let models = try await AsrModels.downloadAndLoad()

        var mineWords: [Word] = []
        if let mine, hasSound(mine) {
            report("transcribing your microphone")
            mineWords = try await words(in: mine, models: models, speaker: Self.mine)
        }

        report("transcribing the other side")
        var otherWords = try await words(in: others, models: models, speaker: "S2")

        var regions: [Region] = []
        var voiceprints: [String: [Float]] = [:]
        if !otherWords.isEmpty {
            report("telling the voices apart")
            (regions, voiceprints) = await diarize(
                others, firstLabel: mine == nil ? 1 : 2, threshold: threshold, report: report
            )
        }
        assign(&otherWords, to: regions, fallback: mine == nil ? "S1" : "S2")

        let (keptMine, dropped) = withoutEcho(mineWords, heard: otherWords)
        let all = (keptMine + otherWords).sorted { $0.start < $1.start }
        let duration = Double(max(others.count, mine?.count ?? 0)) / sampleRate

        var seconds: [String: Double] = [:]
        for word in all { seconds[word.speaker, default: 0] += word.end - word.start }
        let labels = Array(Set(all.map(\.speaker))).sorted { number($0) < number($1) }
        let speakers = labels.map { Speaker(label: $0, seconds: seconds[$0] ?? 0, voiceprint: voiceprints[$0]) }

        var turns = turns(from: all)
        if let polish, !turns.isEmpty {
            report("running the pipeline on \(turns.count) turns")
            var polished: [Turn] = []
            for turn in turns {
                let text = await polish(turn.text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    polished.append(Turn(speaker: turn.speaker, start: turn.start, end: turn.end, text: text))
                }
            }
            turns = polished
        }

        return Result(
            title: title, startedAt: startedAt, duration: duration, hasMine: mine != nil,
            words: all, turns: turns, speakers: speakers, regions: regions, echoDropped: dropped
        )
    }

    private static func words(in samples: [Float], models: AsrModels, speaker: String) async throws -> [Word] {
        guard samples.count > Int(sampleRate / 2) else { return [] }
        let asr = AsrManager(models: models)
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(samples, decoderState: &state)
        return Trace.words(from: result.tokenTimings ?? []).map {
            Word(text: $0.word, start: $0.start, end: $0.end, confidence: $0.confidence, speaker: speaker)
        }
    }

    /// Who spoke when, with labels numbered in the order voices first appear.
    /// Fails open: with no diarizer, everyone on this channel is one speaker.
    private static func diarize(
        _ samples: [Float], firstLabel: Int, threshold: Double?, report: (String) -> Void
    ) async -> ([Region], [String: [Float]]) {
        guard samples.count > Int(sampleRate) else { return ([], [:]) }
        do {
            var config = OfflineDiarizerConfig.default
            if let threshold { config.clustering.threshold = threshold }
            let diarizer = OfflineDiarizerManager(config: config)
            try await diarizer.prepareModels()
            let result = try await diarizer.process(audio: samples)
            var names: [String: String] = [:]
            var regions: [Region] = []
            for segment in result.segments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds }) {
                let label = names[segment.speakerId] ?? {
                    let next = "S\(firstLabel + names.count)"
                    names[segment.speakerId] = next
                    return next
                }()
                regions.append(Region(
                    speaker: label, start: Double(segment.startTimeSeconds), end: Double(segment.endTimeSeconds)
                ))
            }
            var prints: [String: [Float]] = [:]
            for (id, vector) in result.speakerDatabase ?? [:] {
                if let label = names[id] { prints[label] = vector }
            }
            return (regions, prints)
        } catch {
            Log.write("meeting: diarization failed, one speaker for this channel: \(error.localizedDescription)")
            report("could not tell voices apart; the other side is one speaker")
            return ([], [:])
        }
    }

    /// Each word goes to the region holding its middle, else the nearest one
    /// within a second, else the speaker of the word before it.
    static func assign(_ words: inout [Word], to regions: [Region], fallback: String) {
        var previous = fallback
        for index in words.indices {
            let middle = (words[index].start + words[index].end) / 2
            let holding = regions.first { $0.start <= middle && middle <= $0.end }
            let near = regions
                .map { ($0, max($0.start - middle, middle - $0.end)) }
                .filter { $0.1 <= 1 }
                .min { $0.1 < $1.1 }?.0
            let speaker = holding?.speaker ?? near?.speaker ?? previous
            words[index].speaker = speaker
            previous = speaker
        }
    }

    /// Words the microphone picked up from the speakers: the same word heard on
    /// system audio within 0.6s. A lone word less than a second from two echoed
    /// ones is echo the recognizer spelled differently. Whole runs are never dropped:
    /// with short pauses that also removed what you said.
    static func withoutEcho(_ mine: [Word], heard others: [Word]) -> ([Word], Int) {
        guard !mine.isEmpty, !others.isEmpty else { return (mine, 0) }
        func key(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        var echoed = mine.map { word -> Bool in
            let mineKey = key(word.text)
            guard !mineKey.isEmpty else { return false }
            return others.contains { abs($0.start - word.start) < 0.6 && key($0.text) == mineKey }
        }
        let matched = echoed
        for index in mine.indices.dropFirst().dropLast() where !matched[index] {
            let close = mine[index].start - mine[index - 1].end < 1 && mine[index + 1].start - mine[index].end < 1
            if close && matched[index - 1] && matched[index + 1] { echoed[index] = true }
        }
        let kept = mine.indices.filter { !echoed[$0] }.map { mine[$0] }
        return (kept, mine.count - kept.count)
    }

    private struct Run {
        var words: [Word]
        var speaker: String { words[0].speaker }
        var start: Double { words[0].start }
        var end: Double { MeetingTranscript.spokenEnd(of: words[words.count - 1]) }
    }

    /// The speech model stretches the last word before a silence across the
    /// silence: "it." measured 28.6s to 34.2s. No spoken word lasts a second.
    static func spokenEnd(of word: Word) -> Double { min(word.end, word.start + 1) }

    /// Each speaker's words, cut where that speaker pauses, so one person's
    /// sentence is never split by the other's overlapping words. A run of a few
    /// words inside a longer run of someone else's ("okay", "yeah") is left out
    /// of the turns; its words stay in `words`. Runs then go in order of start,
    /// and runs of one speaker that end up next to each other join.
    static func turns(from words: [Word], pause: Double = 1.5) -> [Turn] {
        var runs: [Run] = []
        var open: [String: Int] = [:]
        for word in words.sorted(by: { $0.start < $1.start }) {
            if let index = open[word.speaker], word.start - runs[index].end <= pause {
                runs[index].words.append(word)
            } else {
                open[word.speaker] = runs.count
                runs.append(Run(words: [word]))
            }
        }
        let kept = runs.filter { run in
            run.words.count > 3 || !runs.contains {
                $0.speaker != run.speaker && $0.words.count > run.words.count
                    && run.start >= $0.start && run.end <= $0.end + 0.5
            }
        }
        var turns: [Turn] = []
        for run in kept.sorted(by: { $0.start < $1.start }) {
            let text = run.words.map(\.text).joined(separator: " ")
            if let last = turns.last, last.speaker == run.speaker, run.start - last.end <= 20 {
                turns[turns.count - 1] = Turn(
                    speaker: last.speaker, start: last.start, end: max(last.end, run.end),
                    text: last.text + " " + text
                )
            } else {
                turns.append(Turn(speaker: run.speaker, start: run.start, end: run.end, text: text))
            }
        }
        return turns
    }

    static func number(_ label: String) -> Int { Int(label.dropFirst()) ?? 0 }

    /// Any second louder than a dead microphone. Not the whole take: one line
    /// in an hour of silence averages out below the floor. Half of
    /// `Recorder.silenceFloor`, so no take the whole-take check passed is lost.
    static func hasSound(_ samples: [Float]) -> Bool {
        let window = Int(sampleRate)
        return stride(from: 0, to: samples.count, by: window).contains {
            rms(Array(samples[$0..<min($0 + window, samples.count)])) > Recorder.silenceFloor / 2
        }
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return (sum / Float(samples.count)).squareRoot()
    }

    // MARK: - Writing

    static func folderName(title: String, at date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmm"
        let safe = String(String.UnicodeScalarView(title.unicodeScalars.map {
            $0.properties.generalCategory == .control ? " " : $0
        }))
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A file name is at most 255 bytes. The date and a " 2" take 20.
        var short = ""
        for character in safe {
            guard short.utf8.count + character.utf8.count <= 200 else { break }
            short.append(character)
        }
        short = short.trimmingCharacters(in: .whitespacesAndNewlines)
        return format.string(from: date) + " " + (short.isEmpty ? "Meeting" : short)
    }

    /// Creates a new folder for the meeting under `base`. Never reuses one: a
    /// second meeting with the same name and minute gets " 2", and the create
    /// itself is the check, so two runs cannot both claim a name.
    static func claimFolder(title: String, at date: Date, under base: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        let name = folderName(title: title, at: date)
        var suffix = 1
        while true {
            let folder = base.appendingPathComponent(suffix == 1 ? name : "\(name) \(suffix)", isDirectory: true)
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
                return folder
            } catch CocoaError.fileWriteFileExists {
                suffix += 1
            }
        }
    }

    /// Writes `segments.json`, then `transcript.md`, each atomically. A folder
    /// with a transcript always has its segments.
    static func write(_ result: Result, into folder: URL, audio: String? = nil, people: People? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Segments(result, audio: audio)).write(
            to: folder.appendingPathComponent("segments.json"), options: .atomic
        )
        try markdown(result, audio: audio, people: people).write(
            to: folder.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8
        )
    }

    static func markdown(_ result: Result, audio: String?, people: People? = nil) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm"
        let end = result.startedAt.addingTimeInterval(result.duration)

        var lines = ["---", "title: \(yamlString(result.title))",
                     "date: \(day.string(from: result.startedAt))",
                     "start: \"\(clock.string(from: result.startedAt))\"",
                     "end: \"\(clock.string(from: end))\"",
                     "speakers:"]
        for speaker in result.speakers {
            let key = speaker.person.map(yamlString) ?? (result.hasMine && speaker.label == mine ? "me" : "null")
            lines.append("  \(speaker.label): \(key)")
        }
        if result.speakers.isEmpty { lines.append("  {}") }
        if let audio { lines.append("audio: \(yamlString(audio))") }
        lines += ["---", ""]

        if result.turns.isEmpty { lines.append("_Nothing was said._") }
        for turn in result.turns {
            lines.append("**\(result.name(turn.speaker, people: people))** · \(timestamp(turn.start))")
            lines.append(turn.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    private static func yamlString(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case _ where scalar.properties.generalCategory == .control:
                escaped += String(format: "\\u%04X", scalar.value)
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return "\"\(escaped)\""
    }

    /// What the app needs to relabel or redo a meeting later. Not for people.
    struct Segments: Codable {
        let version: Int
        let title: String
        let startedAt: Date
        let duration: Double
        let models: [String: String]
        let speakers: [Speaker]
        let regions: [Region]
        let turns: [Turn]
        let words: [Word]
        /// Missing in files written before they were added.
        let hasMine: Bool?
        let audio: String?

        init(_ result: Result, audio: String?) {
            version = 1
            hasMine = result.hasMine
            self.audio = audio
            title = result.title
            startedAt = result.startedAt
            duration = result.duration
            models = ["speech": "parakeet-tdt-0.6b-v3", "diarizer": "fluidaudio-offline"]
            speakers = result.speakers
            regions = result.regions
            turns = result.turns
            words = result.words
        }

        static func read(from folder: URL) throws -> Segments {
            let data = try Data(contentsOf: folder.appendingPathComponent("segments.json"))
            return try JSONDecoder().decode(Segments.self, from: data)
        }

        var result: Result {
            Result(
                title: title, startedAt: startedAt, duration: duration,
                hasMine: hasMine ?? (words.contains { $0.speaker == MeetingTranscript.mine }
                    && speakers.first { $0.label == MeetingTranscript.mine }?.voiceprint == nil),
                words: words, turns: turns, speakers: speakers, regions: regions, echoDropped: 0
            )
        }
    }
}

enum MeetingError: LocalizedError {
    case unreadable(String)
    case noSystemAudio(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "could not read \(name)"
        case .noSystemAudio(let why): return "system audio could not be recorded: \(why)"
        }
    }
}
