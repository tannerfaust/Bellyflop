import CryptoKit
import Foundation
import Security

/// Explicitly scoped to a provider, scheme, host, port and base path. Keys never enter settings.
public enum ModelKeychain {
    public static func read(kind: ProviderKind, baseURL: String) throws -> String? {
        var search = try query(kind: kind, baseURL: baseURL)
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

    public static func save(_ key: String, kind: ProviderKind, baseURL: String) throws {
        var item = try query(kind: kind, baseURL: baseURL)
        let data = Data(try Endpoint.validatedKey(key).utf8)
        let update = [kSecValueData: data] as CFDictionary
        var status = SecItemUpdate(item as CFDictionary, update)
        if status == errSecItemNotFound {
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Bellyflop (\(kind.rawValue))"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { throw ProviderError.keychain(status) }
    }

    public static func delete(kind: ProviderKind, baseURL: String) throws {
        let item = try query(kind: kind, baseURL: baseURL)
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw ProviderError.keychain(status) }
    }

    private static func query(kind: ProviderKind, baseURL: String) throws -> [CFString: Any] {
        let scope = try Endpoint(kind: kind, baseURL: baseURL).base.absoluteString
        // Base paths can contain sensitive tenant IDs. Keep them out of the Keychain label.
        let digest = Data(SHA256.hash(data: Data(scope.utf8))).base64EncodedString()
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "app.bellyflop.models.\(kind.rawValue)",
            kSecAttrAccount: digest,
            kSecAttrSynchronizable: false,
        ]
    }
}
