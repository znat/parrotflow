import Foundation

// The part of Core ML that the app and FluidAudio call. A model here is a Swift
// closure: `OnnxModels.swift` opens the graphs behind it.

public enum MLMultiArrayDataType: Int, Sendable {
    case float16, float32, float64, int32
    public static let double = MLMultiArrayDataType.float64
    public static let float = MLMultiArrayDataType.float32
    var size: Int { self == .float16 ? 2 : self == .float64 ? 8 : 4 }
}

public enum MLComputeUnits: Int, Sendable { case all, cpuAndGPU, cpuOnly, cpuAndNeuralEngine }

public final class MLModelConfiguration: @unchecked Sendable {
    public var computeUnits = MLComputeUnits.all
    public var functionName: String?
    public var allowLowPrecisionAccumulationOnGPU = false
    public init() {}
}

public final class MLPredictionOptions: @unchecked Sendable {
    /// Read by nobody: every answer comes in memory of its own.
    public var outputBackings: [String: Any] = [:]
    public init() {}
}

public final class MLMultiArray: @unchecked Sendable {
    public let shape: [NSNumber]
    public let strides: [NSNumber]
    public let dataType: MLMultiArrayDataType
    public let count: Int
    public let dataPointer: UnsafeMutableRawPointer
    private var bytes: Int { count * dataType.size }

    public init(shape: [NSNumber], dataType: MLMultiArrayDataType) throws {
        let sizes = shape.map(\.intValue)
        self.shape = shape
        self.dataType = dataType
        count = sizes.reduce(1, *)
        strides = sizes.indices.map { NSNumber(value: sizes[($0 + 1)...].reduce(1, *)) }
        let bytes = count * dataType.size
        dataPointer = .allocate(byteCount: max(1, bytes), alignment: 64)
        dataPointer.initializeMemory(as: UInt8.self, repeating: 0, count: max(1, bytes))
    }

    public convenience init(_ values: [Float], shape: [Int]) throws {
        try self.init(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
        values.withUnsafeBytes { if let from = $0.baseAddress { dataPointer.copyMemory(from: from, byteCount: $0.count) } }
    }

    public convenience init(_ values: [Int32], shape: [Int]) throws {
        try self.init(shape: shape.map { NSNumber(value: $0) }, dataType: .int32)
        values.withUnsafeBytes { if let from = $0.baseAddress { dataPointer.copyMemory(from: from, byteCount: $0.count) } }
    }

    deinit { dataPointer.deallocate() }

    public var floats: [Float] {
        Array(UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: Float.self), count: count))
    }
    public var ints: [Int32] {
        Array(UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: Int32.self), count: count))
    }

    public subscript(at: Int) -> NSNumber {
        get {
            switch dataType {
            case .float32: return NSNumber(value: dataPointer.assumingMemoryBound(to: Float.self)[at])
            case .float64: return NSNumber(value: dataPointer.assumingMemoryBound(to: Double.self)[at])
            case .int32: return NSNumber(value: dataPointer.assumingMemoryBound(to: Int32.self)[at])
            case .float16: preconditionFailure("no half floats here")
            }
        }
        set {
            switch dataType {
            case .float32: dataPointer.assumingMemoryBound(to: Float.self)[at] = newValue.floatValue
            case .float64: dataPointer.assumingMemoryBound(to: Double.self)[at] = newValue.doubleValue
            case .int32: dataPointer.assumingMemoryBound(to: Int32.self)[at] = newValue.int32Value
            case .float16: preconditionFailure("no half floats here")
            }
        }
    }

    public subscript(at: [NSNumber]) -> NSNumber {
        get { self[zip(at, strides).reduce(0) { $0 + $1.0.intValue * $1.1.intValue }] }
        set { self[zip(at, strides).reduce(0) { $0 + $1.0.intValue * $1.1.intValue }] = newValue }
    }

    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try body(UnsafeRawBufferPointer(start: dataPointer, count: bytes))
    }

    public func withUnsafeMutableBytes<R>(_ body: (UnsafeMutableRawBufferPointer, [Int]) throws -> R) rethrows -> R {
        try body(UnsafeMutableRawBufferPointer(start: dataPointer, count: bytes), strides.map(\.intValue))
    }

    public func withUnsafeBufferPointer<T, R>(ofType: T.Type, _ body: (UnsafeBufferPointer<T>) throws -> R) rethrows -> R {
        try body(UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: T.self), count: count))
    }

    public func withUnsafeMutableBufferPointer<T, R>(
        ofType: T.Type, _ body: (UnsafeMutableBufferPointer<T>, [Int]) throws -> R
    ) rethrows -> R {
        try body(UnsafeMutableBufferPointer(start: dataPointer.assumingMemoryBound(to: T.self), count: count), strides.map(\.intValue))
    }
}

public struct MLFeatureValue: @unchecked Sendable {
    public let multiArrayValue: MLMultiArray?
    public init(multiArray: MLMultiArray) { multiArrayValue = multiArray }
}

public protocol MLFeatureProvider {
    var featureNames: Set<String> { get }
    func featureValue(for name: String) -> MLFeatureValue?
}

public struct MLDictionaryFeatureProvider: MLFeatureProvider, @unchecked Sendable {
    let values: [String: MLFeatureValue]
    public init(dictionary: [String: Any]) throws {
        values = dictionary.compactMapValues {
            ($0 as? MLFeatureValue) ?? ($0 as? MLMultiArray).map(MLFeatureValue.init(multiArray:))
        }
    }
    public var featureNames: Set<String> { Set(values.keys) }
    public func featureValue(for name: String) -> MLFeatureValue? { values[name] }
}

public protocol MLBatchProvider {
    var count: Int { get }
    func features(at index: Int) -> MLFeatureProvider
}

public struct MLArrayBatchProvider: MLBatchProvider {
    public let array: [MLFeatureProvider]
    public init(array: [MLFeatureProvider]) { self.array = array }
    public var count: Int { array.count }
    public func features(at index: Int) -> MLFeatureProvider { array[index] }
}

public struct MLModelDescription {
    public struct Feature {}
    public let inputDescriptionsByName: [String: Feature]
}

public final class MLModel: @unchecked Sendable {
    public typealias Body = @Sendable (MLFeatureProvider) throws -> MLFeatureProvider
    public let modelDescription: MLModelDescription
    private let body: Body

    public init(inputs: [String], _ body: @escaping Body) {
        modelDescription = MLModelDescription(
            inputDescriptionsByName: Dictionary(uniqueKeysWithValues: inputs.map { ($0, .init()) }))
        self.body = body
    }

    public func prediction(from input: MLFeatureProvider) throws -> MLFeatureProvider { try body(input) }
    public func prediction(from input: MLFeatureProvider, options: MLPredictionOptions) throws -> MLFeatureProvider {
        try body(input)
    }
    public func predictions(fromBatch batch: MLBatchProvider) throws -> MLBatchProvider {
        MLArrayBatchProvider(array: try (0 ..< batch.count).map { try body(batch.features(at: $0)) })
    }
}
