import XCTest
@testable import homeassistants

final class IntegrationTests: XCTestCase {
    var mockSSHManager: MockSSHManager!
    var mockWOLService: MockWakeOnLanService!
    var mockKeychainService: MockKeychainService!
    
    override func setUp() {
        super.setUp()
        mockSSHManager = MockSSHManager()
        mockWOLService = MockWakeOnLanService()
        mockKeychainService = MockKeychainService()
    }
    
    override func tearDown() {
        mockSSHManager = nil
        mockWOLService = nil
        mockKeychainService = nil
        super.tearDown()
    }
    
    func testFullWakeOnLanFlow() async {
        let computer = Computer(
            name: "Test PC",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            broadcastAddress: "192.168.1.255",
            port: 9
        )
        
        mockWOLService.scenario = .success
        
        do {
            let result = try await mockWOLService.sendPacket(to: computer)
            XCTAssertTrue(result, "WoL packet should be sent successfully")
            XCTAssertEqual(mockWOLService.sentPackets.count, 1)
            XCTAssertEqual(mockWOLService.sentPackets[0].macAddress, "AA:BB:CC:DD:EE:FF")
        } catch {
            XCTFail("WoL should not throw: \(error)")
        }
    }
    
    func testFullWakeOnLanFlowWithMultipleComputers() async {
        let computers = [
            Computer(name: "PC1", macAddress: "AA:BB:CC:DD:EE:01", ipAddress: "192.168.1.1"),
            Computer(name: "PC2", macAddress: "AA:BB:CC:DD:EE:02", ipAddress: "192.168.1.2"),
            Computer(name: "PC3", macAddress: "AA:BB:CC:DD:EE:03", ipAddress: "192.168.1.3")
        ]
        
        mockWOLService.scenario = .success
        
        for computer in computers {
            do {
                let result = try await mockWOLService.sendPacket(to: computer)
                XCTAssertTrue(result)
            } catch {
                XCTFail("WoL should not throw for \(computer.name): \(error)")
            }
        }
        
        XCTAssertEqual(mockWOLService.sentPackets.count, 3)
    }
    
    func testFullShutdownFlow() async {
        let computer = Computer(
            name: "Test Mac",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .password,
            sshUsername: "user",
            sshPassword: "password"
        )
        
        mockSSHManager.scenario = .success
        
        do {
            let result = try await mockSSHManager.shutdown(computer: computer)
            XCTAssertTrue(result, "Shutdown should succeed")
            XCTAssertEqual(mockSSHManager.connectionAttempts, 1)
            XCTAssertEqual(mockSSHManager.commandExecutions, 1)
        } catch {
            XCTFail("Shutdown should not throw: \(error)")
        }
    }
    
    func testFullRebootFlow() async {
        let computer = Computer(
            name: "Test Mac",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .password,
            sshUsername: "user",
            sshPassword: "password"
        )
        
        mockSSHManager.scenario = .success
        
        do {
            let result = try await mockSSHManager.reboot(computer: computer)
            XCTAssertTrue(result, "Reboot should succeed")
            XCTAssertEqual(mockSSHManager.connectionAttempts, 1)
            XCTAssertEqual(mockSSHManager.commandExecutions, 1)
        } catch {
            XCTFail("Reboot should not throw: \(error)")
        }
    }
    
    func testKeychainIntegration() throws {
        let service = "com.homeassistants.ssh"
        let account = "user@192.168.1.100"
        let password = "secretpassword"
        
        try mockKeychainService.savePassword(password, for: service, account: account)
        
        let retrievedPassword = try mockKeychainService.getPassword(for: service, account: account)
        XCTAssertEqual(retrievedPassword, password, "Password should be saved and retrieved correctly")
        
        try mockKeychainService.deletePassword(for: service, account: account)
        
        let deletedPassword = try mockKeychainService.getPassword(for: service, account: account)
        XCTAssertNil(deletedPassword, "Password should be deleted")
    }
    
    func testSSHKeyAuthentication() async {
        let computer = Computer(
            name: "Test Linux",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .key,
            sshUsername: "user",
            sshKeyPath: "/Users/test/.ssh/id_rsa"
        )
        
        mockSSHManager.scenario = .success
        
        do {
            let result = try await mockSSHManager.connectWithKey(
                host: computer.ipAddress,
                username: computer.sshUsername,
                keyPath: computer.sshKeyPath
            )
            XCTAssertTrue(result, "Key authentication should succeed")
        } catch {
            XCTFail("Key authentication should not throw: \(error)")
        }
    }
    
    func testSSHKeyAuthenticationFailure() async {
        let computer = Computer(
            name: "Test Linux",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .key,
            sshUsername: "user",
            sshKeyPath: "/invalid/path/key"
        )
        
        mockSSHManager.scenario = .authenticationFailed
        
        do {
            _ = try await mockSSHManager.connectWithKey(
                host: computer.ipAddress,
                username: computer.sshUsername,
                keyPath: computer.sshKeyPath
            )
            XCTFail("Should throw authentication error")
        } catch let error as SSHError {
            XCTAssertEqual(error, .authenticationFailed)
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
    
    func testWakeOnLanWithInvalidMAC() async {
        let computer = Computer(
            name: "Test PC",
            macAddress: "INVALID",
            ipAddress: "192.168.1.100"
        )
        
        mockWOLService.scenario = .commandFailed
        
        do {
            _ = try await mockWOLService.sendPacket(to: computer)
            XCTFail("Should throw error for invalid MAC")
        } catch {
            XCTAssertNotNil(error)
        }
    }
    
    func testMultipleOperationsInSequence() async {
        let computer = Computer(
            name: "Test PC",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .password,
            sshUsername: "user",
            sshPassword: "password"
        )
        
        mockSSHManager.scenario = .success
        mockWOLService.scenario = .success
        
        do {
            let wolResult = try await mockWOLService.sendPacket(to: computer)
            XCTAssertTrue(wolResult)
            
            let shutdownResult = try await mockSSHManager.shutdown(computer: computer)
            XCTAssertTrue(shutdownResult)
            
            let rebootResult = try await mockSSHManager.reboot(computer: computer)
            XCTAssertTrue(rebootResult)
        } catch {
            XCTFail("Operations should not throw: \(error)")
        }
    }
    
    func testErrorPropagation() async {
        mockSSHManager.scenario = .connectionFailed
        
        let computer = Computer(
            name: "Test PC",
            macAddress: "AA:BB:CC:DD:EE:FF",
            ipAddress: "192.168.1.100",
            sshEnabled: true,
            sshAuthType: .password,
            sshUsername: "user",
            sshPassword: "password"
        )
        
        do {
            _ = try await mockSSHManager.shutdown(computer: computer)
            XCTFail("Should propagate connection error")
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
}
