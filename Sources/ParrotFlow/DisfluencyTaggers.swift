import CoreML
import Foundation

/// The word taggers `tagger: built-in` names, one per language, fetched on
/// first use. Each is a folder `WordTagger` reads.
enum DisfluencyTaggers {

    static let languages = ["en", "fr"]

    /// Those whose `tagger.json` has a `check`, known before the download.
    static let checked: Set = ["fr"]
    private static let repository = "znaat/parrotflow-disfluency-coreml"
    private static let revision = "3c7e3597e9066c8bd7ea5c460640179b0fd706e9"

    private static let path = "models/parrotflow-disfluency"

    /// What `Config` holds for `tagger: built-in`.
    static var directory: URL {
        AppVariant.supportDirectory.appendingPathComponent(path, isDirectory: true)
    }

    static func folder(_ language: String) -> URL {
        directory.appendingPathComponent(language, isDirectory: true)
    }

    /// The language `folder` answers for, nil for a folder of the user's.
    static func language(of folder: URL) -> String? {
        languages.first { self.folder($0).standardizedFileURL.path == folder.standardizedFileURL.path }
    }

    static func isBuiltIn(_ folder: URL) -> Bool {
        folder.standardizedFileURL.path == directory.standardizedFileURL.path
    }

    /// The peak holds the package and its compiled form.
    static func download(_ language: String) -> ModelDownload {
        ModelDownload(
            id: "disfluency-\(language)", name: "ParrotFlow Disfluency (\(language))", megabytes: 245, peak: 472,
            group: .language, blocking: false,
            costOfFailure: "repeats and false starts are cut by rules until it arrives"
        )
    }

    /// `model.mil` too: a compiled model without it crashes Core ML.
    private static let parts = [
        "tagger.json", "tokenizer.json", "tagger.mlmodelc/model.mil", "tagger.mlmodelc/coremldata.bin",
        "tagger.mlmodelc/weights/weight.bin",
    ]

    static func isCached(_ language: String) -> Bool {
        parts.allSatisfy { FileManager.default.fileExists(atPath: folder(language).appendingPathComponent($0).path) }
    }

    enum Failure: LocalizedError {
        case busy
        var errorDescription: String? { "another ParrotFlow process is fetching it" }
    }

    /// Fetches and compiles into a staging folder, then moves it into place.
    static func fetch(_ language: String) async throws {
        guard !isCached(language) else { return }
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let handle = open(directory.appendingPathComponent("\(language).lock").path, O_CREAT | O_RDWR, 0o644)
        guard handle >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(handle) }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw Failure.busy }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let staging = directory.appendingPathComponent(".staging-\(language)", isDirectory: true)
        try? files.removeItem(at: staging)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }

        let id = download(language).id
        let package = "\(language)/tagger.mlpackage"
        ModelDownloads.report(id, .downloading(percent: nil))
        try await HubDownload.fetch(
            repo: repository, revision: revision,
            paths: [
                "\(language)/tagger.json", "\(language)/tokenizer.json", "\(package)/Manifest.json",
                "\(package)/Data/com.apple.CoreML/model.mlmodel",
                "\(package)/Data/com.apple.CoreML/weights/weight.bin",
            ],
            into: staging
        ) { ModelDownloads.report(id, .downloading(percent: Int(($0 * 100).rounded()))) }
        ModelDownloads.report(id, .loading)

        let compiled = try await MLModel.compileModel(at: staging.appendingPathComponent(package))
        defer { try? files.removeItem(at: compiled) }
        let ready = staging.appendingPathComponent(language, isDirectory: true)
        try files.removeItem(at: staging.appendingPathComponent(package))
        try files.moveItem(at: compiled, to: ready.appendingPathComponent("tagger.mlmodelc"))
        try? files.removeItem(at: folder(language))
        try files.moveItem(at: ready, to: folder(language))
    }

    static func discardCache(_ language: String) {
        try? FileManager.default.removeItem(at: folder(language))
    }

    /// Removes the model of each language not in `languages`. At launch only:
    /// a running app may have one loaded. Returns the languages removed.
    @discardableResult
    static func prune(keeping languages: [String], in supportDirectory: URL = AppVariant.supportDirectory) -> [String] {
        let directory = supportDirectory.appendingPathComponent(path, isDirectory: true)
        return Self.languages.filter { language in
            let folder = directory.appendingPathComponent(language, isDirectory: true)
            guard !languages.contains(language),
                  FileManager.default.fileExists(atPath: folder.path) else { return false }
            let handle = open(directory.appendingPathComponent("\(language).lock").path, O_CREAT | O_RDWR, 0o644)
            guard handle >= 0 else { return false }
            defer { close(handle) }
            guard flock(handle, LOCK_EX | LOCK_NB) == 0 else { return false }
            do {
                try FileManager.default.removeItem(at: folder)
            } catch {
                Log.write("models: could not remove the \(language) disfluency model — \(error.localizedDescription)")
                return false
            }
            Log.write("models: removed the \(language) disfluency model; \(language) is not in `languages:`")
            return true
        }
    }
}
