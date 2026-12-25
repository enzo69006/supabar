import Foundation

public enum SupaParser {
    public static func parseList(_ raw: String) throws -> [Instance] {
        let lines = nonemptyLines(raw)
        guard let headerIndex = lines.firstIndex(where: isHeader) else {
            throw AppError.unexpectedFormat
        }
        var instances: [Instance] = []
        for line in lines.dropFirst(headerIndex + 1) {
            instances.append(try parseInstanceLine(line))
        }
        return instances
    }

    public static func parseFree(_ raw: String) throws -> ServerMemory {
        let lines = nonemptyLines(raw)
        guard let header = lines.first(where: { $0.contains("total") && $0.contains("available") }) else {
            throw AppError.unexpectedFormat
        }
        let columns = tokens(header)
        guard let freeIndex = columns.firstIndex(of: "free"),
              let availableIndex = columns.firstIndex(of: "available")
        else {
            throw AppError.unexpectedFormat
        }
        guard let memory = lines.first(where: { $0.hasPrefix("Mem:") }),
              let swap = lines.first(where: { $0.hasPrefix("Swap:") })
        else {
            throw AppError.unexpectedFormat
        }
        let memoryTokens = tokens(memory)
        let swapTokens = tokens(swap)
        let ramIndex = availableIndex + 1
        let swapIndex = freeIndex + 1
        guard ramIndex < memoryTokens.count,
              swapIndex < swapTokens.count,
              let ram = Int(memoryTokens[ramIndex]),
              let swapFree = Int(swapTokens[swapIndex]),
              ram >= 0,
              swapFree >= 0
        else {
            throw AppError.unexpectedFormat
        }
        return ServerMemory(ramAvailableMo: ram, swapFreeMo: swapFree)
    }

    public static func parseInfo(_ raw: String, expectedName: String) throws -> InstanceInfo {
        var values: [String: String] = [:]
        for line in nonemptyLines(raw) {
            guard let field = infoField(line), values[field.key] == nil else {
                continue
            }
            values[field.key] = field.value
        }
        guard let name = values["Instance"],
              name == expectedName,
              let apiURL = values["URL API + Studio"] ?? values["API and Studio URL"],
              let login = values["Studio login"],
              let anon = values["ANON_KEY"],
              let service = values["SERVICE_ROLE_KEY"],
              let postgres = values["Postgres"]
        else {
            throw AppError.unexpectedFormat
        }
        let parts = login.split(separator: " / ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else {
            throw AppError.unexpectedFormat
        }
        let studioUser = parts[0].trimmingCharacters(in: .whitespaces)
        let studioPassword = parts[1].trimmingCharacters(in: .whitespaces)
        if name.isEmpty || apiURL.isEmpty || studioUser.isEmpty || studioPassword.isEmpty
            || anon.isEmpty || service.isEmpty || postgres.isEmpty
        {
            throw AppError.unexpectedFormat
        }
        return InstanceInfo(
            name: name,
            apiURL: apiURL,
            studioUser: studioUser,
            studioPassword: studioPassword,
            anonKey: anon,
            serviceRoleKey: service,
            postgresURL: postgres,
            directory: values["Dossier"] ?? values["Directory"] ?? ""
        )
    }

    private static func nonemptyLines(_ raw: String) -> [String] {
        raw.split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func tokens(_ line: String) -> [String] {
        line.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func isHeader(_ line: String) -> Bool {
        let columns = tokens(line)
        return (columns.contains("NOM") || columns.contains("NAME"))
            && (columns.contains("ÉTAT") || columns.contains("ETAT") || columns.contains("STATE"))
            && columns.contains("API")
            && columns.contains("DB")
            && columns.contains("RAM")
    }

    private static func parseInstanceLine(_ line: String) throws -> Instance {
        let (withoutRAM, ramText) = try peel(#"(\d+)\s+(?:Mo|MB)\s*$"#, from: line)
        let (withoutDB, dbText) = try peel(#"(\d+)\s*$"#, from: withoutRAM)
        let (left, apiText) = try peel(#"(\d+)\s*$"#, from: withoutDB)
        guard let ram = Int(ramText), let db = Int(dbText), let api = Int(apiText), ram >= 0 else {
            throw AppError.unexpectedFormat
        }
        if (try? Validation.validatePort(api)) == nil || (try? Validation.validatePort(db)) == nil {
            throw AppError.unexpectedFormat
        }
        let pieces = left.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let namePart = pieces.first else {
            throw AppError.unexpectedFormat
        }
        let name = String(namePart)
        guard Validation.isValidName(name), pieces.count == 2 else {
            throw AppError.unexpectedFormat
        }
        let stateText = pieces[1].trimmingCharacters(in: .whitespaces)
        if stateText.isEmpty {
            throw AppError.unexpectedFormat
        }
        return Instance(
            name: name,
            state: parseState(stateText),
            apiPort: api,
            dbPort: db,
            ramMo: ram
        )
    }

    private static func peel(_ pattern: String, from text: String) throws -> (String, String) {
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text),
              let capture = Range(match.range(at: 1), in: text)
        else {
            throw AppError.unexpectedFormat
        }
        let value = String(text[capture])
        let rest = String(text[..<whole.lowerBound]).trimmingCharacters(in: .whitespaces)
        return (rest, value)
    }

    private static func parseState(_ text: String) -> InstanceState {
        if text == "arrêté" || text == "stopped" {
            return .stopped
        }
        guard let regex = try? NSRegularExpression(pattern: #"^(?:actif|running) \((\d+)/(\d+)\)$"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let readyRange = Range(match.range(at: 1), in: text),
              let totalRange = Range(match.range(at: 2), in: text),
              let ready = Int(text[readyRange]),
              let total = Int(text[totalRange])
        else {
            return .other(text)
        }
        return .running(ready: ready, total: total)
    }

    private static func infoField(_ line: String) -> (key: String, value: String)? {
        guard let regex = try? NSRegularExpression(pattern: #"^(.+?)\s{2,}(\S.*)$"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let keyRange = Range(match.range(at: 1), in: line),
              let valueRange = Range(match.range(at: 2), in: line)
        else {
            return nil
        }
        let key = String(line[keyRange]).trimmingCharacters(in: .whitespaces)
        let value = String(line[valueRange]).trimmingCharacters(in: .whitespaces)
        if key.isEmpty || value.isEmpty {
            return nil
        }
        return (key, value)
    }
}
