import AxelCore
import AxelMLX
import XCTest

struct MissingModelFolder: Error, CustomStringConvertible {
    var description: String { "Set AXEL_TEST_MODEL_DIR to a folder with a supported MLX model" }
}

final class BuiltInModelTests: XCTestCase {
    private func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["AXEL_TEST_MODEL_DIR"], !path.isEmpty else {
            XCTFail("Set AXEL_TEST_MODEL_DIR to a folder with a supported MLX model")

            throw MissingModelFolder()
        }

        return URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true)
    }

    private func model(idle: Int = 300) throws -> BuiltInModel {
        let folder = try folder()

        return BuiltInModel(folder: folder, profile: ModelCatalog.profile(forFolderName: folder.lastPathComponent) ?? .untested, idleUnloadSeconds: idle)
    }

    func testSupportsKnownTypesAndRejectsUnknown() async {
        let known = await BuiltInModel.supports(modelType: "qwen3_5")
        let unknown = await BuiltInModel.supports(modelType: "inkling2_loop")
        let empty = await BuiltInModel.supports(modelType: "")

        XCTAssertTrue(known)
        XCTAssertFalse(unknown)
        XCTAssertFalse(empty)
    }

    func testMissingFolderIsNotFound() async {
        let model = BuiltInModel(folder: URL(fileURLWithPath: "/nonexistent/No-Such-Model"), profile: .untested, idleUnloadSeconds: 300)

        do {
            _ = try await model.respond(system: "s", user: "u", options: ModelOptions())
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelError, .notFound("No-Such-Model"))
        }

        do {
            _ = try await model.countTokens("abc")
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelError, .notFound("No-Such-Model"))
        }
    }

    func testRespondsWithRealText() async throws {
        let model = try model()
        let reply = try await model.respond(system: "Reply with one word.", user: "Say ready", options: ModelOptions(maxOutputTokens: 200))

        XCTAssertTrue(reply.text.lowercased().contains("ready"), reply.text)
        XCTAssertGreaterThan(reply.promptTokens, 0)
        XCTAssertGreaterThan(reply.outputTokens, 0)
        XCTAssertGreaterThan(reply.seconds, 0)
        XCTAssertEqual(model.name, try folder().lastPathComponent)
        XCTAssertGreaterThan(model.contextTokens, 0)
    }

    func testNoHistoryBetweenCalls() async throws {
        let model = try model()

        _ = try await model.respond(system: "You are a helpful assistant.", user: "Remember the word zebra.", options: ModelOptions(maxOutputTokens: 200))

        let second = try await model.respond(system: "You are a helpful assistant.", user: "Which word did I ask you to remember? If none, say none.", options: ModelOptions(maxOutputTokens: 200))

        XCTAssertFalse(second.text.lowercased().contains("zebra"), second.text)
    }

    func testCountTokensIsPositiveAndGrowsWithText() async throws {
        let model = try model()
        let short = try await model.countTokens("Hello")
        let long = try await model.countTokens(String(repeating: "Hello there, how are you today? ", count: 50))

        XCTAssertGreaterThan(short, 0)
        XCTAssertGreaterThan(long, short * 20)
        XCTAssertLessThan(long, 50 * 32)
    }

    func testUnloadsAfterIdle() async throws {
        let model = try model(idle: 1)

        _ = try await model.respond(system: "Reply with one word.", user: "Say ready", options: ModelOptions(maxOutputTokens: 50))

        let loadedAfterCall = await model.isLoaded

        try await Task.sleep(nanoseconds: 3_000_000_000)

        let loadedAfterIdle = await model.isLoaded
        let again = try await model.respond(system: "Reply with one word.", user: "Say ready", options: ModelOptions(maxOutputTokens: 50))

        XCTAssertTrue(loadedAfterCall)
        XCTAssertFalse(loadedAfterIdle)
        XCTAssertTrue(again.text.lowercased().contains("ready"), again.text)
    }

    func testNoThinkTagsInReply() async throws {
        let reply = try await model().respond(system: "Answer in one short sentence.", user: "What is 17 plus 25? Think step by step.", options: ModelOptions(maxOutputTokens: 400))

        XCTAssertFalse(reply.text.contains("<think>"), reply.text)
        XCTAssertFalse(reply.text.contains("</think>"), reply.text)
        XCTAssertTrue(reply.text.contains("42"), reply.text)
    }
}
