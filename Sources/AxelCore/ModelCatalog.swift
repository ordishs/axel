import Foundation

public struct ModelProfile: Equatable, Sendable {
    public var thinking: Bool
    public var temperature: Double
    public var maxOutputTokens: Int
    public var contextTokens: Int

    public init(thinking: Bool, temperature: Double, maxOutputTokens: Int, contextTokens: Int) {
        self.thinking = thinking
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.contextTokens = contextTokens
    }

    public static let untested = ModelProfile(thinking: false, temperature: 0.6, maxOutputTokens: 4000, contextTokens: 16000)
}

public struct CatalogEntry: Equatable, Sendable {
    public var repo: String
    public var folderName: String
    public var sizeGB: Double
    public var minMemoryGB: Int
    public var profile: ModelProfile

    public init(repo: String, sizeGB: Double, minMemoryGB: Int, profile: ModelProfile) {
        self.repo = repo
        self.folderName = repo.split(separator: "/").last.map(String.init) ?? repo
        self.sizeGB = sizeGB
        self.minMemoryGB = minMemoryGB
        self.profile = profile
    }
}

public enum ModelCatalog {
    public static let entries = [
        CatalogEntry(repo: "mlx-community/Qwen3.5-9B-MLX-4bit", sizeGB: 6.0, minMemoryGB: 16, profile: ModelProfile(thinking: false, temperature: 0.6, maxOutputTokens: 4000, contextTokens: 24000)),
        CatalogEntry(repo: "mlx-community/Qwen3.6-35B-A3B-4bit", sizeGB: 20.4, minMemoryGB: 48, profile: ModelProfile(thinking: false, temperature: 0.6, maxOutputTokens: 4000, contextTokens: 64000)),
    ]

    public static func choices(memoryGB: Int) -> [CatalogEntry] {
        entries.filter { $0.minMemoryGB <= memoryGB }.sorted { $0.minMemoryGB > $1.minMemoryGB }
    }

    public static func recommended(memoryGB: Int) -> CatalogEntry? {
        choices(memoryGB: memoryGB).first
    }

    public static func preferred(_ models: [FoundModel], memoryGB: Int) -> FoundModel? {
        let known = models.compactMap { model -> (model: FoundModel, entry: CatalogEntry)? in
            guard model.support == .tested, let entry = entries.first(where: { $0.folderName == model.name }) else { return nil }

            return (model, entry)
        }

        let fits = known.filter { $0.entry.minMemoryGB <= memoryGB }

        return fits.max { $0.entry.minMemoryGB < $1.entry.minMemoryGB }?.model ?? known.min { $0.entry.minMemoryGB < $1.entry.minMemoryGB }?.model
    }

    public static func profile(forFolderName name: String) -> ModelProfile? {
        entries.first { $0.folderName == name }?.profile
    }
}
