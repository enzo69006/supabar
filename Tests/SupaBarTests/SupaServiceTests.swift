import XCTest
@testable import SupaBarCore

final class SupaServiceTests: XCTestCase {
    private let settings = ConnectionSettings(host: "vps.example", user: "root", port: 22)

    private let listOutput = """
    NOM                 ÉTAT            API    DB     RAM
    firstapp            actif (10/10)   8101   5501   1187 Mo
    test1               arrêté          8100   5500   0 Mo
    """

    func testListIgnoresDockerProgress() async throws {
        let output = listOutput
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: output, stderr: "Pulling fs layer\n")
        }
        let service = SupaService(client: mock, settings: settings)
        let instances = try await service.list()
        XCTAssertEqual(instances.count, 2)
        XCTAssertEqual(mock.requests.count, 1)
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa list")
        XCTAssertEqual(mock.requests[0].timeout, 30)
        XCTAssertNil(mock.requests[0].stdin)
    }

    func testMemory() async throws {
        let output = """
                       total        used        free      shared  buff/cache   available
        Mem:            8192        3000         200         100        4000        4500
        Swap:              0           0           0
        """
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: output, stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        let memory = try await service.memory()
        XCTAssertEqual(memory, ServerMemory(ramAvailableMo: 4500, swapFreeMo: 0))
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/bin/free -m")
    }

    func testUnreachableDoesNotParseStdout() async {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 255, stdout: "EXEMPLE", stderr: "ssh: Could not resolve hostname vps.example\n")
        }
        let service = SupaService(client: mock, settings: settings)
        do {
            _ = try await service.list()
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .unreachable)
            XCTAssertFalse(userFacingMessage(error).contains("EXEMPLE"))
        } catch {
            XCTFail("erreur inattendue")
        }
    }

    func testCreateDoesNotForceAndSurfacesMemoryError() async {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 1, stdout: "", stderr: "Erreur : mémoire insuffisante, il reste moins de 1300 Mo\n")
        }
        let service = SupaService(client: mock, settings: settings)
        do {
            try await service.create(name: "demo")
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .insufficientMemory("Erreur : mémoire insuffisante, il reste moins de 1300 Mo"))
        } catch {
            XCTFail("erreur inattendue")
        }
        XCTAssertEqual(mock.requests.count, 1)
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa create demo")
        XCTAssertFalse(mock.requests[0].remoteCommand.contains("--force"))
        XCTAssertEqual(mock.requests[0].timeout, 420)
    }

    func testInvalidNameNeverCallsSSH() async {
        let mock = MockSSHClient { _ in
            XCTFail("ssh ne doit pas être appelé")
            return SSHResult(exitCode: 0, stdout: "", stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        do {
            try await service.start(name: "Bad")
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .invalidName)
        } catch {
            XCTFail("erreur inattendue")
        }
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testInvalidHostNeverCallsSSH() async {
        let mock = MockSSHClient { _ in
            XCTFail("ssh ne doit pas être appelé")
            return SSHResult(exitCode: 0, stdout: "", stderr: "")
        }
        let service = SupaService(client: mock, settings: ConnectionSettings(host: "-bad", user: "root", port: 22))
        do {
            _ = try await service.list()
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .invalidHost)
        } catch {
            XCTFail("erreur inattendue")
        }
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testDeleteSendsNameOnStdin() async throws {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: "", stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        try await service.delete(name: "demo")
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa delete demo")
        XCTAssertEqual(mock.requests[0].stdin, "demo\n")
        XCTAssertEqual(mock.requests[0].timeout, 120)
    }

    func testStopTimeout() async throws {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: "", stderr: "Stopping\n")
        }
        let service = SupaService(client: mock, settings: settings)
        try await service.stop(name: "demo")
        XCTAssertEqual(mock.requests[0].timeout, 120)
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa stop demo")
    }

    func testRestartTimeout() async throws {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: "", stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        try await service.restart(name: "demo")
        XCTAssertEqual(mock.requests[0].timeout, 420)
        XCTAssertFalse(mock.requests[0].remoteCommand.contains("--force"))
    }

    func testLogsZeroStatusWithErrorIsFailure() async {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: "Erreur : instance inconnue\n", stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        do {
            _ = try await service.logs(name: "demo", service: nil)
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .remote("Erreur : instance inconnue"))
        } catch {
            XCTFail("erreur inattendue")
        }
    }

    func testLogsReturnsOutput() async throws {
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: "ligne 1\n", stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        let text = try await service.logs(name: "demo", service: "db")
        XCTAssertEqual(text, "ligne 1\n")
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa logs demo db")
    }

    func testInfo() async throws {
        let output = """
        Instance          firstapp
        URL API + Studio  http://localhost:8101
        Studio login      supabase / EXEMPLE_STUDIO
        ANON_KEY          EXEMPLE_ANON
        SERVICE_ROLE_KEY  EXEMPLE_SERVICE
        Postgres          postgresql://postgres:EXEMPLE_PG@localhost:5501/postgres
        Dossier           /opt/supabase/instances/firstapp
        """
        let mock = MockSSHClient { _ in
            SSHResult(exitCode: 0, stdout: output, stderr: "")
        }
        let service = SupaService(client: mock, settings: settings)
        let info = try await service.info(name: "firstapp")
        XCTAssertEqual(info.anonKey, "EXEMPLE_ANON")
        XCTAssertEqual(mock.requests[0].remoteCommand, "/usr/local/bin/supa info firstapp")
        XCTAssertEqual(mock.requests[0].timeout, 30)
    }

    func testOperationGate() throws {
        var gate = OperationGate()
        try gate.begin("demo")
        XCTAssertTrue(gate.isBusy("demo"))
        XCTAssertThrowsError(try gate.begin("demo")) { error in
            XCTAssertEqual(error as? AppError, .busy)
        }
        try gate.begin("autre")
        gate.end("demo")
        XCTAssertFalse(gate.isBusy("demo"))
        XCTAssertThrowsError(try gate.begin("Bad"))
    }

    func testEnvExportAndDeleteConfirmation() {
        let text = EnvExport.expoPublic(apiPort: 8101, anonKey: "EXEMPLE_ANON")
        XCTAssertEqual(
            text,
            "EXPO_PUBLIC_SUPABASE_URL=http://localhost:8101\nEXPO_PUBLIC_SUPABASE_ANON_KEY=EXEMPLE_ANON\n"
        )
        XCTAssertFalse(text.contains("SERVICE"))
        XCTAssertTrue(DeleteConfirmation.matches(typed: "demo", name: "demo"))
        XCTAssertFalse(DeleteConfirmation.matches(typed: "demo ", name: "demo"))
        XCTAssertEqual(SecretClipboard.concealedType, "org.nspasteboard.ConcealedType")
    }

    func testStudioReadinessTreats401AsReady() async throws {
        XCTAssertTrue(StudioReadiness.isReady(statusCode: 401))
        XCTAssertTrue(StudioReadiness.isReady(statusCode: 200))
        XCTAssertTrue(StudioReadiness.isReady(statusCode: 500))
        XCTAssertFalse(StudioReadiness.isReady(statusCode: nil))

        let probe = ScriptedProbe(codes: [nil, 401])
        let waiter = StudioWaiter(probe: probe, timeout: .milliseconds(400), interval: .milliseconds(10))
        try await waiter.wait(port: 8101)

        let failing = ScriptedProbe(codes: [])
        let slow = StudioWaiter(probe: failing, timeout: .milliseconds(40), interval: .milliseconds(10))
        do {
            try await slow.wait(port: 8101)
            XCTFail("une erreur était attendue")
        } catch let error as AppError {
            XCTAssertEqual(error, .studioUnreachable)
        }
    }
}

private final class ScriptedProbe: HTTPProbe, @unchecked Sendable {
    var codes: [Int?]
    init(codes: [Int?]) {
        self.codes = codes
    }

    func status(port: Int) async -> Int? {
        if codes.isEmpty {
            return nil
        }
        return codes.removeFirst()
    }
}
