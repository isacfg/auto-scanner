import Combine
import Foundation

public enum RestorationAttemptState: String, Codable, CaseIterable, Sendable {
    case queued, submitting, submissionUnknown, processing, cancellationRequested, downloading, completed, failed, cancelled
}

public struct RestorationPreset: Codable, Hashable, Sendable {
    public let modelVersion: String
    public let codeformerFidelity: Double
    public let backgroundEnhance: Bool
    public let faceUpsample: Bool
    public let upscale: Int

    public static let codeFormer = RestorationPreset(modelVersion: "sczhou/codeformer:cc4956dd26fa5a7185d5660cc9100fab1b8070a1d1654a8bb5eb6d443b020bb2", codeformerFidelity: 0.7, backgroundEnhance: true, faceUpsample: true, upscale: 2)
}

public struct RestorationAttempt: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let sourceMasterID: UUID
    public let sourceDigest: String
    public let preset: RestorationPreset
    public let estimatedCost: Decimal
    public let currency: String
    public var state: RestorationAttemptState
    public var providerPredictionID: String?
    public var failureReason: String?
    public var restorationID: UUID?
    public let createdAt: Date

    public init(sourceMasterID: UUID, sourceDigest: String, estimatedCost: Decimal = 0.003, currency: String = "USD", preset: RestorationPreset = .codeFormer) {
        self.id = UUID(); self.sourceMasterID = sourceMasterID; self.sourceDigest = sourceDigest; self.preset = preset; self.estimatedCost = estimatedCost; self.currency = currency; self.state = .queued; self.createdAt = .now
    }
}

public final class RestorationQueue: ObservableObject {
    @Published public private(set) var attempts: [RestorationAttempt] = []

    public init() {}

    @discardableResult
    public func enqueue(master: AssetMetadata) -> RestorationAttempt {
        let attempt = RestorationAttempt(sourceMasterID: master.id, sourceDigest: master.sha256)
        attempts.append(attempt)
        return attempt
    }

    public func cancel(id: UUID) {
        guard let index = attempts.firstIndex(where: { $0.id == id }), ![.completed, .failed, .cancelled].contains(attempts[index].state) else { return }
        attempts[index].state = .cancelled
    }
}
