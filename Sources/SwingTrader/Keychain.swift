import Foundation
import Security

/// Stores Kite secrets (API secret, daily access token) in the macOS Keychain.
enum Keychain {
    static let service = "local.swingtrader.kite"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func set(_ data: Data?, for account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard let data else { return }
        var q = query(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func string(_ account: String) -> String? { get(account).flatMap { String(data: $0, encoding: .utf8) } }
    static func setString(_ value: String?, for account: String) { set(value.map { Data($0.utf8) }, for: account) }
}
