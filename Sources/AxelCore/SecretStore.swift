import Foundation
import Security

public protocol SecretStore: Sendable {
    func read(_ key: String) throws -> String?
    func write(_ key: String, _ value: String?) throws
}

public struct SecretStoreError: Error, Equatable {
    public var status: Int32

    public var message: String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}

public struct KeychainStore: SecretStore {
    public let service: String

    public init(service: String = "com.abila.axel") {
        self.service = service
    }

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    public func read(_ key: String) throws -> String? {
        var query = query(key)
        var item: CFTypeRef?

        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        let status = SecItemCopyMatching(query as CFDictionary, &item)

        if status == errSecItemNotFound { return nil }

        guard status == errSecSuccess, let data = item as? Data else {
            throw SecretStoreError(status: status)
        }

        return String(data: data, encoding: .utf8)
    }

    public func write(_ key: String, _ value: String?) throws {
        guard let value else {
            let status = SecItemDelete(query(key) as CFDictionary)

            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw SecretStoreError(status: status)
            }

            return
        }

        let data = Data(value.utf8)
        var status = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)

        if status == errSecItemNotFound {
            var item = query(key)

            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw SecretStoreError(status: status)
        }
    }
}
