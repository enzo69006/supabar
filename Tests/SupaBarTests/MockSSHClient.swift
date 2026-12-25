import Foundation
@testable import SupaBarCore

final class MockSSHClient: SSHClient, @unchecked Sendable {
    private let lock = NSLock()
    private var storedRequests: [SSHRequest] = []
    private var storedOpens: [(ConnectionSettings, [Int])] = []
    var runHandler: @Sendable (SSHRequest) async throws -> SSHResult
    var tunnelHandler: @Sendable (ConnectionSettings, [Int]) async throws -> any SSHTunnel

    init(
        runHandler: @escaping @Sendable (SSHRequest) async throws -> SSHResult = { _ in
            SSHResult(exitCode: 0, stdout: "", stderr: "")
        },
        tunnelHandler: @escaping @Sendable (ConnectionSettings, [Int]) async throws -> any SSHTunnel = { _, _ in
            MockTunnel()
        }
    ) {
        self.runHandler = runHandler
        self.tunnelHandler = tunnelHandler
    }

    var requests: [SSHRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests
    }

    var opens: [(ConnectionSettings, [Int])] {
        lock.lock()
        defer { lock.unlock() }
        return storedOpens
    }

    func run(_ request: SSHRequest) async throws -> SSHResult {
        record(request)
        return try await runHandler(request)
    }

    func openTunnel(settings: ConnectionSettings, ports: [Int]) async throws -> any SSHTunnel {
        recordOpen(settings: settings, ports: ports)
        return try await tunnelHandler(settings, ports)
    }

    private func record(_ request: SSHRequest) {
        lock.lock()
        storedRequests.append(request)
        lock.unlock()
    }

    private func recordOpen(settings: ConnectionSettings, ports: [Int]) {
        lock.lock()
        storedOpens.append((settings, ports))
        lock.unlock()
    }
}

final class MockTunnel: SSHTunnel, @unchecked Sendable {
    private let lock = NSLock()
    private var result: SSHResult?
    private var waiters: [CheckedContinuation<SSHResult, Never>] = []
    private(set) var stopped = false

    func pollExit() -> SSHResult? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    func waitForExit() async -> SSHResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(returning: result)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        simulateExit(code: -1, stderr: "")
    }

    func simulateExit(code: Int32, stderr: String) {
        let value = SSHResult(exitCode: code, stdout: "", stderr: stderr)
        lock.lock()
        if result != nil {
            lock.unlock()
            return
        }
        result = value
        let pending = waiters
        waiters = []
        lock.unlock()
        for waiter in pending {
            waiter.resume(returning: value)
        }
    }
}

struct YesProbe: PortProbe {
    func areListening(_ ports: [Int]) async -> Bool { true }
}

final class ToggleProbe: PortProbe, @unchecked Sendable {
    var listening = true
    func areListening(_ ports: [Int]) async -> Bool { listening }
}
