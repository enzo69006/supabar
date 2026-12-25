import XCTest
@testable import SupaBarCore

final class TunnelManagerTests: XCTestCase {
    private let settings = ConnectionSettings(host: "vps.example", user: "root", port: 22)

    func testOpenAndClose() async throws {
        let box = TunnelBox()
        let mock = MockSSHClient(tunnelHandler: { _, _ in box.make() })
        let manager = manager(client: mock, probe: YesProbe())
        try await manager.open(name: "firstapp", settings: settings, apiPort: 8101, dbPort: 5501)
        let state = await manager.state(of: "firstapp")
        XCTAssertEqual(state, .open)
        XCTAssertEqual(mock.opens.count, 1)
        XCTAssertEqual(mock.opens[0].1, [8101, 5501])
        await manager.close(name: "firstapp")
        let closed = await manager.state(of: "firstapp")
        XCTAssertEqual(closed, .closed)
        XCTAssertTrue(box.latest().stopped)
    }

    func testLocalPortInUse() async {
        let dead = MockTunnel()
        dead.simulateExit(code: 255, stderr: "bind [127.0.0.1]:8101: Address already in use\n")
        let mock = MockSSHClient(tunnelHandler: { _, _ in dead })
        let manager = manager(client: mock, probe: YesProbe())
        do {
            try await manager.open(name: "firstapp", settings: settings, apiPort: 8101, dbPort: 5501)
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .localPortInUse(8101))
        } catch {
            XCTFail("erreur inattendue")
        }
        let state = await manager.state(of: "firstapp")
        XCTAssertEqual(state, .failed("Local port 8101 is already in use."))
        XCTAssertEqual(mock.opens.count, 1)
    }

    func testReconnectsAfterExitUntilClosed() async throws {
        let box = TunnelBox()
        let mock = MockSSHClient(tunnelHandler: { _, _ in box.make() })
        let manager = manager(client: mock, probe: YesProbe())
        try await manager.open(name: "firstapp", settings: settings, apiPort: 8101, dbPort: 5501)
        box.latest().simulateExit(code: 255, stderr: "Connection reset by peer\n")
        await waitUntil { await manager.state(of: "firstapp") == .open && mock.opens.count >= 2 }
        let count = mock.opens.count
        await manager.close(name: "firstapp")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(mock.opens.count, count)
        let closed = await manager.state(of: "firstapp")
        XCTAssertEqual(closed, .closed)
    }

    func testInvalidNameDoesNotOpen() async {
        let mock = MockSSHClient()
        let manager = manager(client: mock, probe: YesProbe())
        do {
            try await manager.open(name: "Bad", settings: settings, apiPort: 8101, dbPort: 5501)
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .invalidName)
        } catch {
            XCTFail("erreur inattendue")
        }
        XCTAssertTrue(mock.opens.isEmpty)
    }

    func testWakeRestartsTunnelWhenPortsAreDown() async throws {
        let probe = SequenceProbe(answers: [true, false, true])
        let box = TunnelBox()
        let mock = MockSSHClient(tunnelHandler: { _, _ in box.make() })
        let manager = manager(client: mock, probe: probe)
        try await manager.open(name: "firstapp", settings: settings, apiPort: 8101, dbPort: 5501)
        await manager.recoverAfterWake()
        await waitUntil {
            let state = await manager.state(of: "firstapp")
            return mock.opens.count >= 2 && state == .open
        }
        XCTAssertEqual(mock.opens.count, 2)
    }

    func testCloseAll() async throws {
        let mock = MockSSHClient()
        let manager = manager(client: mock, probe: YesProbe())
        try await manager.open(name: "firstapp", settings: settings, apiPort: 8101, dbPort: 5501)
        await manager.closeAll()
        let state = await manager.state(of: "firstapp")
        XCTAssertEqual(state, .closed)
    }

    private func manager(client: MockSSHClient, probe: any PortProbe) -> TunnelManager {
        TunnelManager(
            client: client,
            probe: probe,
            reconnectDelay: .milliseconds(20),
            maxReconnects: 3,
            readyTimeout: .milliseconds(300)
        )
    }
}

private final class TunnelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var tunnels: [MockTunnel] = []

    func make() -> MockTunnel {
        let tunnel = MockTunnel()
        lock.lock()
        tunnels.append(tunnel)
        lock.unlock()
        return tunnel
    }

    func latest() -> MockTunnel {
        lock.lock()
        defer { lock.unlock() }
        return tunnels[tunnels.count - 1]
    }
}

private final class SequenceProbe: PortProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Bool]

    init(answers: [Bool]) {
        self.answers = answers
    }

    func areListening(_ ports: [Int]) async -> Bool {
        nextAnswer()
    }

    private func nextAnswer() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if answers.isEmpty {
            return true
        }
        return answers.removeFirst()
    }
}

private func waitUntil(
    timeout: TimeInterval = 2,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () async -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(15))
    }
    XCTFail("délai dépassé", file: file, line: line)
}
