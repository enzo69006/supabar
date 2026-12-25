import Darwin
import Foundation

public final class ProcessTracker: @unchecked Sendable {
    public static let shared = ProcessTracker()

    private let lock = NSLock()
    private var pids: Set<pid_t> = []

    public func track(_ pid: pid_t) {
        lock.lock()
        pids.insert(pid)
        lock.unlock()
    }

    public func untrack(_ pid: pid_t) {
        lock.lock()
        pids.remove(pid)
        lock.unlock()
    }

    public func killAll() {
        lock.lock()
        let current = pids
        pids.removeAll()
        lock.unlock()
        for pid in current where pid > 0 {
            Darwin.kill(pid, SIGKILL)
        }
    }
}

public struct ProcessSSHClient: SSHClient {
    public init() {}

    public func run(_ request: SSHRequest) async throws -> SSHResult {
        let arguments = try SSHInvocation.arguments(
            settings: request.settings,
            remoteCommand: request.remoteCommand,
            forwards: []
        )
        return try await SSHLauncher.run(
            arguments: arguments,
            stdin: request.stdin,
            timeout: request.timeout
        )
    }

    public func openTunnel(settings: ConnectionSettings, ports: [Int]) async throws -> any SSHTunnel {
        let arguments = try SSHInvocation.arguments(
            settings: settings,
            remoteCommand: "",
            forwards: ports
        )
        return try SSHLauncher.startTunnel(arguments: arguments)
    }
}

private enum SSHLauncher {
    static func run(arguments: [String], stdin: String?, timeout: TimeInterval) async throws -> SSHResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try blockingRun(arguments: arguments, stdin: stdin, timeout: timeout)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func startTunnel(arguments: [String]) throws -> LiveTunnel {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe
        let stdout = PipeBuffer()
        let stderr = PipeBuffer()
        // Lecture parallèle : un tampon plein ne doit pas bloquer ssh.
        PipeBuffer.bind(stdoutPipe, to: stdout)
        PipeBuffer.bind(stderrPipe, to: stderr)
        try process.run()
        stdinPipe.fileHandleForWriting.closeFile()
        let box = ProcessBox(process)
        ProcessTracker.shared.track(box.pid)
        return LiveTunnel(box: box, stdout: stdout, stderr: stderr)
    }

    private static func blockingRun(
        arguments: [String],
        stdin: String?,
        timeout: TimeInterval
    ) throws -> SSHResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe
        let stdout = PipeBuffer()
        let stderr = PipeBuffer()
        PipeBuffer.bind(stdoutPipe, to: stdout)
        PipeBuffer.bind(stderrPipe, to: stderr)

        var tracked = false
        defer {
            if process.isRunning, process.processIdentifier > 0 {
                Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            if tracked, process.processIdentifier > 0 {
                ProcessTracker.shared.untrack(process.processIdentifier)
            }
        }

        try process.run()
        tracked = true
        ProcessTracker.shared.track(process.processIdentifier)
        if let stdin, let data = stdin.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        stdinPipe.fileHandleForWriting.closeFile()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() >= deadline {
                Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                _ = stdout.waitForFinish(timeout: 1)
                _ = stderr.waitForFinish(timeout: 1)
                throw AppError.timeout
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        let out = stdout.waitForFinish(timeout: 2)
        let err = stderr.waitForFinish(timeout: 2)
        return SSHResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: out, as: UTF8.self),
            stderr: String(decoding: err, as: UTF8.self)
        )
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let process: Process

    init(_ process: Process) {
        self.process = process
    }

    var pid: pid_t { process.processIdentifier }

    func waitUntilExit() {
        process.waitUntilExit()
    }

    var status: Int32 { process.terminationStatus }

    func stop() {
        if process.isRunning, process.processIdentifier > 0 {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
    }
}

private final class LiveTunnel: SSHTunnel, @unchecked Sendable {
    private let box: ProcessBox
    private let stdout: PipeBuffer
    private let stderr: PipeBuffer
    private let lock = NSLock()
    private var exitResult: SSHResult?
    private var waiters: [CheckedContinuation<SSHResult, Never>] = []

    init(box: ProcessBox, stdout: PipeBuffer, stderr: PipeBuffer) {
        self.box = box
        self.stdout = stdout
        self.stderr = stderr
        DispatchQueue.global(qos: .utility).async { [box, stdout, stderr] in
            box.waitUntilExit()
            _ = stdout.waitForFinish(timeout: 1)
            _ = stderr.waitForFinish(timeout: 1)
            let result = SSHResult(
                exitCode: box.status,
                stdout: stdout.string(),
                stderr: stderr.string()
            )
            self.complete(result)
        }
    }

    func pollExit() -> SSHResult? {
        lock.lock()
        defer { lock.unlock() }
        return exitResult
    }

    func waitForExit() async -> SSHResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let exitResult {
                lock.unlock()
                continuation.resume(returning: exitResult)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func stop() {
        box.stop()
    }

    private func complete(_ result: SSHResult) {
        lock.lock()
        if exitResult != nil {
            lock.unlock()
            return
        }
        exitResult = result
        let pending = waiters
        waiters = []
        lock.unlock()
        ProcessTracker.shared.untrack(box.pid)
        for waiter in pending {
            waiter.resume(returning: result)
        }
    }
}

private final class PipeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var finished = false

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func finish() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func waitForFinish(timeout: TimeInterval) -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let done = finished
            let copy = data
            lock.unlock()
            if done {
                return copy
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        lock.lock()
        let copy = data
        lock.unlock()
        return copy
    }

    func string() -> String {
        lock.lock()
        let copy = data
        lock.unlock()
        return String(decoding: copy, as: UTF8.self)
    }

    static func bind(_ pipe: Pipe, to buffer: PipeBuffer) {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                buffer.finish()
            } else {
                buffer.append(chunk)
            }
        }
    }
}
