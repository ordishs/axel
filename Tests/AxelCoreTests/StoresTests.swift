import AxelCore
import AxelData
import AxelTestSupport
import XCTest

private func makePaths() throws -> AxelPaths {
    let paths = AxelPaths(root: TestFolders.make())

    try paths.ensure()

    return paths
}

final class RecipeStoreTests: XCTestCase {
    private let all = Set(Source.allCases)

    func testSaveLoadRoundTripAndSlugId() throws {
        let paths = try makePaths()
        let store = RecipeStore(paths: paths)
        let saved = try store.save(RecipeCodecTests.digest, replacing: nil)
        let file = paths.recipes.appendingPathComponent("daily-digest.yaml")

        XCTAssertEqual(saved.id, "daily-digest")
        XCTAssertEqual(saved.url.lastPathComponent, "daily-digest.yaml")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(store.load(enabled: all), [RecipeFile(id: "daily-digest", url: saved.url, recipe: RecipeCodecTests.digest, problems: [])])
    }

    func testNameClashGetsSuffix() throws {
        let store = RecipeStore(paths: try makePaths())
        var other = RecipeCodecTests.digest

        other.name = "Daily: Digest!"

        XCTAssertEqual(try store.save(RecipeCodecTests.digest, replacing: nil).id, "daily-digest")
        XCTAssertEqual(try store.save(other, replacing: nil).id, "daily-digest-2")
        XCTAssertEqual(try store.save(other, replacing: nil).id, "daily-digest-3")
        XCTAssertEqual(store.load(enabled: all).map(\.id), ["daily-digest", "daily-digest-2", "daily-digest-3"])
    }

    func testReplacingKeepsOrMovesTheFile() throws {
        let store = RecipeStore(paths: try makePaths())
        var recipe = RecipeCodecTests.digest

        _ = try store.save(recipe, replacing: nil)
        recipe.trigger = .manual

        XCTAssertEqual(try store.save(recipe, replacing: "daily-digest").id, "daily-digest")
        XCTAssertEqual(store.load(enabled: all).map(\.recipe?.trigger), [.manual])

        recipe.name = "Morning brief"

        XCTAssertEqual(try store.save(recipe, replacing: "daily-digest").id, "morning-brief")
        XCTAssertEqual(store.load(enabled: all).map(\.id), ["morning-brief"])
    }

    func testFileWithProblemsIsListedWithProblemsAndNoCrash() throws {
        let paths = try makePaths()
        let store = RecipeStore(paths: paths)

        try Data("axel: 1\nname: X\nwhen: manual\nsteps:\n  - exec: ls\n".utf8).write(to: paths.recipes.appendingPathComponent("x.yaml"))
        try Data("axel: 1\nname: Y\nwhen: manual\nsteps:\n  - read: whatsapp.recent\n    as: wa\n  - ask: hi\n    with: [wa]\n    as: out\n  - show: out\n".utf8).write(to: paths.recipes.appendingPathComponent("y.yaml"))

        let files = store.load(enabled: [.mail])

        XCTAssertEqual(files.map(\.id), ["x", "y"])
        XCTAssertNil(files[0].recipe)
        XCTAssertEqual(files[0].problems, [RecipeProblem(step: 0, message: "Unknown step kind \"exec\".")])
        XCTAssertEqual(files[1].recipe?.name, "Y")
        XCTAssertEqual(files[1].problems, [RecipeProblem(step: 0, message: "Turn on WhatsApp in Settings to use this step.")])
    }

    func testFileRemovedBetweenLoadsDisappears() throws {
        let store = RecipeStore(paths: try makePaths())
        let saved = try store.save(RecipeCodecTests.digest, replacing: nil)

        XCTAssertEqual(store.load(enabled: all).count, 1)

        try FileManager.default.removeItem(at: saved.url)

        XCTAssertEqual(store.load(enabled: all), [])
    }

    func testDeleteRemovesFile() throws {
        let store = RecipeStore(paths: try makePaths())
        let saved = try store.save(RecipeCodecTests.digest, replacing: nil)

        try store.delete(id: saved.id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.url.path))
        XCTAssertThrowsError(try store.delete(id: "../settings"))
    }

    func testNonYAMLFilesAreIgnored() throws {
        let paths = try makePaths()

        try Data("x".utf8).write(to: paths.recipes.appendingPathComponent("notes.txt"))
        try Data("x".utf8).write(to: paths.recipes.appendingPathComponent(".DS_Store"))
        try FileManager.default.createDirectory(at: paths.recipes.appendingPathComponent("folder.yaml"), withIntermediateDirectories: true)

        XCTAssertEqual(RecipeStore(paths: paths).load(enabled: all), [])
    }
}

final class StarterRecipesTests: XCTestCase {
    func testStarterDecodesAndValidatesWithInitialSources() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)

        XCTAssertEqual(RecipeValidator.problems(recipe, enabled: Settings.initial.enabledSources), [])
        XCTAssertEqual(recipe.name, "Daily digest")
        XCTAssertEqual(recipe.trigger, .daily(TimeOfDay(hour: 10, minute: 0)))
        XCTAssertEqual(recipe.steps.count, 7)
        XCTAssertEqual(recipe.steps[0], .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"))
    }

    func testStarterAskDoesNotRepeatTheFixedSystemText() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)

        guard case .ask(let text, let with, _) = recipe.steps[5] else { return XCTFail("step 6 is not an ask") }

        XCTAssertFalse(text.contains("The user message holds data"))
        XCTAssertFalse(text.contains("Never invent items."))
        XCTAssertTrue(text.hasPrefix("You write a daily digest that answers \"What do I need to do today?\"."))
        XCTAssertTrue(text.contains("Needs your reply or action"))
        XCTAssertTrue(text.contains("Start the reply with the first heading. Write nothing before or after it."))
        XCTAssertEqual(with, ["calendar", "reminders", "mail", "messages"])
    }

    func testStarterHasTheDailyDigestFilter() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)

        XCTAssertEqual(recipe.steps[1], .shape(.filter([Condition(field: "subject", test: .notStartsWith("Daily digest"))]), from: "mail", as: "mail"))
    }

    func testInstallIfEmptyWritesOnceOnly() throws {
        let store = RecipeStore(paths: try makePaths())

        try StarterRecipes.installIfEmpty(store)

        XCTAssertEqual(store.load(enabled: Settings.initial.enabledSources).map(\.id), ["daily-digest"])
        XCTAssertEqual(store.load(enabled: Settings.initial.enabledSources)[0].problems, [])

        try StarterRecipes.installIfEmpty(store)

        XCTAssertEqual(store.load(enabled: Settings.initial.enabledSources).count, 1)
    }
}

final class SettingsTests: XCTestCase {
    func testInitialValues() {
        let settings = Settings.initial

        XCTAssertEqual(settings.enabledSources, [.mail, .calendar, .reminders, .messages])
        XCTAssertFalse(settings.contactNames)
        XCTAssertEqual(settings.model, .builtIn(folder: nil))
        XCTAssertEqual(settings.modelFolders, [])
        XCTAssertEqual(settings.retentionDays, 30)
        XCTAssertEqual(settings.idleUnloadSeconds, 300)
        XCTAssertFalse(settings.onboardingDone)
        XCTAssertEqual(ExternalConfig(address: "a", model: "m").contextTokens, 32000)
    }

    func testSaveLoadRoundTrip() throws {
        let paths = try makePaths()
        var settings = Settings.initial

        settings.enabledSources = [.notes, .whatsapp]
        settings.appearance = .dark
        settings.contactNames = true
        settings.model = .external(ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "Qwen", contextTokens: 64000))
        settings.modelFolders = ["/Users/x/models"]
        settings.retentionDays = 7
        settings.onboardingDone = true

        try SettingsStore(paths: paths).save(settings)

        XCTAssertEqual(SettingsStore(paths: paths).load(), settings)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: paths.settingsFile.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try String(contentsOf: paths.settingsFile, encoding: .utf8).lowercased().contains("key"))
    }

    func testCorruptFileGivesInitial() throws {
        let paths = try makePaths()

        XCTAssertEqual(SettingsStore(paths: paths).load(), .initial)

        try Data("{ broken".utf8).write(to: paths.settingsFile)

        XCTAssertEqual(SettingsStore(paths: paths).load(), .initial)
    }

    func testFileWithMissingKeysKeepsTheOthers() throws {
        let paths = try makePaths()

        try Data(#"{"retentionDays": 9, "onboardingDone": true}"#.utf8).write(to: paths.settingsFile)

        var expected = Settings.initial

        expected.retentionDays = 9
        expected.onboardingDone = true

        XCTAssertEqual(SettingsStore(paths: paths).load(), expected)
    }
}

final class PrivacyStateTests: XCTestCase {
    private func state(_ address: String) -> PrivacyState {
        PrivacyState.of(.external(ExternalConfig(address: address, model: "m")))
    }

    func testBuiltInIsLocal() {
        XCTAssertEqual(PrivacyState.of(.builtIn(folder: nil)), .local)
        XCTAssertEqual(PrivacyState.of(.builtIn(folder: "/x")), .local)
    }

    func testLoopbackAddressesAreLocal() {
        for address in ["http://127.0.0.1:8123/v1", "http://localhost:11434/v1", "http://[::1]:8000/v1", "http://127.8.9.1/v1", "HTTP://LOCALHOST/v1"] {
            XCTAssertEqual(state(address), .local, address)
        }
    }

    func testOtherHostsAreRemoteWithHost() {
        XCTAssertEqual(state("https://llm.example.org/v1"), .remote(host: "llm.example.org"))
        XCTAssertEqual(state("http://192.168.4.72:8123/v1"), .remote(host: "192.168.4.72"))
        XCTAssertEqual(state("http://0.0.0.0:8000/v1"), .remote(host: "0.0.0.0"))
        XCTAssertEqual(state("http://[fe80::1]:8000/v1"), .remote(host: "fe80::1"))
    }

    func testLookalikeHostIsRemote() {
        XCTAssertEqual(state("http://127.0.0.1.example.org/v1"), .remote(host: "127.0.0.1.example.org"))
        XCTAssertEqual(state("http://localhost.example.org/v1"), .remote(host: "localhost.example.org"))
        XCTAssertEqual(state("http://127.0.0.1@evil.example.org/v1"), .remote(host: "evil.example.org"))
        XCTAssertEqual(state("http://localhost:80@evil.example.org/v1"), .remote(host: "evil.example.org"))
        XCTAssertEqual(state("http://127.1/v1"), .remote(host: "127.1"))
        XCTAssertEqual(state("http://127.0.0.256/v1"), .remote(host: "127.0.0.256"))
    }

    func testAddressThatDoesNotParseIsRemoteWithRawText() {
        XCTAssertEqual(state("not a url"), .remote(host: "not a url"))
        XCTAssertEqual(state("127.0.0.1:8123/v1"), .remote(host: "127.0.0.1:8123/v1"))
        XCTAssertEqual(state(""), .remote(host: ""))
        XCTAssertEqual(state("file:///etc/passwd"), .remote(host: "file:///etc/passwd"))
    }

    func testTexts() {
        XCTAssertEqual(PrivacyState.local.text, "Nothing leaves this Mac")
        XCTAssertEqual(PrivacyState.remote(host: "llm.example.org").text, "Your data goes to llm.example.org")
    }
}

final class SecretStoreTests: XCTestCase {
    func testKeychainWriteReadDelete() throws {
        let store = KeychainStore(service: "com.abila.axel.tests")
        let key = "external-key-" + UUID().uuidString

        defer { try? store.write(key, nil) }

        XCTAssertNil(try store.read(key))

        try store.write(key, "first")

        XCTAssertEqual(try store.read(key), "first")

        try store.write(key, "second ü")

        XCTAssertEqual(try store.read(key), "second ü")

        try store.write(key, nil)

        XCTAssertNil(try store.read(key))

        try store.write(key, nil)
    }
}
