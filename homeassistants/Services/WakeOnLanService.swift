import Foundation
import Network
import Combine
import Darwin

enum WakeOnLanError: LocalizedError {
    case invalidMACAddress
    case connectionFailed
    case sendFailed
    case invalidBroadcastAddress
    case noNetworkConnection
    
    var errorDescription: String? {
        switch self {
        case .invalidMACAddress:
            return "Неверный формат MAC-адреса"
        case .connectionFailed:
            return "Не удалось установить сетевое соединение"
        case .sendFailed:
            return "Не удалось отправить пакет пробуждения"
        case .invalidBroadcastAddress:
            return "Неверный broadcast-адрес"
        case .noNetworkConnection:
            return "Нет подключения к Wi-Fi"
        }
    }
}

@MainActor
class WakeOnLanService: ObservableObject {
    @Published var isSending = false
    @Published var lastError: WakeOnLanError?
    @Published var isSuccess = false
    
    private func getLocalIPAndBroadcast() -> (ip: String, broadcast: String)? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return nil
        }
        
        defer { freeifaddrs(ifaddr) }
        
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name.hasPrefix("en") {
                    var ipHostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    var bcHostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &ipHostname,
                        socklen_t(ipHostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    
                    if let bcAddr = interface.ifa_dstaddr {
                        getnameinfo(
                            bcAddr,
                            socklen_t(bcAddr.pointee.sa_len),
                            &bcHostname,
                            socklen_t(bcHostname.count),
                            nil,
                            0,
                            NI_NUMERICHOST
                        )
                    }
                    
                    let ip = String(cString: ipHostname)
                    var broadcast = String(cString: bcHostname)
                    
                    if broadcast.isEmpty || broadcast == "0.0.0.0" {
                        if let lastDot = ip.lastIndex(of: ".") {
                            let subnet = ip[ip.startIndex..<lastDot]
                            broadcast = "\(subnet).255"
                        }
                    }
                    
                    if !ip.isEmpty {
                        return (ip, broadcast)
                    }
                }
            }
        }
        return nil
    }
    
    private func macAddressToData(_ macAddress: String) throws -> Data {
        let cleaned = macAddress
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
        
        guard cleaned.count == 12,
              cleaned.allSatisfy({ $0.isHexDigit }) else {
            throw WakeOnLanError.invalidMACAddress
        }
        
        var data = Data()
        
        for _ in 0..<6 {
            data.append(0xFF)
        }
        
        let macBytes = stride(from: 0, to: 12, by: 2).map { index -> UInt8 in
            let start = cleaned.index(cleaned.startIndex, offsetBy: index)
            let end = cleaned.index(start, offsetBy: 2)
            return UInt8(cleaned[start..<end], radix: 16) ?? 0
        }
        
        for _ in 0..<16 {
            data.append(contentsOf: macBytes)
        }
        
        return data
    }
    
    #if os(macOS)
    private func sendWithPython(packet: Data, to address: String, port: UInt16) async -> Bool {
        let packetHex = packet.map { String(format: "%02x", $0) }.joined()
        
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            
            let script = """
import socket
import struct
import sys

mac = bytes.fromhex('\(packetHex)')
packet = b'\\xff' * 6 + mac * 16

print(f"Sending to \(address):\(port)", file=sys.stderr)

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
try:
    bytes_sent = sock.sendto(packet, ('\(address)', \(port)))
    print(f"Sent {bytes_sent} bytes to \(address):\(port)", file=sys.stderr)
    print('OK')
except Exception as e:
    print(f'Error: {e}', file=sys.stderr)
    print('FAIL')
finally:
    sock.close()
"""
            
            process.arguments = ["-c", script]
            
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe
            
            do {
                try process.run()
                process.waitUntilExit()
                
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
                
                print("Python stdout: \(output)")
                print("Python stderr: \(errorOutput)")
                
                if output.contains("OK") {
                    print("Python WoL sent successfully to \(address):\(port)")
                    continuation.resume(returning: true)
                } else {
                    print("Python WoL failed")
                    continuation.resume(returning: false)
                }
            } catch {
                print("Python WoL exception: \(error)")
                continuation.resume(returning: false)
            }
        }
    }
    
    private func sendWithNmap(packet: Data, to address: String, port: UInt16) async -> Bool {
        let macBytes = packet.suffix(16 * 6).map { String(format: "%02x", $0) }.joined()
        
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/nmap")
            
            process.arguments = [
                "--script", "broadcast-wake-on-lan",
                "-e", "en0",
                "-p", "\(port)",
                "--script-args", "broadcast-wake-on-lan.mac=\(macBytes)",
                "127.0.0.1"
            ]
            
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe
            
            do {
                try process.run()
                process.waitUntilExit()
                
                if process.terminationStatus == 0 {
                    print("Nmap WoL sent successfully")
                    continuation.resume(returning: true)
                } else {
                    print("Nmap WoL failed with status: \(process.terminationStatus)")
                    continuation.resume(returning: false)
                }
            } catch {
                print("Nmap WoL exception: \(error)")
                continuation.resume(returning: false)
            }
        }
    }
    #endif
    
    private func sendBroadcast(packet: Data, to address: String, port: UInt16) -> Bool {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            print("Failed to create socket")
            return false
        }
        
        defer { close(sock) }
        
        var broadcastEnable: Int32 = 1
        let ret = setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcastEnable, socklen_t(MemoryLayout<Int32>.size))
        if ret < 0 {
            print("Failed to enable broadcast: \(String(cString: strerror(errno)))")
            return false
        }
        
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        
        inet_pton(AF_INET, address, &addr.sin_addr)
        
        let sendResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                packet.withUnsafeBytes { dataPtr in
                    sendto(sock, dataPtr.baseAddress, packet.count, 0, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        
        if sendResult < 0 {
            print("Send failed: \(String(cString: strerror(errno)))")
            return false
        }
        
        print("Magic packet sent successfully to \(address):\(port)")
        return true
    }
    
    #if os(macOS)
    private func sendWithNetcat(packet: Data, to address: String, port: UInt16) -> Bool {
        let packetBase64 = packet.base64EncodedString()
        
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        
        let script = """
echo '\(packetBase64)' | base64 -d | /usr/bin/nc -b -u -p 9 \(address) \(port)
"""
        
        process.arguments = ["-c", script]
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        
        do {
            try process.run()
            process.waitUntilExit()
            
            if process.terminationStatus == 0 {
                print("Magic packet sent via netcat to \(address):\(port)")
                return true
            } else {
                print("Netcat failed with status: \(process.terminationStatus)")
                return false
            }
        } catch {
            print("Netcat error: \(error)")
            return false
        }
    }
    #else
    private func sendWithNetcat(packet: Data, to address: String, port: UInt16) -> Bool {
        return false
    }
    #endif
    
    func sendPacket(to computer: Computer) async {
        isSending = true
        lastError = nil
        isSuccess = false
        
        print("=== Wake-on-LAN Debug ===")
        print("MAC: \(computer.macAddress)")
        print("IP: \(computer.ipAddress)")
        print("Broadcast: \(computer.broadcastAddress)")
        print("Port: \(computer.port)")
        
        guard !computer.macAddress.isEmpty else {
            print("MAC address is empty")
            lastError = .invalidMACAddress
            isSending = false
            return
        }
        
        guard MACAddressValidator.isValid(computer.macAddress) else {
            print("Invalid MAC address format: \(computer.macAddress)")
            lastError = .invalidMACAddress
            isSending = false
            return
        }
        
        do {
            let packetData = try macAddressToData(computer.macAddress)
            let port = computer.port
            let portsToTry: [UInt16] = port == 9 ? [9, 7] : [port]
            var addressesToTry: [String] = []
            func appendUnique(_ address: String) {
                let trimmed = address.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return }
                if !addressesToTry.contains(trimmed) {
                    addressesToTry.append(trimmed)
                }
            }

            if !computer.ipAddress.isEmpty {
                appendUnique(computer.ipAddress)
            }

            if !computer.broadcastAddress.isEmpty {
                if IPAddressValidator.isValidIPAddress(computer.broadcastAddress) {
                    appendUnique(computer.broadcastAddress)
                } else {
                    print("Invalid broadcast address: \(computer.broadcastAddress)")
                }
            }

            if let networkInfo = getLocalIPAndBroadcast() {
                if networkInfo.broadcast != "0.0.0.0" {
                    appendUnique(networkInfo.broadcast)
                }
                appendUnique("255.255.255.255")

                if let lastDot = networkInfo.ip.lastIndex(of: ".") {
                    let subnet = networkInfo.ip[networkInfo.ip.startIndex..<lastDot]
                    let subnetBroadcast = "\(subnet).255"
                    appendUnique(subnetBroadcast)
                }
            }
            
            var success = false
            
            #if os(macOS)
            print("Trying Python method...")
            for tryPort in portsToTry {
                for address in addressesToTry {
                    print("Python: Trying \(address):\(tryPort)")
                    success = await sendWithPython(packet: packetData, to: address, port: tryPort)
                    if success { break }
                }
                if success { break }
            }
            #endif
            
            if !success {
                print("Trying socket method...")
                for tryPort in portsToTry {
                    for address in addressesToTry {
                        print("Socket: Trying \(address):\(tryPort)")
                        success = sendBroadcast(packet: packetData, to: address, port: tryPort)
                        if success { break }
                    }
                    if success { break }
                }
            }
            
            #if os(macOS)
            if !success {
                print("Trying netcat fallback...")
                if let networkInfo = getLocalIPAndBroadcast() {
                    success = sendWithNetcat(packet: packetData, to: networkInfo.broadcast, port: port)
                }
                if !success && !computer.ipAddress.isEmpty {
                    success = sendWithNetcat(packet: packetData, to: computer.ipAddress, port: port)
                }
            }
            #endif
            
            if success {
                print("=== WoL SUCCESS ===")
                isSuccess = true
            } else {
                print("=== WoL FAILED ===")
                lastError = .sendFailed
            }
            
        } catch let error as WakeOnLanError {
            print("=== WoL ERROR: \(error) ===")
            lastError = error
        } catch {
            print("=== WoL ERROR: \(error) ===")
            lastError = .invalidMACAddress
        }
        
        isSending = false
    }
    
    func reset() {
        isSuccess = false
        lastError = nil
    }
}
