import Foundation

enum SSHAuthType: String, Codable, CaseIterable {
    case password = "password"
    case key = "key"
    
    var displayName: String {
        switch self {
        case .password: return "Пароль"
        case .key: return "SSH-ключ"
        }
    }
}

struct Computer: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var macAddress: String
    var ipAddress: String
    var broadcastAddress: String
    var port: UInt16
    var iconName: String
    var sshEnabled: Bool
    var sshAuthType: SSHAuthType
    var sshUsername: String
    var sshPassword: String
    var sshKeyPath: String
    var httpCommandEnabled: Bool
    var httpShutdownURL: String
    var httpRebootURL: String
    
    init(id: UUID = UUID(), name: String, macAddress: String, ipAddress: String = "", broadcastAddress: String = "255.255.255.255", port: UInt16 = 9, iconName: String = "desktopcomputer", sshEnabled: Bool = false, sshAuthType: SSHAuthType = .password, sshUsername: String = "", sshPassword: String = "", sshKeyPath: String = "", httpCommandEnabled: Bool = false, httpShutdownURL: String = "", httpRebootURL: String = "") {
        self.id = id
        self.name = name
        self.macAddress = macAddress
        self.ipAddress = ipAddress
        self.broadcastAddress = broadcastAddress
        self.port = port
        self.iconName = iconName
        self.sshEnabled = sshEnabled
        self.sshAuthType = sshAuthType
        self.sshUsername = sshUsername
        self.sshPassword = sshPassword
        self.sshKeyPath = sshKeyPath
        self.httpCommandEnabled = httpCommandEnabled
        self.httpShutdownURL = httpShutdownURL
        self.httpRebootURL = httpRebootURL
    }
    
    static let availableIcons = [
        "desktopcomputer",
        "laptopcomputer",
        "server.rack",
        "gamecontroller",
        "tv",
        "display",
        "keyboard",
        "headphones"
    ]
}

enum IPAddressValidator {
    static let ipv4Pattern = "^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$"
    
    static func isValidIPv4(_ ipAddress: String) -> Bool {
        let trimmed = ipAddress.trimmingCharacters(in: .whitespaces)
        guard let regex = try? NSRegularExpression(pattern: ipv4Pattern, options: []) else {
            return false
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return regex.firstMatch(in: trimmed, options: [], range: range) != nil
    }
    
    static func isValidIPAddress(_ ipAddress: String) -> Bool {
        return isValidIPv4(ipAddress)
    }
}

enum CredentialsValidator {
    static func validateSSH(_ computer: Computer) -> (valid: Bool, error: String?) {
        guard computer.sshEnabled else {
            return (true, nil)
        }
        
        guard !computer.ipAddress.isEmpty else {
            return (false, "Для SSH нужен IP-адрес")
        }
        
        guard IPAddressValidator.isValidIPAddress(computer.ipAddress) else {
            return (false, "Неверный формат IP-адреса")
        }
        
        guard !computer.sshUsername.isEmpty else {
            return (false, "Для SSH нужно имя пользователя")
        }
        
        switch computer.sshAuthType {
        case .password:
            if computer.sshPassword.isEmpty {
                return (false, "Для SSH нужен пароль")
            }
        case .key:
            if computer.sshKeyPath.isEmpty {
                return (false, "Нужно указать путь к SSH-ключу")
            }
        }
        
        return (true, nil)
    }
    
    static func validateHTTP(_ computer: Computer) -> (valid: Bool, error: String?) {
        guard computer.httpCommandEnabled else {
            return (true, nil)
        }
        
        if !computer.httpShutdownURL.isEmpty {
            guard URL(string: computer.httpShutdownURL) != nil else {
                return (false, "Неверный URL выключения")
            }
        }
        
        if !computer.httpRebootURL.isEmpty {
            guard URL(string: computer.httpRebootURL) != nil else {
                return (false, "Неверный URL перезагрузки")
            }
        }
        
        return (true, nil)
    }
}

enum MACAddressValidator {
    static let pattern = "^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$|^([0-9A-Fa-f]{12})$"
    
    static func isValid(_ macAddress: String) -> Bool {
        let trimmed = macAddress.trimmingCharacters(in: .whitespaces)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return false
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return regex.firstMatch(in: trimmed, options: [], range: range) != nil
    }
    
    static func format(_ macAddress: String) -> String {
        let cleaned = macAddress
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
            .trimmingCharacters(in: .whitespaces)
        
        guard cleaned.count == 12 else { return macAddress }
        
        var formatted = ""
        for (index, char) in cleaned.enumerated() {
            if index > 0 && index % 2 == 0 {
                formatted += ":"
            }
            formatted += String(char)
        }
        return formatted
    }
}
