import Foundation
#if canImport(Security)
import Security
#endif

public enum KeychainError: Error, Sendable, Equatable {
    case unhandled(OSStatus)
    case decodingFailed
    case unsupportedPlatform
}

/// Minimal wrapper over Keychain Services for storing per-provider API keys.
///
/// Items are scoped to the running application via `kSecAttrService` and
/// are restricted to `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` so that
/// secrets do not sync to iCloud and are unavailable while the device is
/// locked.
public struct Keychain: Sendable {
    public let service: String

    public init(service: String) {
        self.service = service
    }

    public func set(_ key: APIKey, account: String) throws {
        #if canImport(Security)
        guard let data = key.raw.data(using: .utf8) else {
            throw KeychainError.decodingFailed
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var insert = baseQuery
            insert.merge(attributes) { _, new in new }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandled(addStatus)
            }
        default:
            throw KeychainError.unhandled(updateStatus)
        }
        #else
        throw KeychainError.unsupportedPlatform
        #endif
    }

    public func get(account: String) throws -> APIKey? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
                throw KeychainError.decodingFailed
            }
            return APIKey(string)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unhandled(status)
        }
        #else
        throw KeychainError.unsupportedPlatform
        #endif
    }

    public func delete(account: String) throws {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandled(status)
        }
        #else
        throw KeychainError.unsupportedPlatform
        #endif
    }
}
