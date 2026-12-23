import Foundation
import Security

/// 主应用私有会话。所有操作都限定私有组，避免无组查询命中共享项目。
enum KeychainStore {
    private static let service = "com.example.cherycardemo"

    struct Failure: Error, LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain 错误 \(status)" }
    }

    private static func privateQuery(account: String) throws -> [String: Any] {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let group = Bundle.main.object(forInfoDictionaryKey: "PrivateKeychainAccessGroup") as? String,
              !group.contains("$"), group == bundleID || group.hasSuffix("." + bundleID),
              group != Bundle.main.object(forInfoDictionaryKey: "WidgetKeychainAccessGroup") as? String
        else { throw Failure(status: errSecMissingEntitlement) }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ data: Data, account: String) throws {
        let query = try privateQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert.merge(attributes) { _, new in new }
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func load(account: String) -> Data? {
        guard var query = try? privateQuery(account: account) else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        guard let query = try? privateQuery(account: account) else { return false }
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
