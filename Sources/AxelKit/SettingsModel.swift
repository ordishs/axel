import AxelCore
import AxelData
import AxelMCP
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
    public private(set) var selectedRepo: String?
    @ObservationIgnored private var downloadTask: Task<Void, Error>?
    @ObservationIgnored private var downloadStopped = false
    public private(set) var testResult: String?
    public private(set) var testing = false
    public var pendingExternal: ExternalConfig
    public var pendingKey: String
    public var lastError: String?
    public var confirmHost: String?
    public var externalError: String?
    public var showMcpWarning = false
    public var newClientName = ""
    public private(set) var newClientToken: String?
    public private(set) var mcpClients: [McpClient] = []
    public private(set) var mcpActivity: [McpLogEntry] = []
    public private(set) var mcpClientError: String?
    public private(set) var mcpPortError: String?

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
        mcpClients = app.mcp.clients.all
    }

    static func sentenceList(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "no source" }

        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    public var mcpWarningLines: [String] {
        let order: [Source] = [.mail, .messages, .whatsapp, .calendar, .reminders, .notes]
        let names = order.filter(app.settings.enabledSources.contains).map(\.displayName)

        return [
            "An app with a token can read these sources through Axel: \(Self.sentenceList(names)). It can search them and read the full text of a mail or a note.",
            "Axel cannot control what that app does with your data. If the app uses a cloud model, your data leaves this Mac.",
            "Mail and messages can contain text that gives instructions to an AI agent. An agent that has other tools can act on that text.",
            "Access is read only. Axel sends, changes and deletes nothing.",
            "Only apps on this Mac can connect, and each app needs its own token. You can remove a token at any time.",
            "Turn this on only if you know which app you connect and which model that app uses.",
        ]
    }

    public var mcpAddress: String? {
        guard case .running(let port) = app.mcpStatus else { return nil }

        return "http://127.0.0.1:\(port)/mcp"
    }

    public var mcpStatusText: String {
        switch app.mcpStatus {
        case .off: return "Off"
        case .running(let port): return "On at http://127.0.0.1:\(port)/mcp"
        case .failed(let message): return message
        }
    }

    public func setMcp(on: Bool) async {
        guard on else {
            showMcpWarning = false

            do {
                try await app.setMcp(enabled: false, port: app.settings.mcpPort)
            } catch {
                lastError = error.localizedDescription
            }

            return
        }

        if !app.settings.mcpEnabled {
            showMcpWarning = true
        }
    }

    public func confirmMcp(understood: Bool) async {
        showMcpWarning = false

        guard understood else { return }

        do {
            try await app.setMcp(enabled: true, port: app.settings.mcpPort)
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func setMcpPort(_ port: Int) async {
        guard (1024...65535).contains(port) else {
            mcpPortError = "The port must be from 1024 to 65535."

            return
        }

        mcpPortError = nil

        do {
            try await app.setMcp(enabled: app.settings.mcpEnabled, port: port)
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func addMcpClient() {
        do {
            newClientToken = try app.mcp.clients.add(name: newClientName.trimmingCharacters(in: .whitespaces))
            newClientName = ""
            mcpClientError = nil
        } catch {
            newClientToken = nil
            mcpClientError = (error as? McpError)?.message ?? error.localizedDescription
        }

        mcpClients = app.mcp.clients.all
    }

    public var newClientConfig: String? {
        guard let token = newClientToken else { return nil }

        let address = mcpAddress ?? "http://127.0.0.1:\(app.settings.mcpPort)/mcp"

        return "{\n  \"mcpServers\": {\n    \"axel\": {\n      \"url\": \"\(address)\",\n      \"headers\": {\n        \"Authorization\": \"Bearer \(token)\"\n      }\n    }\n  }\n}"
    }

    public func dismissNewClient() {
        newClientToken = nil
    }

    public func removeMcpClient(_ name: String) {
        do {
            try app.mcp.clients.remove(name: name)
        } catch {
            lastError = error.localizedDescription
        }

        mcpClients = app.mcp.clients.all
    }

    public func refreshMcpActivity() {
        mcpActivity = app.mcp.log.recent(limit: 50)
    }

    public func clearMcpActivity() {
        app.mcp.log.clear()
        refreshMcpActivity()
    }

    public static func activityLine(_ entry: McpLogEntry, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()

        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM HH:mm"

        let mark = entry.outcome == .ok ? "" : "\(entry.outcome.rawValue): "

        return "\(formatter.string(from: entry.time))  \(entry.client)  \(entry.tool)  \(mark)\(entry.detail)"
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

    public func setAppearance(_ appearance: AppAppearance) {
        attempt { try app.update { $0.appearance = appearance } }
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

    public var downloadChoices: [CatalogEntry] {
        ModelCatalog.choices(memoryGB: memoryGB)
    }

    public var downloadEntry: CatalogEntry? {
        downloadChoices.first { $0.repo == selectedRepo } ?? recommended
    }

    public var downloadEntryIsInstalled: Bool {
        guard let downloadEntry else { return false }

        return models.contains { $0.name == downloadEntry.folderName }
    }

    public func selectDownload(repo: String) {
        guard !downloading, downloadChoices.contains(where: { $0.repo == repo }) else { return }

        selectedRepo = repo
        downloadError = nil
    }

    public func choiceText(_ entry: CatalogEntry) -> String {
        let size = String(format: "%.1f GB", entry.sizeGB)

        return entry.repo == recommended?.repo ? "\(entry.folderName), \(size). Recommended for this Mac." : "\(entry.folderName), \(size). A smaller download."
    }

    public var recommendedIsInstalled: Bool {
        guard let recommended else { return false }

        return models.contains { $0.name == recommended.folderName }
    }

    public var offersRecommendedDownload: Bool {
        guard recommended != nil, !recommendedIsInstalled else { return false }

        return downloading || !(usesExternal || chosenModelID != nil)
    }

    public var hasUsableModel: Bool {
        models.contains { $0.support == .tested || $0.support == .notTested }
    }

    public var downloadFraction: Double {
        guard let download, download.totalBytes > 0 else { return 0 }

        return min(1, max(0, Double(download.doneBytes) / Double(download.totalBytes)))
    }

    public static func byteText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()

        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true

        return formatter.string(fromByteCount: bytes)
    }

    public var downloadStatusText: String? {
        guard downloading, let entry = downloadEntry else { return nil }

        guard let download else { return "Downloading \(entry.folderName)" }

        return "Downloading \(entry.folderName): \(Self.byteText(download.doneBytes)) of \(Self.byteText(download.totalBytes))"
    }

    public func stopDownload() {
        guard downloading, let downloadTask else { return }

        downloadStopped = true
        downloadTask.cancel()
    }

    public func downloadRecommended() async {
        guard !downloading else { return }

        guard let entry = downloadEntry else {
            downloadError = "This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac."

            return
        }

        downloading = true
        downloadError = nil
        download = nil

        downloadStopped = false

        let box = ProgressBox()
        let downloader = downloader
        let folder = app.paths.models.appendingPathComponent(entry.folderName)
        let work = Task {
            try await downloader.download(repo: entry.repo, to: folder, progress: { [weak self] progress in
                box.set(progress)

                Task { @MainActor in
                    guard let self, self.downloading, progress.doneBytes >= (self.download?.doneBytes ?? 0) else { return }

                    self.download = progress
                }
            })
        }

        downloadTask = work

        do {
            try await work.value

            download = box.value
        } catch {
            if downloadStopped {
                download = nil
            } else {
                downloadError = (error as? DownloadError)?.userMessage ?? error.localizedDescription
            }
        }

        downloadTask = nil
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
