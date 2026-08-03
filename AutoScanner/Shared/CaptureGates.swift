import Foundation

public struct CaptureGateProfile: Codable, Hashable, Sendable {
    public let version: String
    public let mode: CaptureMode
    public let windowDuration: TimeInterval
    public let minimumSamples: Int
    public let passingRatio: Double
    public let minimumRectangleConfidence: Double
    public let minimumAreaRatio: Double
    public let maximumCornerJitter: Double
    public let maximumRotationRate: Double
    public let maximumAcceleration: Double
    public let minimumSharpnessRatio: Double
    public let maximumClippingRatio: Double

    public static let supported = CaptureGateProfile(version: "capture-gates-v1-unvalidated", mode: .supported, windowDuration: 0.4, minimumSamples: 8, passingRatio: 0.90, minimumRectangleConfidence: 0.85, minimumAreaRatio: 0.30, maximumCornerJitter: 0.003, maximumRotationRate: 0.04, maximumAcceleration: 0.02, minimumSharpnessRatio: 0.72, maximumClippingRatio: 0.01)
    public static let handheld = CaptureGateProfile(version: "capture-gates-v1-unvalidated", mode: .handheld, windowDuration: 0.7, minimumSamples: 14, passingRatio: 0.80, minimumRectangleConfidence: 0.85, minimumAreaRatio: 0.30, maximumCornerJitter: 0.008, maximumRotationRate: 0.18, maximumAcceleration: 0.07, minimumSharpnessRatio: 0.82, maximumClippingRatio: 0.01)

    public init(version: String, mode: CaptureMode, windowDuration: TimeInterval, minimumSamples: Int, passingRatio: Double, minimumRectangleConfidence: Double, minimumAreaRatio: Double, maximumCornerJitter: Double, maximumRotationRate: Double, maximumAcceleration: Double, minimumSharpnessRatio: Double, maximumClippingRatio: Double) {
        self.version = version
        self.mode = mode
        self.windowDuration = windowDuration
        self.minimumSamples = minimumSamples
        self.passingRatio = passingRatio
        self.minimumRectangleConfidence = minimumRectangleConfidence
        self.minimumAreaRatio = minimumAreaRatio
        self.maximumCornerJitter = maximumCornerJitter
        self.maximumRotationRate = maximumRotationRate
        self.maximumAcceleration = maximumAcceleration
        self.minimumSharpnessRatio = minimumSharpnessRatio
        self.maximumClippingRatio = maximumClippingRatio
    }
}

public struct CaptureGateSample: Hashable, Sendable {
    public let timestamp: TimeInterval
    public let rectangleConfidence: Double
    public let rectangleAreaRatio: Double
    public let cornerJitter: Double
    public let rotationRate: Double
    public let userAcceleration: Double
    public let sharpnessRatio: Double
    public let shadowClipRatio: Double
    public let highlightClipRatio: Double
    public let focusAdjusting: Bool
    public let exposureAdjusting: Bool
    public let severeObstruction: Bool
    public let cameraAvailable: Bool
    public let outputReady: Bool

    public init(timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime, rectangleConfidence: Double, rectangleAreaRatio: Double, cornerJitter: Double, rotationRate: Double, userAcceleration: Double, sharpnessRatio: Double, shadowClipRatio: Double = 0, highlightClipRatio: Double = 0, focusAdjusting: Bool = false, exposureAdjusting: Bool = false, severeObstruction: Bool = false, cameraAvailable: Bool = true, outputReady: Bool = true) {
        self.timestamp = timestamp
        self.rectangleConfidence = rectangleConfidence
        self.rectangleAreaRatio = rectangleAreaRatio
        self.cornerJitter = cornerJitter
        self.rotationRate = rotationRate
        self.userAcceleration = userAcceleration
        self.sharpnessRatio = sharpnessRatio
        self.shadowClipRatio = shadowClipRatio
        self.highlightClipRatio = highlightClipRatio
        self.focusAdjusting = focusAdjusting
        self.exposureAdjusting = exposureAdjusting
        self.severeObstruction = severeObstruction
        self.cameraAvailable = cameraAvailable
        self.outputReady = outputReady
    }
}

public struct GateEvaluation: Hashable, Sendable {
    public let rigidReady: Bool
    public let automaticReady: Bool
    public let warnings: [String]
    public let blockingReason: String?

    public init(rigidReady: Bool, automaticReady: Bool, warnings: [String], blockingReason: String?) {
        self.rigidReady = rigidReady
        self.automaticReady = automaticReady
        self.warnings = warnings
        self.blockingReason = blockingReason
    }
}

public struct CaptureGateEvaluator: Sendable {
    public let profile: CaptureGateProfile
    private var samples: [CaptureGateSample] = []

    public init(profile: CaptureGateProfile) { self.profile = profile }

    public mutating func append(_ sample: CaptureGateSample) -> GateEvaluation {
        if let previous = samples.last, sample.timestamp - previous.timestamp > 0.15 { samples.removeAll() }
        samples.append(sample)
        let duration = (samples.last?.timestamp ?? 0) - (samples.first?.timestamp ?? 0)
        let rigidSamples = samples.allSatisfy { sample in
            sample.rectangleConfidence >= profile.minimumRectangleConfidence &&
            sample.rectangleAreaRatio >= profile.minimumAreaRatio &&
            sample.cameraAvailable && sample.outputReady && !sample.severeObstruction &&
            sample.shadowClipRatio < profile.maximumClippingRatio && sample.highlightClipRatio < profile.maximumClippingRatio
        }
        let passing = samples.filter {
            $0.cornerJitter <= profile.maximumCornerJitter &&
            $0.rotationRate <= profile.maximumRotationRate &&
            $0.userAcceleration <= profile.maximumAcceleration &&
            $0.sharpnessRatio >= profile.minimumSharpnessRatio &&
            !$0.focusAdjusting && !$0.exposureAdjusting
        }.count
        let enough = samples.count >= profile.minimumSamples && duration >= profile.windowDuration
        let ready = enough && rigidSamples && Double(passing) / Double(max(samples.count, 1)) >= profile.passingRatio && latestPasses(sample)
        var warnings: [String] = []
        if sample.highlightClipRatio >= profile.maximumClippingRatio * 0.5 { warnings.append("reflexo") }
        if sample.shadowClipRatio >= profile.maximumClippingRatio * 0.5 { warnings.append("sombra") }
        if sample.sharpnessRatio < profile.minimumSharpnessRatio { warnings.append("nitidez") }
        if sample.exposureAdjusting { warnings.append("exposição") }
        let reason: String? = if !sample.cameraAvailable { "Câmera indisponível" } else if !rigidSamples { "Enquadre uma fotografia inteira" } else if !enough { "Segure por mais um instante" } else if !ready { warnings.first.map { "Ajuste: \($0)" } } else { nil }
        return GateEvaluation(rigidReady: rigidSamples, automaticReady: ready, warnings: Array(Set(warnings)).sorted(), blockingReason: reason)
    }

    public mutating func reset() { samples.removeAll() }

    private func latestPasses(_ sample: CaptureGateSample) -> Bool {
        sample.cornerJitter <= profile.maximumCornerJitter && sample.rotationRate <= profile.maximumRotationRate && sample.userAcceleration <= profile.maximumAcceleration && sample.sharpnessRatio >= profile.minimumSharpnessRatio && !sample.focusAdjusting && !sample.exposureAdjusting
    }
}

public enum CaptureState: Equatable, Sendable {
    case awaitingFrontPlacement
    case evaluating(side: SideRole)
    case capturing(side: SideRole)
    case awaitingRemoval(side: SideRole)
    case awaitingBackPlacement
    case paused
    case completed
    case failed(String)
}

public final class CaptureStateMachine {
    public private(set) var state: CaptureState = .awaitingFrontPlacement
    public private(set) var backPolicy: BackCapturePolicy

    public init(backPolicy: BackCapturePolicy = .disabled) { self.backPolicy = backPolicy }

    public func setBackPolicy(_ policy: BackCapturePolicy) {
        guard case .awaitingFrontPlacement = state else { return }
        backPolicy = policy
    }

    public func evaluate(side: SideRole) { if case .awaitingFrontPlacement = state { state = .evaluating(side: side) } else if case .awaitingBackPlacement = state, side == .back { state = .evaluating(side: .back) } }
    public func beginCapture(side: SideRole) { if case .evaluating(let current) = state, current == side { state = .capturing(side: side) } }
    public func sidePersisted(side: SideRole) {
        guard case .capturing(let current) = state, current == side else { return }
        if side == .front && backPolicy == .required { state = .awaitingRemoval(side: .front) }
        else if side == .back { state = .awaitingRemoval(side: .back) }
        else { state = .completed }
    }
    public func removalObserved(side: SideRole) { if case .awaitingRemoval(let current) = state, current == side { state = side == .front && backPolicy == .required ? .awaitingBackPlacement : .awaitingFrontPlacement } }
    public func skipBack() { if case .awaitingBackPlacement = state { state = .completed } }
    public func pause() { if state != .completed { state = .paused } }
    public func resume() { if case .paused = state { state = .awaitingFrontPlacement } }
    public func fail(_ message: String) { state = .failed(message) }
}
