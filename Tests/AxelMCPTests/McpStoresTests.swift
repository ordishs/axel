import AxelMCP
import AxelTestSupport
import XCTest

final class McpClientStoreTests: XCTestCase {
    private func file() -> URL {
        TestFolders.make().appendingPathComponent("mcp-clients.json")
    }

    func testAddReturnsATokenThatAuthenticatesTheClient() throws {
        let store = McpClientStore(url: file())
        let token = try store.add(name: "localcode")

        XCTAssertEqual(token.count, 64)
        XCTAssertTrue(token.allSatisfy { $0.isHexDigit })
        XCTAssertEqual(store.authenticate(token)?.name, "localcode")
        XCTAssertEqual(store.all.map(\.name), ["localcode"])
    }

    func testWrongEmptyAndShortenedTokensDoNotAuthenticate() throws {
        let store = McpClientStore(url: file())
        let token = try store.add(name: "localcode")

        XCTAssertNil(store.authenticate("wrong"))
        XCTAssertNil(store.authenticate(""))
        XCTAssertNil(store.authenticate(String(token.dropLast())))
        XCTAssertNil(store.authenticate(token.uppercased()))
    }

    func testTheFileHoldsNoTokenAndOnlyTheOwnerCanReadIt() throws {
        let url = file()
        let store = McpClientStore(url: url)
        let token = try store.add(name: "localcode")
        let text = try String(contentsOf: url, encoding: .utf8)

        XCTAssertFalse(text.contains(token))
        XCTAssertTrue(text.contains("localcode"))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testClientsSurviveAReload() throws {
        let url = file()
        let token = try McpClientStore(url: url).add(name: "localcode")
        let reloaded = McpClientStore(url: url)

        XCTAssertEqual(reloaded.authenticate(token)?.name, "localcode")
    }

    func testTwoClientsHaveDifferentTokens() throws {
        let store = McpClientStore(url: file())
        let first = try store.add(name: "one")
        let second = try store.add(name: "two")

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(store.authenticate(first)?.name, "one")
        XCTAssertEqual(store.authenticate(second)?.name, "two")
    }

    func testRemovedClientNoLongerAuthenticates() throws {
        let url = file()
        let store = McpClientStore(url: url)
        let token = try store.add(name: "localcode")

        try store.remove(name: "localcode")

        XCTAssertNil(store.authenticate(token))
        XCTAssertNil(McpClientStore(url: url).authenticate(token))
        XCTAssertEqual(store.all, [])
    }

    func testDuplicateAndInvalidNamesAreRejected() throws {
        let store = McpClientStore(url: file())

        _ = try store.add(name: "localcode")

        XCTAssertThrowsError(try store.add(name: "LocalCode")) { XCTAssertEqual(($0 as? McpError)?.message, "A client named LocalCode already exists.") }
        XCTAssertThrowsError(try store.add(name: "")) { XCTAssertEqual(($0 as? McpError)?.message, McpClientStore.nameRule) }
        XCTAssertThrowsError(try store.add(name: " lead")) { XCTAssertEqual(($0 as? McpError)?.message, McpClientStore.nameRule) }
        XCTAssertThrowsError(try store.add(name: "a/b")) { XCTAssertEqual(($0 as? McpError)?.message, McpClientStore.nameRule) }
        XCTAssertThrowsError(try store.add(name: String(repeating: "a", count: 41))) { XCTAssertEqual(($0 as? McpError)?.message, McpClientStore.nameRule) }
        XCTAssertEqual(store.all.count, 1)
    }
}

final class McpLogTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    func testRecentReturnsTheNewestEntriesFirst() {
        let log = McpLog(url: TestFolders.make().appendingPathComponent("mcp-log.jsonl"))

        log.record(McpLogEntry(time: base, client: "localcode", tool: "mail_list", arguments: "{}", outcome: .ok, detail: "3 items"))
        log.record(McpLogEntry(time: base.addingTimeInterval(5), client: "localcode", tool: "mail_read", arguments: "{\"id\":7}", outcome: .error, detail: "No mail with id 7."))

        let recent = log.recent(limit: 10)

        XCTAssertEqual(recent.map(\.tool), ["mail_read", "mail_list"])
        XCTAssertEqual(recent[0].outcome, .error)
        XCTAssertEqual(recent[0].detail, "No mail with id 7.")
        XCTAssertEqual(recent[1].time, base)
        XCTAssertEqual(log.recent(limit: 1).map(\.tool), ["mail_read"])
    }

    func testTheLogKeepsOnlyTheNewestEntries() {
        let log = McpLog(url: TestFolders.make().appendingPathComponent("mcp-log.jsonl"), keep: 5)

        for index in 0..<12 {
            log.record(McpLogEntry(time: base.addingTimeInterval(Double(index)), client: "c", tool: "tool\(index)", arguments: "{}", outcome: .ok, detail: ""))
        }

        let recent = log.recent(limit: 100)

        XCTAssertLessThanOrEqual(recent.count, 10)
        XCTAssertEqual(Array(recent.prefix(5)).map(\.tool), ["tool11", "tool10", "tool9", "tool8", "tool7"])
    }

    func testOnlyTheOwnerCanReadTheLogAndClearEmptiesIt() throws {
        let url = TestFolders.make().appendingPathComponent("mcp-log.jsonl")
        let log = McpLog(url: url)

        log.record(McpLogEntry(time: base, client: "c", tool: "mail_list", arguments: "{}", outcome: .ok, detail: ""))

        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        log.clear()

        XCTAssertEqual(log.recent(limit: 10), [])
    }

    func testALogWithoutAFileRecordsNothing() {
        let log = McpLog(url: nil)

        log.record(McpLogEntry(time: base, client: "c", tool: "mail_list", arguments: "{}", outcome: .ok, detail: ""))

        XCTAssertEqual(log.recent(limit: 10), [])
    }
}
