import Foundation

public struct ConnectionSettings: Equatable, Sendable {
    public var host: String
    public var user: String
    public var port: Int

    public init(host: String, user: String = "root", port: Int = 22) {
        self.host = host
        self.user = user
        self.port = port
    }
}

public enum InstanceState: Equatable, Sendable {
    case running(ready: Int, total: Int)
    case stopped
    case other(String)

    public var isPartial: Bool {
        if case .running(let ready, let total) = self {
            return ready < total
        }
        return false
    }

    public var label: String {
        switch self {
        case .running(let ready, let total):
            return "running (\(ready)/\(total))"
        case .stopped:
            return "stopped"
        case .other(let text):
            return text
        }
    }
}

public struct Instance: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var state: InstanceState
    public var apiPort: Int
    public var dbPort: Int
    public var ramMo: Int

    public init(name: String, state: InstanceState, apiPort: Int, dbPort: Int, ramMo: Int) {
        self.name = name
        self.state = state
        self.apiPort = apiPort
        self.dbPort = dbPort
        self.ramMo = ramMo
    }
}

public struct ServerMemory: Equatable, Sendable {
    public var ramAvailableMo: Int
    public var swapFreeMo: Int

    public init(ramAvailableMo: Int, swapFreeMo: Int) {
        self.ramAvailableMo = ramAvailableMo
        self.swapFreeMo = swapFreeMo
    }
}

public struct InstanceInfo: Equatable, Sendable {
    public var name: String
    public var apiURL: String
    public var studioUser: String
    public var studioPassword: String
    public var anonKey: String
    public var serviceRoleKey: String
    public var postgresURL: String
    public var directory: String

    public init(
        name: String,
        apiURL: String,
        studioUser: String,
        studioPassword: String,
        anonKey: String,
        serviceRoleKey: String,
        postgresURL: String,
        directory: String
    ) {
        self.name = name
        self.apiURL = apiURL
        self.studioUser = studioUser
        self.studioPassword = studioPassword
        self.anonKey = anonKey
        self.serviceRoleKey = serviceRoleKey
        self.postgresURL = postgresURL
        self.directory = directory
    }
}

extension InstanceInfo: CustomStringConvertible {
    public var description: String {
        "InstanceInfo(name: \(name))"
    }
}

public enum OperationKind: Equatable, Sendable {
    case create
    case start
    case stop
    case restart
    case delete

    public var progressLabel: String {
        switch self {
        case .create: "Creating"
        case .start: "Starting"
        case .stop: "Stopping"
        case .restart: "Restarting"
        case .delete: "Deleting"
        }
    }

    public var successLabel: String {
        switch self {
        case .create: "Instance created."
        case .start: "Instance started."
        case .stop: "Instance stopped."
        case .restart: "Instance restarted."
        case .delete: "Instance deleted."
        }
    }
}

public struct OperationGate: Equatable, Sendable {
    private var active: Set<String> = []

    public init() {}

    public mutating func begin(_ name: String) throws {
        try Validation.validateName(name)
        if active.contains(name) {
            throw AppError.busy
        }
        active.insert(name)
    }

    public mutating func end(_ name: String) {
        active.remove(name)
    }

    public func isBusy(_ name: String) -> Bool {
        active.contains(name)
    }
}

public struct OperationProgress: Equatable, Sendable {
    public var kind: OperationKind
    public var started: Date

    public init(kind: OperationKind, started: Date) {
        self.kind = kind
        self.started = started
    }
}
