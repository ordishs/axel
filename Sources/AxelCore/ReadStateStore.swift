import Foundation

public struct ReadStateStore: Sendable {
    let paths: AxelPaths

    public init(paths: AxelPaths) {
        self.paths = paths
    }

    private func load() -> [String: [String: Date]] {
        guard let data = try? Data(contentsOf: paths.readStateFile) else { return [:] }

        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .iso8601

        return (try? decoder.decode([String: [String: Date]].self, from: data)) ?? [:]
    }

    private func save(_ state: [String: [String: Date]]) throws {
        let encoder = JSONEncoder()

        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        try paths.ensure()
        try PrivateFile.write(try encoder.encode(state), to: paths.readStateFile)
    }

    public func times(for recipeID: String) throws -> [String: Date] {
        load()[recipeID] ?? [:]
    }

    public func record(recipeID: String, times: [String: Date], keep: Set<String>) throws {
        var state = load()
        var known = (state[recipeID] ?? [:]).filter { keep.contains($0.key) }

        for (name, time) in times where keep.contains(name) {
            known[name] = time
        }

        state[recipeID] = known.isEmpty ? nil : known

        try save(state)
    }

    public func remove(recipeID: String) throws {
        var state = load()

        guard state.removeValue(forKey: recipeID) != nil else { return }

        try save(state)
    }
}
