import AxelCore
import XCTest

final class ReplyCleanerTests: XCTestCase {
    func testRemovesThinkBlock() throws {
        XCTAssertEqual(try ReplyCleaner.clean("<think>plan</think>\nTODAY"), "TODAY")
        XCTAssertEqual(try ReplyCleaner.clean("A<think>one\ntwo</think>B<think>three</think>C"), "ABC")
    }

    func testRemovesUnclosedThink() throws {
        XCTAssertEqual(try ReplyCleaner.clean("answer<think>more"), "answer")
    }

    func testWhitespaceOnlyThrowsEmptyReply() {
        XCTAssertThrowsError(try ReplyCleaner.clean("  \n\t ")) { XCTAssertEqual($0 as? ModelError, .emptyReply) }
        XCTAssertThrowsError(try ReplyCleaner.clean("")) { XCTAssertEqual($0 as? ModelError, .emptyReply) }
    }

    func testThinkOnlyThrowsEmptyReply() {
        XCTAssertThrowsError(try ReplyCleaner.clean("<think>only thoughts</think>  ")) { XCTAssertEqual($0 as? ModelError, .emptyReply) }
        XCTAssertThrowsError(try ReplyCleaner.clean("<think>never closed")) { XCTAssertEqual($0 as? ModelError, .emptyReply) }
    }

    func testPlainTextIsTrimmedOnly() throws {
        XCTAssertEqual(try ReplyCleaner.clean("  TODAY\n\nA < B and x > y  \n"), "TODAY\n\nA < B and x > y")
    }

    func testUserMessages() {
        XCTAssertEqual(ModelError.noModel.userMessage, "No model is installed. Open Settings to download one.")
        XCTAssertEqual(ModelError.notFound("Q").userMessage, "The model \"Q\" is not on this Mac.")
        XCTAssertEqual(ModelError.outOfMemory.userMessage, "The model needs more memory than this Mac has free. Close other apps or choose a smaller model.")
        XCTAssertEqual(ModelError.unreachable("10.0.0.5").userMessage, "Axel cannot reach the model server at 10.0.0.5.")
        XCTAssertEqual(ModelError.server("bad key").userMessage, "The model server reported: bad key")
        XCTAssertEqual(ModelError.emptyReply.userMessage, "The model returned no text.")
        XCTAssertEqual(ModelError.loadFailed("the weights file is damaged").userMessage, "Axel cannot run the model: the weights file is damaged")
    }
}
