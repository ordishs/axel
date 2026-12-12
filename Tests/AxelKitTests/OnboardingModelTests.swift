import AxelCore
import AxelData
import AxelKit
import AxelTestSupport
import XCTest

@MainActor
final class OnboardingModelTests: XCTestCase {
    private struct Parts {
        var onboarding: OnboardingModel
        var settings: SettingsModel
        var app: AppModel
        var paths: AxelPaths
        var login: FakeLoginItem
    }

    private func make(server: LocalHTTPServer? = nil, memoryGB: Int = 16) async -> Parts {
        let paths = AxelPaths(root: TestFolders.make())
        let login = FakeLoginItem()
        let app = AppModel(paths: paths, data: FakeData(), modelFor: { _ in throw ModelError.noModel }, notifier: RecordingNotifier(), loginItem: login, clock: TestClock(now: Date(timeIntervalSince1970: 1_797_000_000)))

        await app.start()

        let probes = PermissionProbes(fileReadable: { _ in false }, calendars: { .granted }, reminders: { .granted }, contacts: { .granted })
        let settings = SettingsModel(
            app: app,
            secrets: MemorySecrets(),
            scanner: ModelFolderScanner(supportsType: { $0 == "qwen3_5" }),
            downloader: ModelDownloader(baseURL: server?.baseURL ?? URL(string: "http://127.0.0.1:1")!),
            permissions: { PermissionChecker(enabled: $0, probes: probes) },
            memoryGB: memoryGB
        )

        await settings.refresh()

        return Parts(onboarding: OnboardingModel(app: app, settings: settings, memoryGB: memoryGB), settings: settings, app: app, paths: paths, login: login)
    }

    func testPagesInOrderAndBack() async {
        let parts = await make()
        let onboarding = parts.onboarding

        XCTAssertEqual(onboarding.page, .welcome)

        onboarding.back()

        XCTAssertEqual(onboarding.page, .welcome)

        onboarding.next()

        XCTAssertEqual(onboarding.page, .permissions)

        onboarding.next()

        XCTAssertEqual(onboarding.page, .model)

        onboarding.next()

        XCTAssertEqual(onboarding.page, .model)

        onboarding.back()

        XCTAssertEqual(onboarding.page, .permissions)
    }

    func testRecommendedFollowsMemory() async {
        let sixteen = await make(memoryGB: 16)
        let eight = await make(memoryGB: 8)
        let large = await make(memoryGB: 128)

        XCTAssertEqual(sixteen.onboarding.recommended?.repo, "mlx-community/Qwen3.5-9B-MLX-4bit")
        XCTAssertNil(eight.onboarding.recommended)
        XCTAssertEqual(large.onboarding.recommended?.repo, "mlx-community/Qwen3.6-35B-A3B-4bit")
    }

    func testCannotFinishWithoutAModel() async {
        let parts = await make()

        XCTAssertFalse(parts.onboarding.canFinish)
        XCTAssertThrowsError(try parts.onboarding.finish())
        XCTAssertFalse(parts.app.settings.onboardingDone)
        XCTAssertFalse(parts.login.isEnabled)
    }

    func testNotSupportedModelDoesNotAllowFinish() async throws {
        let parts = await make()

        _ = try ModelFixture.folder(in: parts.paths.models, name: "Inkling-2-Mini", type: "inkling")
        await parts.settings.refresh()

        XCTAssertFalse(parts.onboarding.canFinish)
    }

    func testCanFinishAfterDownload() async throws {
        let server = try ModelFixture.server()

        defer { server.stop() }

        let parts = await make(server: server)

        await parts.settings.downloadRecommended()

        XCTAssertTrue(parts.onboarding.canFinish)
    }

    func testCanFinishWithAModelFromAnAddedFolder() async throws {
        let parts = await make()
        let outside = TestFolders.make()

        _ = try ModelFixture.folder(in: outside, name: "Some-Model", type: "qwen3_5")
        parts.settings.addFolder(outside)
        await parts.settings.refresh()

        XCTAssertTrue(parts.onboarding.canFinish)
    }

    func testCanFinishWithExternalModel() async throws {
        let parts = await make(memoryGB: 8)

        parts.settings.pendingExternal = ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "m")
        try parts.settings.saveExternal(confirmedRemote: false)

        XCTAssertTrue(parts.onboarding.canFinish)
    }

    func testFinishPersistsDoneAndEnablesLoginItem() async throws {
        let parts = await make()

        _ = try ModelFixture.folder(in: parts.paths.models, name: "Qwen3.5-9B-MLX-4bit", type: "qwen3_5")
        await parts.settings.refresh()
        try parts.onboarding.finish()

        XCTAssertTrue(SettingsStore(paths: parts.paths).load().onboardingDone)
        XCTAssertTrue(parts.app.settings.onboardingDone)
        XCTAssertTrue(parts.login.isEnabled)
    }

    func testPermissionRowsNameTheRecipesThatCannotWork() async throws {
        let parts = await make()

        XCTAssertEqual(parts.onboarding.blockedRecipes(by: .fullDiskAccess), ["Daily digest"])
        XCTAssertEqual(parts.onboarding.blockedRecipes(by: .contacts), [])
    }
}
