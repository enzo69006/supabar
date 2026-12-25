import AppKit
import Foundation
import Observation
import SupaBarCore

struct ConnectionTestOutcome: Equatable {
    var message: String
    var succeeded: Bool
}

enum SettingsStore {
    static let hostKey = "supabar.host"
    static let userKey = "supabar.user"
    static let portKey = "supabar.port"

    static func load(_ defaults: UserDefaults) -> ConnectionSettings? {
        guard let host = defaults.string(forKey: hostKey) else {
            return nil
        }
        let user = defaults.string(forKey: userKey) ?? "root"
        let port = defaults.object(forKey: portKey) as? Int ?? 22
        let settings = Validation.normalize(ConnectionSettings(host: host, user: user, port: port))
        guard (try? Validation.validate(settings)) != nil else {
            return nil
        }
        return settings
    }

    static func save(_ settings: ConnectionSettings, _ defaults: UserDefaults) {
        defaults.set(settings.host, forKey: hostKey)
        defaults.set(settings.user, forKey: userKey)
        defaults.set(settings.port, forKey: portKey)
    }
}

@MainActor
@Observable
final class AppModel {
    var settings: ConnectionSettings?
    var instances: [Instance] = []
    var memory: ServerMemory?
    var isLoading = false
    var errorMessage: String?
    var statusMessage: String?
    var jobs: [String: OperationProgress] = [:]
    var tunnelStates: [String: TunnelState] = [:]
    var secrets: [String: InstanceInfo] = [:]
    var showsSetup = false
    var studioName: String?

    var presentsSetup: Bool {
        settings == nil || showsSetup
    }

    @ObservationIgnored private let client: any SSHClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tunnels: TunnelManager
    @ObservationIgnored private let changes: AsyncStream<TunnelChange>
    @ObservationIgnored private var gate = OperationGate()
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var lastOpenRefresh = Date.distantPast
    @ObservationIgnored private var updatesStarted = false

    init(client: any SSHClient = ProcessSSHClient(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        self.settings = SettingsStore.load(defaults)
        let (stream, continuation) = AsyncStream<TunnelChange>.makeStream(bufferingPolicy: .unbounded)
        self.changes = stream
        self.tunnels = TunnelManager(client: client, changes: continuation)
    }

    func startUpdates() {
        guard !updatesStarted else {
            return
        }
        updatesStarted = true
        Task { @MainActor in
            for await change in self.changes {
                self.tunnelStates[change.name] = change.state
            }
        }
    }

    func save(_ settings: ConnectionSettings) throws {
        let settings = Validation.normalize(settings)
        try Validation.validate(settings)
        SettingsStore.save(settings, defaults)
        self.settings = settings
        showsSetup = false
    }

    func test(_ settings: ConnectionSettings) async -> ConnectionTestOutcome {
        do {
            let settings = Validation.normalize(settings)
            try Validation.validate(settings)
            _ = try await SupaService(client: client, settings: settings).list()
            return ConnectionTestOutcome(message: "Connected.", succeeded: true)
        } catch {
            return ConnectionTestOutcome(message: userFacingMessage(error), succeeded: false)
        }
    }

    func refreshOnOpen() async {
        let now = Date()
        if now.timeIntervalSince(lastOpenRefresh) < 1 {
            return
        }
        lastOpenRefresh = now
        await refresh()
    }

    func refresh() async {
        let errors = await reload()
        if errors.isEmpty {
            errorMessage = nil
        } else {
            errorMessage = errors.joined(separator: "\n")
            statusMessage = nil
        }
    }

    func create(name: String) {
        perform(name: name, kind: .create) {
            try await self.makeService().create(name: name)
        }
    }

    func start(name: String) {
        perform(name: name, kind: .start) {
            try await self.makeService().start(name: name)
        }
    }

    func stop(name: String) {
        perform(name: name, kind: .stop) {
            try await self.makeService().stop(name: name)
        }
    }

    func restart(name: String) {
        perform(name: name, kind: .restart) {
            try await self.makeService().restart(name: name)
        }
    }

    func delete(name: String) {
        perform(name: name, kind: .delete) {
            try await self.makeService().delete(name: name)
            self.secrets[name] = nil
            await self.tunnels.close(name: name)
        }
    }

    func toggleTunnel(_ instance: Instance) {
        Task {
            let known = tunnelStates[instance.name]
            let state = if let known { known } else { await tunnels.state(of: instance.name) }
            switch state {
            case .open, .opening, .reconnecting:
                await tunnels.close(name: instance.name)
            case .closed, .failed:
                do {
                    guard let settings else {
                        throw AppError.notConfigured
                    }
                    errorMessage = nil
                    try await tunnels.open(
                        name: instance.name,
                        settings: settings,
                        apiPort: instance.apiPort,
                        dbPort: instance.dbPort
                    )
                } catch {
                    errorMessage = userFacingMessage(error)
                    statusMessage = nil
                }
            }
        }
    }

    func openStudio(_ instance: Instance) {
        guard !gate.isBusy(instance.name) else {
            errorMessage = userFacingMessage(AppError.busy)
            return
        }
        guard studioName == nil else {
            return
        }
        studioName = instance.name
        Task {
            defer { studioName = nil }
            do {
                let info = try await fetchInfo(name: instance.name)
                guard let settings else {
                    throw AppError.notConfigured
                }
                try await tunnels.open(
                    name: instance.name,
                    settings: settings,
                    apiPort: instance.apiPort,
                    dbPort: instance.dbPort
                )
                let waiter = StudioWaiter(probe: URLSessionProbe())
                try await waiter.wait(port: instance.apiPort)
                Clipboard.copySecret(info.studioPassword)
                guard let url = URL(string: "http://localhost:\(instance.apiPort)/") else {
                    throw AppError.unexpectedFormat
                }
                NSWorkspace.shared.open(url)
                statusMessage = "Studio password copied."
                errorMessage = nil
            } catch {
                errorMessage = userFacingMessage(error)
                statusMessage = nil
            }
        }
    }

    func copyEnv(_ instance: Instance) {
        Task { await copy(instance, success: ".env copied.") { info in
            EnvExport.expoPublic(apiPort: instance.apiPort, anonKey: info.anonKey)
        } }
    }

    func copyPostgres(_ instance: Instance) {
        Task { await copy(instance, success: "Postgres URL copied.") { $0.postgresURL } }
    }

    func copyServiceRole(_ instance: Instance) {
        Task { await copy(instance, success: "Service role key copied.") { $0.serviceRoleKey } }
    }

    func loadSecrets(name: String) async {
        do {
            _ = try await fetchInfo(name: name)
        } catch {
            errorMessage = userFacingMessage(error)
            statusMessage = nil
        }
    }

    func logs(name: String, service: String?) async throws -> String {
        if let service {
            try Validation.validateService(service)
        }
        return try await makeService().logs(name: name, service: service)
    }

    func recoverTunnelsAfterWake() async {
        await tunnels.recoverAfterWake()
    }

    func cancelSetup() {
        showsSetup = false
    }

    private func copy(
        _ instance: Instance,
        success: String,
        value: @escaping @MainActor (InstanceInfo) -> String
    ) async {
        do {
            let info = try await fetchInfo(name: instance.name)
            Clipboard.copySecret(value(info))
            statusMessage = success
            errorMessage = nil
        } catch {
            errorMessage = userFacingMessage(error)
            statusMessage = nil
        }
    }

    private func fetchInfo(name: String) async throws -> InstanceInfo {
        let info = try await makeService().info(name: name)
        secrets[name] = info
        return info
    }

    private func perform(
        name: String,
        kind: OperationKind,
        action: @escaping @MainActor () async throws -> Void
    ) {
        do {
            try gate.begin(name)
        } catch {
            errorMessage = userFacingMessage(error)
            statusMessage = nil
            return
        }
        jobs[name] = OperationProgress(kind: kind, started: Date())
        errorMessage = nil
        statusMessage = nil
        Task {
            var failure: String?
            do {
                try await action()
            } catch {
                failure = userFacingMessage(error)
            }
            gate.end(name)
            jobs[name] = nil
            let errors = await reload()
            if let failure {
                errorMessage = failure
                statusMessage = nil
            } else if !errors.isEmpty {
                errorMessage = errors.joined(separator: "\n")
                statusMessage = kind.successLabel
            } else {
                errorMessage = nil
                statusMessage = kind.successLabel
            }
        }
    }

    private func reload() async -> [String] {
        guard settings != nil else {
            return [userFacingMessage(AppError.notConfigured)]
        }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        defer {
            if generation == refreshGeneration {
                isLoading = false
            }
        }
        guard let service = try? makeService() else {
            return [userFacingMessage(AppError.notConfigured)]
        }
        var errors: [String] = []
        do {
            let listed = try await service.list()
            if generation != refreshGeneration {
                return errors
            }
            instances = listed
        } catch {
            errors.append(userFacingMessage(error))
        }
        do {
            let value = try await service.memory()
            if generation != refreshGeneration {
                return errors
            }
            memory = value
        } catch {
            errors.append(userFacingMessage(error))
        }
        if generation == refreshGeneration {
            await syncTunnels()
        }
        return errors
    }

    private func syncTunnels() async {
        for instance in instances {
            tunnelStates[instance.name] = await tunnels.state(of: instance.name)
        }
    }

    private func makeService() throws -> SupaService {
        guard let settings else {
            throw AppError.notConfigured
        }
        return SupaService(client: client, settings: settings)
    }
}
