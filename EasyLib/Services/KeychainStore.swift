import CryptoKit
import Foundation
import Security

/// Lightweight Keychain wrapper backed by Apple's Security framework (zero third-party dependencies).
/// Uses `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` so secrets stay encrypted on-device,
/// are excluded from iCloud/iTunes backups, and remain available to background tasks after first unlock.
final class KeychainStore {
    static let defaultService = "com.easylib.reader.secrets"
    static let shared = KeychainStore(service: defaultService)

    let service: String

    // Fallback in-memory storage used ONLY if Keychain returns errSecMissingEntitlement (-34018)
    // in unsigned/non-entitled host environments (e.g. headless CI test runners).
    private static let fallbackLock = NSLock()
    private static var fallbackStorage: [String: [String: String]] = [:]

    init(service: String = KeychainStore.defaultService) {
        self.service = service
    }

    /// Creates a deterministic, isolated Keychain service name scoped to a custom directory (for unit tests).
    static func scoped(for directory: URL) -> KeychainStore {
        let digest = SHA256.hash(data: Data(directory.standardizedFileURL.path.utf8))
        let suffix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return KeychainStore(service: "\(defaultService).scoped.\(suffix)")
    }

    @discardableResult
    func set(_ value: String, forAccount account: String) -> Bool {
        let trimmed = value
        guard !trimmed.isEmpty else {
            return delete(account: account)
        }

        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            clearFallback(account: account)
            return true
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                clearFallback(account: account)
                return true
            }
            if addStatus == errSecMissingEntitlement {
                setFallback(trimmed, account: account)
                return true
            }
            return false
        }

        if updateStatus == errSecMissingEntitlement {
            setFallback(trimmed, account: account)
            return true
        }
        return false
    }

    func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return String(data: data, encoding: .utf8)
        }
        if status == errSecMissingEntitlement {
            return getFallback(account: account)
        }
        return nil
    }

    @discardableResult
    func delete(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        clearFallback(account: account)
        return status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement
    }

    /// Removes all items under this Keychain service (useful for test teardown).
    func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
        Self.fallbackLock.lock()
        Self.fallbackStorage.removeValue(forKey: service)
        Self.fallbackLock.unlock()
    }

    private func setFallback(_ value: String, account: String) {
        Self.fallbackLock.lock()
        var bucket = Self.fallbackStorage[service] ?? [:]
        bucket[account] = value
        Self.fallbackStorage[service] = bucket
        Self.fallbackLock.unlock()
    }

    private func getFallback(account: String) -> String? {
        Self.fallbackLock.lock()
        defer { Self.fallbackLock.unlock() }
        return Self.fallbackStorage[service]?[account]
    }

    private func clearFallback(account: String) {
        Self.fallbackLock.lock()
        Self.fallbackStorage[service]?.removeValue(forKey: account)
        Self.fallbackLock.unlock()
    }
}
