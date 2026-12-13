import AxelCore
import AxelData
import AxelTestSupport
import XCTest

final class SinceLastRunTests: XCTestCase {
    private let now = isoDate("2026-12-12T09:00:00Z")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)

        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!

        return calendar
    }

    private func mail(_ id: Int, _ date: String) -> MailItem {
        MailItem(id: id, date: isoDate(date), read: false, from: "a@b.c", subject: "S\(id)", preview: "p")
    }

    private func chat(_ date: String, _ text: String) -> ChatMessage {
        ChatMessage(date: isoDate(date), chat: "c", sender: "s", fromMe: false, text: text)
    }

    private func recipe(_ action: ReadAction) -> Recipe {
        Recipe(name: "R", trigger: .manual, steps: [.read(action, as: "data"), .ask(text: "Sum", with: ["data"], as: "answer"), .show("answer")])
    }

    private func run(_ data: FakeData, _ action: ReadAction, last: [String: Date] = [:]) async -> RunOutcome {
        await RecipeRunner(data: data, model: ScriptedModel(replies: [.success("ok")]), clock: TestClock(now: now), calendar: calendar).run(recipe(action), lastReads: last)
    }

    func testWrapperKeepsTheNameSourceAndBaseOfTheAction() {
        let base = ReadAction.mailList(sinceDays: 3, limit: 10, unreadOnly: false, previewChars: 100)
        let wrapped = base.withLastRun(true)

        XCTAssertEqual(wrapped, .sinceLastRun(base))
        XCTAssertTrue(wrapped.usesLastRun)
        XCTAssertFalse(base.usesLastRun)
        XCTAssertEqual(wrapped.base, base)
        XCTAssertEqual(wrapped.name, "mail.list")
        XCTAssertEqual(wrapped.source, .mail)
        XCTAssertEqual(wrapped.withLastRun(true), wrapped)
        XCTAssertEqual(wrapped.withLastRun(false), base)
        XCTAssertEqual(RecipeRunner.kind(of: wrapped), .mail)
    }

    func testOnlyActionsWithATimeRangeTakeTheChoice() {
        XCTAssertTrue(ReadAction.mailList(sinceDays: 1, limit: 1, unreadOnly: false, previewChars: 1).hasTimeRange)
        XCTAssertTrue(ReadAction.mailSearch(query: "q", sinceDays: 1, limit: 1, previewChars: 1).hasTimeRange)
        XCTAssertTrue(ReadAction.messagesRecent(sinceHours: 1, limit: 1).hasTimeRange)
        XCTAssertTrue(ReadAction.messagesSearch(query: "q", sinceDays: 1, limit: 1).hasTimeRange)
        XCTAssertTrue(ReadAction.whatsappRecent(sinceHours: 1, limit: 1).hasTimeRange)
        XCTAssertTrue(ReadAction.whatsappSearch(query: "q", sinceDays: 1, limit: 1).hasTimeRange)
        XCTAssertFalse(ReadAction.calendarEvents(.today).hasTimeRange)
        XCTAssertFalse(ReadAction.remindersList(.all_open).hasTimeRange)
        XCTAssertFalse(ReadAction.notesSearch(query: "q", limit: 1).hasTimeRange)
        XCTAssertFalse(ReadAction.mailRead(from: "mail", limit: 1, chars: 1).hasTimeRange)
        XCTAssertEqual(ReadAction.calendarEvents(.today).withLastRun(true), .calendarEvents(.today))
    }

    func testFirstRunUsesTheRangeOfTheStep() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T08:00:00Z"), mail(2, "2026-12-10T08:00:00Z")]

        let outcome = await run(data, .sinceLastRun(.mailList(sinceDays: 3, limit: 10, unreadOnly: false, previewChars: 100)))

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [3])
        XCTAssertEqual(outcome.steps[0].itemCount, 2)
        XCTAssertNil(outcome.steps[0].note)
        XCTAssertEqual(outcome.state, .completed)
    }

    func testLaterRunKeepsOnlyMailAfterTheLastRun() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T08:00:00Z"), mail(2, "2026-12-12T03:00:00Z"), mail(3, "2026-12-11T20:00:00Z")]

        let outcome = await run(data, .sinceLastRun(.mailList(sinceDays: 7, limit: 10, unreadOnly: false, previewChars: 100)), last: ["data": isoDate("2026-12-12T04:00:00Z")])

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [1])
        XCTAssertEqual(outcome.steps[0].itemCount, 1)
        XCTAssertNil(outcome.steps[0].note)
    }

    func testAnItemAtTheExactTimeOfTheLastRunIsKept() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T04:00:01Z"), mail(2, "2026-12-12T04:00:00Z")]

        let outcome = await run(data, .sinceLastRun(.mailList(sinceDays: 7, limit: 10, unreadOnly: false, previewChars: 100)), last: ["data": isoDate("2026-12-12T04:00:00Z")])

        XCTAssertEqual(outcome.steps[0].itemCount, 2)
    }

    func testTheRangeCoversTheWholeGapInDays() async {
        let data = FakeData()

        _ = await run(data, .sinceLastRun(.mailSearch(query: "bank", sinceDays: 2, limit: 10, previewChars: 100)), last: ["data": isoDate("2026-12-09T21:00:00Z")])

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [3])
        XCTAssertEqual(data.mailQueries.map(\.search), ["bank"])
    }

    func testMessagesUseHoursRoundedUp() async {
        let data = FakeData()

        data.messageItems = [chat("2026-12-12T08:30:00Z", "new"), chat("2026-12-12T03:00:00Z", "old")]

        let outcome = await run(data, .sinceLastRun(.messagesRecent(sinceHours: 24, limit: 50)), last: ["data": isoDate("2026-12-12T03:30:00Z")])

        XCTAssertEqual(data.windows, ["messages:6:50"])
        XCTAssertEqual(outcome.steps[0].itemCount, 1)
    }

    func testWhatsAppAndTheSearchesUseTheLastRunToo() async {
        let data = FakeData()

        data.whatsappItems = [chat("2026-12-12T08:30:00Z", "invoice new"), chat("2026-12-11T03:00:00Z", "invoice old")]
        data.messageItems = [chat("2026-12-12T08:30:00Z", "invoice new"), chat("2026-12-11T03:00:00Z", "invoice old")]

        let last = ["data": isoDate("2026-12-11T12:00:00Z")]
        let recent = await run(data, .sinceLastRun(.whatsappRecent(sinceHours: 2, limit: 50)), last: last)
        let whatsapp = await run(data, .sinceLastRun(.whatsappSearch(query: "invoice", sinceDays: 9, limit: 20)), last: last)
        let messages = await run(data, .sinceLastRun(.messagesSearch(query: "invoice", sinceDays: 9, limit: 20)), last: last)

        XCTAssertEqual(data.windows, ["whatsapp:21:50"])
        XCTAssertEqual(data.searches, ["whatsapp:invoice:1:20", "messages:invoice:1:20"])
        XCTAssertEqual(recent.steps[0].itemCount, 1)
        XCTAssertEqual(whatsapp.steps[0].itemCount, 1)
        XCTAssertEqual(messages.steps[0].itemCount, 1)
    }

    func testALongGapIsCutAt30DaysWithANote() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-01T08:00:00Z"), mail(2, "2026-11-01T08:00:00Z")]
        data.messageItems = [chat("2026-12-01T08:00:00Z", "in"), chat("2026-11-01T08:00:00Z", "out")]

        let last = ["data": isoDate("2026-09-01T09:00:00Z")]
        let mailRun = await run(data, .sinceLastRun(.mailList(sinceDays: 2, limit: 10, unreadOnly: false, previewChars: 100)), last: last)
        let chatRun = await run(data, .sinceLastRun(.messagesRecent(sinceHours: 24, limit: 50)), last: last)

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [30])
        XCTAssertEqual(data.windows, ["messages:720:50"])
        XCTAssertEqual(mailRun.steps[0].itemCount, 1)
        XCTAssertEqual(chatRun.steps[0].itemCount, 1)
        XCTAssertEqual(mailRun.steps[0].note, "The last run was more than 30 days ago. Axel read the last 30 days.")
        XCTAssertEqual(chatRun.steps[0].note, "The last run was more than 30 days ago. Axel read the last 30 days.")
        XCTAssertEqual(mailRun.state, .completed)
    }

    func testAFullReadGivesANoteThatOlderNewItemsAreMissing() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T08:00:00Z"), mail(2, "2026-12-12T07:00:00Z"), mail(3, "2026-12-12T06:00:00Z")]

        let outcome = await run(data, .sinceLastRun(.mailList(sinceDays: 2, limit: 2, unreadOnly: false, previewChars: 100)), last: ["data": isoDate("2026-12-12T01:00:00Z")])

        XCTAssertEqual(outcome.steps[0].itemCount, 2)
        XCTAssertEqual(outcome.steps[0].note, "Axel reached the limit of 2 items. Older new items are not included.")
    }

    func testAStepWithoutTheChoiceIgnoresTheLastRun() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T08:00:00Z"), mail(2, "2026-12-10T08:00:00Z")]

        let outcome = await run(data, .mailList(sinceDays: 5, limit: 10, unreadOnly: false, previewChars: 100), last: ["data": isoDate("2026-12-12T04:00:00Z")])

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [5])
        XCTAssertEqual(outcome.steps[0].itemCount, 2)
    }

    func testALastRunInTheFutureDoesNotBreakTheRead() async {
        let data = FakeData()

        data.mailItems = [mail(1, "2026-12-12T08:00:00Z")]

        let outcome = await run(data, .sinceLastRun(.mailList(sinceDays: 5, limit: 10, unreadOnly: false, previewChars: 100)), last: ["data": isoDate("2026-12-13T04:00:00Z")])

        XCTAssertEqual(data.mailQueries.map(\.sinceDays), [1])
        XCTAssertEqual(outcome.steps[0].itemCount, 0)
        XCTAssertEqual(outcome.state, .completed)
    }
}

final class ReadStateStoreTests: XCTestCase {
    private let first = isoDate("2026-12-12T09:00:00Z")
    private let second = isoDate("2026-12-13T09:00:00Z")

    func testAnUnknownRecipeHasNoTimes() throws {
        let store = ReadStateStore(paths: AxelPaths(root: TestFolders.make()))

        XCTAssertEqual(try store.times(for: "digest"), [:])
    }

    func testRecordedTimesSurviveANewStore() throws {
        let paths = AxelPaths(root: TestFolders.make())

        try ReadStateStore(paths: paths).record(recipeID: "digest", times: ["mail": first, "messages": first], keep: ["mail", "messages"])

        XCTAssertEqual(try ReadStateStore(paths: paths).times(for: "digest"), ["mail": first, "messages": first])
        XCTAssertEqual(try ReadStateStore(paths: paths).times(for: "other"), [:])
    }

    func testRecordKeepsEarlierTimesOfStepsThatAreStillInTheRecipe() throws {
        let store = ReadStateStore(paths: AxelPaths(root: TestFolders.make()))

        try store.record(recipeID: "digest", times: ["mail": first, "messages": first, "gone": first], keep: ["mail", "messages", "gone"])
        try store.record(recipeID: "digest", times: ["mail": second], keep: ["mail", "messages"])

        XCTAssertEqual(try store.times(for: "digest"), ["mail": second, "messages": first])
    }

    func testRemoveForgetsOneRecipeOnly() throws {
        let store = ReadStateStore(paths: AxelPaths(root: TestFolders.make()))

        try store.record(recipeID: "digest", times: ["mail": first], keep: ["mail"])
        try store.record(recipeID: "recent", times: ["mail": second], keep: ["mail"])
        try store.remove(recipeID: "digest")

        XCTAssertEqual(try store.times(for: "digest"), [:])
        XCTAssertEqual(try store.times(for: "recent"), ["mail": second])
    }

    func testTheFileIsPrivateToTheUser() throws {
        let paths = AxelPaths(root: TestFolders.make())

        try ReadStateStore(paths: paths).record(recipeID: "digest", times: ["mail": first], keep: ["mail"])

        let mode = try FileManager.default.attributesOfItem(atPath: paths.readStateFile.path)[.posixPermissions] as? Int

        XCTAssertEqual(mode, 0o600)
    }

    func testADamagedFileGivesNoTimesAndIsReplacedByTheNextRecord() throws {
        let paths = AxelPaths(root: TestFolders.make())

        try paths.ensure()
        try Data("not json".utf8).write(to: paths.readStateFile)

        let store = ReadStateStore(paths: paths)

        XCTAssertEqual(try store.times(for: "digest"), [:])

        try store.record(recipeID: "digest", times: ["mail": first], keep: ["mail"])

        XCTAssertEqual(try store.times(for: "digest"), ["mail": first])
    }
}
