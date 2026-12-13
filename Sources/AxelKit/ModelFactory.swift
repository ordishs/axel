import AxelCore
import AxelData
import AxelMLX
import Foundation

public struct ModelFactory: Sendable {
    public static let externalKeyName = "external-key"

    final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var models: [String: BuiltInModel] = [:]

        func model(folder: URL, idleUnloadSeconds: Int) -> BuiltInModel {
            lock.withLock {
                let key = "\(folder.path)|\(idleUnloadSeconds)"

                if let found = models[key] { return found }

                let profile = ModelCatalog.profile(forFolderName: folder.lastPathComponent) ?? .untested
                let model = BuiltInModel(folder: folder, profile: profile, idleUnloadSeconds: idleUnloadSeconds)

                models[key] = model

                return model
            }
        }
    }

    let paths: AxelPaths
    let secrets: SecretStore
    let memoryGB: Int
    let cache = Cache()

    public static var physicalMemoryGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    }

    public init(paths: AxelPaths, secrets: SecretStore, memoryGB: Int = ModelFactory.physicalMemoryGB) {
        self.paths = paths
        self.secrets = secrets
        self.memoryGB = memoryGB
    }

    public static var scanner: ModelFolderScanner {
        ModelFolderScanner(supportsType: { await BuiltInModel.supports(modelType: $0) })
    }

    public func models(_ settings: Settings) async -> [FoundModel] {
        await Self.scanner.scan(ownFolder: paths.models, userFolders: settings.modelFolders.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    public func make(_ settings: Settings) async throws -> LanguageModel {
        switch settings.model {
        case .external(let config):
            return ExternalModel(config: config, key: try secrets.read(Self.externalKeyName))
        case .builtIn(let folder?):
            return cache.model(folder: URL(fileURLWithPath: folder, isDirectory: true), idleUnloadSeconds: settings.idleUnloadSeconds)
        case .builtIn(nil):
            guard let found = ModelCatalog.preferred(await models(settings), memoryGB: memoryGB) else {
                throw ModelError.noModel
            }

            return cache.model(folder: found.url, idleUnloadSeconds: settings.idleUnloadSeconds)
        }
    }
}

public struct SwitchedData: DataReading {
    private let plain = LiveData(contactNames: false)
    private let named = LiveData(contactNames: true)
    private let settings: SettingsStore

    public init(settings: SettingsStore) {
        self.settings = settings
    }

    private var current: LiveData {
        settings.load().contactNames ? named : plain
    }

    public func mail(_ query: MailQuery) async throws -> [MailItem] {
        try await current.mail(query)
    }

    public func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        try await current.messages(sinceHours: sinceHours, limit: limit)
    }

    public func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        try await current.whatsapp(sinceHours: sinceHours, limit: limit)
    }

    public func events(in interval: DateInterval) async throws -> [CalendarEvent] {
        try await current.events(in: interval)
    }

    public func reminders(dueBefore: Date?) async throws -> [Reminder] {
        try await current.reminders(dueBefore: dueBefore)
    }

    public func notes(query: String, limit: Int) async throws -> [NoteHit] {
        try await current.notes(query: query, limit: limit)
    }

    public func mailMessage(id: Int, maxChars: Int) async throws -> MailMessage? {
        try await current.mailMessage(id: id, maxChars: maxChars)
    }

    public func note(id: String, maxChars: Int) async throws -> Note? {
        try await current.note(id: id, maxChars: maxChars)
    }

    public func searchMessages(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        try await current.searchMessages(query: query, sinceDays: sinceDays, limit: limit)
    }

    public func searchWhatsapp(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        try await current.searchWhatsapp(query: query, sinceDays: sinceDays, limit: limit)
    }
}
