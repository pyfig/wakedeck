import Foundation
import Security

enum KeychainError: Error {
    case duplicateItem
    case itemNotFound
    case unexpectedStatus(OSStatus)
    case invalidData
}

final class KeychainManager {
    static let shared = KeychainManager()
    
    private init() {}
    
    func save(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        
        if status == errSecDuplicateItem {
            try update(data, service: service, account: account)
        } else if status != errSecSuccess {
            throw KeychainError.unexpectedStatus(status)
        }
    }
    
    func save(_ string: String, service: String, account: String) throws {
        guard let data = string.data(using: .utf8) else {
            throw KeychainError.invalidData
        }
        try save(data, service: service, account: account)
    }
    
    private func update(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
    
    func get(service: String, account: String) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess else {
            if status == errSecItemNotFound {
                throw KeychainError.itemNotFound
            }
            throw KeychainError.unexpectedStatus(status)
        }
        
        guard let data = result as? Data else {
            throw KeychainError.invalidData
        }
        
        return data
    }
    
    func getString(service: String, account: String) throws -> String {
        let data = try get(service: service, account: account)
        guard let string = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return string
    }
    
    func delete(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
    
    func saveSSHKey(privateKey: String, publicKey: String, for computerID: String) throws {
        try save(privateKey, service: "com.homeassistant.ssh.private", account: computerID)
        try save(publicKey, service: "com.homeassistant.ssh.public", account: computerID)
    }
    
    func getSSHPrivateKey(for computerID: String) -> String? {
        try? getString(service: "com.homeassistant.ssh.private", account: computerID)
    }
    
    func getSSHPublicKey(for computerID: String) -> String? {
        try? getString(service: "com.homeassistant.ssh.public", account: computerID)
    }
    
    func deleteSSHKeys(for computerID: String) {
        try? delete(service: "com.homeassistant.ssh.private", account: computerID)
        try? delete(service: "com.homeassistant.ssh.public", account: computerID)
    }
    
    func savePassword(_ password: String, for computerID: String) throws {
        try save(password, service: "com.homeassistant.password", account: computerID)
    }
    
    func getPassword(for computerID: String) -> String? {
        try? getString(service: "com.homeassistant.password", account: computerID)
    }
    
    func deletePassword(for computerID: String) {
        try? delete(service: "com.homeassistant.password", account: computerID)
    }
}
