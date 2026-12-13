import AxelCore
import AxelData
import AxelTestSupport
import XCTest

final class ReadByIdAndSearchTests: XCTestCase {
    private let now = isoDate("2026-12-12T09:00:00Z")
    private let all = Set(Source.allCases)

    private let yaml = """
    axel: 1
    name: Deep read
    when: manual
    steps:
      - read: mail.search
        with: { query: "invoice", since_days: 7, limit: 20 }
        as: mail
      - read: mail.read
        from: mail
        with: { limit: 3, chars: 6000 }
        as: full
      - read: notes.search
        with: { query: "plan" }
        as: notes
      - read: notes.read
        from: notes
        as: full_notes
      - read: messages.search
        with: { query: "car key", since_days: 14, limit: 10 }
        as: messages
      - read: whatsapp.search
        with: { query: "climbing" }
        as: whatsapp
      - ask: Summarise.
        with: [full, full_notes, messages, whatsapp]
        as: answer
      - show: answer

    """

    private let recipe = Recipe(name: "Deep read", trigger: .manual, steps: [
        .read(.mailSearch(query: "invoice", sinceDays: 7, limit: 20, previewChars: 400), as: "mail"),
        .read(.mailRead(from: "mail", limit: 3, chars: 6000), as: "full"),
        .read(.notesSearch(query: "plan", limit: 20), as: "notes"),
        .read(.notesRead(from: "notes", limit: 5, chars: 4000), as: "full_notes"),
        .read(.messagesSearch(query: "car key", sinceDays: 14, limit: 10), as: "messages"),
        .read(.whatsappSearch(query: "climbing", sinceDays: 2, limit: 80), as: "whatsapp"),
        .ask(text: "Summarise.", with: ["full", "full_notes", "messages", "whatsapp"], as: "answer"),
        .show("answer"),
    ])

    private func problems(_ text: String) -> [String] {
        do {
            _ = try RecipeCodec.decode(text)

            return []
        } catch let error as RecipeError {
            return error.problems.map(\.message)
        } catch {
            return ["\(error)"]
        }
    }

    private func oneStep(_ step: String) -> String {
        "axel: 1\nname: T\nwhen: manual\nsteps:\n  - read: mail.list\n    as: mail\n\(step)\n  - ask: x\n    with: [mail]\n    as: out\n  - show: out\n"
    }

    func testCodecReadsTheNewActions() throws {
        XCTAssertEqual(try RecipeCodec.decode(yaml), recipe)
    }

    func testCodecWritesTheNewActionsAndReadsThemBack() throws {
        let text = try RecipeCodec.encode(recipe)

        XCTAssertEqual(try RecipeCodec.decode(text), recipe)
        XCTAssertTrue(text.contains("- read: mail.read\n  from: mail\n  with: {limit: 3, chars: 6000}\n  as: full\n"), text)
        XCTAssertTrue(text.contains("- read: notes.read\n  from: notes\n  as: full_notes\n"), text)
    }

    func testCodecNamesTheNewActions() {
        XCTAssertEqual(ReadAction.names, ["mail.list", "mail.search", "mail.read", "calendar.events", "reminders.list", "messages.recent", "messages.search", "whatsapp.recent", "whatsapp.search", "notes.search", "notes.read"])
    }

    func testCodecRejectsASearchWithoutAQuery() {
        XCTAssertEqual(problems(oneStep("  - read: messages.search\n    as: m")), ["\"query\" is missing."])
        XCTAssertEqual(problems(oneStep("  - read: whatsapp.search\n    with: { query: \"  \" }\n    as: m")), ["\"query\" is missing."])
    }

    func testCodecRejectsAFullReadWithoutFrom() {
        XCTAssertEqual(problems(oneStep("  - read: mail.read\n    as: m")), ["\"from\" is missing. A mail.read step needs the name of an earlier step."])
    }

    func testCodecRejectsFromOnAnotherRead() {
        XCTAssertEqual(problems(oneStep("  - read: mail.search\n    from: mail\n    with: { query: a }\n    as: m")), ["\"from\" is only for mail.read and notes.read."])
    }

    func testCodecKeepsTheLimitsOfTheNewActions() {
        XCTAssertEqual(problems(oneStep("  - read: mail.read\n    from: mail\n    with: { limit: 21 }\n    as: m")), ["\"limit\" must be from 1 to 20."])
        XCTAssertEqual(problems(oneStep("  - read: mail.read\n    from: mail\n    with: { chars: 100 }\n    as: m")), ["\"chars\" must be from 200 to 20000."])
        XCTAssertEqual(problems(oneStep("  - read: messages.search\n    with: { query: a, since_hours: 4 }\n    as: m")), ["Unknown key \"since_hours\"."])
    }

    func testValidatorAcceptsTheNewActions() {
        XCTAssertEqual(RecipeValidator.problems(recipe, enabled: all), [])
    }

    func testValidatorNeedsMailForAMailRead() {
        let steps: [Step] = [
            .read(.calendarEvents(.today), as: "calendar"),
            .read(.mailRead(from: "calendar", limit: 5, chars: 4000), as: "full"),
            .read(.notesRead(from: "nothing", limit: 5, chars: 4000), as: "notes"),
            .ask(text: "x", with: ["full"], as: "out"),
            .read(.mailRead(from: "out", limit: 5, chars: 4000), as: "more"),
            .show("out"),
        ]

        XCTAssertEqual(RecipeValidator.problems(Recipe(name: "T", trigger: .manual, steps: steps), enabled: all), [
            RecipeProblem(step: 1, message: "A mail.read step needs mail from an earlier step. \"calendar\" is calendar data."),
            RecipeProblem(step: 2, message: "\"nothing\" is not the output of an earlier step."),
            RecipeProblem(step: 4, message: "\"out\" is text from an ask step. This step needs data from a read step."),
        ])
    }

    func testValidatorFollowsTheKindThroughAShapeStep() {
        let steps: [Step] = [
            .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
            .shape(.limit(3), from: "mail", as: "few"),
            .read(.mailRead(from: "few", limit: 5, chars: 4000), as: "full"),
            .ask(text: "x", with: ["full"], as: "out"),
            .show("out"),
        ]

        XCTAssertEqual(RecipeValidator.problems(Recipe(name: "T", trigger: .manual, steps: steps), enabled: all), [])
    }

    private func runner(_ data: FakeData, _ model: ScriptedModel) -> RecipeRunner {
        var calendar = Calendar(identifier: .gregorian)

        calendar.timeZone = madrid

        return RecipeRunner(data: data, model: model, clock: TestClock(now: now), calendar: calendar)
    }

    private func mailData() -> FakeData {
        let data = FakeData()

        data.mailItems = [
            MailItem(id: 1, date: now, read: false, from: "Ann <a@example.org>", subject: "Invoice", preview: "short one"),
            MailItem(id: 2, date: now, read: true, from: "Bob <b@example.org>", subject: "Trip", preview: "short two"),
            MailItem(id: 3, date: now, read: true, from: "Cy <c@example.org>", subject: "Other", preview: "short three"),
        ]
        data.mailMessages = [
            1: MailMessage(item: data.mailItems[0], body: "The full text of the invoice mail with the amount 1,200 EUR."),
            2: MailMessage(item: data.mailItems[1], body: "", bodyAvailable: false),
        ]

        return data
    }

    private func fullRead(limit: Int, chars: Int) -> Recipe {
        Recipe(name: "T", trigger: .manual, steps: [
            .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
            .read(.mailRead(from: "mail", limit: limit, chars: chars), as: "full"),
            .ask(text: "x", with: ["full"], as: "out"),
            .show("out"),
        ])
    }

    func testMailReadPutsTheFullTextInPlaceOfThePreview() async {
        let model = ScriptedModel(replies: [.success("done")])
        let outcome = await runner(mailData(), model).run(fullRead(limit: 2, chars: 4000))

        XCTAssertEqual(outcome.state, .completed)
        XCTAssertEqual(outcome.steps.map(\.itemCount), [3, 2, nil, nil])

        let user = model.calls[0].user

        XCTAssertTrue(user.contains("The full text of the invoice mail with the amount 1,200 EUR."), user)
        XCTAssertTrue(user.contains("short two"), user)
        XCTAssertFalse(user.contains("short one"), user)
        XCTAssertFalse(user.contains("short three"), user)
    }

    func testMailReadCutsTheFullTextToChars() async {
        let model = ScriptedModel(replies: [.success("done")])

        _ = await runner(mailData(), model).run(fullRead(limit: 1, chars: 200))

        XCTAssertTrue(model.calls[0].user.contains("The full text of the invoice mail with the amount 1,200 EUR."))

        let data = mailData()

        data.mailMessages[1]?.body = String(repeating: "a", count: 300)

        let second = ScriptedModel(replies: [.success("done")])

        _ = await runner(data, second).run(fullRead(limit: 1, chars: 200))

        XCTAssertTrue(second.calls[0].user.contains(String(repeating: "a", count: 200)))
        XCTAssertFalse(second.calls[0].user.contains(String(repeating: "a", count: 201)))
    }

    func testNotesReadPutsTheFullTextInPlaceOfTheExcerpt() async {
        let data = mailData()
        let model = ScriptedModel(replies: [.success("done")])
        let recipe = Recipe(name: "T", trigger: .manual, steps: [
            .read(.notesSearch(query: "plan", limit: 20), as: "notes"),
            .read(.notesRead(from: "notes", limit: 5, chars: 4000), as: "full"),
            .ask(text: "x", with: ["full"], as: "out"),
            .show("out"),
        ])

        data.noteItems = [NoteHit(id: "N1", title: "Plan", folder: "Work", modified: now, excerpt: "short")]
        data.fullNotes = ["N1": Note(id: "N1", title: "Plan", folder: "Work", modified: now, text: "The whole plan text.")]

        let good = await runner(data, model).run(recipe)

        XCTAssertEqual(good.state, .completed)
        XCTAssertTrue(model.calls[0].user.contains("The whole plan text."), model.calls[0].user)
    }

    func testFullReadOfANameThatIsNotDefinedFailsTheRun() async {
        let model = ScriptedModel(replies: [.success("done")])
        let outcome = await runner(mailData(), model).run(Recipe(name: "T", trigger: .manual, steps: [
            .read(.mailRead(from: "mail", limit: 2, chars: 4000), as: "full"),
            .ask(text: "x", with: ["full"], as: "out"),
            .show("out"),
        ]))

        XCTAssertEqual(outcome.state, .failed)
        XCTAssertEqual(outcome.failure, "Step 1: \"mail\" is not the output of an earlier step.")
    }

    func testFullReadThatCannotReadTheSourceIsAProblem() async {
        let data = mailData()
        let model = ScriptedModel(replies: [.success("done")])
        let recipe = fullRead(limit: 2, chars: 4000)
        let reader = runner(data, model)

        data.errors[.mail] = .permissionMissing(.fullDiskAccess)

        let outcome = await reader.run(recipe)

        XCTAssertEqual(outcome.state, .completedWithProblems)
        XCTAssertEqual(outcome.problems, ["Could not read Mail: Axel does not have the Full Disk Access permission."])
        XCTAssertTrue(model.calls[0].user.contains("MAIL (not available"), model.calls[0].user)
    }

    func testFullReadThatFailsAfterAGoodListIsAProblem() async {
        let data = mailData()
        let model = ScriptedModel(replies: [.success("done")])
        let recipe = Recipe(name: "T", trigger: .manual, steps: [
            .read(.notesSearch(query: "plan", limit: 20), as: "notes"),
            .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
            .read(.notesRead(from: "notes", limit: 5, chars: 4000), as: "full"),
            .ask(text: "x", with: ["full", "mail"], as: "out"),
            .show("out"),
        ])

        data.noteItems = [NoteHit(id: "N1", title: "Plan", folder: "Work", modified: now, excerpt: "short")]
        data.failNoteRead = true

        let outcome = await runner(data, model).run(recipe)

        XCTAssertEqual(outcome.state, .completedWithProblems)
        XCTAssertEqual(outcome.problems, ["Could not read Notes: The Notes database is locked."])
        XCTAssertTrue(model.calls[0].user.contains("NOTES (not available"), model.calls[0].user)
    }

    func testSearchStepsPassTheQueryAndTheWindowToTheData() async {
        let data = FakeData()
        let model = ScriptedModel(replies: [.success("done")])

        data.messageItems = [ChatMessage(date: now, chat: "Ann", sender: "Ann", fromMe: false, text: "Where is the car key?"), ChatMessage(date: now, chat: "Ann", sender: "Ann", fromMe: false, text: "Lunch?")]
        data.whatsappItems = [ChatMessage(date: now, chat: "Climbing Group", sender: "Bea", fromMe: false, text: "climbing at six")]

        let outcome = await runner(data, model).run(Recipe(name: "T", trigger: .manual, steps: [
            .read(.messagesSearch(query: "car key", sinceDays: 14, limit: 10), as: "messages"),
            .read(.whatsappSearch(query: "climbing", sinceDays: 2, limit: 80), as: "whatsapp"),
            .ask(text: "x", with: ["messages", "whatsapp"], as: "out"),
            .show("out"),
        ]))

        XCTAssertEqual(outcome.state, .completed)
        XCTAssertEqual(data.searches, ["messages:car key:14:10", "whatsapp:climbing:2:80"])
        XCTAssertEqual(outcome.steps.map(\.itemCount), [1, 1, nil, nil])
        XCTAssertTrue(model.calls[0].user.contains("Where is the car key?"))
        XCTAssertFalse(model.calls[0].user.contains("Lunch?"))
    }
}
