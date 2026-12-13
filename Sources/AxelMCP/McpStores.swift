import CryptoKit
import Foundation
import Security

public struct McpError: Error, Equatable, Sendable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }
}

public struct McpClient: Codable, Equatable, Sendable {
    public var name: String
    public var tokenHash: String
    public var created: Date

    public init(name: String, tokenHash: String, created: Date) {
        self.name = name
        self.tokenHash = tokenHash
        self.created = created
    }
}

enum McpFile {
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public final class McpClientStore: @unchecked Sendable {
    public static let maxNameLength = 40
    public static let nameRule = "A client name has 1 to 40 characters: letters, digits, space, dot, dash or underscore. It starts with a letter or a digit."

    private let lock = NSLock()
    private let url: URL?
    private var items: [McpClient]

    public init(url: URL?) {
        self.url = url

        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .iso8601

        if let url, let data = try? Data(contentsOf: url), let found = try? decoder.decode([McpClient].self, from: data) {
            items = found
        } else {
            items = []
        }
    }

    public var all: [McpClient] {
        lock.withLock { items }
    }

    public static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func newToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)

        guard status == errSecSuccess else {
            throw McpError("Axel could not make a random token (status \(status)).")
        }

        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = left.count ^ right.count

        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0

            difference |= Int(a ^ b)
        }

        return difference == 0
    }

    private func save() throws {
        guard let url else { return }

        let encoder = JSONEncoder()

        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        try McpFile.write(try encoder.encode(items), to: url)
    }

    public func add(name: String, now: Date = Date()) throws -> String {
        let pattern = "^[A-Za-z0-9][A-Za-z0-9 ._-]{0,\(Self.maxNameLength - 1)}$"

        guard name.range(of: pattern, options: .regularExpression) != nil, name == name.trimmingCharacters(in: .whitespaces) else {
            throw McpError(Self.nameRule)
        }

        let token = try Self.newToken()

        try lock.withLock {
            guard !items.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw McpError("A client named \(name) already exists.")
            }

            items.append(McpClient(name: name, tokenHash: Self.hash(token), created: now))

            do {
                try save()
            } catch {
                items.removeLast()

                throw error
            }
        }

        return token
    }

    public func remove(name: String) throws {
        try lock.withLock {
            items.removeAll { $0.name == name }

            try save()
        }
    }

    public func authenticate(_ token: String) -> McpClient? {
        guard !token.isEmpty else { return nil }

        let presented = Self.hash(token)

        return lock.withLock {
            var found: McpClient?

            for client in items where Self.constantTimeEqual(client.tokenHash, presented) {
                found = client
            }

            return found
        }
    }
}

public enum McpOutcome: String, Codable, Equatable, Sendable {
    case ok, error, blocked
}

public struct McpLogEntry: Codable, Equatable, Sendable {
    public var time: Date
    public var client: String
    public var tool: String
    public var arguments: String
    public var outcome: McpOutcome
    public var detail: String

    public init(time: Date, client: String, tool: String, arguments: String, outcome: McpOutcome, detail: String) {
        self.time = time
        self.client = client
        self.tool = tool
        self.arguments = arguments
        self.outcome = outcome
        self.detail = detail
    }
}

public final class McpLog: @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL?
    private let keep: Int
    private var lines = 0

    public init(url: URL?, keep: Int = 1000) {
        self.url = url
        self.keep = keep

        lines = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.split(separator: "\n").count ?? 0
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()

        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]

        return encoder
    }

    private func entries() -> [McpLogEntry] {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }

        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .secondsSince1970

        return text.split(separator: "\n").compactMap { try? decoder.decode(McpLogEntry.self, from: Data($0.utf8)) }
    }

    public func record(_ entry: McpLogEntry) {
        guard let url, var line = try? Self.encoder().encode(entry) else { return }

        line.append(0x0A)

        lock.withLock {
            if lines >= keep * 2 {
                let kept = entries().suffix(keep)
                let data = kept.compactMap { try? Self.encoder().encode($0) }.reduce(into: Data()) { $0.append($1); $0.append(0x0A) }

                try? McpFile.write(data, to: url)
                lines = kept.count
            }

            if !FileManager.default.fileExists(atPath: url.path) {
                try? McpFile.write(Data(), to: url)
            }

            guard let handle = try? FileHandle(forWritingTo: url) else { return }

            defer { try? handle.close() }

            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            lines += 1
        }
    }

    public func recent(limit: Int) -> [McpLogEntry] {
        lock.withLock { Array(entries().suffix(keep).reversed().prefix(limit)) }
    }

    public func clear() {
        guard let url else { return }

        lock.withLock {
            try? McpFile.write(Data(), to: url)
            lines = 0
        }
    }
}
