import Foundation
#if canImport(Security)
import Security
#endif

protocol AuthCredentialStorage: Sendable {
    func loadSession() -> GitHubAuthSession?
    func saveSession(_ session: GitHubAuthSession) throws
    func deleteSession() throws
}

struct KeychainCredentialStorage: AuthCredentialStorage {
    let service: String
    let account: String

    init(
        service: String = "com.lanhaizhou.octocat.auth",
        account: String = "github.session.v1"
    ) {
        self.service = service
        self.account = account
    }

    func loadSession() -> GitHubAuthSession? {
        #if canImport(Security)
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let session = try? JSONDecoder().decode(GitHubAuthSession.self, from: data)
        else {
            return nil
        }
        return session
        #else
        return nil
        #endif
    }

    func saveSession(_ session: GitHubAuthSession) throws {
        #if canImport(Security)
        let data: Data
        do {
            data = try JSONEncoder().encode(session)
        } catch {
            throw GitHubAuthError.storageFailed("凭据编码失败")
        }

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

    func deleteSession() throws {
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

final class InMemoryCredentialStorage: AuthCredentialStorage {
    var storedSession: GitHubAuthSession?
    var saveError: Error?
    var deleteError: Error?

    init(initialSession: GitHubAuthSession? = nil) {
        self.storedSession = initialSession
    }

    func loadSession() -> GitHubAuthSession? {
        storedSession
    }

    func saveSession(_ session: GitHubAuthSession) throws {
        if let saveError { throw saveError }
        storedSession = session
    }

    func deleteSession() throws {
        if let deleteError { throw deleteError }
        storedSession = nil
    }
}
