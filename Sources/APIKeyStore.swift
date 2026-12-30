import Foundation
import Security

/// The splash server's API key. Stored in the Keychain, not in
/// `~/.splashmenubar.json`: that file is hand-editable and the
/// diagnostics bundle carries it, and a key in either would leak into
/// a bug report. The app's own server takes the key as the
/// `SPLASH_API_KEY` environment variable — not the `--api-key` flag,
/// where `ps` would show it.
enum APIKeyStore {
    /// Test override, the config-file override's pattern: nil = the
    /// Keychain (production); when set, `load` returns it (even
    /// `.some(nil)` = no key) and `save` writes only it, so a test run
    /// never touches the real Keychain.
    static var override: String??

    /// The Keychain item's service and account.
    static let service = "com.danastott.splashmenubar"
    static let account = "splash-api-key"

    /// The stored key, trimmed; nil when none is stored (or the Keychain
    /// can't be read).
    static func load() -> String? {
        if let mode = APIKeyStore.override { return mode }
        var query = itemQuery()
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { return nil }
        return key
    }

    /// Stores `key`, or deletes the stored key when nil or blank.
    /// `false` when the Keychain refused the write.
    @discardableResult
    static func save(_ key: String?) -> Bool {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.flatMap { $0.isEmpty ? nil : $0 }
        if APIKeyStore.override != nil {
            APIKeyStore.override = .some(value)
            return true
        }
        guard let trimmed, !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8) else {
            // Clearing: the delete's own status decides — an absent item
            // is already the wanted state.
            let status = SecItemDelete(itemQuery() as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        // Update in place: deleting first would lose the stored key on
        // a failed add, and the failure alert promises the old key
        // stands until a successful save.
        var status = SecItemUpdate(itemQuery() as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = itemQuery()
            add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    private static func itemQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}