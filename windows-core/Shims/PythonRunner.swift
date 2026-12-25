import Foundation

/// The long-lived Python worker is Mac code (signals, proc_pidinfo). Without it
/// each script runs as its own process, the path the app falls back to.
final class PythonRunner: @unchecked Sendable {
    static let shared = PythonRunner()
    enum Answer {
        case answered(Result<CommandRunner.Output, CommandRunner.Failure>)
        case notTaken
    }
    static func scripts(in config: Config) -> [String] { [] }
    func start(preloading scripts: [String]) {}
    func update(preloading scripts: [String]) {}
    func stop() {}
    func run(
        _ command: String, in folder: TransformFolder, envelope: Data,
        environment: [String: String], seconds: TimeInterval
    ) -> Answer { .notTaken }
}
