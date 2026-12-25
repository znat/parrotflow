#if os(Windows)
import Foundation
import WinSDK

let SIGKILL: Int32 = 9

@discardableResult
func kill(_ pid: Int32, _ signal: Int32) -> Int32 {
    guard let process = OpenProcess(DWORD(PROCESS_TERMINATE), false, DWORD(bitPattern: pid)) else { return -1 }
    defer { CloseHandle(process) }
    return TerminateProcess(process, 1) ? 0 : -1
}

enum WindowsShell {
    static func onPath(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        for directory in path.split(separator: ";") {
            // The Store's stub: it opens the Store instead of running Python.
            if directory.hasSuffix("WindowsApps") { continue }
            let file = URL(fileURLWithPath: String(directory), isDirectory: true).appendingPathComponent(name + ".exe")
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    /// A Python script runs under the interpreter: Windows reads no `#!` line.
    /// Anything else goes to `sh` when there is one, and to `cmd` when not.
    static func command(_ command: String, in folder: TransformFolder) -> (program: URL, arguments: [String]) {
        let (program, arguments, resolved) = CommandRunner.parts(of: command, in: folder)
        if resolved != nil, program.hasSuffix(".py"), let python = CommandRunner.transformInterpreter() {
            return (URL(fileURLWithPath: python), [program] + arguments.split(separator: " ").map(String.init))
        }
        if let sh = onPath("sh") {
            let quoted = "'" + program.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return (sh, ["-c", resolved == nil ? command : quoted + arguments])
        }
        let cmd = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "COMSPEC" }?.value
        return (URL(fileURLWithPath: cmd ?? "C:\\Windows\\System32\\cmd.exe"), ["/d", "/c", command])
    }
}
#endif
