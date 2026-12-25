import XCTest
@testable import SupaBarCore

final class CommandTests: XCTestCase {
    private let settings = ConnectionSettings(host: "vps.example", user: "root", port: 22)

    func testListArguments() throws {
        let arguments = try SSHInvocation.arguments(
            settings: settings,
            remoteCommand: "/usr/local/bin/supa list",
            forwards: []
        )
        XCTAssertEqual(
            arguments,
            [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=10",
                "-o", "ServerAliveInterval=15",
                "-p", "22",
                "root@vps.example",
                "/usr/local/bin/supa list",
            ]
        )
        XCTAssertFalse(arguments.contains("StrictHostKeyChecking=no"))
        XCTAssertFalse(arguments.contains("--force"))
    }

    func testTunnelArgumentsBindLocalhostOnly() throws {
        let arguments = try SSHInvocation.arguments(
            settings: settings,
            remoteCommand: "",
            forwards: [8101, 5501]
        )
        XCTAssertEqual(
            arguments,
            [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=10",
                "-o", "ServerAliveInterval=15",
                "-o", "ExitOnForwardFailure=yes",
                "-N",
                "-L", "127.0.0.1:8101:127.0.0.1:8101",
                "-L", "127.0.0.1:5501:127.0.0.1:5501",
                "-p", "22",
                "root@vps.example",
            ]
        )
        XCTAssertFalse(arguments.joined(separator: " ").contains("0.0.0.0"))
        XCTAssertFalse(arguments.contains("StrictHostKeyChecking=no"))
    }

    func testHostStartingWithDashIsRejected() {
        XCTAssertThrowsError(
            try SSHInvocation.arguments(
                settings: ConnectionSettings(host: "-vps", user: "root", port: 22),
                remoteCommand: "/usr/local/bin/supa list",
                forwards: []
            )
        ) { error in
            XCTAssertEqual(error as? AppError, .invalidHost)
        }
    }

    func testForceFlagIsRejected() {
        XCTAssertThrowsError(
            try SSHInvocation.arguments(
                settings: settings,
                remoteCommand: "/usr/local/bin/supa start demo --force",
                forwards: []
            )
        )
    }

    func testRemoteCommands() throws {
        XCTAssertEqual(RemoteCommand.list().command, "/usr/local/bin/supa list")
        XCTAssertEqual(RemoteCommand.list().timeout, 30)
        XCTAssertEqual(RemoteCommand.memory().command, "/usr/bin/free -m")
        XCTAssertEqual(RemoteCommand.memory().timeout, 30)
        XCTAssertEqual(try RemoteCommand.info(name: "demo").command, "/usr/local/bin/supa info demo")
        XCTAssertEqual(try RemoteCommand.info(name: "demo").timeout, 30)
        XCTAssertEqual(try RemoteCommand.create(name: "demo").command, "/usr/local/bin/supa create demo")
        XCTAssertNil(try RemoteCommand.create(name: "demo").stdin)
        XCTAssertEqual(try RemoteCommand.create(name: "demo").timeout, 420)
        XCTAssertEqual(try RemoteCommand.start(name: "demo").timeout, 420)
        XCTAssertEqual(try RemoteCommand.restart(name: "demo").timeout, 420)
        XCTAssertEqual(try RemoteCommand.stop(name: "demo").command, "/usr/local/bin/supa stop demo")
        XCTAssertEqual(try RemoteCommand.stop(name: "demo").timeout, 120)
        XCTAssertEqual(try RemoteCommand.delete(name: "demo").command, "/usr/local/bin/supa delete demo")
        XCTAssertEqual(try RemoteCommand.delete(name: "demo").stdin, "demo\n")
        XCTAssertEqual(try RemoteCommand.delete(name: "demo").timeout, 120)
        XCTAssertEqual(try RemoteCommand.logs(name: "demo", service: nil).command, "/usr/local/bin/supa logs demo")
        XCTAssertEqual(try RemoteCommand.logs(name: "demo", service: "db").command, "/usr/local/bin/supa logs demo db")
        XCTAssertEqual(try RemoteCommand.logs(name: "demo", service: nil).timeout, 30)

        let commands = [
            RemoteCommand.list().command,
            RemoteCommand.memory().command,
            try RemoteCommand.create(name: "demo").command,
            try RemoteCommand.start(name: "demo").command,
            try RemoteCommand.stop(name: "demo").command,
            try RemoteCommand.restart(name: "demo").command,
            try RemoteCommand.delete(name: "demo").command,
            try RemoteCommand.logs(name: "demo", service: "auth").command,
        ]
        for command in commands {
            XCTAssertFalse(command.contains("--force"))
            XCTAssertFalse(command.contains("StrictHostKeyChecking"))
        }
    }

    func testInvalidNameBuildsNothing() {
        XCTAssertThrowsError(try RemoteCommand.create(name: "Bad Name")) { error in
            XCTAssertEqual(error as? AppError, .invalidName)
        }
        XCTAssertThrowsError(try RemoteCommand.logs(name: "demo", service: "-rf")) { error in
            XCTAssertEqual(error as? AppError, .invalidService)
        }
    }

    func testDiagnostics() {
        let settings = settings
        let hostKey = SSHDiagnostics.classify(
            result: SSHResult(exitCode: 255, stdout: "", stderr: "Host key verification failed.\n"),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(hostKey, .unknownHostKey(hint: "ssh -p 22 root@vps.example"))

        let denied = SSHDiagnostics.classify(
            result: SSHResult(exitCode: 255, stdout: "", stderr: "Permission denied (publickey).\n"),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(denied, .keyRejected)

        let down = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 255,
                stdout: "",
                stderr: "ssh: connect to host vps.example port 22: Operation timed out\n"
            ),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(down, .unreachable)

        let busy = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 255,
                stdout: "",
                stderr: "bind [127.0.0.1]:8101: Address already in use\n"
            ),
            settings: settings,
            forwards: [8101, 5501]
        )
        XCTAssertEqual(busy, .localPortInUse(8101))

        let memory = SSHDiagnostics.classify(
            result: SSHResult(exitCode: 1, stdout: "", stderr: "Erreur : mémoire insuffisante (1300 Mo)\n"),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(memory, .insufficientMemory("Erreur : mémoire insuffisante (1300 Mo)"))

        let progress = SSHDiagnostics.classify(
            result: SSHResult(exitCode: 0, stdout: "ok", stderr: "Pulling fs layer\n"),
            settings: settings,
            forwards: []
        )
        XCTAssertNil(progress)

        let leaked = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 1,
                stdout: "",
                stderr: "Erreur : postgresql://postgres:EXEMPLE_PG@localhost:5501/postgres\n"
            ),
            settings: settings,
            forwards: []
        )
        let message = userFacingMessage(leaked ?? AppError.unexpectedFormat)
        XCTAssertFalse(message.contains("EXEMPLE_PG"))

        let missing = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 127,
                stdout: "",
                stderr: "bash: /usr/local/bin/supa: No such file or directory\n"
            ),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(missing, .supaMissing)
        let install = userFacingMessage(AppError.supaMissing)
        XCTAssertTrue(install.contains(ServerInstall.command))
        XCTAssertTrue(install.contains("--yes"))

        let englishMemory = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 1,
                stdout: "",
                stderr: "Error: 400 MB available, minimum 1300 MB.\n"
            ),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(englishMemory, .insufficientMemory("Error: 400 MB available, minimum 1300 MB."))

        let notMissing = SSHDiagnostics.classify(
            result: SSHResult(
                exitCode: 1,
                stdout: "",
                stderr: "Error: instance \"demo\" was not found (see: supa list)\n"
            ),
            settings: settings,
            forwards: []
        )
        XCTAssertEqual(notMissing, .remote("Error: instance \"demo\" was not found (see: supa list)"))
    }
}
