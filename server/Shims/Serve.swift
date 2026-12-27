import Foundation

/// `--serve`: one JSON line in, `{"wav": path}` or `{"text": …}`; one line out.
/// The first line out says the models are loaded. The config is the folder in
/// PARROTFLOW_CONFIG_DIR, read again when its files change.
@available(macOS 14, *)
enum ServeCommand {
    struct Request: Decodable { let id: String?; let wav: String?; let text: String? }

    struct Line: Encodable {
        var id: String?, heard: String?, final: String?, error: String?, language: String?
        var ms: Double?
        var ready: Bool?, version: String?
    }

    private static func say(_ line: Line) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard var data = try? encoder.encode(line) else { return }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }

    private static func stamp() -> [Date?] {
        ["config.yaml", "vocabulary.yaml"].map {
            let file = ConfigStore.directory.appendingPathComponent($0).path
            return try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date
        }
    }

    /// Log lines can hold words that were said, so none is kept unless asked.
    private static func load() throws -> Config {
        defer { Log.textEnabled = ProcessInfo.processInfo.environment["PARROTFLOW_LOG"] == "1" }
        return try ConfigStore.load()
    }

    static func run() -> Int32 {
        Log.textEnabled = false
        signal(SIGPIPE, SIG_IGN)
        do {
            var read = stamp()
            var config = try load()
            let transcriber = Transcriber()
            let first = config
            try Blocking.run { () async -> Result<Void, Error> in
                do {
                    try await transcriber.prepare(config: first)
                    await transcriber.warmDecode()
                    _ = try await SyrinxParser.shared.prepare()
                    try await SentenceReadings.shared.loadJudge()
                    return .success(())
                } catch { return .failure(error) }
            }.get()
            PythonRunner.shared.start(preloading: PythonRunner.scripts(in: config))
            say(Line(ready: true, version: ProcessInfo.processInfo.environment["PARROTFLOW_APP_VERSION"]))
            while let line = readLine() {
                guard let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)) else {
                    say(Line(error: "not a request"))
                    continue
                }
                let now = stamp()
                if now != read {
                    read = now
                    do {
                        config = try load()
                        PythonRunner.shared.update(preloading: PythonRunner.scripts(in: config))
                    } catch { Log.write("config: \(error.localizedDescription); the last good one stays") }
                }
                say(answer(request, config: config, by: transcriber))
            }
            return 0
        } catch {
            say(Line(error: error.localizedDescription))
            return 1
        }
    }

    private static func answer(_ request: Request, config: Config, by transcriber: Transcriber) -> Line {
        let started = Date()
        let made = Blocking.run { () async -> Result<(String, String), Error> in
            do {
                if let text = request.text {
                    return .success((text, await Replacements.apply(to: text, config: config, app: nil)))
                }
                guard let wav = request.wav else { throw NoModel() }
                let url = URL(fileURLWithPath: wav)
                guard Transcriber.samples(at: url) != nil else {
                    return .failure(Unreadable())
                }
                let said = Said()
                let final = try await transcriber.transcribe(url: url, config: config, heard: { decode in
                    said.words = decode.words.map(\.word)
                })
                return .success((said.words.joined(separator: " "), final))
            } catch { return .failure(error) }
        }
        let ms = (Date().timeIntervalSince(started) * 10_000).rounded() / 10
        switch made {
        case .success(let (heard, final)):
            return Line(id: request.id, heard: heard, final: final,
                        language: Pipeline.language(of: heard, config: config), ms: ms)
        case .failure(let error):
            return Line(id: request.id, error: error.localizedDescription, ms: ms)
        }
    }

    private struct Unreadable: LocalizedError { var errorDescription: String? { "not 16 kHz mono 16-bit WAV" } }
    private final class Said: @unchecked Sendable { var words: [String] = [] }
}
