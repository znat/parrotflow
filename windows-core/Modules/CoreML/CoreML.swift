import Foundation
import OnnxRuntime

// The part of Core ML that Parser.swift calls, over ONNX Runtime. A "function"
// of the package is a graph of its own here: `parse.onnx`, `ner.onnx`.

public enum MLMultiArrayDataType { case float16, float32, double, int32 }
public enum MLComputeUnits { case all, cpuAndGPU, cpuOnly }

public final class MLModelConfiguration {
    public var computeUnits = MLComputeUnits.all
    public var functionName: String?
    public init() {}
}

public final class MLMultiArray {
    public let shape: [NSNumber]
    public let strides: [NSNumber]
    public let dataType: MLMultiArrayDataType
    public let count: Int
    private let memory: UnsafeMutableRawPointer

    public init(shape: [NSNumber], dataType: MLMultiArrayDataType) throws {
        let sizes = shape.map(\.intValue)
        self.shape = shape
        self.dataType = dataType
        count = sizes.reduce(1, *)
        strides = sizes.indices.map { NSNumber(value: sizes[($0 + 1)...].reduce(1, *)) }
        let bytes = count * (dataType == .double ? 8 : dataType == .float16 ? 2 : 4)
        memory = .allocate(byteCount: max(1, bytes), alignment: 64)
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: bytes)
    }

    deinit { memory.deallocate() }

    public func withUnsafeBufferPointer<T, R>(ofType: T.Type, _ body: (UnsafeBufferPointer<T>) throws -> R) rethrows -> R {
        try body(UnsafeBufferPointer(start: memory.assumingMemoryBound(to: T.self), count: count))
    }

    public func withUnsafeMutableBufferPointer<T, R>(
        ofType: T.Type, _ body: (UnsafeMutableBufferPointer<T>, [Int]) throws -> R
    ) rethrows -> R {
        try body(UnsafeMutableBufferPointer(start: memory.assumingMemoryBound(to: T.self), count: count), strides.map(\.intValue))
    }
}

public struct MLFeatureValue { public let multiArrayValue: MLMultiArray? }

public protocol MLFeatureProvider { func featureValue(for name: String) -> MLFeatureValue? }

public struct MLDictionaryFeatureProvider: MLFeatureProvider {
    let arrays: [String: MLMultiArray]
    public init(dictionary: [String: Any]) throws { arrays = dictionary.compactMapValues { $0 as? MLMultiArray } }
    public func featureValue(for name: String) -> MLFeatureValue? { arrays[name].map { MLFeatureValue(multiArrayValue: $0) } }
}

public final class MLModel: @unchecked Sendable {
    private let session: OnnxSession

    public init(contentsOf url: URL, configuration: MLModelConfiguration) throws {
        session = try OnnxSession(url.appendingPathComponent("\(configuration.functionName ?? "parse").onnx"))
    }

    /// The graphs take any length, so the padding stays out and is put back as
    /// zeros. The adapters are already inside `parse.onnx`.
    public func prediction(from input: MLFeatureProvider) throws -> MLFeatureProvider {
        guard let ids = input.featureValue(for: "input_ids")?.multiArrayValue,
              let mask = input.featureValue(for: "attention_mask")?.multiArrayValue
        else { throw OnnxError.missing("input_ids or attention_mask") }
        let real = mask.withUnsafeBufferPointer(ofType: Int32.self) { $0.reduce(0) { $0 + Int($1) } }
        let words = ids.withUnsafeBufferPointer(ofType: Int32.self) { $0.prefix(real).map(Int64.init) }
        let made = try session.run([
            ("input_ids", .ints(words, [1, real])),
            ("attention_mask", .ints([Int64](repeating: 1, count: real), [1, real])),
        ])
        var arrays: [String: Any] = [:]
        for (name, output) in zip(session.outputs, made) {
            let width = output.shape[2]
            let array = try MLMultiArray(shape: [1, ids.shape[1], NSNumber(value: width)], dataType: .float32)
            array.withUnsafeMutableBufferPointer(ofType: Float.self) { to, _ in
                for (at, value) in output.floats.enumerated() { to[at] = value }
            }
            arrays[name] = array
        }
        return try MLDictionaryFeatureProvider(dictionary: arrays)
    }
}
