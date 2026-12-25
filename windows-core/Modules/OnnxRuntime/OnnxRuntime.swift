import COrt
import Foundation

public struct OnnxError: LocalizedError {
    public let what: String
    public static func missing(_ what: String) -> OnnxError { OnnxError(what: "no \(what)") }
    public var errorDescription: String? { "ONNX Runtime: \(what)" }
}

/// Calls a C function that writes its reason for failing.
private func attempt(_ call: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
    var why = [CChar](repeating: 0, count: 1024)
    let failed = why.withUnsafeMutableBufferPointer { call($0.baseAddress!, $0.count) }
    if failed != 0 { throw OnnxError(what: String(cString: why)) }
}

public final class OnnxSession: @unchecked Sendable {
    public enum Input {
        case floats([Float], [Int])
        case ints([Int64], [Int])
        case shorts([Int32], [Int])
    }

    /// Reads ONNX Runtime's own memory, freed with this object.
    public final class Output {
        fileprivate var tensor: ort_tensor
        fileprivate init(_ tensor: ort_tensor) { self.tensor = tensor }
        deinit { ort_shim_free(&tensor) }

        public var shape: [Int] {
            withUnsafeBytes(of: tensor.shape) { Array($0.bindMemory(to: Int64.self).prefix(tensor.rank)).map(Int.init) }
        }
        public var floats: UnsafeBufferPointer<Float> {
            precondition(tensor.type == 1, "not a float tensor")
            return UnsafeBufferPointer(start: tensor.data.assumingMemoryBound(to: Float.self), count: tensor.count)
        }
        public var ints: [Int] {
            precondition(tensor.type == 7, "not an int64 tensor")
            return UnsafeBufferPointer(start: tensor.data.assumingMemoryBound(to: Int64.self), count: tensor.count).map(Int.init)
        }
    }

    private let session: UnsafeMutableRawPointer
    public let inputs: [String]
    public let outputs: [String]
    public static var isLoaded: Bool { (try? library.get()) != nil }
    public static var version: String { String(cString: ort_shim_version()) }

    private static let library: Result<Void, Error> = Result {
        guard let path = ProcessInfo.processInfo.environment["PARROTFLOW_ONNXRUNTIME"] else {
            throw OnnxError(what: "PARROTFLOW_ONNXRUNTIME does not name the library")
        }
        try attempt { ort_shim_load(path, $0, $1) }
    }

    public init(_ model: URL) throws {
        try Self.library.get()
        let threads = Int32(ProcessInfo.processInfo.environment["PARROTFLOW_THREADS"] ?? "") ?? 0
        var opened: UnsafeMutableRawPointer?
        let path = model.path
        try attempt { ort_shim_open(path, threads, &opened, $0, $1) }
        guard let opened else { throw OnnxError(what: "no session") }
        session = opened
        func names(_ outputs: Int32) -> [String] {
            (0 ..< ort_shim_count(opened, outputs)).compactMap { at in
                guard let name = ort_shim_name(opened, outputs, at) else { return nil }
                defer { free(name) }
                return String(cString: name)
            }
        }
        inputs = names(0)
        outputs = names(1)
    }

    deinit { ort_shim_close(session) }

    public func run(_ given: [(String, Input)], wanting: [String]? = nil) throws -> [Output] {
        let wanted = wanting ?? outputs
        var tensors: [ort_tensor] = []
        var kept: [UnsafeMutableRawPointer] = []
        defer { kept.forEach { $0.deallocate() } }
        func add<T>(_ values: [T], _ shape: [Int], type: Int32) {
            let memory = UnsafeMutableRawPointer.allocate(byteCount: max(1, values.count * MemoryLayout<T>.stride), alignment: 64)
            values.withUnsafeBytes { if let base = $0.baseAddress { memory.copyMemory(from: base, byteCount: $0.count) } }
            kept.append(memory)
            var tensor = ort_tensor()
            tensor.type = type
            tensor.rank = shape.count
            withUnsafeMutableBytes(of: &tensor.shape) { raw in
                let sizes = raw.bindMemory(to: Int64.self)
                for (at, size) in shape.enumerated() { sizes[at] = Int64(size) }
            }
            tensor.data = UnsafeRawPointer(memory)
            tensor.count = values.count
            tensors.append(tensor)
        }
        for (_, input) in given {
            switch input {
            case .floats(let values, let shape): add(values, shape, type: 1)
            case .ints(let values, let shape): add(values, shape, type: 7)
            case .shorts(let values, let shape): add(values, shape, type: 6)
            }
        }
        var made = [ort_tensor](repeating: ort_tensor(), count: wanted.count)
        let names = given.map { strdup($0.0) }, asked = wanted.map { strdup($0) }
        defer { (names + asked).forEach { free($0) } }
        try attempt { why, size in
            ort_shim_run(session, names.map { UnsafePointer($0) }, tensors, tensors.count,
                         asked.map { UnsafePointer($0) }, &made, made.count, why, size)
        }
        return made.map(Output.init)
    }
}
