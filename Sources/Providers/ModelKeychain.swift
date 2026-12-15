import CryptoKit
import Foundation
import Security

/// Explicitly scoped to a provider, scheme, host, port and base path. Keys never enter settings.
public enum ModelKeychain {
    public static func read(kind: ProviderKind, baseURL: String) throws -> String? {
        try credential(kind, baseURL).read()
    }

    public static func save(_ key: String, kind: ProviderKind, baseURL: String) throws {
        try credential(kind, baseURL).save(key)
    }

    public static func delete(kind: ProviderKind, baseURL: String) throws {
        try credential(kind, baseURL).delete()
    }

    static func credential(_ kind: ProviderKind, _ baseURL: String) throws -> ModelCredential {
        let scope = try Endpoint(kind: kind, baseURL: baseURL).base.absoluteString
        return ModelCredential(provider: kind.rawValue, scope: scope)
    }
}

/// The Google key is separate even from an OpenAI-compatible endpoint at the same host.
public enum GeminiLiveKeychain {
    static let credential = ModelCredential(
        provider: "geminiLive", scope: GeminiLive.endpoint.absoluteString)

    public static func read() throws -> String? { try credential.read() }
    public static func save(_ key: String) throws { try credential.save(key) }
    public static func delete() throws { try credential.delete() }
}

struct ModelCredential {
    let provider: String
    let scope: String

    func read() throws -> String? {
        var search = query
        search[kSecReturnData] = true
        search[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ProviderError.keychain(status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw ProviderError.key }
        return try Endpoint.validatedKey(key)
    }

    func save(_ key: String) throws {
        var item = query
        let data = Data(try Endpoint.validatedKey(key).utf8)
        let update = [kSecValueData: data] as CFDictionary
        var status = SecItemUpdate(item as CFDictionary, update)
        if status == errSecItemNotFound {
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Bellyflop (\(provider))"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { throw ProviderError.keychain(status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw ProviderError.keychain(status) }
    }

    var query: [CFString: Any] {
        // Base paths can contain sensitive tenant IDs. Keep them out of the Keychain label.
        let digest = Data(SHA256.hash(data: Data(scope.utf8))).base64EncodedString()
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "app.bellyflop.models.\(provider)",
            kSecAttrAccount: digest,
            kSecAttrSynchronizable: false,
        ]
    }
}
