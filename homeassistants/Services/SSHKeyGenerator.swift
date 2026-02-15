import Foundation

enum SSHKeyError: Error {
    case generationFailed
    case keyNotFound
    case exportFailed
}

final class SSHKeyGenerator {
    static let shared = SSHKeyGenerator()
    
    private init() {}
    
    #if os(macOS)
    func generateKeyPair() async throws -> (privateKey: String, publicKey: String) {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
                
                let tempDir = FileManager.default.temporaryDirectory
                let privateKeyPath = tempDir.appendingPathComponent("homeassistant_key").path
                
                try? FileManager.default.removeItem(atPath: privateKeyPath)
                
                process.arguments = [
                    "-t", "ed25519",
                    "-f", privateKeyPath,
                    "-N", "",
                    "-C", "homeassistant-generated"
                ]
                
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = errorPipe
                
                do {
                    try process.run()
                    process.waitUntilExit()
                    
                    let privateKeyPath = tempDir.appendingPathComponent("homeassistant_key").path
                    let publicKeyPath = tempDir.appendingPathComponent("homeassistant_key.pub").path
                    
                    let privateKey = try String(contentsOfFile: privateKeyPath, encoding: .utf8)
                    let publicKey = try String(contentsOfFile: publicKeyPath, encoding: .utf8)
                    
                    try? FileManager.default.removeItem(atPath: privateKeyPath)
                    try? FileManager.default.removeItem(atPath: publicKeyPath)
                    
                    continuation.resume(returning: (privateKey, publicKey))
                } catch {
                    continuation.resume(throwing: SSHKeyError.generationFailed)
                }
            }
        }
    }
    #else
    func generateKeyPair() async throws -> (privateKey: String, publicKey: String) {
        throw SSHKeyError.generationFailed
    }
    #endif
}
