import Foundation

public enum Validation {
    public static func normalize(_ settings: ConnectionSettings) -> ConnectionSettings {
        ConnectionSettings(
            host: settings.host.trimmingCharacters(in: .whitespacesAndNewlines),
            user: settings.user.trimmingCharacters(in: .whitespacesAndNewlines),
            port: settings.port
        )
    }

    public static func validate(_ settings: ConnectionSettings) throws {
        try validateHost(settings.host)
        try validateUser(settings.user)
        try validatePort(settings.port)
    }

    public static func validateName(_ name: String) throws {
        if !isValidName(name) {
            throw AppError.invalidName
        }
    }

    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"\A[a-z][a-z0-9-]{0,30}\z"#, options: .regularExpression) != nil
    }

    public static func validateHost(_ host: String) throws {
        if host.isEmpty || host.hasPrefix("-") {
            throw AppError.invalidHost
        }
        let pattern = #"\A[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?\z"#
        if host.range(of: pattern, options: .regularExpression) == nil {
            throw AppError.invalidHost
        }
    }

    public static func validateUser(_ user: String) throws {
        if user.isEmpty || user.hasPrefix("-") {
            throw AppError.invalidUser
        }
        let pattern = #"\A[A-Za-z0-9_][A-Za-z0-9._-]{0,31}\z"#
        if user.range(of: pattern, options: .regularExpression) == nil {
            throw AppError.invalidUser
        }
    }

    public static func validatePort(_ port: Int) throws {
        if !(1...65535).contains(port) {
            throw AppError.invalidPort
        }
    }

    public static func validateService(_ service: String) throws {
        if service.hasPrefix("-") {
            throw AppError.invalidService
        }
        let pattern = #"\A[A-Za-z0-9_-]{1,64}\z"#
        if service.range(of: pattern, options: .regularExpression) == nil {
            throw AppError.invalidService
        }
    }
}
