import AxelCore
import AxelData
import AxelKit
import AxelMCP
import AxelTestSupport
import XCTest

func mcpPost(port: Int, token: String, body: String) async throws -> (status: Int, text: String) {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
    let configuration = URLSessionConfiguration.ephemeral

    configuration.timeoutIntervalForRequest = 5
    request.httpMethod = "POST"
    request.httpBody = Data(body.utf8)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

    let (data, response) = try await URLSession(configuration: configuration).data(for: request)

    return ((response as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
}

final class McpSettingsTests: XCTestCase {
    func testANewInstallHasTheServiceOffOnPort7823() {
        XCTAssertFalse(Settings.initial.mcpEnabled)
        XCTAssertEqual(Settings.initial.mcpPort, 7823)
    }

    func testASettingsFileFromAnEarlierVersionLoadsWithTheServiceOff() throws {
        let old = #"{"contactNames":true,"enabledSources":["mail"],"retentionDays":14}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))

        XCTAssertFalse(settings.mcpEnabled)
        XCTAssertEqual(settings.mcpPort, 7823)
        XCTAssertEqual(settings.retentionDays, 14)
    }

    func testTheServiceSettingsSurviveASave() throws {
        let store = SettingsStore(paths: AxelPaths(root: TestFolders.make()))
        var settings = Settings.initial

        settings.mcpEnabled = true
        settings.mcpPort = 9000
        try store.save(settings)

        XCTAssertEqual(store.load(), settings)
    }

    func testThePrivacyLineWarnsWhileTheServiceIsOn() {
        XCTAssertEqual(PrivacyState.local.notice(mcpOn: false).text, "Nothing leaves this Mac")
        XCTAssertFalse(PrivacyState.local.notice(mcpOn: false).warning)
        XCTAssertEqual(PrivacyState.local.notice(mcpOn: true).text, "Other apps on this Mac can read your data through Axel")
        XCTAssertTrue(PrivacyState.local.notice(mcpOn: true).warning)
        XCTAssertEqual(PrivacyState.remote(host: "llm.example.com").notice(mcpOn: false).text, "Your data goes to llm.example.com")
        XCTAssertEqual(PrivacyState.remote(host: "llm.example.com").notice(mcpOn: true).text, "Your data goes to llm.example.com. Other apps on this Mac can read your data through Axel")
        XCTAssertTrue(PrivacyState.remote(host: "llm.example.com").notice(mcpOn: true).warning)
    }
}

@MainActor
final class McpAppTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private let listTools = #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#

    private func app(paths: AxelPaths = AxelPaths(root: TestFolders.make())) -> AppModel {
        let data = FakeData()

        data.mailItems = [MailItem(id: 1, date: now, read: false, from: "a@b.c", subject: "Hello from mail", preview: "p")]

        return AppModel(paths: paths, data: data, modelFor: { _ in throw ModelError.noModel }, notifier: RecordingNotifier(), loginItem: FakeLoginItem(), clock: TestClock(now: now))
    }

    private func port(_ app: AppModel) throws -> Int {
        guard case .running(let port) = app.mcpStatus else {
            throw McpError("not running: \(app.mcpStatus)")
        }

        return port
    }

    func testTheServiceIsOffAfterAFirstStart() async {
        let app = app()

        await app.start()

        XCTAssertEqual(app.mcpStatus, .off)
        XCTAssertFalse(app.settings.mcpEnabled)
        XCTAssertFalse(app.privacyNotice.warning)
        XCTAssertEqual(app.footerText, "Nothing leaves this Mac")
    }

    func testTheWindowFooterHidesEachWarning() async throws {
        let app = app()

        await app.start()
        try await app.setMcp(enabled: true, port: 0)

        XCTAssertNil(app.footerText)
        XCTAssertEqual(app.privacyNotice.text, "Other apps on this Mac can read your data through Axel")

        try await app.setMcp(enabled: false, port: 0)

        XCTAssertEqual(app.footerText, "Nothing leaves this Mac")

        try app.update { $0.model = .external(ExternalConfig(address: "https://llm.example.com/v1", model: "m")) }

        XCTAssertNil(app.footerText)
        XCTAssertEqual(app.privacyNotice.text, "Your data goes to llm.example.com")

        await app.stopMcp()
    }

    func testTurningTheServiceOnStartsALocalServerThatATokenCanUse() async throws {
        let app = app()

        await app.start()
        try await app.setMcp(enabled: true, port: 0)

        let token = try app.mcp.clients.add(name: "localcode")
        let reply = try await mcpPost(port: try port(app), token: token, body: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"mail_list"}}"#)

        XCTAssertEqual(reply.status, 200)
        XCTAssertTrue(reply.text.contains("Hello from mail"), reply.text)
        XCTAssertTrue(app.settings.mcpEnabled)
        XCTAssertTrue(app.privacyNotice.warning)
        XCTAssertEqual(app.mcp.log.recent(limit: 5).map(\.tool), ["mail_list"])
        XCTAssertEqual(app.mcp.log.recent(limit: 5).map(\.client), ["localcode"])

        try await app.setMcp(enabled: false, port: 0)
    }

    func testTurningTheServiceOffClosesThePort() async throws {
        let app = app()

        await app.start()
        try await app.setMcp(enabled: true, port: 0)

        let token = try app.mcp.clients.add(name: "localcode")
        let open = try port(app)

        try await app.setMcp(enabled: false, port: 0)

        XCTAssertEqual(app.mcpStatus, .off)
        XCTAssertFalse(app.settings.mcpEnabled)

        try await Task.sleep(nanoseconds: 300_000_000)

        do {
            _ = try await mcpPost(port: open, token: token, body: listTools)
            XCTFail("the port is still open")
        } catch {}
    }

    func testTheToolsFollowTheSourcesInSettingsWithoutARestart() async throws {
        let app = app()

        await app.start()
        try await app.setMcp(enabled: true, port: 0)

        let token = try app.mcp.clients.add(name: "localcode")
        let before = try await mcpPost(port: try port(app), token: token, body: listTools)

        XCTAssertTrue(before.text.contains("mail_list"))
        XCTAssertFalse(before.text.contains("notes_search"))

        try app.update { $0.enabledSources = [.notes] }

        let after = try await mcpPost(port: try port(app), token: token, body: listTools)

        XCTAssertFalse(after.text.contains("mail_list"))
        XCTAssertTrue(after.text.contains("notes_search"))

        try await app.setMcp(enabled: false, port: 0)
    }

    func testASavedOnStateStartsTheServiceAtLaunchAndKeepsTheClients() async throws {
        let paths = AxelPaths(root: TestFolders.make())
        let first = app(paths: paths)

        await first.start()
        try await first.setMcp(enabled: true, port: 0)

        let token = try first.mcp.clients.add(name: "localcode")

        await first.stopMcp()

        let second = app(paths: paths)

        await second.start()

        let reply = try await mcpPost(port: try port(second), token: token, body: listTools)

        XCTAssertEqual(reply.status, 200)

        await second.stopMcp()
    }

    func testAPortThatIsInUseGivesAClearStatusAndKeepsTheSetting() async throws {
        let blocker = try LocalHTTPServer { _ in .json("{}") }
        let used = try XCTUnwrap(blocker.baseURL.port)
        let app = app()

        await app.start()
        try await app.setMcp(enabled: true, port: used)

        XCTAssertEqual(app.mcpStatus, .failed("Axel could not open port \(used). Another app uses it. Select another port."))
        XCTAssertTrue(app.settings.mcpEnabled)

        blocker.stop()
    }
}

@MainActor
final class McpSettingsModelTests: XCTestCase {
    private func make() async -> SettingsModel {
        let paths = AxelPaths(root: TestFolders.make())
        let app = AppModel(paths: paths, data: FakeData(), modelFor: { _ in throw ModelError.noModel }, notifier: RecordingNotifier(), loginItem: FakeLoginItem(), clock: TestClock(now: Date(timeIntervalSince1970: 1_797_000_000)))

        await app.start()
        try? app.update { $0.mcpPort = 0 }

        let probes = PermissionProbes(fileReadable: { _ in false }, calendars: { .granted }, reminders: { .notAsked }, contacts: { .denied })

        return SettingsModel(app: app, secrets: MemorySecrets(), scanner: ModelFolderScanner(supportsType: { _ in true }), downloader: ModelDownloader(baseURL: URL(string: "http://127.0.0.1:1")!), permissions: { PermissionChecker(enabled: $0, probes: probes) }, memoryGB: 16)
    }

    func testTheSwitchOnlyOpensTheWarning() async {
        let settings = await make()

        await settings.setMcp(on: true)

        XCTAssertTrue(settings.showMcpWarning)
        XCTAssertFalse(settings.app.settings.mcpEnabled)
        XCTAssertEqual(settings.app.mcpStatus, .off)
    }

    func testTheServiceStaysOffWithoutTheUnderstoodMark() async {
        let settings = await make()

        await settings.setMcp(on: true)
        await settings.confirmMcp(understood: false)

        XCTAssertFalse(settings.app.settings.mcpEnabled)
        XCTAssertEqual(settings.app.mcpStatus, .off)
        XCTAssertFalse(settings.showMcpWarning)
    }

    func testTheServiceStartsAfterTheUnderstoodMarkAndStopsWithoutAQuestion() async {
        let settings = await make()

        await settings.setMcp(on: true)
        await settings.confirmMcp(understood: true)

        XCTAssertTrue(settings.app.settings.mcpEnabled)
        XCTAssertFalse(settings.showMcpWarning)

        guard case .running = settings.app.mcpStatus else {
            return XCTFail("\(settings.app.mcpStatus)")
        }

        await settings.setMcp(on: false)

        XCTAssertFalse(settings.app.settings.mcpEnabled)
        XCTAssertEqual(settings.app.mcpStatus, .off)
        XCTAssertFalse(settings.showMcpWarning)
    }

    func testTheWarningNamesTheSourcesThatAreOnAndTheMainRisks() async {
        let settings = await make()
        let text = settings.mcpWarningLines.joined(separator: "\n")

        XCTAssertTrue(text.contains("Mail, Messages, Calendar and Reminders"), text)
        XCTAssertTrue(text.contains("Axel cannot control what that app does with your data"), text)
        XCTAssertTrue(text.contains("cloud model"), text)
        XCTAssertTrue(text.contains("read only"), text)
        XCTAssertTrue(text.contains("instructions"), text)
    }

    func testANewClientShowsItsTokenOnceWithAReadyConfiguration() async throws {
        let settings = await make()

        await settings.setMcp(on: true)
        await settings.confirmMcp(understood: true)

        settings.newClientName = "localcode"
        settings.addMcpClient()

        let token = try XCTUnwrap(settings.newClientToken)

        guard case .running(let port) = settings.app.mcpStatus else {
            return XCTFail("\(settings.app.mcpStatus)")
        }

        XCTAssertEqual(settings.mcpClients.map(\.name), ["localcode"])
        XCTAssertEqual(settings.newClientName, "")
        XCTAssertEqual(settings.mcpAddress, "http://127.0.0.1:\(port)/mcp")
        XCTAssertEqual(settings.newClientConfig, "{\n  \"mcpServers\": {\n    \"axel\": {\n      \"url\": \"http://127.0.0.1:\(port)/mcp\",\n      \"headers\": {\n        \"Authorization\": \"Bearer \(token)\"\n      }\n    }\n  }\n}")

        let reply = try await mcpPost(port: port, token: token, body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)

        XCTAssertEqual(reply.status, 200)

        settings.dismissNewClient()

        XCTAssertNil(settings.newClientToken)
        XCTAssertNil(settings.newClientConfig)

        settings.removeMcpClient("localcode")

        XCTAssertEqual(settings.mcpClients, [])

        let removed = try await mcpPost(port: port, token: token, body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)

        XCTAssertEqual(removed.status, 401)

        await settings.setMcp(on: false)
    }

    func testABadClientNameShowsTheRule() async {
        let settings = await make()

        settings.newClientName = "a/b"
        settings.addMcpClient()

        XCTAssertEqual(settings.mcpClientError, McpClientStore.nameRule)
        XCTAssertNil(settings.newClientToken)
    }

    func testThePortMustBeInTheUserRange() async {
        let settings = await make()

        await settings.setMcpPort(80)

        XCTAssertEqual(settings.mcpPortError, "The port must be from 1024 to 65535.")
        XCTAssertEqual(settings.app.settings.mcpPort, 0)

        await settings.setMcpPort(9123)

        XCTAssertNil(settings.mcpPortError)
        XCTAssertEqual(settings.app.settings.mcpPort, 9123)
    }

    func testTheActivityListShowsCallsAndCanBeCleared() async throws {
        let settings = await make()

        await settings.setMcp(on: true)
        await settings.confirmMcp(understood: true)
        settings.newClientName = "localcode"
        settings.addMcpClient()

        guard case .running(let port) = settings.app.mcpStatus, let token = settings.newClientToken else {
            return XCTFail("\(settings.app.mcpStatus)")
        }

        _ = try await mcpPost(port: port, token: token, body: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"mail_list"}}"#)

        settings.refreshMcpActivity()

        XCTAssertEqual(settings.mcpActivity.map(\.tool), ["mail_list"])
        XCTAssertEqual(SettingsModel.activityLine(settings.mcpActivity[0], calendar: mcpTestCalendar()), "11 Dec 15:40  localcode  mail_list  0 items")

        settings.clearMcpActivity()

        XCTAssertEqual(settings.mcpActivity, [])

        await settings.setMcp(on: false)
    }
}

func mcpTestCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)

    calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!

    return calendar
}
