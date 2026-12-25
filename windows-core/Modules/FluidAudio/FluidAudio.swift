import Foundation

// The three FluidAudio types the text code names. No model.

public struct TokenTiming: Codable, Sendable {
    public let token: String
    public let tokenId: Int
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let confidence: Float

    public init(token: String, tokenId: Int, startTime: TimeInterval, endTime: TimeInterval, confidence: Float) {
        self.token = token
        self.tokenId = tokenId
        self.startTime = startTime
        self.endTime = endTime
        self.confidence = confidence
    }
}

public struct ASRResult: Codable, Sendable {
    public let text: String
    public let confidence: Float
    public let duration: TimeInterval
    public let processingTime: TimeInterval
    public let tokenTimings: [TokenTiming]?
    public let performanceMetrics: String?
    public let ctcDetectedTerms: [String]?
    public let ctcAppliedTerms: [String]?

    public init(
        text: String, confidence: Float, duration: TimeInterval, processingTime: TimeInterval,
        tokenTimings: [TokenTiming]? = nil, performanceMetrics: String? = nil,
        ctcDetectedTerms: [String]? = nil, ctcAppliedTerms: [String]? = nil
    ) {
        self.text = text
        self.confidence = confidence
        self.duration = duration
        self.processingTime = processingTime
        self.tokenTimings = tokenTimings
        self.performanceMetrics = performanceMetrics
        self.ctcDetectedTerms = ctcDetectedTerms
        self.ctcAppliedTerms = ctcAppliedTerms
    }
}

public enum MultilingualG2PLanguage: String, CaseIterable, Sendable {
    case americanEnglish = "eng-us"
    case french = "fra"
}

public enum PocketTtsModelPlacement: String, Sendable, Hashable {
    case gpu, ane
    case aneState = "ane-state"
}
