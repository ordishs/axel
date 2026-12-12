import AxelCore
import AxelTestSupport
import XCTest

final class ResultStoreTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    private func store() throws -> (ResultStore, AxelPaths) {
        let paths = AxelPaths(root: TestFolders.make())

        try paths.ensure()

        return (ResultStore(paths: paths), paths)
    }

    private func outcome(_ name: String, _ offset: TimeInterval, state: RunState = .completed) -> RunOutcome {
        RunOutcome(recipeName: name, started: base.addingTimeInterval(offset), seconds: 4.5, state: state, text: "text of \(name) \(offset)", problems: ["p"], failure: nil, steps: [StepLog(kind: "read", name: "mail", itemCount: 3, seconds: 0.1)], modelName: "m")
    }

    func testSaveThenAllReturnsNewestFirst() throws {
        let (store, paths) = try store()
        let old = try store.save(outcome("A", -100))
        let new = try store.save(outcome("B", 0))
        let middle = try store.save(outcome("A", -50))

        XCTAssertEqual(try store.all().map(\.id), [new.id, middle.id, old.id])
        XCTAssertEqual(try store.all()[0].outcome, outcome("B", 0))
        XCTAssertEqual(try ResultStore(paths: paths).all().map(\.outcome.text), ["text of B 0.0", "text of A -50.0", "text of A -100.0"])
        XCTAssertNotNil(old.id.range(of: #"^\d{8}-\d{6}-[0-9a-f]{8}$"#, options: .regularExpression), old.id)
    }

    func testFilesArePrivate() throws {
        let (store, paths) = try store()
        let saved = try store.save(outcome("A", 0))
        let file = paths.results.appendingPathComponent(saved.id + ".json")

        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)

        try store.markRead(id: saved.id)

        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    }

    func testNewResultIsUnreadAndMarkReadPersists() throws {
        let (store, paths) = try store()
        let first = try store.save(outcome("A", 0))
        let second = try store.save(outcome("A", 10))

        XCTAssertTrue(first.unread)
        XCTAssertEqual(try store.unreadCount(), 2)

        try store.markRead(id: first.id)

        XCTAssertEqual(try store.unreadCount(), 1)
        XCTAssertEqual(try ResultStore(paths: paths).all().map(\.unread), [true, false])
        XCTAssertEqual(try ResultStore(paths: paths).all().first?.id, second.id)
        XCTAssertThrowsError(try store.markRead(id: "../../etc/passwd"))
    }

    func testResultsForRecipeFiltersByName() throws {
        let (store, _) = try store()

        _ = try store.save(outcome("A", 0))
        _ = try store.save(outcome("B", 1))
        _ = try store.save(outcome("A", 2))

        XCTAssertEqual(try store.results(forRecipe: "A").map(\.outcome.started), [base.addingTimeInterval(2), base])
        XCTAssertEqual(try store.results(forRecipe: "C"), [])
    }

    func testPurgeRemovesOnlyOlderThanRetention() throws {
        let (store, _) = try store()

        _ = try store.save(outcome("old", -31 * 86400))
        _ = try store.save(outcome("young", -29 * 86400))

        XCTAssertEqual(try store.purge(olderThanDays: 30, now: base), 1)
        XCTAssertEqual(try store.all().map(\.outcome.recipeName), ["young"])
        XCTAssertEqual(try store.purge(olderThanDays: 30, now: base), 0)
    }

    func testCorruptFileIsSkippedNotFatal() throws {
        let (store, paths) = try store()
        let bad = paths.results.appendingPathComponent("20260101-000000-deadbeef.json")

        try Data("{ not json".utf8).write(to: bad)
        try Data("notes".utf8).write(to: paths.results.appendingPathComponent("readme.txt"))
        _ = try store.save(outcome("A", 0))

        XCTAssertEqual(try store.all().map(\.outcome.recipeName), ["A"])
        XCTAssertEqual(try store.purge(olderThanDays: 1, now: base.addingTimeInterval(10 * 86400)), 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
    }
}
