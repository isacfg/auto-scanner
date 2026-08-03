import CryptoKit
import Foundation

public enum IntegrityError: Error, LocalizedError {
    case missingPayload(URL)
    case digestMismatch(expected: String, actual: String)
    case byteCountMismatch(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .missingPayload(let url): "Payload ausente: \(url.lastPathComponent)"
        case .digestMismatch: "A integridade SHA-256 do payload não confere."
        case .byteCountMismatch: "O tamanho do payload não confere."
        }
    }
}

public enum PayloadIntegrity {
    public static func sha256(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func verify(data: Data, metadata: AssetMetadata) throws {
        guard data.count == metadata.byteCount else {
            throw IntegrityError.byteCountMismatch(expected: metadata.byteCount, actual: data.count)
        }
        let digest = sha256(data: data)
        guard digest == metadata.sha256 else {
            throw IntegrityError.digestMismatch(expected: metadata.sha256, actual: digest)
        }
    }

    public static func verify(file: URL, metadata: AssetMetadata) throws {
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw IntegrityError.missingPayload(file)
        }
        try verify(data: Data(contentsOf: file), metadata: metadata)
    }
}

public final class AssetFileStore {
    public let rootURL: URL
    private let fileManager: FileManager

    public init(rootURL: URL, fileManager: FileManager = .default) throws {
        self.rootURL = rootURL
        self.fileManager = fileManager
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public func url(for asset: AssetMetadata) -> URL {
        rootURL.appendingPathComponent(asset.id.uuidString.lowercased())
    }

    @discardableResult
    public func write(data: Data, for asset: AssetMetadata) throws -> URL {
        try PayloadIntegrity.verify(data: data, metadata: asset)
        let destination = url(for: asset)
        let temporary = rootURL.appendingPathComponent(".staging-\(UUID().uuidString)")
        try data.write(to: temporary, options: .atomic)
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        try fileManager.moveItem(at: temporary, to: destination)
        return destination
    }

    public func data(for asset: AssetMetadata) throws -> Data {
        let data = try Data(contentsOf: url(for: asset))
        try PayloadIntegrity.verify(data: data, metadata: asset)
        return data
    }
}
