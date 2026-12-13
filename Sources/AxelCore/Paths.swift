import Foundation

public struct AxelPaths: Sendable, Equatable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var standard: AxelPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

        return AxelPaths(root: base.appendingPathComponent("Axel", isDirectory: true))
    }

    public var recipes: URL { root.appendingPathComponent("Recipes", isDirectory: true) }
    public var results: URL { root.appendingPathComponent("Results", isDirectory: true) }
    public var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    public var settingsFile: URL { root.appendingPathComponent("settings.json") }
    public var scheduleFile: URL { root.appendingPathComponent("schedule.json") }
    public var readStateFile: URL { root.appendingPathComponent("read-state.json") }
    public var mcpClientsFile: URL { root.appendingPathComponent("mcp-clients.json") }
    public var mcpLogFile: URL { root.appendingPathComponent("mcp-log.jsonl") }

    public func ensure() throws {
        let manager = FileManager.default

        for folder in [root, recipes, results, models] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
    }
}
