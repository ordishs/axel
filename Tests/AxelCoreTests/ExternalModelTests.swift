import AxelCore
import AxelTestSupport
import XCTest

final class ExternalModelTests: XCTestCase {
    private static let ok = #"{"choices":[{"message":{"role":"assistant","content":"TODAY\nDentist"}}],"usage":{"prompt_tokens":11,"completion_tokens":3}}"#

    private func server(_ response: LocalHTTPServer.Response) throws -> LocalHTTPServer {
        let server = try LocalHTTPServer { _ in response }

        addTeardownBlock { server.stop() }

        return server
    }

    private func model(_ server: LocalHTTPServer, key: String? = nil, suffix: String = "/v1", timeout: TimeInterval = 10) -> ExternalModel {
        ExternalModel(config: ExternalConfig(address: server.baseURL.absoluteString + suffix, model: "Qwen", contextTokens: 12345), key: key, timeout: timeout)
    }

    private func failure(_ model: ExternalModel) async -> ModelError? {
        do {
            _ = try await model.respond(system: "s", user: "u", options: ModelOptions())

            return nil
        } catch {
            return error as? ModelError
        }
    }

    func testSendsExpectedRequestAndReturnsContent() async throws {
        let server = try server(.json(Self.ok))
        let model = model(server)
        let reply = try await model.respond(system: "the system", user: "the user", options: ModelOptions(maxOutputTokens: 777))
        let request = try XCTUnwrap(server.requests.first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        let tokens = try await model.countTokens("1234567")

        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/chat/completions")
        XCTAssertEqual(request.header("Content-Type"), "application/json")
        XCTAssertEqual(body["model"] as? String, "Qwen")
        XCTAssertEqual(body["max_tokens"] as? Int, 777)
        XCTAssertEqual(body["temperature"] as? Double, 0.6)
        XCTAssertEqual(body["stream"] as? Bool, false)
        XCTAssertEqual(messages, [["role": "system", "content": "the system"], ["role": "user", "content": "the user"]])
        XCTAssertEqual(reply.text, "TODAY\nDentist")
        XCTAssertEqual(reply.promptTokens, 11)
        XCTAssertEqual(reply.outputTokens, 3)
        XCTAssertEqual(model.contextTokens, 12345)
        XCTAssertEqual(model.name, "Qwen")
        XCTAssertEqual(tokens, 3)
        XCTAssertEqual(server.requests.count, 1)
    }

    func testNoAuthorizationHeaderWithoutKey() async throws {
        let server = try server(.json(Self.ok))

        _ = try await model(server).respond(system: "s", user: "u", options: ModelOptions())
        _ = try await model(server, key: "").respond(system: "s", user: "u", options: ModelOptions())

        XCTAssertEqual(server.requests.map { $0.header("Authorization") }, [nil, nil])
    }

    func testBearerHeaderWithKey() async throws {
        let server = try server(.json(Self.ok))

        _ = try await model(server, key: "test-key-1").respond(system: "s", user: "u", options: ModelOptions())

        XCTAssertEqual(server.requests.first?.header("Authorization"), "Bearer test-key-1")
    }

    func testTrailingSlashInAddress() async throws {
        let server = try server(.json(Self.ok))

        _ = try await model(server, suffix: "/v1/").respond(system: "s", user: "u", options: ModelOptions())
        _ = try await model(server, suffix: "").respond(system: "s", user: "u", options: ModelOptions())

        XCTAssertEqual(server.requests.map(\.path), ["/v1/chat/completions", "/chat/completions"])
    }

    func testThinkTagsRemoved() async throws {
        let server = try server(.json(#"{"choices":[{"message":{"content":"<think>hmm</think>\n\nSKIPPED"}}]}"#))
        let reply = try await model(server).respond(system: "s", user: "u", options: ModelOptions())

        XCTAssertEqual(reply.text, "SKIPPED")
        XCTAssertGreaterThan(reply.promptTokens, 0)
    }

    func testHTTP401GivesServerErrorWithMessage() async throws {
        let withMessage = await failure(model(try server(.json(#"{"error":{"message":"API key required"}}"#, status: 401))))
        let plain = await failure(model(try server(LocalHTTPServer.Response(status: 502, body: Data(String(repeating: "x", count: 500).utf8)))))

        XCTAssertEqual(withMessage, .server("HTTP 401: API key required"))
        XCTAssertEqual(plain, .server("HTTP 502: " + String(repeating: "x", count: 200)))
    }

    func testHTTP200WithErrorObject() async throws {
        let found = await failure(model(try server(.json(#"{"error":{"message":"model not loaded"}}"#))))

        XCTAssertEqual(found, .server("model not loaded"))
    }

    func testEmptyContentIsEmptyReply() async throws {
        let empty = await failure(model(try server(.json(#"{"choices":[{"message":{"content":"  "}}]}"#))))
        let null = await failure(model(try server(.json(#"{"choices":[{"message":{"content":null}}]}"#))))

        XCTAssertEqual(empty, .emptyReply)
        XCTAssertEqual(null, .emptyReply)
    }

    func testMissingChoices() async throws {
        let none = await failure(model(try server(.json(#"{"object":"x"}"#))))
        let emptyList = await failure(model(try server(.json(#"{"choices":[]}"#))))
        let notJSON = await failure(model(try server(LocalHTTPServer.Response(body: Data("<html>".utf8)))))

        XCTAssertEqual(none, .server("The reply has no choices."))
        XCTAssertEqual(emptyList, .server("The reply has no choices."))
        XCTAssertEqual(notJSON, .server("The reply has no choices."))
    }

    func testConnectionRefusedIsUnreachableWithHost() async throws {
        let server = try LocalHTTPServer { _ in .json(Self.ok) }
        let closed = model(server)

        server.stop()
        try await Task.sleep(nanoseconds: 200_000_000)

        let refused = await failure(closed)
        let noHost = await failure(ExternalModel(config: ExternalConfig(address: "http://no-such-host.invalid/v1", model: "m"), key: nil, timeout: 10))
        let badAddress = await failure(ExternalModel(config: ExternalConfig(address: "not an address", model: "m"), key: nil))

        XCTAssertEqual(refused, .unreachable("127.0.0.1"))
        XCTAssertEqual(noHost, .unreachable("no-such-host.invalid"))
        XCTAssertEqual(badAddress, .unreachable("not an address"))
    }

    func testTimeoutIsUnreachable() async throws {
        let found = await failure(model(try server(.json(Self.ok, delay: 2)), timeout: 0.5))

        XCTAssertEqual(found, .unreachable("127.0.0.1"))
    }

    func testTestMethodReturnsReply() async throws {
        let server = try server(.json(#"{"choices":[{"message":{"content":" ready \n"}}]}"#))
        let text = try await model(server).test()
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(server.requests.first).body) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])

        XCTAssertEqual(text, "ready")
        XCTAssertEqual(body["max_tokens"] as? Int, 200)
        XCTAssertEqual(messages.last, ["role": "user", "content": "Reply with the single word: ready"])
    }
}
