import AxelCore
import AxelData
import AxelMCP
import AxelTestSupport
import XCTest

final class McpServerTests: XCTestCase {
    private var server: McpServer!
    private var clients: McpClientStore!
    private var token = ""
    private var port: UInt16 = 0

    override func setUp() async throws {
        let box = McpToolbox(data: mcpData(), enabled: { Set(Source.allCases) }, clock: TestClock(now: mcpNow), calendar: mcpCalendar())

        clients = McpClientStore(url: TestFolders.make().appendingPathComponent("mcp-clients.json"))
        token = try clients.add(name: "localcode")
        server = McpServer(handler: McpHandler(toolbox: box, log: McpLog(url: nil), clock: TestClock(now: mcpNow)), clients: clients, port: 0)
        port = try await server.start()
    }

    override func tearDown() async throws {
        server.stop()
    }

    private func request(method: String = "POST", path: String = "/mcp", body: String? = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, headers: [String: String] = [:], auth: String? = nil, host: String? = nil) async throws -> (Int, String, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)

        request.httpMethod = method
        request.httpBody = body.map { Data($0.utf8) }

        if let host {
            request.setValue(host, forHTTPHeaderField: "Host")
        }

        request.setValue("Bearer \(auth ?? token)", forHTTPHeaderField: "Authorization")

        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let configuration = URLSessionConfiguration.ephemeral

        configuration.timeoutIntervalForRequest = 10

        let (data, response) = try await URLSession(configuration: configuration).data(for: request)
        let http = response as! HTTPURLResponse

        return (http.statusCode, String(decoding: data, as: UTF8.self), http)
    }

    func testARequestWithTheTokenGetsAJSONReply() async throws {
        let (status, body, http) = try await request()

        XCTAssertEqual(status, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertTrue(body.contains("\"result\""))
    }

    func testAMissingWrongOrRemovedTokenIsRejected() async throws {
        var bare = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)

        bare.httpMethod = "POST"
        bare.httpBody = Data("{}".utf8)

        let (_, response) = try await URLSession.shared.data(for: bare)

        XCTAssertEqual((response as! HTTPURLResponse).statusCode, 401)

        let wrong = try await request(auth: "wrong")
        let shorter = try await request(auth: String(token.dropLast()))

        XCTAssertEqual(wrong.0, 401)
        XCTAssertEqual(wrong.2.value(forHTTPHeaderField: "WWW-Authenticate"), "Bearer")
        XCTAssertEqual(shorter.0, 401)

        try clients.remove(name: "localcode")

        let removed = try await request()

        XCTAssertEqual(removed.0, 401)
    }

    func testAnotherHostNameOrAForeignOriginIsRejectedEvenWithTheToken() async throws {
        let host = try await request(host: "evil.example.com")
        let origin = try await request(headers: ["Origin": "https://evil.example.com"])
        let local = try await request(headers: ["Origin": "http://localhost:3000"])

        XCTAssertEqual(host.0, 403)
        XCTAssertEqual(origin.0, 403)
        XCTAssertEqual(local.0, 200)
    }

    func testAWrongPathOrMethodIsRejected() async throws {
        let path = try await request(path: "/other")
        let get = try await request(method: "GET", body: nil)

        XCTAssertEqual(path.0, 404)
        XCTAssertEqual(get.0, 405)
        XCTAssertEqual(get.2.value(forHTTPHeaderField: "Allow"), "POST")
    }

    func testANotificationReturns202WithoutABody() async throws {
        let (status, body, _) = try await request(body: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)

        XCTAssertEqual(status, 202)
        XCTAssertTrue(body.isEmpty)
    }

    func testABodyOverTheLimitIsRejected() async throws {
        let (status, _, _) = try await request(body: String(repeating: "a", count: McpServer.maxBodyBytes + 10))

        XCTAssertEqual(status, 413)
    }

    func testAToolCallWorksOverHTTP() async throws {
        let (status, body, _) = try await request(body: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mail_read","arguments":{"id":7}}}"#)

        XCTAssertEqual(status, 200)
        XCTAssertTrue(body.contains("The full text of the invoice mail."), body)
    }

    func testTheListenerIsOnLoopbackOnly() throws {
        let process = Process()
        let pipe = Pipe()

        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()

        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

        XCTAssertTrue(output.contains("127.0.0.1:\(port)"), output)
        XCTAssertFalse(output.contains("*:\(port)"), output)
    }

    func testStopClosesThePortAndASecondServerOnTheSamePortFailsWhileTheFirstRuns() async throws {
        let box = McpToolbox(data: mcpData(), enabled: { Set(Source.allCases) }, clock: TestClock(now: mcpNow), calendar: mcpCalendar())
        let second = McpServer(handler: McpHandler(toolbox: box, log: McpLog(url: nil), clock: TestClock(now: mcpNow)), clients: clients, port: port)

        do {
            _ = try await second.start()
            XCTFail("the port is in use")
        } catch {}

        server.stop()

        try await Task.sleep(nanoseconds: 300_000_000)

        do {
            _ = try await request()
            XCTFail("the server is stopped")
        } catch {}
    }

    func testAToolCallThatTakesLongerThanTheReceiveTimeoutStillGetsItsReply() async throws {
        let data = mcpData()

        data.mailDelay = 1.2

        let box = McpToolbox(data: data, enabled: { Set(Source.allCases) }, clock: TestClock(now: mcpNow), calendar: mcpCalendar())
        let slow = McpServer(handler: McpHandler(toolbox: box, log: McpLog(url: nil), clock: TestClock(now: mcpNow)), clients: clients, port: 0, receiveTimeout: 0.4)
        let slowPort = try await slow.start()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(slowPort)/mcp")!)

        request.httpMethod = "POST"
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mail_list"}}"#.utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (body, response) = try await URLSession.shared.data(for: request)

        XCTAssertEqual((response as! HTTPURLResponse).statusCode, 200)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Invoice 42"))

        slow.stop()
    }

    func testAClientThatSendsNothingIsDroppedAfterTheReceiveTimeout() async throws {
        let box = McpToolbox(data: mcpData(), enabled: { Set(Source.allCases) }, clock: TestClock(now: mcpNow), calendar: mcpCalendar())
        let quick = McpServer(handler: McpHandler(toolbox: box, log: McpLog(url: nil), clock: TestClock(now: mcpNow)), clients: clients, port: 0, receiveTimeout: 0.3)
        let quickPort = try await quick.start()
        let task = URLSession.shared.streamTask(withHostName: "127.0.0.1", port: Int(quickPort))

        task.resume()
        try await task.write(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(quickPort)\r\n".utf8), timeout: 5)

        let began = Date()
        let (data, end) = try await task.readData(ofMinLength: 1, maxLength: 1000, timeout: 5)

        XCTAssertTrue(end)
        XCTAssertEqual(data?.count ?? 0, 0)
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)

        quick.stop()
    }
}
