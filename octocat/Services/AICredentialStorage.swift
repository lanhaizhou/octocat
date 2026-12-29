import Foundation
#if canImport(Security)
import Security
#endif

protocol AICredentialStorage: Sendable {
    func loadAPIKey() -> String?
    func saveAPIKey(_ apiKey: String) throws
    func deleteAPIKey() throws
}

struct KeychainAICredentialStorage: AICredentialStorage {
    let service: String
    let account: String

    init(
        service: String = "com.lanhaizhou.octocat.ai",
        account: String = "openai.api_key.v1"
    ) {
        self.service = service
        self.account = account
    }

    func loadAPIKey() -> String? {
        #if canImport(Security)
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let raw = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
        #else
        return nil
        #endif
    }

    func saveAPIKey(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteAPIKey()
            return
        }

        #if canImport(Security)
        let data = Data(trimmed.utf8)
        let query = baseQuery()
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw GitHubAuthError.storageFailed(Self.errorMessage(for: updateStatus))
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw GitHubAuthError.storageFailed(Self.errorMessage(for: addStatus))
        }
        #else
        throw GitHubAuthError.storageFailed("当前平台不支持 Keychain 存储")
        #endif
    }

    func deleteAPIKey() throws {
        #if canImport(Security)
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GitHubAuthError.storageFailed(Self.errorMessage(for: status))
        }
        #endif
    }

    #if canImport(Security)
    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func errorMessage(for status: OSStatus) -> String {
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return message
        }
        return "Keychain 错误（\(status)）"
    }
    #endif
}

final class InMemoryAICredentialStorage: AICredentialStorage {
    var storedAPIKey: String?
    var saveError: Error?
    var deleteError: Error?

    init(initialAPIKey: String? = nil) {
        self.storedAPIKey = initialAPIKey
    }

    func loadAPIKey() -> String? {
        let trimmed = storedAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    func saveAPIKey(_ apiKey: String) throws {
        if let saveError { throw saveError }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        storedAPIKey = trimmed.isEmpty ? nil : trimmed
    }

    func deleteAPIKey() throws {
        if let deleteError { throw deleteError }
        storedAPIKey = nil
    }
}
