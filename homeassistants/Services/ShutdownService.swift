import Foundation
import Combine
import SwiftUI

enum OSType: String {
    case macOS = "Darwin"
    case linux = "Linux"
    case windows = "Windows"
}

enum ShutdownError: LocalizedError {
    case noConfig
    case connectionFailed
    case authenticationFailed
    case commandFailed
    case invalidURL
    case httpFailed
    case unsupportedOS
    case permissionDenied
    case timeout
    case noSSHConnection
    
    var errorDescription: String? {
        switch self {
        case .noConfig:
            return "Не настроен метод выключения"
        case .connectionFailed:
            return "Не удалось подключиться к компьютеру. Проверьте IP-адрес и настройки SSH."
        case .authenticationFailed:
            return "Ошибка аутентификации SSH. Проверьте имя пользователя и пароль/ключ."
        case .commandFailed:
            return "Не удалось выполнить команду. Возможно, удаленное выключение не поддерживается или нужны дополнительные права."
        case .invalidURL:
            return "Неверный URL"
        case .httpFailed:
            return "Ошибка HTTP-запроса"
        case .unsupportedOS:
            return "Неподдерживаемая операционная система"
        case .permissionDenied:
            return "Доступ запрещен. У удаленного пользователя могут отсутствовать права sudo или разрешения Универсального доступа macOS."
        case .timeout:
            return "Превышено время ожидания подключения"
        case .noSSHConnection:
            return "Не удалось установить SSH-подключение"
        }
    }
}

@MainActor
class ShutdownService: ObservableObject {
    @Published var isShuttingDown = false
    @Published var lastError: ShutdownError?
    @Published var isSuccess = false
    @Published var lastLog: String = ""
    
    private func log(_ message: String) {
        lastLog = message
        print("[ShutdownService] \(message)")
    }
    
    private func getMacOSShutdownCommand() -> String {
        return "osascript -e 'tell app \"System Events\" to shut down'"
    }
    
    private func getMacOSRebootCommand() -> String {
        return "osascript -e 'tell app \"System Events\" to restart'"
    }
    
    private func getLinuxShutdownCommand() -> String {
        return "shutdown -h now"
    }
    
    private func getLinuxRebootCommand() -> String {
        return "reboot"
    }
    
    private func getWindowsShutdownCommand() -> String {
        return "shutdown /s /t 0 /f"
    }
    
    private func getWindowsRebootCommand() -> String {
        return "shutdown /r /t 0 /f"
    }

    private func getWindowsMessageCommand(message: String) -> String {
        let singleLine = message
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let escaped = singleLine.replacingOccurrences(of: "'", with: "''")
        return "powershell -NoProfile -Command \"msg * /time:60 '\(escaped)'\""
    }
    
    private func sendHTTPRequest(url: String) async -> Bool {
        guard let requestURL = URL(string: url) else { 
            log("Invalid URL: \(url)")
            return false 
        }
        
        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse {
                let success = (200...299).contains(httpResponse.statusCode)
                log("HTTP response: \(httpResponse.statusCode), success: \(success)")
                return success
            }
            return false
        } catch {
            log("HTTP Error: \(error.localizedDescription)")
            return false
        }
    }
    
    private func sendSSHCommandWithPassword(host: String, username: String, password: String, command: String) async -> Bool {
        log("SSH with password to \(username)@\(host)")
        
        do {
            let sshManager = SSHManager()
            _ = try await sshManager.connect(host: host, username: username, password: password)
            _ = try await sshManager.executeCommand(command)
            return true
        } catch {
            log("SSH error: \(error.localizedDescription)")
            return false
        }
    }
    
    private func sendSSHCommandWithKey(host: String, username: String, keyPath: String, command: String) async -> Bool {
        log("SSH with key to \(username)@\(host), key: \(keyPath)")
        
        let expandedPath = (keyPath as NSString).expandingTildeInPath
        
        guard FileManager.default.fileExists(atPath: expandedPath) else {
            log("Key file not found: \(expandedPath)")
            return false
        }
        
        do {
            let sshManager = SSHManager()
            _ = try await sshManager.connect(host: host, username: username, keyPath: expandedPath)
            _ = try await sshManager.executeCommand(command)
            return true
        } catch {
            log("SSH key error: \(error.localizedDescription)")
            return false
        }
    }
    
    private func executeSSHCommandWithOutput(host: String, username: String, password: String?, keyPath: String?, command: String) async -> String {
        do {
            let sshManager = SSHManager()
            if let keyPath = keyPath {
                _ = try await sshManager.connect(host: host, username: username, keyPath: keyPath)
            } else if let password = password {
                _ = try await sshManager.connect(host: host, username: username, password: password)
            }
            let output = try await sshManager.executeCommand(command)
            return output
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }
    
    private func sendSSHCommand(computer: Computer, command: String) async -> Bool {
        let host = computer.ipAddress
        let username = computer.sshUsername
        
        switch computer.sshAuthType {
        case .password:
            return await sendSSHCommandWithPassword(host: host, username: username, password: computer.sshPassword, command: command)
        case .key:
            return await sendSSHCommandWithKey(host: host, username: username, keyPath: computer.sshKeyPath, command: command)
        }
    }
    
    private func detectOS(computer: Computer) async -> OSType {
        log("Detecting OS for \(computer.name)...")
        
        let output = await executeSSHCommandWithOutput(
            host: computer.ipAddress,
            username: computer.sshUsername,
            password: computer.sshAuthType == .password ? computer.sshPassword : nil,
            keyPath: computer.sshAuthType == .key ? computer.sshKeyPath : nil,
            command: "uname -s"
        )
        
        if output.contains("Darwin") {
            log("Detected macOS")
            return .macOS
        } else if output.contains("Linux") {
            log("Detected Linux")
            return .linux
        } else if output.contains("MINGW") || output.contains("CYGWIN") || output.contains("MSYS") {
            log("Detected Windows")
            return .windows
        }
        
        log("Unknown OS, defaulting to Windows")
        return .windows
    }
    
    func shutdown(computer: Computer) async {
        guard computer.sshEnabled || computer.httpCommandEnabled else {
            log("No shutdown method configured")
            lastError = .noConfig
            return
        }
        
        isShuttingDown = true
        lastError = nil
        isSuccess = false
        lastLog = ""
        
        var success = false
        
        if computer.httpCommandEnabled && !computer.httpShutdownURL.isEmpty {
            log("Trying HTTP shutdown...")
            success = await sendHTTPRequest(url: computer.httpShutdownURL)
        } 
        
        if !success && computer.sshEnabled {
            log("Trying SSH shutdown...")
            let os = await detectOS(computer: computer)
            let command: String
            
            switch os {
            case .macOS:
                command = getMacOSShutdownCommand()
            case .linux:
                command = getLinuxShutdownCommand()
            case .windows:
                command = getWindowsShutdownCommand()
            }
            
            log("Executing shutdown command for \(os.rawValue): \(command)")
            success = await sendSSHCommand(computer: computer, command: command)
        }
        
        if success {
            log("Shutdown successful!")
            isSuccess = true
        } else {
            log("Shutdown failed")
            lastError = .commandFailed
        }
        
        isShuttingDown = false
    }
    
    func reboot(computer: Computer) async {
        guard computer.sshEnabled || computer.httpCommandEnabled else {
            log("No reboot method configured")
            lastError = .noConfig
            return
        }
        
        isShuttingDown = true
        lastError = nil
        isSuccess = false
        lastLog = ""
        
        var success = false
        
        if computer.httpCommandEnabled && !computer.httpRebootURL.isEmpty {
            log("Trying HTTP reboot...")
            success = await sendHTTPRequest(url: computer.httpRebootURL)
        } 
        
        if !success && computer.sshEnabled {
            log("Trying SSH reboot...")
            let os = await detectOS(computer: computer)
            let command: String
            
            switch os {
            case .macOS:
                command = getMacOSRebootCommand()
            case .linux:
                command = getLinuxRebootCommand()
            case .windows:
                command = getWindowsRebootCommand()
            }
            
            log("Executing reboot command for \(os.rawValue): \(command)")
            success = await sendSSHCommand(computer: computer, command: command)
        }
        
        if success {
            log("Reboot successful!")
            isSuccess = true
        } else {
            log("Reboot failed")
            lastError = .commandFailed
        }
        
        isShuttingDown = false
    }

    func sendMessage(computer: Computer, message: String) async {
        guard computer.sshEnabled else {
            log("SSH not enabled for message")
            lastError = .noSSHConnection
            return
        }

        isShuttingDown = true
        lastError = nil
        isSuccess = false
        lastLog = ""

        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty else {
            log("Message is empty")
            lastError = .commandFailed
            isShuttingDown = false
            return
        }

        log("Trying SSH message...")
        let os = await detectOS(computer: computer)
        guard os == .windows else {
            log("Message supported only on Windows")
            lastError = .unsupportedOS
            isShuttingDown = false
            return
        }

        let command = getWindowsMessageCommand(message: trimmedMessage)
        log("Executing message command for Windows: \(command)")
        let success = await sendSSHCommand(computer: computer, command: command)

        if success {
            log("Message sent!")
            isSuccess = true
        } else {
            log("Message failed")
            lastError = .commandFailed
        }

        isShuttingDown = false
    }
    
    func executeCustomCommand(computer: Computer, command: String) async -> String {
        guard computer.sshEnabled else {
            log("SSH not enabled for \(computer.name)")
            return "SSH not enabled"
        }
        
        log("Executing custom command on \(computer.name): \(command)")

        let output = await executeSSHCommandWithOutput(
            host: computer.ipAddress,
            username: computer.sshUsername,
            password: computer.sshAuthType == .password ? computer.sshPassword : nil,
            keyPath: computer.sshAuthType == .key ? computer.sshKeyPath : nil,
            command: command
        )
        
        log("Command output: \(output)")
        return output
    }
    
    func shutdownViaHTTP(computer: Computer, url: String) async throws {
        guard let requestURL = URL(string: url) else {
            throw ShutdownError.invalidURL
        }
        
        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        
        let (_, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw ShutdownError.httpFailed
        }
    }
    
    func reset() {
        isSuccess = false
        lastError = nil
        lastLog = ""
    }
}
