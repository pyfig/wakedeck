import XCTest
@testable import homeassistants

final class SSHManagerTests: XCTestCase {
    var mockSSHManager: MockSSHManager!
    
    override func setUp() {
        super.setUp()
        mockSSHManager = MockSSHManager()
        mockSSHManager.scenario = .success
        mockSSHManager.delay = 100_000_000
    }
    
    override func tearDown() {
        mockSSHManager.reset()
        mockSSHManager = nil
        super.tearDown()
    }
    
    func testConnectionSuccess() async {
        mockSSHManager.scenario = .success
        
        do {
            let result = try await mockSSHManager.connect(
                host: "192.168.1.100",
                username: "user",
                password: "password"
            )
            XCTAssertTrue(result, "Connection should succeed")
            XCTAssertEqual(mockSSHManager.lastConnectedHost, "192.168.1.100")
            XCTAssertEqual(mockSSHManager.lastConnectedUsername, "user")
            XCTAssertEqual(mockSSHManager.connectionAttempts, 1)
        } catch {
            XCTFail("Connection should not throw: \(error)")
        }
    }
    
    func testConnectionFailure() async {
        mockSSHManager.scenario = .connectionFailed
        
        do {
            _ = try await mockSSHManager.connect(
                host: "192.168.1.100",
                username: "user",
                password: "password"
            )
            XCTFail("Connection should throw error")
        } catch let error as SSHError {
            if case .connectionFailed = error {
                XCTAssertTrue(true)
            } else {
                XCTFail("Wrong error type")
            }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
    
    func testAuthenticationFailure() async {
        mockSSHManager.scenario = .authenticationFailed
        
        do {
            _ = try await mockSSHManager.connect(
                host: "192.168.1.100",
                username: "user",
                password: "wrongpassword"
            )
            XCTFail("Should throw authentication error")
        } catch let error as SSHError {
            XCTAssertEqual(error, .authenticationFailed)
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
    
    func testConnectionTimeout() async {
        mockSSHManager.scenario = .timeout
        
        do {
            _ = try await mockSSHManager.connect(
                host: "192.168.1.100",
                username: "user",
                password: "password"
            )
            XCTFail("Should throw timeout error")
        } catch let error as SSHError {
            XCTAssertEqual(error, .timeout)
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
    
    func testCommandExecution() async {
        mockSSHManager.scenario = .success
        
        do {
            let result = try await mockSSHManager.executeCommand("ls -la")
            XCTAssertEqual(result, "Command executed successfully")
            XCTAssertEqual(mockSSHManager.lastExecutedCommand, "ls -la")
            XCTAssertEqual(mockSSHManager.commandExecutions, 1)
        } catch {
            XCTFail("Command execution should not throw: \(error)")
        }
    }
    
    func testCommandExecutionFailure() async {
        mockSSHManager.scenario = .commandFailed
        
        do {
            _ = try await mockSSHManager.executeCommand("invalid-command")
            XCTFail("Should throw command failed error")
        } catch let error as SSHError {
            if case .commandExecutionFailed = error {
                XCTAssertTrue(true)
            } else {
                XCTFail("Wrong error type")
            }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
    
    func testMultipleConnections() async {
        mockSSHManager.scenario = .success
        
        do {
            _ = try await mockSSHManager.connect(host: "192.168.1.1", username: "user1", password: "pass1")
            _ = try await mockSSHManager.connect(host: "192.168.1.2", username: "user2", password: "pass2")
            _ = try await mockSSHManager.connect(host: "192.168.1.3", username: "user3", password: "pass3")
            
            XCTAssertEqual(mockSSHManager.connectionAttempts, 3)
        } catch {
            XCTFail("Connections should not throw: \(error)")
        }
    }
}

final class MACAddressValidationTests: XCTestCase {
    func testValidMACAddressWithColons() {
        XCTAssertTrue(MACAddressValidator.isValid("AA:BB:CC:DD:EE:FF"))
        XCTAssertTrue(MACAddressValidator.isValid("aa:bb:cc:dd:ee:ff"))
        XCTAssertTrue(MACAddressValidator.isValid("00:11:22:33:44:55"))
    }
    
    func testValidMACAddressWithDashes() {
        XCTAssertTrue(MACAddressValidator.isValid("AA-BB-CC-DD-EE-FF"))
        XCTAssertTrue(MACAddressValidator.isValid("aa-bb-cc-dd-ee-ff"))
    }
    
    func testValidMACAddressWithoutSeparator() {
        XCTAssertTrue(MACAddressValidator.isValid("AABBCCDDEEFF"))
        XCTAssertTrue(MACAddressValidator.isValid("aabbccddeeff"))
        XCTAssertTrue(MACAddressValidator.isValid("001122334455"))
    }
    
    func testInvalidMACAddressTooShort() {
        XCTAssertFalse(MACAddressValidator.isValid("AA:BB:CC:DD:EE"))
        XCTAssertFalse(MACAddressValidator.isValid("AABBCCDDEE"))
    }
    
    func testInvalidMACAddressTooLong() {
        XCTAssertFalse(MACAddressValidator.isValid("AA:BB:CC:DD:EE:FF:00"))
        XCTAssertFalse(MACAddressValidator.isValid("AABBCCDDEEFF00"))
    }
    
    func testInvalidMACAddressWithInvalidChars() {
        XCTAssertFalse(MACAddressValidator.isValid("AA:BB:CC:DD:EE:GG"))
        XCTAssertFalse(MACAddressValidator.isValid("AA:BB:CC:DD:EE:ZZ"))
    }
    
    func testMACAddressFormatting() {
        XCTAssertEqual(MACAddressValidator.format("aabbccddeeff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(MACAddressValidator.format("aa-bb-cc-dd-ee-ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(MACAddressValidator.format("aa:bb:cc:dd:ee:ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(MACAddressValidator.format("AABBCCDDEEFF"), "AA:BB:CC:DD:EE:FF")
    }
    
    func testMACAddressFormattingPreservesInvalid() {
        XCTAssertEqual(MACAddressValidator.format("invalid"), "invalid")
        XCTAssertEqual(MACAddressValidator.format("AA:BB"), "AA:BB")
    }
    
    func testMACAddressWithWhitespace() {
        XCTAssertTrue(MACAddressValidator.isValid("  AA:BB:CC:DD:EE:FF  "))
        XCTAssertEqual(MACAddressValidator.format("  aabbccddeeff  "), "AA:BB:CC:DD:EE:FF")
    }
}

final class IPAddressValidationTests: XCTestCase {
    func testValidIPv4Addresses() {
        XCTAssertTrue(isValidIPv4("192.168.1.1"))
        XCTAssertTrue(isValidIPv4("10.0.0.1"))
        XCTAssertTrue(isValidIPv4("255.255.255.255"))
        XCTAssertTrue(isValidIPv4("0.0.0.0"))
    }
    
    func testInvalidIPv4Addresses() {
        XCTAssertFalse(isValidIPv4("256.1.1.1"))
        XCTAssertFalse(isValidIPv4("192.168.1"))
        XCTAssertFalse(isValidIPv4("192.168.1.1.1"))
        XCTAssertFalse(isValidIPv4("192.168.1.a"))
        XCTAssertFalse(isValidIPv4(""))
        XCTAssertFalse(isValidIPv4("abc.def.ghi.jkl"))
    }
    
    private func isValidIPv4(_ address: String) -> Bool {
        let parts = address.split(separator: ".")
        guard parts.count == 4 else { return false }
        
        for part in parts {
            guard let num = Int(part), num >= 0, num <= 255 else {
                return false
            }
        }
        return true
    }
    
    func testValidBroadcastAddresses() {
        XCTAssertTrue(isValidBroadcastAddress("255.255.255.255"))
        XCTAssertTrue(isValidBroadcastAddress("192.168.1.255"))
        XCTAssertTrue(isValidBroadcastAddress("10.255.255.255"))
    }
    
    private func isValidBroadcastAddress(_ address: String) -> Bool {
        return isValidIPv4(address)
    }
}

final class ComputerModelTests: XCTestCase {
    func testComputerInitialization() {
        let computer = Computer(
            name: "Test Mac",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            broadcastAddress: "192.168.1.255",
            port: 9,
            iconName: "desktopcomputer",
            sshEnabled: true,
            sshAuthType: .password,
            sshUsername: "user",
            sshPassword: "pass",
            sshKeyPath: ""
        )
        
        XCTAssertEqual(computer.name, "Test Mac")
        XCTAssertEqual(computer.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(computer.ipAddress, "192.168.1.100")
        XCTAssertEqual(computer.broadcastAddress, "192.168.1.255")
        XCTAssertEqual(computer.port, 9)
        XCTAssertTrue(computer.sshEnabled)
    }
    
    func testComputerDefaultValues() {
        let computer = Computer(name: "Test", macAddress: "AA:BB:CC:DD:EE:FF")
        
        XCTAssertEqual(computer.ipAddress, "")
        XCTAssertEqual(computer.broadcastAddress, "255.255.255.255")
        XCTAssertEqual(computer.port, 9)
        XCTAssertEqual(computer.iconName, "desktopcomputer")
        XCTAssertFalse(computer.sshEnabled)
    }
    
    func testComputerEquality() {
        let id = UUID()
        let computer1 = Computer(id: id, name: "Test", macAddress: "AA:BB:CC:DD:EE:FF")
        let computer2 = Computer(id: id, name: "Test", macAddress: "AA:BB:CC:DD:EE:FF")
        
        XCTAssertEqual(computer1, computer2)
    }
    
    func testComputerCodable() throws {
        let computer = Computer(
            name: "Test",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100"
        )
        
        let encoder = JSONEncoder()
        let data = try encoder.encode(computer)
        
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(Computer.self, from: data)
        
        XCTAssertEqual(computer, decoded)
    }
}
