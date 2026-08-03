import Foundation
import Security

final class KeychainTokenStore {
    private let service = "com.isacfg.autoscanner.replicate"
    private let account = "api-token"

    var token: String? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(_ token: String) -> Bool {
        let data = Data(token.utf8)
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        let attributes: [CFString: Any] = [kSecValueData: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        var add = query; add[kSecValueData] = data
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func remove() -> Bool {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        return SecItemDelete(query as CFDictionary) == errSecSuccess || SecItemDelete(query as CFDictionary) == errSecItemNotFound
    }
}

struct ReplicatePrediction: Codable, Sendable {
    let id: String
    let status: String
    let output: String?
    let error: String?
    let urls: URLs

    struct URLs: Codable, Sendable { let get: URL; let cancel: URL }
}

enum ReplicateClientError: Error, LocalizedError {
    case missingToken
    case invalidResponse
    case server(String)
    var errorDescription: String? { switch self { case .missingToken: "Token Replicate não configurado."; case .invalidResponse: "Resposta inválida da Replicate."; case .server(let message): message } }
}

final class ReplicateClient {
    let tokenStore = KeychainTokenStore()
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func validateToken() async throws {
        guard let token = tokenStore.token, !token.isEmpty else { throw ReplicateClientError.missingToken }
        var request = URLRequest(url: URL(string: "https://api.replicate.com/v1/models/sczhou/codeformer")!)
        request.httpMethod = "GET"; request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw ReplicateClientError.server("A Replicate recusou o token.") }
    }

    func createPrediction(imageData: Data) async throws -> ReplicatePrediction {
        guard let token = tokenStore.token, !token.isEmpty else { throw ReplicateClientError.missingToken }
        let body: [String: Any] = ["version": RestorationPreset.codeFormer.modelVersion.split(separator: ":", maxSplits: 1).last.map(String.init) ?? "", "input": ["image": "data:image/heic;base64,\(imageData.base64EncodedString())", "codeformer_fidelity": RestorationPreset.codeFormer.codeformerFidelity, "background_enhance": RestorationPreset.codeFormer.backgroundEnhance, "face_upsample": RestorationPreset.codeFormer.faceUpsample, "upscale": RestorationPreset.codeFormer.upscale], "cancel_after": "15m"]
        var request = URLRequest(url: URL(string: "https://api.replicate.com/v1/predictions")!); request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw ReplicateClientError.server(String(data: data, encoding: .utf8) ?? "Falha ao criar prediction.") }
        return try JSONDecoder().decode(ReplicatePrediction.self, from: data)
    }

    func poll(_ prediction: ReplicatePrediction) async throws -> ReplicatePrediction {
        guard let token = tokenStore.token else { throw ReplicateClientError.missingToken }
        var request = URLRequest(url: prediction.urls.get); request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: request)
        return try JSONDecoder().decode(ReplicatePrediction.self, from: data)
    }

    func cancel(_ prediction: ReplicatePrediction) async throws {
        guard let token = tokenStore.token else { throw ReplicateClientError.missingToken }
        var request = URLRequest(url: prediction.urls.cancel); request.httpMethod = "POST"; request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); _ = try await session.data(for: request)
    }
}
