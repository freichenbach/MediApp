import Foundation
import Security

/// The few settings that must not sit in `UserDefaults`.
///
/// `UserDefaults` is a plist inside the app container — it travels in backups
/// and is readable by anything that can read the container. A webhook address
/// into somebody's home network is a credential: whoever has it can write into
/// that Home Assistant. So it lives in the keychain, and this is the smallest
/// wrapper that does the job: one account per key, a string in and out.
enum SecretStore {

    private static let service = "es.reichenbach.DosiCrew"

    static func string(for key: String) -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty
        else { return nil }
        return text
    }

    /// Writes, or removes the entry when `value` is nil or empty.
    ///
    /// Delete-then-add rather than `SecItemUpdate`: two calls instead of a
    /// branch, and the result is the same for a single short string.
    static func set(_ value: String?, for key: String) {
        SecItemDelete(baseQuery(for: key) as CFDictionary)

        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }

        var attributes = baseQuery(for: key)
        attributes[kSecValueData as String] = data
        // After the first unlock, not only while unlocked: the app sends in the
        // background when somebody else ticks a dose off, and the phone may well
        // be in a pocket at that moment. `ThisDeviceOnly` keeps it out of
        // backups and off any other device.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}
