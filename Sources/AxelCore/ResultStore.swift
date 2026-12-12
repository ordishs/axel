import Foundation

enum PrivateFile {
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct StoredResult: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var outcome: RunOutcome
    public var unread: Bool

    public init(id: String, outcome: RunOutcome, unread: Bool) {
        self.id = id
        self.outcome = outcome
        self.unread = unread
    }
}

public struct ResultStoreError: Error, Equatable {
    public var message: String
}

public final class ResultStore: @unchecked Sendable {
    private let paths: AxelPaths
    private let lock = NSLock()

    public init(paths: AxelPaths) {
        self.paths = paths
    }

    private func file(_ id: String) throws -> URL {
        guard id.range(of: #"^\d{8}-\d{6}-[0-9a-f]{8}$"#, options: .regularExpression) != nil else {
            throw ResultStoreError(message: "\"\(id)\" is not the id of a result.")
        }

        return paths.results.appendingPathComponent(id + ".json")
    }

    private func write(_ result: StoredResult) throws {
        let encoder = JSONEncoder()

        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        try PrivateFile.write(try encoder.encode(result), to: try file(result.id))
    }

    private func read() throws -> [StoredResult] {
        try paths.ensure()

        let files = try FileManager.default.contentsOfDirectory(at: paths.results, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        let results = files.compactMap { url -> StoredResult? in
            guard let data = try? Data(contentsOf: url), let result = try? JSONDecoder().decode(StoredResult.self, from: data) else { return nil }

            return result.id == url.deletingPathExtension().lastPathComponent ? result : nil
        }

        return results.sorted { left, right in
            left.outcome.started == right.outcome.started ? left.id > right.id : left.outcome.started > right.outcome.started
        }
    }

    public func save(_ outcome: RunOutcome) throws -> StoredResult {
        try lock.withLock {
            try paths.ensure()

            let formatter = DateFormatter()

            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyyMMdd-HHmmss"

            let random = String(format: "%08x", UInt32.random(in: 0...UInt32.max))
            let result = StoredResult(id: formatter.string(from: outcome.started) + "-" + random, outcome: outcome, unread: true)

            try write(result)

            return result
        }
    }

    public func all() throws -> [StoredResult] {
        try lock.withLock { try read() }
    }

    public func results(forRecipe name: String) throws -> [StoredResult] {
        try all().filter { $0.outcome.recipeName == name }
    }

    public func markRead(id: String) throws {
        try lock.withLock {
            let url = try file(id)
            var result = try JSONDecoder().decode(StoredResult.self, from: try Data(contentsOf: url))

            guard result.unread else { return }

            result.unread = false

            try write(result)
        }
    }

    public func unreadCount() throws -> Int {
        try all().filter(\.unread).count
    }

    public func purge(olderThanDays days: Int, now: Date) throws -> Int {
        try lock.withLock {
            let limit = now.addingTimeInterval(-Double(days) * 86400)
            let old = try read().filter { $0.outcome.started < limit }

            for result in old {
                try FileManager.default.removeItem(at: try file(result.id))
            }

            return old.count
        }
    }
}
