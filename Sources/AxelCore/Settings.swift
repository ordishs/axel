import AxelData
import Foundation

public struct ExternalConfig: Codable, Equatable, Sendable {
    public var address: String
    public var model: String
    public var contextTokens: Int

    public init(address: String, model: String, contextTokens: Int = 32000) {
        self.address = address
        self.model = model
        self.contextTokens = contextTokens
    }
}

public enum ModelChoice: Codable, Equatable, Sendable {
    case builtIn(folder: String?)
    case external(ExternalConfig)
}

public enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

public struct Settings: Codable, Equatable, Sendable {
    public var enabledSources: Set<Source>
    public var appearance: AppAppearance = .system
    public var contactNames: Bool
    public var model: ModelChoice
    public var modelFolders: [String]
    public var retentionDays: Int
    public var idleUnloadSeconds: Int
    public var onboardingDone: Bool
    public var mcpEnabled: Bool
    public var mcpPort: Int

    public static let defaultMcpPort = 7823

    public init(enabledSources: Set<Source>, contactNames: Bool, model: ModelChoice, modelFolders: [String], retentionDays: Int, idleUnloadSeconds: Int, onboardingDone: Bool, mcpEnabled: Bool = false, mcpPort: Int = Settings.defaultMcpPort) {
        self.enabledSources = enabledSources
        self.contactNames = contactNames
        self.model = model
        self.modelFolders = modelFolders
        self.retentionDays = retentionDays
        self.idleUnloadSeconds = idleUnloadSeconds
        self.onboardingDone = onboardingDone
        self.mcpEnabled = mcpEnabled
        self.mcpPort = mcpPort
    }

    public static let initial = Settings(
        enabledSources: [.mail, .calendar, .reminders, .messages],
        contactNames: false,
        model: .builtIn(folder: nil),
        modelFolders: [],
        retentionDays: 30,
        idleUnloadSeconds: 300,
        onboardingDone: false
    )

    enum CodingKeys: String, CodingKey {
        case appearance, enabledSources, contactNames, model, modelFolders, retentionDays, idleUnloadSeconds, onboardingDone, mcpEnabled, mcpPort
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let initial = Settings.initial

        appearance = try values.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .system
        enabledSources = try values.decodeIfPresent(Set<Source>.self, forKey: .enabledSources) ?? initial.enabledSources
        contactNames = try values.decodeIfPresent(Bool.self, forKey: .contactNames) ?? initial.contactNames
        model = try values.decodeIfPresent(ModelChoice.self, forKey: .model) ?? initial.model
        modelFolders = try values.decodeIfPresent([String].self, forKey: .modelFolders) ?? initial.modelFolders
        retentionDays = try values.decodeIfPresent(Int.self, forKey: .retentionDays) ?? initial.retentionDays
        idleUnloadSeconds = try values.decodeIfPresent(Int.self, forKey: .idleUnloadSeconds) ?? initial.idleUnloadSeconds
        onboardingDone = try values.decodeIfPresent(Bool.self, forKey: .onboardingDone) ?? initial.onboardingDone
        mcpEnabled = try values.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? initial.mcpEnabled
        mcpPort = try values.decodeIfPresent(Int.self, forKey: .mcpPort) ?? initial.mcpPort
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let paths: AxelPaths

    public init(paths: AxelPaths) {
        self.paths = paths
    }

    public func load() -> Settings {
        guard let data = try? Data(contentsOf: paths.settingsFile), let settings = try? JSONDecoder().decode(Settings.self, from: data) else {
            return .initial
        }

        return settings
    }

    public func save(_ settings: Settings) throws {
        try paths.ensure()

        let encoder = JSONEncoder()

        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        try PrivateFile.write(try encoder.encode(settings), to: paths.settingsFile)
    }
}
