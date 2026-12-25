import Foundation

public struct SSHResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

extension SSHResult: CustomStringConvertible {
    public var description: String {
        "SSHResult(exitCode: \(exitCode), stdout: \(stdout.count) characters, stderr: \(stderr.count) characters)"
    }
}

public struct SSHRequest: Equatable, Sendable {
    public var settings: ConnectionSettings
    public var remoteCommand: String
    public var stdin: String?
    public var timeout: TimeInterval

    public init(
        settings: ConnectionSettings,
        remoteCommand: String,
        stdin: String? = nil,
        timeout: TimeInterval
    ) {
        self.settings = settings
        self.remoteCommand = remoteCommand
        self.stdin = stdin
        self.timeout = timeout
    }
}

extension SSHRequest: CustomStringConvertible {
    public var description: String {
        "SSHRequest(command: \(remoteCommand), timeout: \(timeout))"
    }
}

public protocol SSHTunnel: Sendable {
    func pollExit() -> SSHResult?
    func waitForExit() async -> SSHResult
    func stop()
}

public protocol SSHClient: Sendable {
    func run(_ request: SSHRequest) async throws -> SSHResult
    func openTunnel(settings: ConnectionSettings, ports: [Int]) async throws -> any SSHTunnel
}

enum SSHTimeouts {
    static let read: TimeInterval = 30
    static let stop: TimeInterval = 120
    static let long: TimeInterval = 7 * 60
}

enum SSHInvocation {
    static func arguments(
        settings: ConnectionSettings,
        remoteCommand: String,
        forwards: [Int]
    ) throws -> [String] {
        let settings = Validation.normalize(settings)
        try Validation.validate(settings)
        if remoteCommand.contains("--force") {
            throw AppError.remote("Option interdite.")
        }
        for port in forwards {
            try Validation.validatePort(port)
        }
        if forwards.isEmpty {
            if remoteCommand.isEmpty
                || remoteCommand.contains("\n")
                || remoteCommand.contains("\r")
                || remoteCommand.contains("\0")
            {
                throw AppError.unexpectedFormat
            }
        }

        var arguments = [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15",
        ]
        if !forwards.isEmpty {
            arguments.append(contentsOf: ["-o", "ExitOnForwardFailure=yes", "-N"])
            for port in forwards {
                arguments.append(contentsOf: ["-L", "127.0.0.1:\(port):127.0.0.1:\(port)"])
            }
        }
        arguments.append(contentsOf: [
            "-p", String(settings.port),
            "\(settings.user)@\(settings.host)",
        ])
        if forwards.isEmpty {
            arguments.append(remoteCommand)
        }
        return arguments
    }
}

enum SecretRedaction {
    static func redact(_ text: String) -> String {
        var text = replacing(
            text,
            pattern: #"eyJ[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}"#,
            with: "[hidden]"
        )
        text = replacing(
            text,
            pattern: #"[a-z][a-z0-9+.-]*://[^/\s:]+:[^/\s@]+@"#,
            with: "[hidden]@"
        )
        return text
    }

    private static func replacing(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

enum SSHDiagnostics {
    static func classify(
        result: SSHResult,
        settings: ConnectionSettings,
        forwards: [Int]
    ) -> AppError? {
        guard result.exitCode != 0 else {
            return nil
        }
        let blob = result.stderr + "\n" + result.stdout
        let lower = blob.lowercased()
        if lower.contains("host key verification failed")
            || lower.contains("authenticity of host")
            || lower.contains("host key is known")
        {
            let hint = "ssh -p \(settings.port) \(settings.user)@\(settings.host)"
            return .unknownHostKey(hint: hint)
        }
        if isMissingSupa(lower) {
            return .supaMissing
        }
        if lower.contains("permission denied") {
            return .keyRejected
        }
        if lower.contains("address already in use") || lower.contains("cannot listen to port") {
            return .localPortInUse(portInUse(from: blob, fallback: forwards.first ?? 0))
        }
        if lower.contains("could not resolve")
            || lower.contains("operation timed out")
            || lower.contains("connection timed out")
            || lower.contains("connection refused")
            || lower.contains("no route to host")
            || lower.contains("network is unreachable")
        {
            return .unreachable
        }
        if let line = errorLine(in: result.stderr) ?? errorLine(in: result.stdout) {
            return error(from: line)
        }
        return .remote("The command failed.")
    }

    static func logsFailedDespiteSuccess(_ result: SSHResult) -> AppError? {
        guard result.exitCode == 0 else {
            return nil
        }
        guard let line = errorLine(in: result.stdout) ?? errorLine(in: result.stderr) else {
            return nil
        }
        return error(from: line)
    }

    static func errorLine(in text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Erreur :") || line.hasPrefix("Erreur:")
                || line.hasPrefix("Error:") || line.hasPrefix("Error :")
            {
                return String(line)
            }
        }
        return nil
    }

    private static func error(from line: String) -> AppError {
        let clean = SecretRedaction.redact(line)
        if isMemory(line) {
            return .insufficientMemory(clean)
        }
        return .remote(clean)
    }

    private static func isMemory(_ line: String) -> Bool {
        let folded = line.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "fr_FR")
        )
        return folded.contains("memoire") || folded.contains("memory") || folded.contains("ram") || line.contains("1300")
    }

    private static func isMissingSupa(_ lower: String) -> Bool {
        let mentionsSupa = lower.contains("/usr/local/bin/supa") || lower.contains("supa:")
        guard mentionsSupa else {
            return false
        }
        if lower.contains("permission denied") && !lower.contains("publickey") {
            return true
        }
        return lower.contains("command not found")
            || lower.contains("no such file")
            || lower.contains("not found")
    }

    private static func portInUse(from text: String, fallback: Int) -> Int {
        let patterns = [
            #"(\d+): Address already in use"#,
            #"cannot listen to port: (\d+)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text),
                  let port = Int(text[range])
            else {
                continue
            }
            return port
        }
        return fallback
    }
}
