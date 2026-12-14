import AxelCore
import AxelData
import AxelKit
import AxelTestSupport
import XCTest

enum ModelFixture {
    static let repo = "mlx-community/Qwen3.5-9B-MLX-4bit"

    static let files: [String: Data] = [
        "config.json": Data("{\"model_type\": \"qwen3_5\"}".utf8),
        "model.safetensors": Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 13) }),
        "tokenizer.json": Data(repeating: 7, count: 3000),
    ]

    static var totalBytes: Int64 {
        Int64(files.values.reduce(0) { $0 + $1.count })
    }

    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func next() -> Int {
            lock.withLock {
                count += 1

                return count
            }
        }
    }

    static func server(failFile: String? = nil, slowFirstRequestFor slowFile: String? = nil) throws -> LocalHTTPServer {
        let slowCalls = Calls()

        return try LocalHTTPServer { request in
            if request.path == "/api/models/\(repo)/tree/main?recursive=true" {
                return .json("[" + files.keys.sorted().map { "{\"type\":\"file\",\"path\":\"\($0)\",\"size\":\(files[$0]!.count)}" }.joined(separator: ",") + "]")
            }

            let prefix = "/\(repo)/resolve/main/"

            guard request.path.hasPrefix(prefix), let data = files[String(request.path.dropFirst(prefix.count))] else {
                return .json("{\"error\":\"Repository not found\"}", status: 404)
            }

            if String(request.path.dropFirst(prefix.count)) == failFile {
                return LocalHTTPServer.Response(status: 200, body: data, truncateAfterBytes: 1000)
            }

            if String(request.path.dropFirst(prefix.count)) == slowFile, slowCalls.next() == 1 {
                return LocalHTTPServer.Response(status: 200, body: data, delay: 20)
            }

            return LocalHTTPServer.Response(status: 200, body: data)
        }
    }

    static func folder(in parent: URL, name: String, type: String) throws -> URL {
        let folder = parent.appendingPathComponent(name)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"model_type\": \"\(type)\"}".utf8).write(to: folder.appendingPathComponent("config.json"))
        try Data(repeating: 1, count: 2048).write(to: folder.appendingPathComponent("model.safetensors"))

        return folder
    }
}

@MainActor
final class SettingsModelTests: XCTestCase {
    private struct Parts {
        var settings: SettingsModel
        var app: AppModel
        var paths: AxelPaths
        var secrets: MemorySecrets
        var login: FakeLoginItem
    }

    private func make(server: LocalHTTPServer? = nil, memoryGB: Int = 16, external: ExternalConfig? = nil) async throws -> Parts {
        let paths = AxelPaths(root: TestFolders.make())
        let secrets = MemorySecrets()
        let login = FakeLoginItem()
        let app = AppModel(paths: paths, data: FakeData(), modelFor: { _ in throw ModelError.noModel }, notifier: RecordingNotifier(), loginItem: login, clock: TestClock(now: Date(timeIntervalSince1970: 1_797_000_000)))

        await app.start()

        if let external {
            try app.update { $0.model = .external(external) }
        }

        let probes = PermissionProbes(fileReadable: { _ in false }, calendars: { .granted }, reminders: { .notAsked }, contacts: { .denied })
        let settings = SettingsModel(
            app: app,
            secrets: secrets,
            scanner: ModelFolderScanner(supportsType: { $0 == "qwen3_5" }),
            downloader: ModelDownloader(baseURL: server?.baseURL ?? URL(string: "http://127.0.0.1:1")!),
            permissions: { PermissionChecker(enabled: $0, probes: probes) },
            memoryGB: memoryGB
        )

        await settings.refresh()

        return Parts(settings: settings, app: app, paths: paths, secrets: secrets, login: login)
    }

    func testTurningASourceOffPersistsAndUpdatesPermissions() async throws {
        let parts = try await make()

        XCTAssertEqual(parts.settings.permissionItems.map(\.permission), [.fullDiskAccess, .calendars, .reminders])
        XCTAssertEqual(parts.settings.permissionItems.map(\.state), [.denied, .granted, .notAsked])

        parts.settings.setSource(.reminders, on: false)
        parts.settings.setSource(.whatsapp, on: true)
        parts.settings.setSource(.contacts, on: true)

        XCTAssertEqual(parts.settings.permissionItems.map(\.permission), [.fullDiskAccess, .calendars, .contacts])
        XCTAssertEqual(parts.settings.permissionItems[0].neededBy, [.mail, .messages, .whatsapp])

        let saved = SettingsStore(paths: parts.paths).load()

        XCTAssertEqual(saved.enabledSources, [.mail, .calendar, .messages, .whatsapp])
        XCTAssertTrue(saved.contactNames)
    }

    func testAddFolderListsItsModelsAndRemoveFolderKeepsFilesOnDisk() async throws {
        let parts = try await make()
        let outside = TestFolders.make()
        let folder = try ModelFixture.folder(in: outside.appendingPathComponent("org"), name: "Some-Model", type: "qwen3_5")

        XCTAssertEqual(parts.settings.models, [])

        parts.settings.addFolder(outside)
        parts.settings.addFolder(outside)
        await parts.settings.refresh()

        XCTAssertEqual(parts.app.settings.modelFolders, [outside.path])
        XCTAssertEqual(parts.settings.models.map(\.name), ["Some-Model"])
        XCTAssertEqual(parts.settings.models.first?.support, .notTested)
        XCTAssertEqual(parts.settings.models.first?.writable, false)

        parts.settings.removeFolder(outside.path)
        await parts.settings.refresh()

        XCTAssertEqual(parts.app.settings.modelFolders, [])
        XCTAssertEqual(parts.settings.models, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("model.safetensors").path))
    }

    func testChooseBuiltInPersistsFolder() async throws {
        let parts = try await make(external: ExternalConfig(address: "http://127.0.0.1:9/v1", model: "m"))
        let folder = try ModelFixture.folder(in: parts.paths.models, name: "Qwen3.5-9B-MLX-4bit", type: "qwen3_5")

        await parts.settings.refresh()

        XCTAssertEqual(parts.settings.models.first?.support, .tested)

        parts.settings.chooseBuiltIn(parts.settings.models[0])

        XCTAssertEqual(SettingsStore(paths: parts.paths).load().model, .builtIn(folder: folder.path))
        XCTAssertEqual(parts.settings.chosenModelID, parts.settings.models[0].id)
    }

    func testNotSupportedModelCannotBeChosen() async throws {
        let parts = try await make()

        _ = try ModelFixture.folder(in: parts.paths.models, name: "Inkling-2-Mini", type: "inkling")
        await parts.settings.refresh()

        guard case .notSupported = parts.settings.models.first?.support else {
            return XCTFail("\(parts.settings.models)")
        }

        parts.settings.chooseBuiltIn(parts.settings.models[0])

        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
    }

    func testSaveExternalLoopbackNeedsNoConfirmation() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "Inkling", contextTokens: 50000)

        XCTAssertFalse(parts.settings.needsRemoteConfirmation)

        try parts.settings.saveExternal(confirmedRemote: false)

        XCTAssertEqual(parts.app.settings.model, .external(ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "Inkling", contextTokens: 50000)))
        XCTAssertEqual(parts.app.privacy, .local)
    }

    func testSaveExternalRemoteThrowsWithoutConfirmation() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "https://llm.example.org/v1", model: "m")
        parts.settings.pendingKey = "key-1"

        XCTAssertTrue(parts.settings.needsRemoteConfirmation)
        XCTAssertThrowsError(try parts.settings.saveExternal(confirmedRemote: false)) { error in
            XCTAssertEqual(error as? SettingsError, .needsConfirmation(host: "llm.example.org"))
        }
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
        XCTAssertEqual(parts.app.privacy, .local)
        XCTAssertNil(parts.secrets.values["external-key"])
    }

    func testSaveExternalRemoteWithConfirmationSetsPrivacyRemote() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "https://llm.example.org/v1", model: "m")
        try parts.settings.saveExternal(confirmedRemote: true)

        XCTAssertEqual(parts.app.privacy, .remote(host: "llm.example.org"))

        parts.settings.useBuiltIn()

        XCTAssertEqual(parts.app.privacy, .local)
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
    }

    func testRequestSaveExternalAsksForConfirmationThenSaves() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "https://llm.example.org/v1", model: "m")
        parts.settings.pendingKey = "typed-key"
        parts.settings.requestSaveExternal(confirmed: false)

        XCTAssertEqual(parts.settings.confirmHost, "llm.example.org")
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
        XCTAssertEqual(parts.settings.pendingKey, "typed-key")

        parts.settings.requestSaveExternal(confirmed: true)

        XCTAssertNil(parts.settings.confirmHost)
        XCTAssertNil(parts.settings.externalError)
        XCTAssertEqual(parts.app.privacy, .remote(host: "llm.example.org"))
        XCTAssertEqual(parts.secrets.values["external-key"], "typed-key")
    }

    func testRequestSaveExternalShowsTheErrorOfABadAddress() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "", model: "m")
        parts.settings.requestSaveExternal(confirmed: false)

        XCTAssertEqual(parts.settings.externalError, "The address is not valid. An example is http://127.0.0.1:8000/v1.")
        XCTAssertNil(parts.settings.confirmHost)
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
    }

    func testSaveExternalRefusesAnAddressWithNoHost() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "not an address", model: "m")

        XCTAssertThrowsError(try parts.settings.saveExternal(confirmedRemote: true)) { error in
            XCTAssertEqual(error as? SettingsError, .invalidAddress)
        }
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))
    }

    func testKeyIsInSecretStoreAndNotInSettingsFile() async throws {
        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: "http://localhost:8123/v1", model: "m")
        parts.settings.pendingKey = "sk-test-secret-123"
        try parts.settings.saveExternal(confirmedRemote: false)

        XCTAssertEqual(parts.secrets.values["external-key"], "sk-test-secret-123")

        let bytes = try String(contentsOf: parts.paths.settingsFile, encoding: .utf8)

        XCTAssertFalse(bytes.contains("sk-test-secret-123"))
        XCTAssertTrue(bytes.contains("localhost:8123"))

        parts.settings.pendingKey = ""
        try parts.settings.saveExternal(confirmedRemote: false)

        XCTAssertNil(parts.secrets.values["external-key"])
    }

    func testTestExternalShowsReplyOrError() async throws {
        let server = try LocalHTTPServer { _ in .json(#"{"choices":[{"message":{"content":"ready"}}]}"#) }

        defer { server.stop() }

        let parts = try await make()

        parts.settings.pendingExternal = ExternalConfig(address: server.baseURL.absoluteString + "/v1", model: "m")
        parts.settings.pendingKey = "key-9"
        await parts.settings.testExternal()

        XCTAssertEqual(parts.settings.testResult, "The model answered: ready")
        XCTAssertEqual(server.requests.first?.header("Authorization"), "Bearer key-9")
        XCTAssertEqual(parts.app.settings.model, .builtIn(folder: nil))

        parts.settings.pendingExternal = ExternalConfig(address: "http://127.0.0.1:1/v1", model: "m")
        await parts.settings.testExternal()

        XCTAssertEqual(parts.settings.testResult, "Axel cannot reach the model server at 127.0.0.1.")
    }

    func testDownloadRecommendedReportsProgressAndListsTheModel() async throws {
        let server = try ModelFixture.server()

        defer { server.stop() }

        let parts = try await make(server: server)

        XCTAssertEqual(parts.settings.recommended?.repo, ModelFixture.repo)
        XCTAssertFalse(parts.settings.recommendedIsInstalled)

        await parts.settings.downloadRecommended()

        XCTAssertNil(parts.settings.downloadError)
        XCTAssertFalse(parts.settings.downloading)
        XCTAssertEqual(parts.settings.download, DownloadProgress(doneBytes: ModelFixture.totalBytes, totalBytes: ModelFixture.totalBytes))
        XCTAssertEqual(parts.settings.models.map(\.name), ["Qwen3.5-9B-MLX-4bit"])
        XCTAssertEqual(parts.settings.models.first?.support, .tested)
        XCTAssertEqual(parts.settings.models.first?.writable, true)
        XCTAssertTrue(parts.settings.recommendedIsInstalled)
        XCTAssertEqual(try Data(contentsOf: parts.paths.models.appendingPathComponent("Qwen3.5-9B-MLX-4bit/model.safetensors")), ModelFixture.files["model.safetensors"])
    }

    func testStopEndsADownloadWithoutAnErrorAndALaterDownloadCompletes() async throws {
        let server = try ModelFixture.server(slowFirstRequestFor: "model.safetensors")

        defer { server.stop() }

        let parts = try await make(server: server)
        let started = Date()
        let run = Task { await parts.settings.downloadRecommended() }
        let done = parts.paths.models.appendingPathComponent("Qwen3.5-9B-MLX-4bit/config.json")

        while !FileManager.default.fileExists(atPath: done.path), Date().timeIntervalSince(started) < 10 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertTrue(parts.settings.downloading)
        XCTAssertEqual(parts.settings.downloadStatusText?.hasPrefix("Downloading Qwen3.5-9B-MLX-4bit"), true, parts.settings.downloadStatusText ?? "nil")
        XCTAssertTrue(PrivacyFooter.shows(text: nil, settings: parts.settings))
        XCTAssertGreaterThanOrEqual(parts.settings.downloadFraction, 0)
        XCTAssertLessThan(parts.settings.downloadFraction, 1)

        parts.settings.stopDownload()
        await run.value

        XCTAssertNil(parts.settings.downloadStatusText)
        XCTAssertEqual(parts.settings.downloadFraction, 0)
        XCTAssertFalse(PrivacyFooter.shows(text: nil, settings: parts.settings))
        XCTAssertTrue(PrivacyFooter.shows(text: "Nothing leaves this Mac", settings: parts.settings))

        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertFalse(parts.settings.downloading)
        XCTAssertNil(parts.settings.downloadError)
        XCTAssertNil(parts.settings.download)
        XCTAssertFalse(parts.settings.recommendedIsInstalled)
        XCTAssertEqual(try Data(contentsOf: done), ModelFixture.files["config.json"])

        await parts.settings.downloadRecommended()

        XCTAssertNil(parts.settings.downloadError)
        XCTAssertTrue(parts.settings.recommendedIsInstalled)
        XCTAssertEqual(try Data(contentsOf: parts.paths.models.appendingPathComponent("Qwen3.5-9B-MLX-4bit/model.safetensors")), ModelFixture.files["model.safetensors"])
    }

    func testTheDownloadChoicesFollowTheMemoryOfTheMac() async throws {
        let small = try await make(memoryGB: 8)
        let middle = try await make(memoryGB: 16)
        let large = try await make(memoryGB: 48)

        XCTAssertEqual(small.settings.downloadChoices.map(\.repo), [])
        XCTAssertNil(small.settings.downloadEntry)
        XCTAssertEqual(middle.settings.downloadChoices.map(\.repo), ["mlx-community/Qwen3.5-9B-MLX-4bit"])
        XCTAssertEqual(large.settings.downloadChoices.map(\.repo), ["mlx-community/Qwen3.6-35B-A3B-4bit", "mlx-community/Qwen3.5-9B-MLX-4bit"])
        XCTAssertEqual(large.settings.downloadEntry?.repo, "mlx-community/Qwen3.6-35B-A3B-4bit")
        XCTAssertEqual(large.settings.choiceText(large.settings.downloadChoices[0]), "Qwen3.6-35B-A3B-4bit, 20.4 GB. Recommended for this Mac.")
        XCTAssertEqual(large.settings.choiceText(large.settings.downloadChoices[1]), "Qwen3.5-9B-MLX-4bit, 6.0 GB. A smaller download.")
    }

    func testASelectedSmallerModelIsTheOneThatDownloadsAndIsUsed() async throws {
        let server = try ModelFixture.server()

        defer { server.stop() }

        let parts = try await make(server: server, memoryGB: 48)

        parts.settings.selectDownload(repo: "mlx-community/not-in-the-catalog")

        XCTAssertEqual(parts.settings.downloadEntry?.repo, "mlx-community/Qwen3.6-35B-A3B-4bit")

        parts.settings.selectDownload(repo: ModelFixture.repo)

        XCTAssertEqual(parts.settings.downloadEntry?.repo, ModelFixture.repo)
        XCTAssertFalse(parts.settings.downloadEntryIsInstalled)

        await parts.settings.downloadRecommended()

        XCTAssertNil(parts.settings.downloadError)
        XCTAssertTrue(parts.settings.downloadEntryIsInstalled)
        XCTAssertFalse(parts.settings.recommendedIsInstalled)
        XCTAssertEqual(parts.settings.models.map(\.name), ["Qwen3.5-9B-MLX-4bit"])
        XCTAssertEqual(parts.settings.chosenModelID, parts.settings.models.first?.id)
        XCTAssertTrue(server.requests.allSatisfy { !$0.path.contains("Qwen3.6") })
    }

    func testTheSelectionCannotChangeDuringADownload() async throws {
        let server = try ModelFixture.server(slowFirstRequestFor: "model.safetensors")

        defer { server.stop() }

        let parts = try await make(server: server, memoryGB: 48)

        parts.settings.selectDownload(repo: ModelFixture.repo)

        let started = Date()
        let run = Task { await parts.settings.downloadRecommended() }

        while !parts.settings.downloading, Date().timeIntervalSince(started) < 10 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        parts.settings.selectDownload(repo: "mlx-community/Qwen3.6-35B-A3B-4bit")

        XCTAssertEqual(parts.settings.downloadEntry?.repo, ModelFixture.repo)

        parts.settings.stopDownload()
        await run.value
    }

    func testTheByteTextKeepsItsDecimalsSoTheWidthDoesNotChange() {
        let whole = SettingsModel.byteText(121_000_000)
        let fraction = SettingsModel.byteText(121_100_000)

        XCTAssertEqual(whole.count, fraction.count)
        XCTAssertNotEqual(whole, fraction)
        XCTAssertTrue(whole.hasPrefix("121") && whole.contains("0 MB"), whole)
        XCTAssertEqual(SettingsModel.byteText(5_000_000_000).count, SettingsModel.byteText(5_980_000_000).count)
    }

    func testStopWithoutADownloadDoesNothing() async throws {
        let parts = try await make()

        parts.settings.stopDownload()

        XCTAssertFalse(parts.settings.downloading)
        XCTAssertNil(parts.settings.downloadError)
    }

    func testDownloadFailureSetsMessageAndKeepsPartialFiles() async throws {
        let server = try ModelFixture.server(failFile: "model.safetensors")

        defer { server.stop() }

        let parts = try await make(server: server)

        await parts.settings.downloadRecommended()

        XCTAssertEqual(parts.settings.downloadError?.hasPrefix("The download stopped:"), true, parts.settings.downloadError ?? "nil")
        XCTAssertNil(parts.settings.downloadStatusText)
        XCTAssertTrue(PrivacyFooter.shows(text: nil, settings: parts.settings))
        XCTAssertFalse(parts.settings.downloading)
        XCTAssertEqual(parts.settings.models, [])

        let partial = parts.paths.models.appendingPathComponent("Qwen3.5-9B-MLX-4bit/model.safetensors.partial")

        let kept = try Data(contentsOf: partial)

        XCTAssertLessThanOrEqual(kept.count, 1000)
        XCTAssertEqual(kept, ModelFixture.files["model.safetensors"]!.prefix(kept.count))
        XCTAssertFalse(FileManager.default.fileExists(atPath: parts.paths.models.appendingPathComponent("Qwen3.5-9B-MLX-4bit/model.safetensors").path))
    }

    func testRecommendedDownloadIsOfferedOnlyWhenNoModelIsInUse() async throws {
        let empty = try await make(memoryGB: 64)

        XCTAssertTrue(empty.settings.offersRecommendedDownload)

        let folder = empty.paths.models.appendingPathComponent("Other-Model-4bit")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (name, data) in ModelFixture.files {
            try data.write(to: folder.appendingPathComponent(name))
        }

        await empty.settings.refresh()

        XCTAssertEqual(empty.settings.models.map(\.name), ["Other-Model-4bit"])
        XCTAssertFalse(empty.settings.recommendedIsInstalled)

        empty.settings.chooseBuiltIn(try XCTUnwrap(empty.settings.models.first))

        XCTAssertFalse(empty.settings.offersRecommendedDownload)

        let external = try await make(memoryGB: 64, external: ExternalConfig(address: "http://127.0.0.1:9/v1", model: "m"))

        XCTAssertFalse(external.settings.offersRecommendedDownload)

        let small = try await make(memoryGB: 8)

        XCTAssertFalse(small.settings.offersRecommendedDownload)
    }

    func testNoRecommendedModelBelow16GB() async throws {
        let parts = try await make(memoryGB: 8)

        XCTAssertNil(parts.settings.recommended)

        await parts.settings.downloadRecommended()

        XCTAssertEqual(parts.settings.downloadError, "This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac.")
    }

    func testRetentionAndLoginItem() async throws {
        let parts = try await make()

        parts.settings.setRetention(days: 7)
        parts.settings.setLoginItem(true)

        XCTAssertEqual(SettingsStore(paths: parts.paths).load().retentionDays, 7)
        XCTAssertTrue(parts.login.isEnabled)
        XCTAssertTrue(parts.settings.loginItemEnabled)
    }

    func testPendingExternalStartsFromTheSavedSetting() async throws {
        let saved = ExternalConfig(address: "http://127.0.0.1:8123/v1", model: "Inkling", contextTokens: 64000)
        let parts = try await make(external: saved)

        XCTAssertEqual(parts.settings.pendingExternal, saved)
    }
}
