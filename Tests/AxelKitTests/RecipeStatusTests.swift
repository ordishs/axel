import AxelCore
import AxelData
@testable import AxelKit
import XCTest

final class RecipeStatusTests: XCTestCase {
    private func result(_ steps: [StepLog], at seconds: Double) -> StoredResult {
        let run = RunOutcome(recipeName: "Digest", started: Date(timeIntervalSince1970: seconds), seconds: 1, state: .completed, text: "", steps: steps, modelName: "")
        return StoredResult(id: UUID().uuidString, outcome: run, unread: false)
    }

    func testFailedReadIsVisibleUntilNextRunReadsThatSource() {
        let denied = StepLog(kind: "read", name: "inbox", itemCount: 0, seconds: 1, problem: "Missing permission", source: .mail, missingPermission: .fullDiskAccess)
        let empty = StepLog(kind: "read", name: "other", itemCount: 0, seconds: 1, source: .mail)
        let partial = result([denied, empty], at: 1)
        let unrelated = result([StepLog(kind: "read", name: "mail", itemCount: 3, seconds: 1, source: .notes)], at: 2)
        let status = SourceReadStatus(source: .mail, enabled: true, results: [unrelated, partial])
        XCTAssertEqual(status.issue, "Mail access needed")
        XCTAssertEqual(status.permission, .fullDiskAccess)
        XCTAssertEqual(status.runDate, partial.outcome.started)

        let recovered = SourceReadStatus(source: .mail, enabled: true, results: [result([empty], at: 3), partial])
        XCTAssertNil(recovered.issue)
        XCTAssertEqual(recovered.detail, "Read successfully · 0 messages")
    }

    func testLegacyLogsUseExplicitSourceErrorsAndNeverGuessFromAliases() throws {
        let json = #"[{"kind":"read","name":"mail","seconds":1,"itemCount":0},{"kind":"read","name":"inbox","seconds":1,"problem":"Could not read WhatsApp: Axel does not have the Full Disk Access permission."}]"#
        let runs = [result(try JSONDecoder().decode([StepLog].self, from: Data(json.utf8)), at: 1)]
        XCTAssertNil(SourceReadStatus(source: .mail, enabled: true, results: runs).read)
        XCTAssertEqual(SourceReadStatus(source: .whatsapp, enabled: true, results: runs).permission, .fullDiskAccess)
        XCTAssertEqual(SourceReadStatus(source: .whatsapp, enabled: false, results: runs).issue, "WhatsApp is off")
        let newer = result([StepLog(kind: "read", name: "inbox", itemCount: 2, seconds: 1)], at: 2)
        XCTAssertNil(SourceReadStatus(source: .whatsapp, enabled: true, results: [newer] + runs).issue)
    }
}
