import AxelCore
import AxelData
import AxelKit
import AxelTestSupport
import XCTest

final class RecordingNotifier: Notifying, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(title: String, body: String, resultID: String)] = []

    var posts: [(title: String, body: String, resultID: String)] { lock.withLock { seen } }

    var answer: NotificationStatus = .notAsked
    var onRequest: NotificationStatus = .allowed

    func requestPermission() async {
        lock.withLock { answer = onRequest }
    }

    func status() async -> NotificationStatus {
        lock.withLock { answer }
    }

    func post(title: String, body: String, resultID: String) async {
        lock.withLock { seen.append((title, body, resultID)) }
    }
}

final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    var isEnabled = false

    func setEnabled(_ on: Bool) throws {
        isEnabled = on
    }
}

struct SlowModel: LanguageModel {
    let inner: ScriptedModel
    var name: String { inner.name }
    var contextTokens: Int { inner.contextTokens }

    func countTokens(_ text: String) async throws -> Int {
        try await inner.countTokens(text)
    }

    func respond(system: String, user: String, options: ModelOptions) async throws -> ModelReply {
        try await Task.sleep(nanoseconds: 400_000_000)

        return try await inner.respond(system: system, user: user, options: options)
    }
}

@MainActor
final class AppModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private struct Parts {
        var app: AppModel
        var paths: AxelPaths
        var notifier: RecordingNotifier
        var data: FakeData
    }

    private func make(_ model: LanguageModel? = nil, error: ModelError? = nil, paths: AxelPaths? = nil) -> Parts {
        let paths = paths ?? AxelPaths(root: TestFolders.make())
        let notifier = RecordingNotifier()
        let data = FakeData()
        let chosen: LanguageModel = model ?? ScriptedModel(replies: [.success("TODAY'S CALENDAR\nNothing today.")])

        data.mailItems = [MailItem(id: 1, date: now, read: false, from: "a@b.c", subject: "Hello", preview: "p")]

        let app = AppModel(paths: paths, data: data, modelFor: { _ in
            if let error { throw error }

            return chosen
        }, notifier: notifier, loginItem: FakeLoginItem(), clock: TestClock(now: now))

        return Parts(app: app, paths: paths, notifier: notifier, data: data)
    }

    func testStartInstallsStarterRecipeOnce() async {
        let parts = make()

        await parts.app.start()

        XCTAssertEqual(parts.app.recipes.map(\.id), ["daily-digest"])
        XCTAssertEqual(parts.app.recipes[0].problems, [])
        XCTAssertEqual(parts.app.settings, .initial)

        try? parts.app.deleteRecipe("daily-digest")

        let again = make(paths: parts.paths)

        await again.app.start()

        XCTAssertEqual(parts.app.recipes, [])
        XCTAssertEqual(again.app.recipes, [])
    }

    func testStarterIsNotInstalledAgainWhenAnotherRecipeExists() async throws {
        let parts = make()

        await parts.app.start()
        try parts.app.save(Recipe(name: "Mine", trigger: .manual, steps: RecipeCodecFixture.steps), replacing: "daily-digest")

        let again = make(paths: parts.paths)

        await again.app.start()

        XCTAssertEqual(again.app.recipes.map(\.id), ["mine"])
    }

    func testRunNowSavesResultRaisesUnreadAndNotifies() async throws {
        let parts = make()

        await parts.app.start()
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.app.results.count, 1)
        XCTAssertEqual(parts.app.results[0].outcome.state, .completed)
        XCTAssertEqual(parts.app.results[0].outcome.text, "TODAY'S CALENDAR\nNothing today.")
        XCTAssertEqual(parts.app.unreadCount, 1)
        XCTAssertEqual(parts.notifier.posts.count, 1)
        XCTAssertEqual(parts.notifier.posts[0].title, "Daily digest")
        XCTAssertTrue(parts.notifier.posts[0].body.hasPrefix("Today's calendar\nNothing today."))
        XCTAssertEqual(parts.notifier.posts[0].resultID, parts.app.results[0].id)
        XCTAssertEqual(try ResultStore(paths: parts.paths).all().count, 1)
        XCTAssertNil(parts.app.activeRecipeID)
    }

    func testNotificationBodyIsAtMost200Characters() async {
        let parts = make(ScriptedModel(replies: [.success(String(repeating: "x", count: 900))]))

        await parts.app.start()
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.notifier.posts.first?.body.count, 200)
    }

    func testFailedRunIsSavedAndNotifiedAsFailed() async {
        let parts = make(ScriptedModel(replies: [.failure(.unreachable("10.0.0.5"))]))

        await parts.app.start()
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.app.results.first?.outcome.state, .failed)
        XCTAssertEqual(parts.notifier.posts.first?.body, "Failed: Axel cannot reach the model server at 10.0.0.5.")
        XCTAssertEqual(parts.app.unreadCount, 1)
    }

    func testModelFactoryErrorBecomesFailedResult() async {
        let parts = make(error: .noModel)

        await parts.app.start()
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.app.results.first?.outcome.state, .failed)
        XCTAssertEqual(parts.app.results.first?.outcome.failure, "No model is installed. Open Settings to download one.")
        XCTAssertEqual(parts.app.results.first?.outcome.recipeName, "Daily digest")
        XCTAssertEqual(parts.notifier.posts.first?.body, "Failed: No model is installed. Open Settings to download one.")
        XCTAssertEqual(parts.data.mailQueries, [])
    }

    func testAResultSeenInABackgroundWindowStaysUnread() async {
        let parts = make()

        await parts.app.start()
        await parts.app.runNow("daily-digest")

        let id = parts.app.results[0].id

        parts.app.markSeen(id, windowActive: false)

        XCTAssertEqual(parts.app.unreadCount, 1)
        XCTAssertTrue(parts.app.results[0].unread)

        parts.app.markSeen(id, windowActive: true)

        XCTAssertEqual(parts.app.unreadCount, 0)
        XCTAssertFalse(parts.app.results[0].unread)
    }

    func testNotificationStatusFollowsThePermission() async {
        let parts = make()

        parts.notifier.onRequest = .denied
        await parts.app.start()

        XCTAssertEqual(parts.app.notificationStatus, .notAsked)

        await parts.app.requestNotificationPermission()

        XCTAssertEqual(parts.app.notificationStatus, .denied)

        parts.notifier.answer = .allowed
        await parts.app.refreshNotificationStatus()

        XCTAssertEqual(parts.app.notificationStatus, .allowed)
    }

    func testNotificationRowTextForEachStatus() {
        XCTAssertEqual(Presentation.notificationDetail(.allowed), "Allowed. Axel shows a notification when a recipe has a result.")
        XCTAssertEqual(Presentation.notificationDetail(.notAsked), "Not set. Axel cannot show a notification when a recipe has a result.")
        XCTAssertEqual(Presentation.notificationDetail(.denied), "Not allowed. Axel cannot show a notification when a recipe has a result.")
        XCTAssertNil(Presentation.notificationButton(.allowed))
        XCTAssertEqual(Presentation.notificationButton(.notAsked), "Allow…")
        XCTAssertEqual(Presentation.notificationButton(.denied), "Open System Settings…")
    }

    private func sinceRecipe() -> Recipe {
        Recipe(name: "Since", trigger: .manual, steps: [
            .read(.sinceLastRun(.mailList(sinceDays: 7, limit: 10, unreadOnly: false, previewChars: 100)), as: "mail"),
            .read(.mailList(sinceDays: 4, limit: 10, unreadOnly: false, previewChars: 100), as: "plain"),
            .ask(text: "Sum", with: ["mail", "plain"], as: "answer"),
            .show("answer"),
        ])
    }

    func testACompletedRunRemembersTheReadTimeAndTheNextRunUsesIt() async throws {
        let parts = make(ScriptedModel(replies: [.success("one"), .success("two")]))

        await parts.app.start()

        let id = try parts.app.save(sinceRecipe(), replacing: nil)

        await parts.app.runNow(id)

        XCTAssertEqual(parts.data.mailQueries.map(\.sinceDays), [7, 4])
        XCTAssertEqual(try ReadStateStore(paths: parts.paths).times(for: id), ["mail": now])

        await parts.app.runNow(id)

        XCTAssertEqual(parts.data.mailQueries.map(\.sinceDays), [7, 4, 1, 4])
        XCTAssertEqual(parts.app.results.count, 2)
    }

    func testAFailedRunDoesNotMoveTheReadTime() async throws {
        let parts = make(ScriptedModel(replies: [.failure(.unreachable("10.0.0.5")), .success("two")]))

        await parts.app.start()

        let id = try parts.app.save(sinceRecipe(), replacing: nil)

        await parts.app.runNow(id)

        XCTAssertEqual(parts.app.results.first?.outcome.state, .failed)
        XCTAssertEqual(try ReadStateStore(paths: parts.paths).times(for: id), [:])

        await parts.app.runNow(id)

        XCTAssertEqual(parts.data.mailQueries.map(\.sinceDays), [7, 4, 7, 4])
        XCTAssertEqual(try ReadStateStore(paths: parts.paths).times(for: id), ["mail": now])
    }

    func testAReadThatFailsDoesNotMoveItsReadTime() async throws {
        let parts = make()

        await parts.app.start()

        let id = try parts.app.save(sinceRecipe(), replacing: nil)

        parts.data.errors[.mail] = .permissionMissing(.fullDiskAccess)
        await parts.app.runNow(id)

        XCTAssertEqual(parts.app.results.first?.outcome.state, .completedWithProblems)
        XCTAssertEqual(try ReadStateStore(paths: parts.paths).times(for: id), [:])
    }

    func testADeletedRecipeLosesItsReadTimes() async throws {
        let parts = make()

        await parts.app.start()

        let id = try parts.app.save(sinceRecipe(), replacing: nil)

        await parts.app.runNow(id)
        try parts.app.deleteRecipe(id)

        XCTAssertEqual(try ReadStateStore(paths: parts.paths).times(for: id), [:])
    }

    func testRunLogLineShowsTheNoteOfAStep() {
        let plain = StepLog(kind: "read", name: "mail", itemCount: 3, seconds: 0.24)
        var noted = plain

        noted.note = "Axel reached the limit of 3 items. Older new items are not included."

        XCTAssertEqual(Presentation.runLogLine(0, plain), "1. read mail, 3 items, 0.2 s")
        XCTAssertEqual(Presentation.runLogLine(1, noted), "2. read mail, 3 items, 0.2 s. Axel reached the limit of 3 items. Older new items are not included.")
        XCTAssertEqual(Presentation.runLogLine(2, StepLog(kind: "ask", name: "answer", seconds: 2, problem: "The model did not answer.")), "3. ask answer, 2.0 s. The model did not answer.")
    }

    private func stored(_ count: Int) -> [StoredResult] {
        (0..<count).map { index in
            StoredResult(id: "r\(index)", outcome: RunOutcome(recipeName: "Recipe \(index)", started: Date(timeIntervalSince1970: Double(1_797_000_000 - index * 60)), seconds: 1, state: .completed, text: "t", modelName: "m"), unread: index == 0)
        }
    }

    func testTheSidebarShowsTheFiveLatestResultsInStoreOrder() {
        XCTAssertEqual(Sidebar.latest(stored(8)).map(\.id), ["r0", "r1", "r2", "r3", "r4"])
        XCTAssertEqual(Sidebar.latest(stored(3)).map(\.id), ["r0", "r1", "r2"])
        XCTAssertEqual(Sidebar.latest([]), [])
    }

    func testAnOpenedResultSelectsItsSidebarRowOrTheFullList() {
        let results = stored(8)

        XCTAssertEqual(Sidebar.selection(forOpened: "r4", in: results), .result("r4"))
        XCTAssertEqual(Sidebar.selection(forOpened: "r5", in: results), .results)
        XCTAssertEqual(Sidebar.selection(forOpened: "gone", in: results), .results)
        XCTAssertEqual(Sidebar.selection(forOpened: "r0", in: []), .results)
    }

    func testTheLatestResultsOfTheAppAreNewestFirst() async {
        let parts = make(ScriptedModel(replies: (1...7).map { .success("reply \($0)") }))

        await parts.app.start()

        for _ in 1...7 {
            await parts.app.runNow("daily-digest")
        }

        let latest = Sidebar.latest(parts.app.results)

        XCTAssertEqual(parts.app.results.count, 7)
        XCTAssertEqual(latest.map(\.id), Array(parts.app.results.map(\.id).prefix(5)))
        XCTAssertEqual(latest.map(\.outcome.started), latest.map(\.outcome.started).sorted(by: >))
    }

    func testMarkReadLowersUnread() async {
        let parts = make(ScriptedModel(replies: [.success("one"), .success("two")]))

        await parts.app.start()
        await parts.app.runNow("daily-digest")
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.app.unreadCount, 2)

        parts.app.markRead(parts.app.results[0].id)

        XCTAssertEqual(parts.app.unreadCount, 1)
        XCTAssertEqual(parts.app.results.map(\.unread), [false, true])
    }

    func testTurningMailOffMakesTheStarterRecipeInvalid() async throws {
        let parts = make()

        await parts.app.start()
        try parts.app.update { $0.enabledSources.remove(.mail) }

        XCTAssertEqual(parts.app.recipes[0].problems, [RecipeProblem(step: 0, message: "Turn on Mail in Settings to use this step.")])
        XCTAssertEqual(SettingsStore(paths: parts.paths).load().enabledSources, [.calendar, .reminders, .messages])
    }

    func testRecipeWithADisabledSourceDoesNotRunAndReadsNothing() async throws {
        let parts = make()

        await parts.app.start()
        try parts.app.update { $0.enabledSources.remove(.mail) }
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.data.mailQueries, [])
        XCTAssertEqual(parts.data.intervals, [])
        XCTAssertEqual(parts.app.results.first?.outcome.state, .failed)
        XCTAssertEqual(parts.app.results.first?.outcome.failure, "The recipe has a problem. Step 1: Turn on Mail in Settings to use this step.")
    }

    func testPrivacyFollowsModelSetting() async throws {
        let parts = make()

        await parts.app.start()

        XCTAssertEqual(parts.app.privacy, .local)

        try parts.app.update { $0.model = .external(ExternalConfig(address: "https://llm.example.org/v1", model: "m")) }

        XCTAssertEqual(parts.app.privacy, .remote(host: "llm.example.org"))

        try parts.app.update { $0.model = .external(ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "m")) }

        XCTAssertEqual(parts.app.privacy, .local)
    }

    func testActiveRecipeIDIsSetDuringARun() async throws {
        let parts = make(SlowModel(inner: ScriptedModel(replies: [.success("done")])))

        await parts.app.start()

        let run = Task { await parts.app.runNow("daily-digest") }

        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(parts.app.activeRecipeID, "daily-digest")

        await run.value

        XCTAssertNil(parts.app.activeRecipeID)
        XCTAssertEqual(parts.app.results.first?.outcome.text, "done")
    }

    func testStartPurgesOldResults() async throws {
        let paths = AxelPaths(root: TestFolders.make())

        try paths.ensure()
        _ = try ResultStore(paths: paths).save(RunOutcome(recipeName: "Old", started: now.addingTimeInterval(-40 * 86400), seconds: 1, state: .completed, text: "old", modelName: "m"))
        _ = try ResultStore(paths: paths).save(RunOutcome(recipeName: "New", started: now.addingTimeInterval(-5 * 86400), seconds: 1, state: .completed, text: "new", modelName: "m"))

        let parts = make(paths: paths)

        await parts.app.start()

        XCTAssertEqual(parts.app.results.map(\.outcome.recipeName), ["New"])
    }

    func testOldResultsArePurgedAfterEachRunNotOnlyAtStart() async throws {
        let parts = make()

        await parts.app.start()
        _ = try ResultStore(paths: parts.paths).save(RunOutcome(recipeName: "Old", started: now.addingTimeInterval(-40 * 86400), seconds: 1, state: .completed, text: "old", modelName: "m"))
        _ = try ResultStore(paths: parts.paths).save(RunOutcome(recipeName: "Recent", started: now.addingTimeInterval(-29 * 86400), seconds: 1, state: .completed, text: "recent", modelName: "m"))
        await parts.app.runNow("daily-digest")

        XCTAssertEqual(parts.app.results.map(\.outcome.recipeName), ["Daily digest", "Recent"])
        XCTAssertEqual(try ResultStore(paths: parts.paths).all().count, 2)
    }

    func testReloadSeesAFileMadeByHand() async throws {
        let parts = make()

        await parts.app.start()
        try Data("axel: 1\nname: Bad\nwhen: manual\nsteps:\n  - exec: ls\n".utf8).write(to: parts.paths.recipes.appendingPathComponent("bad.yaml"))
        parts.app.reload()

        XCTAssertEqual(parts.app.recipes.map(\.id), ["bad", "daily-digest"])
        XCTAssertEqual(parts.app.recipes[0].problems, [RecipeProblem(step: 0, message: "Unknown step kind \"exec\".")])
    }
}

enum RecipeCodecFixture {
    static let steps: [Step] = [
        .read(.calendarEvents(.today), as: "calendar"),
        .ask(text: "x", with: ["calendar"], as: "out"),
        .show("out"),
    ]
}

final class MemorySecrets: SecretStore, @unchecked Sendable {
    var values: [String: String] = [:]

    func read(_ key: String) throws -> String? { values[key] }

    func write(_ key: String, _ value: String?) throws { values[key] = value }
}

final class ModelFactoryTests: XCTestCase {
    func testExternalChoiceGivesExternalModelWithKey() async throws {
        let server = try LocalHTTPServer { _ in .json(#"{"choices":[{"message":{"content":"ready"}}]}"#) }

        defer { server.stop() }

        let secrets = MemorySecrets()

        secrets.values["external-key"] = "test-key-2"

        var settings = Settings.initial

        settings.model = .external(ExternalConfig(address: server.baseURL.absoluteString + "/v1", model: "Qwen", contextTokens: 9000))

        let model = try await ModelFactory(paths: AxelPaths(root: TestFolders.make()), secrets: secrets).make(settings)
        let reply = try await model.respond(system: "s", user: "u", options: ModelOptions())

        XCTAssertEqual(reply.text, "ready")
        XCTAssertEqual(model.contextTokens, 9000)
        XCTAssertEqual(server.requests.first?.header("Authorization"), "Bearer test-key-2")
    }

    func testBuiltInWithNoModelThrowsNoModel() async throws {
        let factory = ModelFactory(paths: AxelPaths(root: TestFolders.make()), secrets: MemorySecrets())

        do {
            _ = try await factory.make(.initial)
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelError, .noModel)
        }
    }

    func testBuiltInWithAFolderGivesAModelForThatFolderAndReusesIt() async throws {
        let factory = ModelFactory(paths: AxelPaths(root: TestFolders.make()), secrets: MemorySecrets())
        var settings = Settings.initial

        settings.model = .builtIn(folder: "/tmp/Some-Model")

        let first = try await factory.make(settings)
        let second = try await factory.make(settings)

        XCTAssertEqual(first.name, "Some-Model")
        XCTAssertEqual(first.contextTokens, ModelProfile.untested.contextTokens)
        XCTAssertTrue((first as AnyObject) === (second as AnyObject))
    }
}
