import Darwin
import Foundation

public enum TunnelState: Equatable, Sendable {
    case closed
    case opening
    case open
    case reconnecting
    case failed(String)
}

public struct TunnelChange: Sendable {
    public var name: String
    public var state: TunnelState

    public init(name: String, state: TunnelState) {
        self.name = name
        self.state = state
    }
}

public protocol PortProbe: Sendable {
    func areListening(_ ports: [Int]) async -> Bool
}

public struct LocalhostProbe: PortProbe {
    public init() {}

    public func areListening(_ ports: [Int]) async -> Bool {
        for port in ports {
            let open = await Task.detached {
                TCPConnect.canConnect(port: port)
            }.value
            if !open {
                return false
            }
        }
        return true
    }
}

enum TCPConnect {
    static func canConnect(port: Int) -> Bool {
        guard (1...65535).contains(port) else {
            return false
        }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            return false
        }
        defer { close(descriptor) }
        let flags = fcntl(descriptor, F_GETFL, 0)
        guard flags >= 0 else {
            return false
        }
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port)).bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            return false
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected == 0 {
            return true
        }
        if errno != EINPROGRESS {
            return false
        }
        var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        let polled = poll(&pollDescriptor, 1, 200)
        guard polled > 0 else {
            return false
        }
        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else {
            return false
        }
        return socketError == 0
    }
}

public actor TunnelManager {
    private struct Session {
        var desired: Bool
        var state: TunnelState
        var ports: [Int]
        var settings: ConnectionSettings
        var tunnel: (any SSHTunnel)?
        var generation: UUID
        var reconnects: Int
    }

    private var sessions: [String: Session] = [:]
    private let client: any SSHClient
    private let probe: any PortProbe
    private let reconnectDelay: Duration
    private let maxReconnects: Int
    private let readyTimeout: Duration
    private let changes: AsyncStream<TunnelChange>.Continuation?

    public init(
        client: any SSHClient,
        probe: any PortProbe = LocalhostProbe(),
        reconnectDelay: Duration = .seconds(2),
        maxReconnects: Int = 5,
        readyTimeout: Duration = .seconds(15),
        changes: AsyncStream<TunnelChange>.Continuation? = nil
    ) {
        self.client = client
        self.probe = probe
        self.reconnectDelay = reconnectDelay
        self.maxReconnects = maxReconnects
        self.readyTimeout = readyTimeout
        self.changes = changes
    }

    public func state(of name: String) -> TunnelState {
        sessions[name]?.state ?? .closed
    }

    public func open(name: String, settings: ConnectionSettings, apiPort: Int, dbPort: Int) async throws {
        try Validation.validateName(name)
        let settings = Validation.normalize(settings)
        try Validation.validate(settings)
        try Validation.validatePort(apiPort)
        try Validation.validatePort(dbPort)
        if let session = sessions[name],
           session.desired,
           let tunnel = session.tunnel,
           tunnel.pollExit() == nil,
           session.state == .open || session.state == .opening || session.state == .reconnecting
        {
            return
        }

        let previous = sessions[name]?.tunnel
        let generation = UUID()
        sessions[name] = Session(
            desired: true,
            state: .opening,
            ports: [apiPort, dbPort],
            settings: settings,
            tunnel: nil,
            generation: generation,
            reconnects: 0
        )
        emit(name, .opening)
        previous?.stop()
        do {
            try await connectOnce(name: name, generation: generation)
        } catch {
            if sessions[name]?.generation == generation {
                sessions[name]?.desired = false
                sessions[name]?.tunnel?.stop()
                sessions[name]?.tunnel = nil
                let failed = TunnelState.failed(userFacingMessage(error))
                sessions[name]?.state = failed
                emit(name, failed)
            }
            throw error
        }
    }

    public func close(name: String) {
        guard var session = sessions[name] else {
            return
        }
        session.desired = false
        session.generation = UUID()
        let tunnel = session.tunnel
        session.tunnel = nil
        session.state = .closed
        sessions[name] = session
        emit(name, .closed)
        tunnel?.stop()
    }

    public func closeAll() {
        for name in Array(sessions.keys) {
            close(name: name)
        }
    }

    public func recoverAfterWake() async {
        for name in Array(sessions.keys) {
            guard let session = sessions[name], session.desired else {
                continue
            }
            if session.state == .opening || session.state == .reconnecting {
                continue
            }
            let alive = session.state == .open && session.tunnel?.pollExit() == nil && session.tunnel != nil
            if alive, await probe.areListening(session.ports) {
                continue
            }
            let previous = sessions[name]?.tunnel
            let generation = UUID()
            var updated = session
            updated.generation = generation
            updated.reconnects = 0
            updated.tunnel = nil
            updated.state = .reconnecting
            sessions[name] = updated
            emit(name, .reconnecting)
            previous?.stop()
            do {
                try await connectOnce(name: name, generation: generation)
            } catch {
                guard sessions[name]?.generation == generation else {
                    continue
                }
                sessions[name]?.tunnel?.stop()
                sessions[name]?.tunnel = nil
                let failed = TunnelState.failed(userFacingMessage(error))
                sessions[name]?.state = failed
                emit(name, failed)
            }
        }
    }

    private func connectOnce(name: String, generation: UUID) async throws {
        guard let session = sessions[name], session.generation == generation, session.desired else {
            return
        }
        let tunnel = try await client.openTunnel(settings: session.settings, ports: session.ports)
        guard var current = sessions[name], current.generation == generation, current.desired else {
            tunnel.stop()
            return
        }
        current.tunnel = tunnel
        sessions[name] = current
        let outcome = await waitReady(tunnel: tunnel, ports: current.ports, settings: current.settings)
        guard var after = sessions[name], after.generation == generation, after.desired else {
            tunnel.stop()
            return
        }
        switch outcome {
        case .success:
            after.state = .open
            after.reconnects = 0
            after.tunnel = tunnel
            sessions[name] = after
            emit(name, .open)
            observe(name: name, generation: generation, tunnel: tunnel)
        case .failure(let error):
            tunnel.stop()
            after.tunnel = nil
            sessions[name] = after
            throw error
        }
    }

    private func waitReady(
        tunnel: any SSHTunnel,
        ports: [Int],
        settings: ConnectionSettings
    ) async -> Result<Void, Error> {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: readyTimeout)
        while true {
            if let result = tunnel.pollExit() {
                if let error = SSHDiagnostics.classify(result: result, settings: settings, forwards: ports) {
                    return .failure(error)
                }
                return .failure(AppError.tunnelClosed)
            }
            if await probe.areListening(ports) {
                return .success(())
            }
            if clock.now >= deadline {
                return .failure(AppError.timeout)
            }
            do {
                try await Task.sleep(for: .milliseconds(40))
            } catch {
                return .failure(error)
            }
        }
    }

    private func observe(name: String, generation: UUID, tunnel: any SSHTunnel) {
        Task {
            let result = await tunnel.waitForExit()
            await self.handleExit(name: name, generation: generation, result: result)
        }
    }

    private func handleExit(name: String, generation: UUID, result: SSHResult) async {
        guard let session = sessions[name], session.generation == generation, session.desired else {
            return
        }
        let reason: String
        if let error = SSHDiagnostics.classify(result: result, settings: session.settings, forwards: session.ports) {
            reason = userFacingMessage(error)
        } else {
            reason = userFacingMessage(AppError.tunnelClosed)
        }
        await scheduleReconnect(name: name, generation: generation, reason: reason)
    }

    private func scheduleReconnect(name: String, generation: UUID, reason: String) async {
        guard var session = sessions[name], session.generation == generation, session.desired else {
            return
        }
        if session.reconnects >= maxReconnects {
            session.state = .failed(reason)
            session.tunnel = nil
            sessions[name] = session
            emit(name, session.state)
            return
        }
        session.reconnects += 1
        session.state = .reconnecting
        session.tunnel = nil
        sessions[name] = session
        emit(name, .reconnecting)
        do {
            try await Task.sleep(for: reconnectDelay)
        } catch {
            return
        }
        guard sessions[name]?.generation == generation, sessions[name]?.desired == true else {
            return
        }
        do {
            try await connectOnce(name: name, generation: generation)
        } catch {
            await scheduleReconnect(name: name, generation: generation, reason: userFacingMessage(error))
        }
    }

    private func emit(_ name: String, _ state: TunnelState) {
        changes?.yield(TunnelChange(name: name, state: state))
    }
}
