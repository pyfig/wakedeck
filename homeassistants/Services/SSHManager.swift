import Foundation
#if canImport(Citadel)
import Citadel
import NIO
#endif

enum SSHError: Error, Equatable {
    case authenticationFailed
    case connectionFailed
    case timeout
    case commandExecutionFailed
    case invalidConfiguration
    case keyNotFound
    case notAvailable
    
    var errorDescription: String? {
        switch self {
        case .authenticationFailed:
            return "Ошибка аутентификации. Проверьте имя пользователя и пароль."
        case .connectionFailed:
            return "Не удалось подключиться к удаленному хосту."
        case .timeout:
            return "Превышено время ожидания подключения."
        case .commandExecutionFailed:
            return "Не удалось выполнить команду на удаленном хосте."
        case .invalidConfiguration:
            return "Неверная конфигурация SSH."
        case .keyNotFound:
            return "SSH-ключ не найден."
        case .notAvailable:
            return "SSH недоступен на iOS."
        }
    }
}

#if os(macOS) || os(iOS)
class SSHManager {
    private enum AuthMethod {
        case password(String)
        case key(String)
    }

    private var currentHost: String?
    private var currentUsername: String?
    private var currentAuthMethod: AuthMethod?
    private var isConnected: Bool = false
    private let connectionTimeout: TimeInterval = 30
#if canImport(Citadel)
    private var citadelClient: SSHClient?
#endif

#if canImport(Citadel)
    private func connectWithCitadel(host: String, username: String, authMethod: AuthMethod) async throws -> Bool {
        switch authMethod {
        case .password(let password):
            var settings = SSHClientSettings(
                host: host,
                port: 22,
                authenticationMethod: { .passwordBased(username: username, password: password) },
                hostKeyValidator: .acceptAnything()
            )
            settings.connectTimeout = .seconds(Int64(connectionTimeout))
            settings.algorithms = .all

            let client = try await SSHClient.connect(to: settings)
            let output = try await executeWithCitadel("echo connected", client: client)

            guard output.lowercased().contains("connected") else {
                try? await client.close()
                throw SSHError.connectionFailed
            }

            citadelClient = client
            return true
        case .key:
            throw SSHError.keyNotFound
        }
    }

    private func executeWithCitadel(_ command: String, client: SSHClient? = nil) async throws -> String {
        let activeClient: SSHClient

        if let client {
            activeClient = client
        } else if let citadelClient {
            activeClient = citadelClient
        } else {
            throw SSHError.invalidConfiguration
        }

        var response = try await activeClient.executeCommand(command)
        return response.readString(length: response.readableBytes) ?? ""
    }

    private func classifyCitadelError(_ error: Error) -> SSHError {
        let description = String(describing: error).lowercased()

        if error is AuthenticationFailed ||
            description.contains("unauthorized") ||
            description.contains("auth") ||
            description.contains("password") {
            return .authenticationFailed
        }

        if description.contains("timed out") ||
            description.contains("timeout") ||
            description.contains("refused") ||
            description.contains("no route") {
            return .timeout
        }

        return .connectionFailed
    }
#endif

    #if os(macOS)
    private func baseArguments() -> [String] {
        [
            "-o", "ConnectTimeout=30",
            "-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null",
            "-o", "ServerAliveInterval=10",
            "-o", "ServerAliveCountMax=3",
            "-T"
        ]
    }

    private func classifySSHError(_ stderr: String) -> SSHError {
        let lowercasedError = stderr.lowercased()

        if lowercasedError.contains("permission denied") ||
            lowercasedError.contains("authentication failed") ||
            lowercasedError.contains("too many authentication failures") {
            return .authenticationFailed
        }

        if lowercasedError.contains("connection timed out") ||
            lowercasedError.contains("operation timed out") ||
            lowercasedError.contains("connection refused") ||
            lowercasedError.contains("no route to host") {
            return .timeout
        }

        return .connectionFailed
    }

    private func execute(
        host: String,
        username: String,
        authMethod: AuthMethod,
        remoteCommand: String
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        var sshArguments = baseArguments()

        switch authMethod {
        case .password(let password):
            sshArguments += [
                "-o", "PreferredAuthentications=password,keyboard-interactive",
                "-o", "PasswordAuthentication=yes",
                "-o", "KbdInteractiveAuthentication=yes",
                "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1"
            ]

            sshArguments += ["\(username)@\(host)", remoteCommand]

            let expectPath = "/usr/bin/expect"
            guard FileManager.default.fileExists(atPath: expectPath) else {
                throw SSHError.connectionFailed
            }

            process.executableURL = URL(fileURLWithPath: expectPath)

            let timeoutSeconds = String(Int(connectionTimeout))
            let script = "set timeout \(timeoutSeconds); spawn {*}$argv; expect { -re \"(?i)are you sure you want to continue connecting\" { send \"yes\\r\"; exp_continue } -re \"(?i)(password|passcode).*(:|>)\" { send -- \"$env(SSH_PASSWORD)\\r\"; exp_continue } eof { catch wait result; set status [lindex $result 3]; exit $status } timeout { catch {close}; exit 124 } }"
            process.arguments = ["-c", script, "--", "/usr/bin/ssh"] + sshArguments

            var environment = ProcessInfo.processInfo.environment
            environment["SSH_PASSWORD"] = password
            process.environment = environment
        case .key(let keyPath):
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.standardInput = FileHandle.nullDevice
            sshArguments += ["-i", keyPath, "\(username)@\(host)", remoteCommand]
            process.arguments = sshArguments
        }

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        try process.run()

        let timeoutTask = Task {
            try await Task.sleep(nanoseconds: UInt64(connectionTimeout * 1_000_000_000))
            if process.isRunning {
                process.terminate()
            }
        }

        process.waitUntilExit()
        timeoutTask.cancel()

        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()

        let stdout = String(data: outputData, encoding: .utf8) ?? ""
        let stderr = String(data: errorData, encoding: .utf8) ?? ""

        return (process.terminationStatus, stdout, stderr)
    }
    #endif

    private func establishConnection(host: String, username: String, authMethod: AuthMethod) async throws -> Bool {
        print("🔗 SSH: Connecting to \(username)@\(host)")

        currentHost = host
        currentUsername = username
        currentAuthMethod = authMethod

        do {
#if canImport(Citadel)
            do {
                if try await connectWithCitadel(host: host, username: username, authMethod: authMethod) {
                    isConnected = true
                    print("✅ SSH: Connected successfully (Citadel)")
                    return true
                }
            } catch {
                let mappedError = classifyCitadelError(error)
                print("⚠️ SSH: Citadel failed - \(error)")

                if case .password = authMethod {
                    throw mappedError
                }

                print("⚠️ SSH: Fallback to system ssh")
            }
#endif

            #if os(macOS)
            let result = try execute(
                host: host,
                username: username,
                authMethod: authMethod,
                remoteCommand: "echo connected"
            )

            if result.status == 0 && result.stdout.lowercased().contains("connected") {
                isConnected = true
                print("✅ SSH: Connected successfully")
                return true
            }

            let errorText = (result.stderr + "\n" + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
            print("❌ SSH: Connection failed - \(errorText)")
            throw classifySSHError(errorText)
            #else
            throw SSHError.connectionFailed
            #endif
        } catch let error as SSHError {
            throw error
        } catch {
            print("❌ SSH: Connection failed - \(error)")
            throw SSHError.connectionFailed
        }
    }
    
    func connect(host: String, username: String, password: String?) async throws -> Bool {
        guard let password, !password.isEmpty else {
            throw SSHError.invalidConfiguration
        }

        return try await establishConnection(host: host, username: username, authMethod: .password(password))
    }
    
    func connect(host: String, username: String, keyPath: String) async throws -> Bool {
        let expandedPath = (keyPath as NSString).expandingTildeInPath
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: expandedPath) {
            print("❌ SSH: Connection failed - Key not found")
            throw SSHError.keyNotFound
        }

        return try await establishConnection(host: host, username: username, authMethod: .key(expandedPath))
    }
    
    func executeCommand(_ command: String) async throws -> String {
        guard isConnected,
              let host = currentHost,
              let username = currentUsername,
              let authMethod = currentAuthMethod else {
            print("❌ SSH: Not connected")
            throw SSHError.invalidConfiguration
        }

        print("🔧 SSH: Executing command: \(command)")

        do {
#if canImport(Citadel)
            if citadelClient != nil {
                let output = try await executeWithCitadel(command)
                print("✅ SSH: Command executed successfully (Citadel)")
                return output
            }
#endif

            #if os(macOS)
            let result = try execute(
                host: host,
                username: username,
                authMethod: authMethod,
                remoteCommand: command
            )

            if result.status == 0 {
                print("✅ SSH: Command executed successfully")
                return result.stdout
            } else {
                let errorText = (result.stderr + "\n" + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
                print("❌ SSH: Command execution failed - \(errorText)")
                throw SSHError.commandExecutionFailed
            }
            #else
            throw SSHError.commandExecutionFailed
            #endif
        } catch let error as SSHError {
            throw error
        } catch {
            print("❌ SSH: Command execution failed - \(error)")
            throw SSHError.commandExecutionFailed
        }
    }
    
    func disconnect() {
        if let host = currentHost, let username = currentUsername {
            print("🔌 SSH: Disconnecting from \(username)@\(host)")
        }
        currentHost = nil
        currentUsername = nil
        currentAuthMethod = nil
        isConnected = false
#if canImport(Citadel)
        if let client = citadelClient {
            Task {
                try? await client.close()
            }
        }
        citadelClient = nil
#endif
    }
}
#else
class SSHManager {
    private var currentHost: String?
    private var currentUsername: String?
    
    func connect(host: String, username: String, password: String?) async throws -> Bool {
        print("🔗 SSH: Connecting to \(username)@\(host)")
        throw SSHError.notAvailable
    }
    
    func connect(host: String, username: String, keyPath: String) async throws -> Bool {
        print("🔗 SSH: Connecting to \(username)@\(host) with key")
        throw SSHError.notAvailable
    }
    
    func executeCommand(_ command: String) async throws -> String {
        print("🔧 SSH: Executing command: \(command)")
        throw SSHError.notAvailable
    }
    
    func disconnect() {
        print("🔌 SSH: Disconnecting")
        currentHost = nil
        currentUsername = nil
    }
}
#endif
