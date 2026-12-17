import AVFoundation
import FluidAudio
import Foundation

/// `--meeting-transcribe` and `--meeting-record`: a meeting turned into
/// `<notes>/<date> <time> <title>/transcript.md`, without the menu bar app.
enum MeetingCommand {

    static let usage = """
        usage: ParrotFlow --meeting-transcribe <file> [--title <text>] [--out <folder>]
               ParrotFlow --meeting-record [seconds] [--title <text>] [--out <folder>] [--keep-audio | --no-audio]
        """

    /// Flags win over `meetings:` in config.yaml.
    struct Options {
        var title = "Meeting"
        var out: String?
        var keepAudio: Bool?
        var threshold: Double?

        init(_ arguments: [String]) {
            func value(_ flag: String) -> String? {
                arguments.firstIndex(of: flag).flatMap {
                    arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
                }
            }
            title = value("--title") ?? title
            out = value("--out")
            if arguments.contains("--keep-audio") { keepAudio = true }
            if arguments.contains("--no-audio") { keepAudio = false }
            threshold = value("--threshold").flatMap(Double.init)
        }

        func folder(_ config: Config?) -> URL {
            if let out { return URL(fileURLWithPath: (out as NSString).expandingTildeInPath, isDirectory: true) }
            return (config?.meetings ?? Config.Meetings()).resolvedNotesDir
        }

        func keepsAudio(_ config: Config) -> Bool { keepAudio ?? config.meetings.keepAudio }
    }

    /// A stereo file is read as the app records one: microphone on the left,
    /// system audio on the right. Any other file is diarized whole.
    static func transcribe(path: String, options: Options) -> Int32 {
        AppLogger.minimumLevel = .warning
        guard #available(macOS 14, *) else {
            print("✗ meeting transcripts need macOS 14 or later")
            return 1
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ no such file: \(url.path)")
            return 1
        }
        let started = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date) ?? Date()
        var config: Config?
        do {
            config = try ConfigStore.load()
        } catch {
            print("✗ config: \(CheckConfigCommand.describe(error))")
            guard options.out != nil else { return 1 }
            print("! the transcript does not go through the pipeline")
        }
        let folder = options.folder(config)
        return run {
            let channels = try MeetingTranscript.channels(of: url)
            guard let first = channels.first else { throw MeetingError.unreadable(url.lastPathComponent) }
            let mine: [Float]? = channels.count == 2 ? first : nil
            let others = channels.count == 2 ? channels[1] : mixed(channels)
            return try await finish(
                mine: mine, others: others, startedAt: started, options: options, under: folder, into: nil,
                audio: url.path, config: config
            )
        }
    }

    /// Records the microphone and system audio until `seconds` pass or Ctrl-C,
    /// then transcribes. Without system audio it carries on with the mic alone.
    static func record(seconds: Double?, options: Options) -> Int32 {
        AppLogger.minimumLevel = .warning
        guard #available(macOS 14.2, *) else {
            print("✗ recording a meeting needs macOS 14.2 or later")
            return 1
        }
        let config: Config
        do {
            config = try ConfigStore.load()
        } catch {
            print("✗ config: \(CheckConfigCommand.describe(error))")
            return 1
        }
        let recorder = Recorder()
        recorder.preferredMicrophones = config.audio.microphones
        var recording = Permissions.microphone == .granted
        if !recording {
            print("! microphone permission not granted (\(Permissions.microphone.label)); recording system audio only")
        }
        if recording { recorder.warmUp() }
        let tap = SystemAudioTap()
        var tapping = true
        do {
            try tap.start()
        } catch {
            print("! \(error.localizedDescription); recording the microphone only")
            tapping = false
        }
        let startedAt = Date()
        var micFile: URL?
        var micTake: Recorder.Recording?
        var micStopped = false
        var interrupted = false
        // Dictation deletes a take that lost more than 0.3s or ran under
        // min_duration_seconds. A meeting keeps it: this command deletes it.
        var stopConfig = config
        stopConfig.logging.audio = true
        stopConfig.audio.minDurationSeconds = 0
        recorder.fillsGaps = true

        recorder.onCaptureProblem = { problem in
            if let problem { print("! microphone: \(problem)") }
        }
        recorder.onUnexpectedStop = { _ in
            guard !micStopped else { return }
            micStopped = true
            micTake = recorder.stop(config: stopConfig)
            let at = Int(Date().timeIntervalSince(startedAt))
            if tapping {
                print("! the microphone stopped at \(at)s; the rest of the meeting has the call only")
            } else {
                print("! the microphone stopped at \(at)s and there is no system audio; stopping")
                interrupted = true
            }
        }
        if recording {
            do {
                micFile = try recorder.start(config: config)
            } catch {
                print("! microphone: \(error.localizedDescription)")
                recording = false
            }
        }
        guard recording || tapping else {
            print("✗ nothing to record from")
            return 1
        }
        let sources = [recording ? recorder.boundDevice?.name ?? "the microphone" : nil,
                       tapping ? "system audio" : nil].compactMap { $0 }
        print("● recording \(sources.joined(separator: " and "))"
              + (seconds.map { " for \(Int($0))s" } ?? "") + ". Ctrl-C to stop.")

        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { interrupted = true }
        source.resume()
        let deadline = seconds.map { startedAt.addingTimeInterval($0) } ?? .distantFuture
        while !interrupted && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        source.cancel()
        signal(SIGINT, SIG_DFL)

        let system = tapping ? tap.stop() : []
        var mic: [Float] = []
        var micStart: Date?
        if recording, let micFile {
            if !micStopped { micTake = recorder.stop(config: stopConfig) }
            // `onCaptureProblem` arrives on the main queue, which transcription blocks.
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            micStart = micTake?.firstSampleAt ?? recorder.lastFirstSampleAt ?? startedAt
            if micTake == nil {
                print("! the recorder flagged the microphone take as incomplete; using what reached the file")
            }
            do {
                mic = try MeetingTranscript.channels(of: micFile).first ?? []
            } catch {
                print("! the microphone could not be read (\(error.localizedDescription)); the transcript has the call only")
            }
            // Not `logging.audio`: a meeting's audio is kept by `keep_audio` alone.
            try? FileManager.default.removeItem(at: micFile)
        }
        if tapping && !tap.heardAnything {
            print("! system audio was silent. If a call was playing, allow ParrotFlow (or your terminal) in")
            print("  System Settings › Privacy & Security › Screen & System Audio Recording.")
        }

        let keep = options.keepsAudio(config)
        let (mine, others) = aligned(
            mic: mic, micStart: micStart,
            system: tapping ? system : [Float](repeating: 0, count: mic.count),
            systemStart: tapping ? tap.startedAt : nil
        )
        print("■ stopped after \(Int(Date().timeIntervalSince(startedAt)))s")
        return run {
            let base = options.folder(config)
            var folder: URL?
            var savedAudio = false
            if keep {
                let claimed = try MeetingTranscript.claimFolder(title: options.title, at: startedAt, under: base)
                let audio = claimed.appendingPathComponent("audio.m4a")
                do {
                    try writeAudio(mine: mine, others: others, to: audio)
                    savedAudio = true
                } catch {
                    try? FileManager.default.removeItem(at: audio)
                    print("! the audio could not be saved: \(error.localizedDescription)")
                }
                folder = claimed
            }
            do {
                return try await finish(
                    mine: recording ? mine : nil, others: others,
                    startedAt: startedAt, options: options, under: base, into: folder,
                    audio: savedAudio ? "audio.m4a" : nil, config: config
                )
            } catch {
                if savedAudio, let folder {
                    print("  the audio is kept: \(folder.appendingPathComponent("audio.m4a").path)")
                }
                throw error
            }
        }
    }

    /// Pads the stream that started later, so sample N is the same moment in both.
    static func aligned(
        mic: [Float], micStart: Date?, system: [Float], systemStart: Date?
    ) -> ([Float], [Float]) {
        var lead = 0
        if let micStart, let systemStart {
            lead = Int(systemStart.timeIntervalSince(micStart) * MeetingTranscript.sampleRate)
        }
        var mine = mic
        var others = system
        if lead > 0 {
            others = [Float](repeating: 0, count: lead) + others
        } else if lead < 0 {
            mine = [Float](repeating: 0, count: -lead) + mine
        }
        let length = max(mine.count, others.count)
        mine += [Float](repeating: 0, count: length - mine.count)
        others += [Float](repeating: 0, count: length - others.count)
        return (mine, others)
    }

    /// Stereo AAC: microphone on the left, system audio on the right.
    static func writeAudio(mine: [Float], others: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: MeetingTranscript.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 64_000,
        ]
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false
        )
        let chunk = 1 << 16
        var offset = 0
        while offset < min(mine.count, others.count) {
            let count = min(chunk, min(mine.count, others.count) - offset)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)
            ), let channels = buffer.floatChannelData else {
                throw MeetingError.unreadable("audio.m4a: no buffer at \(offset) of \(mine.count) samples")
            }
            for index in 0..<count {
                channels[0][index] = mine[offset + index]
                channels[1][index] = others[offset + index]
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
            offset += count
        }
    }

    /// Runs `work` to completion on the cooperative pool and prints what it wrote.
    static func run(_ work: @escaping () async throws -> URL) -> Int32 {
        var code: Int32 = 0
        let done = DispatchSemaphore(value: 0)
        Task {
            do {
                let folder = try await work()
                print("✓ \(folder.appendingPathComponent("transcript.md").path)")
            } catch {
                print("✗ \(error.localizedDescription)")
                code = 1
            }
            done.signal()
        }
        done.wait()
        return code
    }

    /// The pipeline without the prompt steps that would send a meeting off
    /// this Mac. A meeting holds other people's words.
    static func onThisMac(_ pipeline: Pipeline, config: Config) -> Pipeline {
        Pipeline(steps: pipeline.steps.filter { step in
            guard step.stage == .transform else { return true }
            guard let name = step.transform, let transform = config.transform(named: name) else {
                return false
            }
            guard transform.isPrompt else { return true }
            let model = config.model(for: transform)
            guard model.api.isLocal else {
                print("! \"\(name)\" runs on \(model.host); a meeting stays on this Mac, so it is skipped")
                return false
            }
            return true
        })
    }

    @available(macOS 14, *)
    static func finish(
        mine: [Float]?, others: [Float], startedAt: Date, options: Options,
        under base: URL, into claimed: URL?, audio: String?, config: Config?
    ) async throws -> URL {
        let clock = Date()
        var polish: ((String) async -> String)?
        if let config {
            let pipeline = onThisMac(Pipeline.resolved(config: config), config: config)
            // The pipeline logs every rewrite with its text; a meeting's text,
            // the other side's included, stays out of the dictation log.
            polish = { text in
                let logging = Log.textEnabled
                Log.textEnabled = false
                defer { Log.textEnabled = logging }
                return await pipeline.run(text, config: config)
            }
        }
        var result = try await MeetingTranscript.transcribe(
            mine: mine, others: others, title: options.title, startedAt: startedAt,
            threshold: options.threshold, polish: polish
        ) { step in
            print("  \(step)…")
        }
        let folder = try claimed ?? MeetingTranscript.claimFolder(title: result.title, at: startedAt, under: base)
        let (known, problems) = People.load(config: config)
        problems.forEach { print("! people: \($0)") }
        let named: [String]
        do {
            named = try People.locked {
                guard var voices = try? Voiceprints.load() else {
                    print("! voices: \(Voiceprints.url.path) could not be read; nobody is named")
                    return []
                }
                let said = MeetingPeople.identify(
                    &result, meeting: folder.lastPathComponent, people: known, voices: &voices
                )
                do {
                    if !said.isEmpty { try voices.save() }
                } catch {
                    print("! voices: \(error.localizedDescription); the voices matched here were not learned")
                }
                return said
            }
        } catch {
            print("! people: the lock beside config.yaml could not be taken (\(error.localizedDescription)); nobody is named")
            named = []
        }
        try MeetingTranscript.write(result, into: folder, audio: audio, people: known)
        let people = result.speakers.map {
            "\(result.name($0.label, people: known)) \(Int($0.seconds.rounded()))s"
        }
        print(String(format: "  %.0fs of audio in %.1fs · %d turns · %@",
                     result.duration, Date().timeIntervalSince(clock), result.turns.count,
                     people.isEmpty ? "nobody spoke" : people.joined(separator: ", ")))
        if result.echoDropped > 0 {
            print("  \(result.echoDropped) words the microphone heard from the speakers were left out")
        }
        named.forEach { print("  \($0)") }
        return folder
    }

    static func mixed(_ channels: [[Float]]) -> [Float] {
        guard channels.count > 1 else { return channels.first ?? [] }
        let length = channels.map(\.count).max() ?? 0
        var out = [Float](repeating: 0, count: length)
        for channel in channels {
            for index in channel.indices { out[index] += channel[index] / Float(channels.count) }
        }
        return out
    }
}
