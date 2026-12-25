import Foundation

public enum AppError: Error, Equatable, Sendable {
    case invalidName
    case invalidHost
    case invalidUser
    case invalidPort
    case invalidService
    case unreachable
    case keyRejected
    case unknownHostKey(hint: String)
    case localPortInUse(Int)
    case insufficientMemory(String)
    case remote(String)
    case unexpectedFormat
    case timeout
    case busy
    case tunnelClosed
    case studioUnreachable
    case notConfigured
    case supaMissing
}

public enum ServerInstall {
    public static let command =
        "curl -fsSL https://raw.githubusercontent.com/enzo69006/supabar/main/server/install.sh | sudo bash -s -- --yes"
}

extension AppError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidName:
            return "Invalid name. It starts with a lowercase letter, then has at most 30 lowercase letters, digits, or hyphens."
        case .invalidHost:
            return "Invalid host."
        case .invalidUser:
            return "Invalid user."
        case .invalidPort:
            return "Invalid SSH port."
        case .invalidService:
            return "Invalid service name."
        case .unreachable:
            return "Server is unreachable."
        case .keyRejected:
            return "SSH key was rejected. No password is asked: check your key."
        case .unknownHostKey(let hint):
            return "Unknown host key. Connect once from Terminal: \(hint)"
        case .localPortInUse(let port):
            return "Local port \(port) is already in use."
        case .insufficientMemory(let message):
            return message
        case .remote(let message):
            return message
        case .unexpectedFormat:
            return "Unexpected output format."
        case .timeout:
            return "The operation timed out."
        case .busy:
            return "An operation is already running for this instance."
        case .tunnelClosed:
            return "The tunnel closed."
        case .studioUnreachable:
            return "Studio is not responding."
        case .notConfigured:
            return "The connection is not configured."
        case .supaMissing:
            return "supa is not installed on this server. Install it there, then try again:\n\(ServerInstall.command)"
        }
    }
}

public func userFacingMessage(_ error: Error) -> String {
    if let error = error as? AppError, let text = error.errorDescription {
        return text
    }
    return "Unexpected error."
}
