import Foundation
import Security

/// One secret in the login Keychain as a generic password, so it never lands in settings,
/// the journal or a log. Summon keeps its own secrets this way (handoff: secrets only in
/// Keychain); the first is the optional Exa API key.
public struct KeychainSecret: Sendable {
    public let service: String
    public let account: String

    public static let exaAPIKey = KeychainSecret(service: "tech.nakli.Summon", account: "exa.apiKey")

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// The stored value, or nil when none is stored or Keychain refuses the read.
    public func read() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    /// Stores `value`, replacing any earlier one; an empty value deletes the secret.
    public func save(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try delete() }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw CoreError.store("Keychain save failed (\(added))") }
        } else if status != errSecSuccess {
            throw CoreError.store("Keychain update failed (\(status))")
        }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CoreError.store("Keychain delete failed (\(status))")
        }
    }
}
