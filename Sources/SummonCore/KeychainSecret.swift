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

    /// The stored value, or nil when none is stored. Any other Keychain answer (locked, access
    /// denied, unreadable data) throws, so a caller never mistakes a failed read for "no key".
    public func read() throws -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CoreError.store("Keychain read failed (\(status))") }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw CoreError.store("Keychain item \(account) is not readable text")
        }
        return value.isEmpty ? nil : value
    }

    /// Whether the secret is stored, without reading its value and without any Keychain prompt
    /// (it runs while the user types); a lookup that would need a prompt throws instead.
    public func exists() throws -> Bool {
        var lookup = query
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        lookup[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        let status = SecItemCopyMatching(lookup as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw CoreError.store("Keychain lookup failed (\(status))") }
        return true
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
