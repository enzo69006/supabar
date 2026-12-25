import Foundation

struct PreparedCommand: Equatable, Sendable {
    var command: String
    var stdin: String?
    var timeout: TimeInterval
}

enum RemoteCommand {
    static func list() -> PreparedCommand {
        PreparedCommand(command: "/usr/local/bin/supa list", stdin: nil, timeout: SSHTimeouts.read)
    }

    static func memory() -> PreparedCommand {
        PreparedCommand(command: "/usr/bin/free -m", stdin: nil, timeout: SSHTimeouts.read)
    }

    static func info(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(command: "/usr/local/bin/supa info \(name)", stdin: nil, timeout: SSHTimeouts.read)
    }

    static func create(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(command: "/usr/local/bin/supa create \(name)", stdin: nil, timeout: SSHTimeouts.long)
    }

    static func start(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(command: "/usr/local/bin/supa start \(name)", stdin: nil, timeout: SSHTimeouts.long)
    }

    static func stop(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(command: "/usr/local/bin/supa stop \(name)", stdin: nil, timeout: SSHTimeouts.stop)
    }

    static func restart(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(command: "/usr/local/bin/supa restart \(name)", stdin: nil, timeout: SSHTimeouts.long)
    }

    static func logs(name: String, service: String?) throws -> PreparedCommand {
        try Validation.validateName(name)
        var command = "/usr/local/bin/supa logs \(name)"
        if let service {
            try Validation.validateService(service)
            command += " \(service)"
        }
        return PreparedCommand(command: command, stdin: nil, timeout: SSHTimeouts.read)
    }

    static func delete(name: String) throws -> PreparedCommand {
        try Validation.validateName(name)
        return PreparedCommand(
            command: "/usr/local/bin/supa delete \(name)",
            stdin: "\(name)\n",
            timeout: SSHTimeouts.stop
        )
    }
}

public struct SupaService: Sendable {
    public var client: any SSHClient
    public var settings: ConnectionSettings

    public init(client: any SSHClient, settings: ConnectionSettings) {
        self.client = client
        self.settings = settings
    }

    public func list() async throws -> [Instance] {
        let result = try await execute(RemoteCommand.list())
        return try SupaParser.parseList(result.stdout)
    }

    public func memory() async throws -> ServerMemory {
        let result = try await execute(RemoteCommand.memory())
        return try SupaParser.parseFree(result.stdout)
    }

    public func info(name: String) async throws -> InstanceInfo {
        let result = try await execute(try RemoteCommand.info(name: name))
        return try SupaParser.parseInfo(result.stdout, expectedName: name)
    }

    public func create(name: String) async throws {
        _ = try await execute(try RemoteCommand.create(name: name))
    }

    public func start(name: String) async throws {
        _ = try await execute(try RemoteCommand.start(name: name))
    }

    public func stop(name: String) async throws {
        _ = try await execute(try RemoteCommand.stop(name: name))
    }

    public func restart(name: String) async throws {
        _ = try await execute(try RemoteCommand.restart(name: name))
    }

    public func logs(name: String, service: String?) async throws -> String {
        let prepared = try RemoteCommand.logs(name: name, service: service)
        let result = try await run(prepared)
        if let error = SSHDiagnostics.logsFailedDespiteSuccess(result) {
            throw error
        }
        if let error = SSHDiagnostics.classify(result: result, settings: normalizedSettings, forwards: []) {
            throw error
        }
        if result.stdout.isEmpty {
            return result.stderr
        }
        if result.stderr.isEmpty {
            return result.stdout
        }
        return result.stdout + "\n" + result.stderr
    }

    public func delete(name: String) async throws {
        _ = try await execute(try RemoteCommand.delete(name: name))
    }

    private var normalizedSettings: ConnectionSettings {
        Validation.normalize(settings)
    }

    private func execute(_ prepared: PreparedCommand) async throws -> SSHResult {
        let result = try await run(prepared)
        if let error = SSHDiagnostics.classify(result: result, settings: normalizedSettings, forwards: []) {
            throw error
        }
        return result
    }

    private func run(_ prepared: PreparedCommand) async throws -> SSHResult {
        try Validation.validate(normalizedSettings)
        let request = SSHRequest(
            settings: normalizedSettings,
            remoteCommand: prepared.command,
            stdin: prepared.stdin,
            timeout: prepared.timeout
        )
        return try await client.run(request)
    }
}

public enum EnvExport {
    public static func expoPublic(apiPort: Int, anonKey: String) -> String {
        "EXPO_PUBLIC_SUPABASE_URL=http://localhost:\(apiPort)\nEXPO_PUBLIC_SUPABASE_ANON_KEY=\(anonKey)\n"
    }
}

public enum DeleteConfirmation {
    public static func matches(typed: String, name: String) -> Bool {
        typed == name
    }
}

public enum SecretClipboard {
    public static let concealedType = "org.nspasteboard.ConcealedType"
}

public enum StudioReadiness {
    public static func isReady(statusCode: Int?) -> Bool {
        statusCode != nil
    }
}

public protocol HTTPProbe: Sendable {
    func status(port: Int) async -> Int?
}

public struct StudioWaiter: Sendable {
    public var probe: any HTTPProbe
    public var timeout: Duration
    public var interval: Duration

    public init(
        probe: any HTTPProbe,
        timeout: Duration = .seconds(30),
        interval: Duration = .milliseconds(500)
    ) {
        self.probe = probe
        self.timeout = timeout
        self.interval = interval
    }

    public func wait(port: Int) async throws {
        try Validation.validatePort(port)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            if Task.isCancelled {
                throw CancellationError()
            }
            if StudioReadiness.isReady(statusCode: await probe.status(port: port)) {
                return
            }
            if clock.now >= deadline {
                throw AppError.studioUnreachable
            }
            try await Task.sleep(for: interval)
        }
    }
}

public struct URLSessionProbe: HTTPProbe {
    public init() {}

    public func status(port: Int) async -> Int? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await Self.session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode
        } catch {
            return nil
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
}
