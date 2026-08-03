import Foundation

public enum SideRole: String, Codable, CaseIterable, Sendable {
    case front
    case back
}

public enum AssetKind: String, Codable, Sendable {
    case original
    case master
    case restoration
}

public enum SyncState: String, Codable, Sendable {
    case localOnly
    case uploading
    case synced
    case downloading
    case pendingDeletion
    case offline
    case needsAttention
}

public enum CaptureMode: String, Codable, CaseIterable, Sendable {
    case supported
    case handheld

    public var title: String {
        switch self {
        case .supported: "Com suporte"
        case .handheld: "Na mão"
        }
    }
}

public enum BackCapturePolicy: String, Codable, Sendable {
    case disabled
    case required
}

public struct AssetMetadata: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let kind: AssetKind
    public let mediaType: String
    public let byteCount: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sha256: String
    public let createdAt: Date
    public let parentAssetID: UUID?
    public let sideID: UUID

    public init(
        id: UUID = UUID(),
        kind: AssetKind,
        mediaType: String,
        byteCount: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        sha256: String,
        createdAt: Date = .now,
        parentAssetID: UUID? = nil,
        sideID: UUID
    ) {
        self.id = id
        self.kind = kind
        self.mediaType = mediaType
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sha256 = sha256
        self.createdAt = createdAt
        self.parentAssetID = parentAssetID
        self.sideID = sideID
    }
}

public struct SideRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let photographID: UUID
    public var role: SideRole
    public let capturedAt: Date
    public var currentOriginalID: UUID?
    public var currentMasterID: UUID?
    public var tombstonedAt: Date?

    public init(id: UUID = UUID(), photographID: UUID, role: SideRole, capturedAt: Date = .now) {
        self.id = id
        self.photographID = photographID
        self.role = role
        self.capturedAt = capturedAt
    }
}

public struct PhotographRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let sessionID: UUID
    public let order: Int
    public let createdAt: Date
    public var front: SideRecord
    public var back: SideRecord?
    public var syncState: SyncState
    public var warnings: [String]
    public var tombstonedAt: Date?

    public init(id: UUID = UUID(), sessionID: UUID, order: Int, createdAt: Date = .now) {
        self.id = id
        self.sessionID = sessionID
        self.order = order
        self.createdAt = createdAt
        self.front = SideRecord(photographID: id, role: .front)
        self.syncState = .localOnly
        self.warnings = []
    }

    public var isComplete: Bool {
        guard front.currentOriginalID != nil, front.currentMasterID != nil else { return false }
        guard let back else { return true }
        return back.currentOriginalID != nil && back.currentMasterID != nil
    }
}

public struct CaptureSessionRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var backPolicy: BackCapturePolicy
    public var isPaused: Bool
    public var nextOrder: Int

    public init(id: UUID = UUID(), createdAt: Date = .now, backPolicy: BackCapturePolicy = .disabled) {
        self.id = id
        self.createdAt = createdAt
        self.backPolicy = backPolicy
        self.isPaused = false
        self.nextOrder = 1
    }
}

public enum InProgressCheckpoint: String, Codable, Sendable {
    case frontPending
    case frontConfirmedAwaitingRemoval
    case frontConfirmedAwaitingBack
    case backConfirming
    case completing
}

public struct InProgressPhotograph: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let sessionID: UUID
    public let order: Int
    public let backPolicy: BackCapturePolicy
    public var checkpoint: InProgressCheckpoint
    public var frontSideID: UUID
    public var backSideID: UUID?
    public var frontOriginalID: UUID?
    public var frontMasterID: UUID?
    public var backOriginalID: UUID?
    public var backMasterID: UUID?

    public init(sessionID: UUID, order: Int, backPolicy: BackCapturePolicy) {
        self.id = UUID()
        self.sessionID = sessionID
        self.order = order
        self.backPolicy = backPolicy
        self.checkpoint = .frontPending
        self.frontSideID = UUID()
    }

    private enum CodingKeys: String, CodingKey {
        case id, sessionID, order, backPolicy, checkpoint, frontSideID, backSideID
        case frontOriginalID, frontMasterID, backOriginalID, backMasterID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        sessionID = try container.decode(UUID.self, forKey: .sessionID)
        order = try container.decode(Int.self, forKey: .order)
        backPolicy = try container.decode(BackCapturePolicy.self, forKey: .backPolicy)
        checkpoint = try container.decode(InProgressCheckpoint.self, forKey: .checkpoint)
        frontSideID = try container.decode(UUID.self, forKey: .frontSideID)
        backSideID = try container.decodeIfPresent(UUID.self, forKey: .backSideID)
        frontOriginalID = try container.decodeIfPresent(UUID.self, forKey: .frontOriginalID)
        frontMasterID = try container.decodeIfPresent(UUID.self, forKey: .frontMasterID)
        backOriginalID = try container.decodeIfPresent(UUID.self, forKey: .backOriginalID)
        backMasterID = try container.decodeIfPresent(UUID.self, forKey: .backMasterID)
    }
}

public struct LibrarySnapshot: Codable, Sendable {
    public var sessions: [CaptureSessionRecord]
    public var photographs: [PhotographRecord]
    public var assets: [UUID: AssetMetadata]
    public var inProgress: InProgressPhotograph?
    public var revision: Int

    public init() {
        self.sessions = []
        self.photographs = []
        self.assets = [:]
        self.inProgress = nil
        self.revision = 0
    }
}
