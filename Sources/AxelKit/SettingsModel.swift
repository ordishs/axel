import AxelCore
import AxelData
import Foundation
import Observation

public enum SettingsError: Error, Equatable {
    case needsConfirmation(host: String)
    case invalidAddress

    public var message: String {
        switch self {
        case .needsConfirmation(let host): return "Your mail, messages and calendar text will go to \(host). Axel cannot protect data on another machine."
        case .invalidAddress: return "The address is not valid. An example is http://127.0.0.1:8000/v1."
        }
    }
}

final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: DownloadProgress?

    var value: DownloadProgress? { lock.withLock { latest } }

    func set(_ progress: DownloadProgress) {
        lock.withLock { latest = progress }
    }
}

@MainActor @Observable public final class SettingsModel {
    public private(set) var models: [FoundModel] = []
    public private(set) var permissionItems: [PermissionItem] = []
    public private(set) var download: DownloadProgress?
    public private(set) var downloading = false
    public private(set) var downloadError: String?
    public private(set) var testResult: String?
    public private(set) var testing = false
    public var pendingExternal: ExternalConfig
    public var pendingKey: String
    public var lastError: String?
    public var confirmHost: String?
    public var externalError: String?

    @ObservationIgnored public let app: AppModel
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private let scanner: ModelFolderScanner
    @ObservationIgnored private let downloader: ModelDownloader
    @ObservationIgnored private let permissions: @Sendable (Set<Source>) -> PermissionChecker
    @ObservationIgnored public let memoryGB: Int

    public init(app: AppModel, secrets: SecretStore, scanner: ModelFolderScanner, downloader: ModelDownloader, permissions: @escaping @Sendable (Set<Source>) -> PermissionChecker, memoryGB: Int) {
        self.app = app
        self.secrets = secrets
        self.scanner = scanner
        self.downloader = downloader
        self.permissions = permissions
        self.memoryGB = memoryGB

        if case .external(let config) = app.settings.model {
            pendingExternal = config
        } else {
            pendingExternal = ExternalConfig(address: "http://127.0.0.1:8000/v1", model: "")
        }

        pendingKey = ""
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            lastError = (error as? SecretStoreError)?.message ?? error.localizedDescription
        }
    }

    private var checker: PermissionChecker {
        permissions(app.settings.enabledSources.union(app.settings.contactNames ? [.contacts] : []).subtracting(app.settings.contactNames ? [] : [.contacts]))
    }

    public func loadSavedExternal() {
        if case .external(let config) = app.settings.model {
            pendingExternal = config
        }

        attempt { pendingKey = try secrets.read(ModelFactory.externalKeyName) ?? "" }
    }

    public func refreshPermissions() {
        permissionItems = checker.check()
    }

    public func refresh() async {
        refreshPermissions()
        models = await scanner.scan(ownFolder: app.paths.models, userFolders: app.settings.modelFolders.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    public func isOn(_ source: Source) -> Bool {
        source == .contacts ? app.settings.contactNames : app.settings.enabledSources.contains(source)
    }

    public func setSource(_ source: Source, on: Bool) {
        attempt {
            try app.update { settings in
                if source == .contacts {
                    settings.contactNames = on
                } else if on {
                    settings.enabledSources.insert(source)
                } else {
                    settings.enabledSources.remove(source)
                }
            }
        }

        refreshPermissions()
    }

    public func request(_ permission: Permission) async -> PermissionState {
        let state = await checker.request(permission)

        refreshPermissions()

        return state
    }

    public func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.path

        guard !app.settings.modelFolders.contains(path) else { return }

        attempt { try app.update { $0.modelFolders.append(path) } }
    }

    public func removeFolder(_ path: String) {
        attempt { try app.update { $0.modelFolders.removeAll { $0 == path } } }
    }

    public var chosenModelID: String? {
        guard case .builtIn(let folder) = app.settings.model else { return nil }

        if let folder {
            return models.first { $0.url.path == folder }?.id
        }

        return ModelCatalog.preferred(models, memoryGB: memoryGB)?.id
    }

    public var usesExternal: Bool {
        if case .external = app.settings.model { return true }

        return false
    }

    public func chooseBuiltIn(_ model: FoundModel) {
        if case .notSupported = model.support { return }

        attempt { try app.update { $0.model = .builtIn(folder: model.url.path) } }
    }

    public func useBuiltIn() {
        guard usesExternal else { return }

        attempt { try app.update { $0.model = .builtIn(folder: nil) } }
    }

    public var pendingPrivacy: PrivacyState {
        PrivacyState.of(.external(pendingExternal))
    }

    public var needsRemoteConfirmation: Bool {
        pendingPrivacy != .local
    }

    public func saveExternal(confirmedRemote: Bool) throws {
        let address = pendingExternal.address.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let host = PrivacyState.host(ofAddress: address), !host.isEmpty, URL(string: address)?.scheme?.hasPrefix("http") == true else {
            throw SettingsError.invalidAddress
        }

        if case .remote(let remote) = pendingPrivacy, !confirmedRemote {
            throw SettingsError.needsConfirmation(host: remote)
        }

        var config = pendingExternal

        config.address = address
        config.model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)

        try secrets.write(ModelFactory.externalKeyName, pendingKey.isEmpty ? nil : pendingKey)
        try app.update { $0.model = .external(config) }

        pendingExternal = config
    }

    public func requestSaveExternal(confirmed: Bool) {
        externalError = nil
        confirmHost = nil

        do {
            try saveExternal(confirmedRemote: confirmed)
        } catch SettingsError.needsConfirmation(let host) {
            confirmHost = host
        } catch {
            externalError = (error as? SettingsError)?.message ?? (error as? SecretStoreError)?.message ?? error.localizedDescription
        }
    }

    public func testExternal() async {
        testing = true
        testResult = nil

        do {
            let reply = try await ExternalModel(config: pendingExternal, key: pendingKey.isEmpty ? nil : pendingKey, timeout: 60).test()

            testResult = "The model answered: \(reply)"
        } catch {
            testResult = (error as? ModelError)?.userMessage ?? error.localizedDescription
        }

        testing = false
    }

    public var recommended: CatalogEntry? {
        ModelCatalog.recommended(memoryGB: memoryGB)
    }

    public var recommendedIsInstalled: Bool {
        guard let recommended else { return false }

        return models.contains { $0.name == recommended.folderName }
    }

    public var hasUsableModel: Bool {
        models.contains { $0.support == .tested || $0.support == .notTested }
    }

    public func downloadRecommended() async {
        guard !downloading else { return }

        guard let entry = recommended else {
            downloadError = "This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac."

            return
        }

        downloading = true
        downloadError = nil
        download = nil

        let box = ProgressBox()

        do {
            try await downloader.download(repo: entry.repo, to: app.paths.models.appendingPathComponent(entry.folderName), progress: { [weak self] progress in
                box.set(progress)

                Task { @MainActor in
                    guard let self, self.downloading, progress.doneBytes >= (self.download?.doneBytes ?? 0) else { return }

                    self.download = progress
                }
            })

            download = box.value
        } catch {
            downloadError = (error as? DownloadError)?.userMessage ?? error.localizedDescription
        }

        downloading = false
        await refresh()
    }

    public func setRetention(days: Int) {
        attempt { try app.update { $0.retentionDays = min(max(days, 1), 365) } }
    }

    public var loginItemEnabled: Bool {
        app.loginItemEnabled
    }

    public func setLoginItem(_ on: Bool) {
        app.setLoginItem(on)
    }
}
