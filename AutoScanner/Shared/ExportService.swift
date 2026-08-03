import Foundation

public struct ExportRendition: Codable, Sendable {
    public let sideID: UUID
    public let role: SideRole
    public let asset: AssetMetadata
    public let relativePath: String
    public let originalAssetID: UUID
    public let masterAssetID: UUID
}

public struct ExportPhotograph: Codable, Sendable {
    public let photographID: UUID
    public let order: Int
    public let directory: String
    public let renditions: [ExportRendition]
}

public struct ExportManifest: Codable, Sendable {
    public let schemaVersion: Int
    public let exportID: UUID
    public let createdAt: Date
    public let application: ApplicationInfo
    public let photographs: [ExportPhotograph]

    public struct ApplicationInfo: Codable, Sendable {
        public let name: String
        public let version: String
        public let build: String
    }
}

public enum ExportError: Error, LocalizedError {
    case invalidSelection(String)
    case destinationUnavailable
    case collisionExhausted

    public var errorDescription: String? {
        switch self { case .invalidSelection(let reason): reason; case .destinationUnavailable: "Destino de exportação indisponível."; case .collisionExhausted: "Não foi possível reservar um nome de exportação." }
    }
}

public final class ExportService {
    private let fileManager: FileManager
    private let calendar: Calendar

    public init(fileManager: FileManager = .default) { self.fileManager = fileManager; self.calendar = .current }

    public func export(photographs: [PhotographRecord], assets: [UUID: AssetMetadata], files: AssetFileStore, destination: URL, includeBack: Set<UUID>, selectedFrontAssets: [UUID: UUID] = [:]) throws -> URL {
        guard fileManager.fileExists(atPath: destination.path) else { throw ExportError.destinationUnavailable }
        let exportID = UUID()
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "T", with: " ").prefix(15)
        let base = "Auto Scanner Export \(stamp)"
        var finalURL = destination.appendingPathComponent(base)
        var suffix = 2
        while fileManager.fileExists(atPath: finalURL.path) { finalURL = destination.appendingPathComponent("\(base) \(suffix)"); suffix += 1; if suffix > 10_000 { throw ExportError.collisionExhausted } }
        let staging = destination.appendingPathComponent(".auto-scanner-\(exportID.uuidString)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { if fileManager.fileExists(atPath: staging.path) { try? fileManager.removeItem(at: staging) } }
        var entries: [ExportPhotograph] = []
        for (index, photo) in photographs.enumerated() where photo.tombstonedAt == nil {
            let directory = String(format: "%04d-photo-%@", index + 1, photo.id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased())
            let photoDir = staging.appendingPathComponent(directory)
            try fileManager.createDirectory(at: photoDir, withIntermediateDirectories: true)
            var renditions: [ExportRendition] = []
            let frontAssetID = selectedFrontAssets[photo.id] ?? photo.front.currentMasterID
            guard let frontAssetID, let frontAsset = assets[frontAssetID], frontAsset.kind == .master || frontAsset.kind == .restoration else { throw ExportError.invalidSelection("Frente sem Master exportável.") }
            let frontName = frontAsset.kind == .restoration ? "front-restoration-\(frontAsset.id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()).png" : "front-master.heic"
            try copyAndVerify(asset: frontAsset, to: photoDir.appendingPathComponent(frontName), files: files)
            let frontOriginalID = frontAsset.kind == .master ? frontAsset.parentAssetID ?? frontAsset.id : frontAsset.parentAssetID ?? frontAsset.id
            renditions.append(ExportRendition(sideID: photo.front.id, role: .front, asset: frontAsset, relativePath: "\(directory)/\(frontName)", originalAssetID: frontOriginalID, masterAssetID: frontAsset.kind == .master ? frontAsset.id : frontAsset.parentAssetID ?? frontAsset.id))
            if includeBack.contains(photo.id), let back = photo.back {
                guard let backID = back.currentMasterID, let backAsset = assets[backID], backAsset.kind == .master else { throw ExportError.invalidSelection("Verso sem Master exportável.") }
                try copyAndVerify(asset: backAsset, to: photoDir.appendingPathComponent("back-master.heic"), files: files)
                renditions.append(ExportRendition(sideID: back.id, role: .back, asset: backAsset, relativePath: "\(directory)/back-master.heic", originalAssetID: backAsset.parentAssetID ?? backAsset.id, masterAssetID: backAsset.id))
            }
            entries.append(ExportPhotograph(photographID: photo.id, order: index + 1, directory: directory, renditions: renditions))
        }
        let manifest = ExportManifest(schemaVersion: 1, exportID: exportID, createdAt: .now, application: .init(name: "Auto Scanner", version: "1.0", build: "1"), photographs: entries)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
        try fileManager.moveItem(at: staging, to: finalURL)
        return finalURL
    }

    private func copyAndVerify(asset: AssetMetadata, to destination: URL, files: AssetFileStore) throws {
        let data = try files.data(for: asset)
        try PayloadIntegrity.verify(data: data, metadata: asset)
        try data.write(to: destination, options: .atomic)
    }
}
