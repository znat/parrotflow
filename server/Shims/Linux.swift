#if os(Linux)
import Foundation
@_exported import FoundationNetworking
@_exported import Glibc

func CFAbsoluteTimeGetCurrent() -> Double { Date().timeIntervalSinceReferenceDate }

func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }

/// The app's watcher is kqueue. `--serve` looks at the files between requests.
final class FileWatcher {
    init(url: URL, onChange: @escaping () -> Void) {}
}
extension NSString {
    var abbreviatingWithTildeInPath: String { self as String }
}

enum LinuxMemory {
    /// Megabytes held now and at the peak.
    static func now() -> (footprint: Double, peak: Double) {
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        func megabytes(_ name: String) -> Double {
            let line = status.split(separator: "\n").first { $0.hasPrefix(name + ":") }
            return (line?.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap { Double($0) } ?? 0) / 1024
        }
        return (megabytes("VmRSS"), megabytes("VmHWM"))
    }

    static func resident(of pid: Int32) -> UInt64 {
        let pages = (try? String(contentsOfFile: "/proc/\(pid)/statm", encoding: .utf8))?.split(separator: " ")
        return (pages?.dropFirst().first.flatMap { UInt64($0) } ?? 0) * UInt64(sysconf(Int32(_SC_PAGESIZE)))
    }
}
#endif
