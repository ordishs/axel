import AppKit
import AxelCore
import AxelData
import AxelMCP
import Foundation
import Observation

@MainActor @Observable public final class AppModel {
    public private(set) var recipes: [RecipeFile] = []
    public private(set) var results: [StoredResult] = []
    public private(set) var settings: Settings = .initial
    public private(set) var activeRecipeID: String?
    public private(set) var unreadCount = 0
    public private(set) var notificationStatus: NotificationStatus = .notAsked
    public private(set) var privacy: PrivacyState = .local
    public private(set) var mcpStatus: McpStatus = .off
    public private(set) var openRequests = 0
    public private(set) var started = false
    public var focusedResultID: String?
    public var lastError: String?

    @ObservationIgnored public let paths: AxelPaths
    @ObservationIgnored public let mcp: McpService
    @ObservationIgnored private let data: DataReading
    @ObservationIgnored private let modelFor: @Sendable (Settings) async throws -> LanguageModel
    @ObservationIgnored private let notifier: Notifying
    @ObservationIgnored private let loginItem: LoginItemControlling
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private let recipeStore: RecipeStore
    @ObservationIgnored private let resultStore: ResultStore
    @ObservationIgnored private let readState: ReadStateStore
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private var scheduler: Scheduler?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    public init(paths: AxelPaths, data: DataReading, modelFor: @escaping @Sendable (Settings) async throws -> LanguageModel, notifier: Notifying, loginItem: LoginItemControlling, clock: Clock = SystemClock()) {
        self.paths = paths
        self.data = data
        self.modelFor = modelFor
        self.notifier = notifier
        self.loginItem = loginItem
        self.clock = clock
        recipeStore = RecipeStore(paths: paths)
        resultStore = ResultStore(paths: paths)
        readState = ReadStateStore(paths: paths)
        settingsStore = SettingsStore(paths: paths)
        mcp = McpService(paths: paths, data: data, clock: clock)
    }

    public var privacyNotice: (text: String, warning: Bool) {
        privacy.notice(mcpOn: settings.mcpEnabled)
    }

    public var footerText: String? {
        privacyNotice.warning ? nil : privacyNotice.text
    }

    public func setMcp(enabled: Bool, port: Int) async throws {
        try update {
            $0.mcpEnabled = enabled
            $0.mcpPort = port
        }

        mcpStatus = await mcp.apply(enabled: enabled, port: port)
    }

    public func stopMcp() async {
        mcp.stop()
        mcpStatus = .off
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            lastError = (error as? RecipeStoreError)?.message ?? error.localizedDescription
        }
    }

    public func start() async {
        let firstStart = !FileManager.default.fileExists(atPath: paths.settingsFile.path)

        attempt { try paths.ensure() }
        settings = settingsStore.load()
        privacy = PrivacyState.of(settings.model)
        mcp.setSources(settings.enabledSources)
        mcpStatus = await mcp.apply(enabled: settings.mcpEnabled, port: settings.mcpPort)

        if firstStart {
            attempt {
                try StarterRecipes.installIfEmpty(recipeStore)
                try settingsStore.save(settings)
            }
        }

        attempt { _ = try resultStore.purge(olderThanDays: settings.retentionDays, now: clock.now) }

        scheduler = Scheduler(paths: paths, clock: clock, calendar: .current, run: { [weak self] recipe in
            await self?.execute(recipe)
        })

        recipes = recipeStore.load(enabled: settings.enabledSources)
        refreshResults()
        started = true

        if settings.onboardingDone {
            await notifier.requestPermission()
        }

        await refreshNotificationStatus()

        await tick()

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    await self?.tick()
                }
            }
        }
    }

    private func syncScheduler() async {
        let valid = recipes.compactMap { file -> (id: String, recipe: Recipe)? in
            guard let recipe = file.recipe, file.problems.isEmpty else { return nil }

            return (file.id, recipe)
        }

        await scheduler?.setRecipes(valid)
    }

    public func tick() async {
        await syncScheduler()
        await scheduler?.tick()
        armTimer()
    }

    private func armTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            guard let self, let next = await self.scheduler?.nextFire() else { return }

            let wait = min(max(1, next.timeIntervalSince(self.clock.now)), 300)

            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))

            guard !Task.isCancelled else { return }

            await self.tick()
        }
    }

    private func refreshResults() {
        attempt {
            results = try resultStore.all()
            unreadCount = results.filter(\.unread).count
        }
    }

    public func reload() {
        recipes = recipeStore.load(enabled: settings.enabledSources)
        refreshResults()

        Task {
            await syncScheduler()
            armTimer()
        }
    }

    private func failed(_ recipe: Recipe, _ message: String) -> RunOutcome {
        RunOutcome(recipeName: recipe.name, started: clock.now, seconds: 0, state: .failed, text: "", failure: message, modelName: "")
    }

    private func produce(_ recipe: Recipe) async -> RunOutcome {
        if let problem = RecipeValidator.problems(recipe, enabled: settings.enabledSources).first {
            return failed(recipe, "The recipe has a problem. " + (problem.step.map { "Step \($0 + 1): " } ?? "") + problem.message)
        }

        let model: LanguageModel

        do {
            model = try await modelFor(settings)
        } catch {
            return failed(recipe, (error as? ModelError)?.userMessage ?? error.localizedDescription)
        }

        let id = recipes.first { $0.recipe == recipe }?.id
        let last = id.flatMap { try? readState.times(for: $0) } ?? [:]
        let outcome = await RecipeRunner(data: data, model: model, clock: clock).run(recipe, lastReads: last)

        if let id {
            remember(recipe, id, outcome)
        }

        return outcome
    }

    private func remember(_ recipe: Recipe, _ id: String, _ outcome: RunOutcome) {
        guard outcome.state != .failed else { return }

        var names: Set<String> = []

        for step in recipe.steps {
            if case .read(let action, let name) = step, action.usesLastRun {
                names.insert(name)
            }
        }

        guard !names.isEmpty else { return }

        var times: [String: Date] = [:]

        for name in names where outcome.steps.contains(where: { $0.kind == "read" && $0.name == name && $0.problem == nil }) {
            times[name] = outcome.started
        }

        attempt { try readState.record(recipeID: id, times: times, keep: names) }
    }

    private func record(_ outcome: RunOutcome) async {
        do {
            let saved = try resultStore.save(outcome)

            _ = try resultStore.purge(olderThanDays: settings.retentionDays, now: clock.now)
            refreshResults()

            let body = outcome.state == .failed ? "Failed: \(outcome.failure ?? "")" : String(Presentation.plain(outcome.text).prefix(200))

            await notifier.post(title: outcome.recipeName, body: body, resultID: saved.id)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func execute(_ recipe: Recipe) async {
        activeRecipeID = recipes.first { $0.recipe == recipe }?.id

        let outcome = await produce(recipe)

        activeRecipeID = nil
        await record(outcome)
    }

    public func runNow(_ id: String) async {
        guard let file = recipes.first(where: { $0.id == id }), let recipe = file.recipe else { return }

        guard file.problems.isEmpty else {
            await record(await produce(recipe))

            return
        }

        await syncScheduler()
        await scheduler?.runNow(id: id)
    }

    @discardableResult
    public func save(_ recipe: Recipe, replacing id: String?) throws -> String {
        let saved = try recipeStore.save(recipe, replacing: id)

        reload()

        return saved.id
    }

    public func deleteRecipe(_ id: String) throws {
        try recipeStore.delete(id: id)
        try readState.remove(recipeID: id)
        reload()
    }

    public func markSeen(_ id: String, windowActive: Bool) {
        guard windowActive else { return }

        markRead(id)
    }

    public func markRead(_ id: String) {
        attempt { try resultStore.markRead(id: id) }
        refreshResults()
    }

    public func update(_ change: (inout Settings) -> Void) throws {
        var changed = settings

        change(&changed)

        try settingsStore.save(changed)

        settings = changed
        privacy = PrivacyState.of(changed.model)
        mcp.setSources(changed.enabledSources)
        reload()
    }

    public func requestOpen(resultID: String?) {
        focusedResultID = resultID
        openRequests += 1
    }

    public var loginItemEnabled: Bool {
        loginItem.isEnabled
    }

    public func setLoginItem(_ on: Bool) {
        attempt { try loginItem.setEnabled(on) }
    }

    public func requestNotificationPermission() async {
        await notifier.requestPermission()
        await refreshNotificationStatus()
    }

    public func refreshNotificationStatus() async {
        notificationStatus = await notifier.status()
    }
}
