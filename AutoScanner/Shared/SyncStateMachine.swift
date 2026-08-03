import Foundation

public protocol SyncTransport: AnyObject {
    func enqueue(snapshot: LibrarySnapshot) throws
    func accountAvailable() async -> Bool
}

public final class LocalOnlySyncTransport: SyncTransport {
    public init() {}
    public func enqueue(snapshot: LibrarySnapshot) throws {}
    public func accountAvailable() async -> Bool { false }
}

public final class SynchronizationCoordinator {
    public private(set) var pendingRevision: Int?
    public private(set) var lastError: String?
    private let transport: SyncTransport

    public init(transport: SyncTransport = LocalOnlySyncTransport()) { self.transport = transport }

    public func enqueue(snapshot: LibrarySnapshot) {
        pendingRevision = snapshot.revision
        do { try transport.enqueue(snapshot: snapshot); lastError = nil } catch { lastError = error.localizedDescription }
    }

    public func state(for photograph: PhotographRecord) -> SyncState {
        if photograph.tombstonedAt != nil { return .pendingDeletion }
        if lastError != nil { return .needsAttention }
        return pendingRevision == nil ? .synced : .uploading
    }
}
