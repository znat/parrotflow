#if os(Windows)
import Foundation
@_exported import FoundationNetworking
import WinSDK

func CFAbsoluteTimeGetCurrent() -> Double { Date().timeIntervalSinceReferenceDate }

extension NSString {
    var abbreviatingWithTildeInPath: String { self as String }
}

/// Foundation's own keeps repeated strings there.
struct NSOrderedSet {
    let array: [Any]
    init(array: [String]) {
        var seen = Set<String>()
        self.array = array.filter { seen.insert($0).inserted }
    }
}

typealias mode_t = UInt16

/// Binary: the C library's text mode would write `\r\n`.
func open(_ path: String, _ flags: Int32, _ mode: mode_t = 0) -> Int32 {
    var descriptor: Int32 = -1
    let failed = path.withCString(encodedAs: UTF16.self) {
        _wsopen_s(&descriptor, $0, flags | _O_BINARY, _SH_DENYNO, _S_IREAD | _S_IWRITE)
    }
    return failed == 0 ? descriptor : -1
}

func write(_ descriptor: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
    Int(_write(descriptor, bytes, UInt32(count)))
}

func fchmod(_ descriptor: Int32, _ mode: mode_t) -> Int32 { 0 }

/// The C library's `rename` refuses a target that exists.
func rename(_ from: String, _ to: String) -> Int32 {
    from.withCString(encodedAs: UTF16.self) { source in
        to.withCString(encodedAs: UTF16.self) { target in
            MoveFileExW(source, target, DWORD(MOVEFILE_REPLACE_EXISTING)) ? 0 : -1
        }
    }
}

func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }

enum WindowsMemory {
    /// Private bytes and the peak working set, in MB.
    static func now() -> (footprint: Double, peak: Double) {
        var counters = PROCESS_MEMORY_COUNTERS()
        counters.cb = DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)
        guard K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, counters.cb) else { return (0, 0) }
        return (Double(counters.PagefileUsage) / 1_048_576, Double(counters.PeakWorkingSetSize) / 1_048_576)
    }
}

/// The app's watcher is kqueue. This one looks every two seconds.
final class FileWatcher {
    private var timer: DispatchSourceTimer?

    init(url: URL, onChange: @escaping () -> Void) {
        func stamp() -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        var last = stamp()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler {
            let now = stamp()
            if now != last, now != nil { onChange() }
            last = now
        }
        timer.resume()
        self.timer = timer
    }

    deinit { timer?.cancel() }
}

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
