import Foundation
import CryptoKit
import Security

struct ClipboardItem: Codable, Identifiable {
    let id: String
    let data: String
    let createdAt: String
}
struct PendingOperation: Codable {
    let action: String
    let operationId: String
    let id: String?
    let data: String?
    let createdAt: String?
}
struct SpaceCache: Codable {
    var items: [ClipboardItem] = []
    var pending: [PendingOperation] = []
}
struct SyncResponse: Codable {
    let items: [ClipboardItem]?
}
enum ClipboardError: LocalizedError {
    case invalidToken, invalidURL, invalidText, random, keychain(OSStatus), server(Int), invalidData
    var errorDescription: String? {
        switch self {
        case .invalidToken: return "令牌格式不正确。"
        case .invalidURL: return "请输入 HTTPS 接口和网页地址（本机开发可使用 HTTP）。"
        case .invalidText: return "请输入不超过 100 KB 的文字。"
        case .random: return "无法生成安全令牌。"
        case .keychain: return "无法访问钥匙串。"
        case .server(404): return "找不到这个空间，请检查令牌和接口地址。"
        case .server(let code): return "同步失败（\(code)）。"
        case .invalidData: return "无法解密或读取空间数据。"
        }
    }
}
enum ClipboardProtocol {
    static let maxBytes = 100 * 1024
    static func base64url(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    static func validToken(_ token: String) -> Bool { token.range(of: "^xclip1_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil }
    static func generateToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw ClipboardError.random }
        return "xclip1_" + base64url(Data(bytes))
    }
    static func derive(_ domain: String, _ token: String) -> Data { Data(SHA256.hash(data: Data((domain + "\0" + token).utf8))) }
    static func credential(_ token: String) -> String { "xc1_" + base64url(derive("x-clipboard.auth.v1", token)) }
    static func cacheID(_ token: String) -> String { base64url(derive("x-clipboard.cache.v1", token)) }
    static func encrypt(_ text: String, token: String) throws -> String {
        let data = Data(text.utf8)
        guard !data.isEmpty && data.count <= maxBytes else { throw ClipboardError.invalidText }
        let key = SymmetricKey(data: derive("x-clipboard.key.v1", token))
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw ClipboardError.invalidData }
        return combined.base64EncodedString()
    }
    static func decrypt(_ data: String, token: String) throws -> String {
        guard let combined = Data(base64Encoded: data) else { throw ClipboardError.invalidData }
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(box, using: SymmetricKey(data: derive("x-clipboard.key.v1", token)))
        guard let result = String(data: plaintext, encoding: .utf8) else { throw ClipboardError.invalidData }
        return result
    }
    static func validatedURL(_ value: String) throws -> URL {
        guard let parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil, (scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))), let url = parts.url else { throw ClipboardError.invalidURL }
        return url
    }
    static func request(endpoint: String, token: String, body: [String: String]) async throws -> SyncResponse {
        var request = URLRequest(url: try validatedURL(endpoint))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + credential(token), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClipboardError.invalidData }
        guard (200..<300).contains(http.statusCode) else { throw ClipboardError.server(http.statusCode) }
        return try JSONDecoder().decode(SyncResponse.self, from: data)
    }
}
enum TokenKeychain {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.xclipboard.space", kSecAttrAccount as String: "active"]
    static func load() -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            let added = SecItemAdd(attributes as CFDictionary, nil)
            guard added == errSecSuccess else { throw ClipboardError.keychain(added) }
        } else if status != errSecSuccess { throw ClipboardError.keychain(status) }
    }
}
