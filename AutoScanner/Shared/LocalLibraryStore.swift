import Foundation

public enum LibraryStoreError: Error, LocalizedError {
    case invalidRelationship(String)
    case missingPhotograph
    case missingAsset
    case backAlreadyExists

    public var errorDescription: String? {
        switch self {
        case .invalidRelationship(let message): message
        case .missingPhotograph: "Fotografia não encontrada."
        case .missingAsset: "Asset não encontrado."
        case .backAlreadyExists: "A fotografia já possui verso."
        }
    }
}

public final class LocalLibraryStore {
    public private(set) var snapshot: LibrarySnapshot
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let lock = NSLock()

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        if FileManager.default.fileExists(atPath: fileURL.path) {
            snapshot = try decoder.decode(LibrarySnapshot.self, from: Data(contentsOf: fileURL))
        } else {
            snapshot = LibrarySnapshot()
            try persist()
        }
    }

    @discardableResult
    public func createSession(backPolicy: BackCapturePolicy = .disabled) throws -> CaptureSessionRecord {
        try mutate {
            let session = CaptureSessionRecord(backPolicy: backPolicy)
            $0.sessions.append(session)
            return session
        }
    }

    @discardableResult
    public func beginInProgress(sessionID: UUID) throws -> InProgressPhotograph {
        try mutate {
            guard $0.inProgress == nil else { throw LibraryStoreError.invalidRelationship("Já existe uma fotografia em andamento.") }
            guard let sessionIndex = $0.sessions.firstIndex(where: { $0.id == sessionID }) else { throw LibraryStoreError.invalidRelationship("Sessão não encontrada.") }
            let session = $0.sessions[sessionIndex]
            let draft = InProgressPhotograph(sessionID: sessionID, order: session.nextOrder, backPolicy: session.backPolicy)
            $0.inProgress = draft
            return draft
        }
    }

    public func updateInProgress(_ update: (inout InProgressPhotograph) throws -> Void) throws {
        try mutate {
            guard $0.inProgress != nil else { throw LibraryStoreError.invalidRelationship("Nenhuma fotografia em andamento.") }
            try update(&$0.inProgress!)
        }
    }

    public func registerAssets(_ assets: [AssetMetadata]) throws {
        try mutate {
            for asset in assets { $0.assets[asset.id] = asset }
        }
    }

    @discardableResult
    public func commitPhotograph(_ photograph: PhotographRecord, assets: [AssetMetadata]) throws -> PhotographRecord {
        try mutate {
            guard $0.photographs.contains(where: { $0.id == photograph.id }) == false else {
                throw LibraryStoreError.invalidRelationship("A fotografia já foi publicada.")
            }
            guard photograph.front.currentOriginalID != nil, photograph.front.currentMasterID != nil else {
                throw LibraryStoreError.invalidRelationship("A Frente precisa de Original e Master.")
            }
            if let back = photograph.back, (back.currentOriginalID == nil || back.currentMasterID == nil) {
                throw LibraryStoreError.invalidRelationship("O Verso precisa de Original e Master quando presente.")
            }
            for asset in assets { $0.assets[asset.id] = asset }
            $0.photographs.append(photograph)
            if let index = $0.sessions.firstIndex(where: { $0.id == photograph.sessionID }) {
                $0.sessions[index].nextOrder = max($0.sessions[index].nextOrder, photograph.order + 1)
            }
            if $0.inProgress?.id == photograph.id { $0.inProgress = nil }
            return photograph
        }
    }

    public func swapSides(photographID: UUID) throws {
        try mutate {
            guard let index = $0.photographs.firstIndex(where: { $0.id == photographID }) else { throw LibraryStoreError.missingPhotograph }
            guard var back = $0.photographs[index].back else { throw LibraryStoreError.invalidRelationship("Não é possível trocar sem Verso.") }
            var front = $0.photographs[index].front
            front.role = .back
            back.role = .front
            $0.photographs[index].front = back
            $0.photographs[index].back = front
        }
    }

    public func tombstonePhotograph(id: UUID) throws {
        try mutate {
            guard let index = $0.photographs.firstIndex(where: { $0.id == id }) else { throw LibraryStoreError.missingPhotograph }
            $0.photographs[index].tombstonedAt = .now
            $0.photographs[index].syncState = .pendingDeletion
            $0.photographs[index].front.tombstonedAt = .now
            $0.photographs[index].back?.tombstonedAt = .now
        }
    }

    public func replaceSnapshot(_ snapshot: LibrarySnapshot) throws {
        lock.lock(); defer { lock.unlock() }
        self.snapshot = snapshot
        try persist()
    }

    private func mutate<T>(_ body: (inout LibrarySnapshot) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        var next = snapshot
        let value = try body(&next)
        next.revision += 1
        snapshot = next
        try persist()
        return value
    }

    private func persist() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}
