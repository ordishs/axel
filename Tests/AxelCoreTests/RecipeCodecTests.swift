import AxelCore
import XCTest

final class RecipeCodecTests: XCTestCase {
    static let digestYAML = """
    axel: 1
    name: Daily digest
    when:
      every: day
      at: "10:00"
    steps:
      - read: mail.list
        with: { since_days: 2, limit: 60, preview_chars: 400 }
        as: mail
      - shape: filter
        from: mail
        where:
          - { field: subject, not_starts_with: "Daily digest" }
        as: mail
      - read: calendar.events
        with: { range: today }
        as: calendar
      - read: reminders.list
        with: { due: today_or_overdue }
        as: reminders
      - read: messages.recent
        with: { since_hours: 24, limit: 80 }
        as: messages
      - ask: |
          (the full text is in section 14)
        with: [calendar, reminders, mail, messages]
        as: digest
      - show: digest

    """

    static let digest = Recipe(name: "Daily digest", trigger: .daily(TimeOfDay(hour: 10, minute: 0)), steps: [
        .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
        .shape(.filter([Condition(field: "subject", test: .notStartsWith("Daily digest"))]), from: "mail", as: "mail"),
        .read(.calendarEvents(.today), as: "calendar"),
        .read(.remindersList(.today_or_overdue), as: "reminders"),
        .read(.messagesRecent(sinceHours: 24, limit: 80), as: "messages"),
        .ask(text: "(the full text is in section 14)\n", with: ["calendar", "reminders", "mail", "messages"], as: "digest"),
        .show("digest"),
    ])

    private func problems(_ yaml: String, file: StaticString = #filePath, line: UInt = #line) -> [RecipeProblem] {
        do {
            _ = try RecipeCodec.decode(yaml)
            XCTFail("decode did not throw", file: file, line: line)

            return []
        } catch let error as RecipeError {
            return error.problems
        } catch {
            XCTFail("wrong error \(error)", file: file, line: line)

            return []
        }
    }

    private func wrap(_ steps: String) -> String {
        "axel: 1\nname: T\nwhen: manual\nsteps:\n" + steps
    }

    func testDecodesTheDailyDigestExampleOfTheSpec() throws {
        let recipe = try RecipeCodec.decode(Self.digestYAML)

        XCTAssertEqual(recipe, Self.digest)
        XCTAssertEqual(recipe.steps.count, 7)
    }

    func testRoundTripForEveryTriggerAndStepKind() throws {
        let steps: [Step] = [
            .read(.mailList(sinceDays: 30, limit: 200, unreadOnly: true, previewChars: 0), as: "a"),
            .read(.mailSearch(query: "invoice: \"42\" #x", sinceDays: 7, limit: 5, previewChars: 2000), as: "b"),
            .read(.calendarEvents(.next_7_days), as: "c"),
            .read(.calendarEvents(.tomorrow), as: "c2"),
            .read(.remindersList(.all_open), as: "d"),
            .read(.remindersList(.next_7_days), as: "d2"),
            .read(.messagesRecent(sinceHours: 168, limit: 1), as: "e"),
            .read(.whatsappRecent(sinceHours: 1, limit: 200), as: "f"),
            .read(.notesSearch(query: "", limit: 100), as: "g"),
            .read(.notesSearch(query: "café 日本", limit: 20), as: "g2"),
            .shape(.filter([
                Condition(field: "subject", test: .equals("true")),
                Condition(field: "from", test: .contains("a | b")),
                Condition(field: "from", test: .notContains("123")),
                Condition(field: "subject", test: .startsWith(" lead")),
                Condition(field: "subject", test: .notStartsWith("")),
                Condition(field: "read", test: .isTrue),
                Condition(field: "flagged", test: .isFalse),
            ]), from: "a", as: "a"),
            .shape(.limit(10), from: "a", as: "a_few"),
            .shape(.trim(field: "preview", chars: 80), from: "a_few", as: "a_short"),
            .ask(text: "Line one\n  indented line\n\nLast: \"quoted\" and 'single' # not a comment", with: ["a_short", "c"], as: "out"),
            .show("out"),
        ]
        let triggers: [Trigger] = [
            .manual,
            .daily(TimeOfDay(hour: 0, minute: 5)),
            .weekly([.mon, .wed, .sun], TimeOfDay(hour: 23, minute: 59)),
            .everyHours(4),
        ]

        for trigger in triggers {
            let recipe = Recipe(name: "Name: with \"quotes\" and # hash", trigger: trigger, steps: steps)

            let text = try RecipeCodec.encode(recipe)

            XCTAssertEqual(try RecipeCodec.decode(text), recipe, text)
        }

        XCTAssertEqual(try RecipeCodec.decode(try RecipeCodec.encode(Self.digest)), Self.digest)
    }

    func testEncodeOmitsDefaults() throws {
        let recipe = Recipe(name: "N", trigger: .manual, steps: [
            .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
            .read(.messagesRecent(sinceHours: 24, limit: 5), as: "messages"),
            .ask(text: "x", with: ["mail"], as: "out"),
            .show("out"),
        ])
        let text = try RecipeCodec.encode(recipe)

        XCTAssertTrue(text.hasPrefix("axel: 1\nname: N\nwhen: manual\nsteps:\n"), text)
        XCTAssertTrue(text.contains("- read: mail.list\n  as: mail\n"), text)
        XCTAssertTrue(text.contains("with: {limit: 5}"), text)
        XCTAssertFalse(text.contains("since_hours"), text)
    }

    func testAcceptsCRLFAndByteOrderMark() throws {
        let text = "\u{FEFF}" + Self.digestYAML.replacingOccurrences(of: "\n", with: "\r\n")

        XCTAssertEqual(try RecipeCodec.decode(text), Self.digest)
    }

    func testSinceLastRunDecodesWithTheRangeAsTheFirstRunValue() throws {
        let recipe = try RecipeCodec.decode(wrap("  - read: mail.list\n    with:\n      since: last_run\n      since_days: 5\n    as: mail\n  - read: messages.recent\n    with:\n      since: last_run\n    as: messages\n  - read: whatsapp.search\n    with:\n      query: invoice\n      since: last_run\n    as: found\n  - ask: Sum\n    with: [mail, messages, found]\n    as: answer\n  - show: answer\n"))

        XCTAssertEqual(recipe.steps[0], .read(.sinceLastRun(.mailList(sinceDays: 5, limit: RecipeLimits.defaultMailLimit, unreadOnly: false, previewChars: RecipeLimits.defaultPreviewChars)), as: "mail"))
        XCTAssertEqual(recipe.steps[1], .read(.sinceLastRun(.messagesRecent(sinceHours: RecipeLimits.defaultSinceHours, limit: RecipeLimits.defaultChatLimit)), as: "messages"))
        XCTAssertEqual(recipe.steps[2], .read(.sinceLastRun(.whatsappSearch(query: "invoice", sinceDays: RecipeLimits.defaultSinceDays, limit: RecipeLimits.defaultChatLimit)), as: "found"))
    }

    func testSinceLastRunSurvivesARoundTrip() throws {
        let recipe = Recipe(name: "T", trigger: .manual, steps: [
            .read(.sinceLastRun(.mailList(sinceDays: 5, limit: 12, unreadOnly: true, previewChars: 200)), as: "mail"),
            .read(.sinceLastRun(.mailSearch(query: "bank", sinceDays: 3, limit: 12, previewChars: 200)), as: "bank"),
            .read(.sinceLastRun(.messagesRecent(sinceHours: 12, limit: 30)), as: "messages"),
            .read(.sinceLastRun(.messagesSearch(query: "key", sinceDays: 4, limit: 30)), as: "keys"),
            .read(.sinceLastRun(.whatsappRecent(sinceHours: 12, limit: 30)), as: "whatsapp"),
            .read(.sinceLastRun(.whatsappSearch(query: "key", sinceDays: 4, limit: 30)), as: "more"),
            .read(.messagesRecent(sinceHours: 12, limit: 30), as: "plain"),
            .ask(text: "Sum", with: ["mail"], as: "answer"),
            .show("answer"),
        ])
        let yaml = try RecipeCodec.encode(recipe)

        XCTAssertEqual(try RecipeCodec.decode(yaml), recipe)
        XCTAssertEqual(yaml.components(separatedBy: "since: last_run").count - 1, 6)
    }

    func testSinceTakesOnlyLastRun() {
        XCTAssertEqual(problems(wrap("  - read: mail.list\n    with:\n      since: yesterday\n    as: mail\n  - ask: Sum\n    with: [mail]\n    as: answer\n  - show: answer\n")), [RecipeProblem(step: 0, message: "\"since\" must be last_run.")])
    }

    func testSinceIsNotForAnActionWithoutATimeRange() {
        let found = problems(wrap("  - read: calendar.events\n    with:\n      since: last_run\n    as: calendar\n  - ask: Sum\n    with: [calendar]\n    as: answer\n  - show: answer\n"))

        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.step, 0)
    }

    func testUnknownTopKeyIsAProblem() {
        let found = problems("axel: 1\nname: T\nwhen: manual\nrun: rm -rf\nsteps:\n  - show: x\n")

        XCTAssertEqual(found, [RecipeProblem(step: nil, message: "Unknown key \"run\".")])
    }

    func testUnknownStepKindAndUnknownAction() {
        let found = problems(wrap("  - exec: ls\n  - read: files.list\n    as: files\n  - read: mail.list\n    as: mail\n    url: http://x\n"))

        XCTAssertEqual(found, [
            RecipeProblem(step: 0, message: "Unknown step kind \"exec\"."),
            RecipeProblem(step: 1, message: "Unknown read action \"files.list\"."),
            RecipeProblem(step: 2, message: "Unknown key \"url\"."),
        ])
    }

    func testOutOfRangeValuesReportEachOne() {
        let found = problems(wrap("  - read: mail.list\n    with: { limit: 5000, since_days: 0 }\n    as: mail\n  - read: notes.search\n    with: { limit: 101, colour: red }\n    as: notes\n"))

        XCTAssertEqual(found, [
            RecipeProblem(step: 0, message: "\"since_days\" must be from 1 to 30."),
            RecipeProblem(step: 0, message: "\"limit\" must be from 1 to 200."),
            RecipeProblem(step: 1, message: "Unknown key \"colour\"."),
            RecipeProblem(step: 1, message: "\"limit\" must be from 1 to 100."),
        ])
    }

    func testMissingRequiredPartsOfAStep() {
        let found = problems(wrap("  - read: mail.search\n    as: hits\n  - read: mail.list\n  - ask: \"\"\n    with: [hits]\n    as: Out Put\n  - shape: limit\n    from: hits\n    as: few\n"))

        XCTAssertEqual(found, [
            RecipeProblem(step: 0, message: "\"query\" is missing."),
            RecipeProblem(step: 1, message: "\"as\" is missing."),
            RecipeProblem(step: 2, message: "The ask step has no text."),
            RecipeProblem(step: 2, message: "The name \"Out Put\" is not valid. Use lower-case letters, digits and \"_\", and start with a letter."),
            RecipeProblem(step: 3, message: "\"count\" is missing."),
        ])
    }

    func testBadTimeAndBadWeekday() {
        XCTAssertEqual(problems("axel: 1\nname: T\nwhen: { every: day, at: \"25:00\" }\nsteps: []\n"), [RecipeProblem(step: nil, message: "\"at\" must be a time such as \"10:00\".")])
        XCTAssertEqual(problems("axel: 1\nname: T\nwhen: { every: week, on: [mon, funday], at: \"08:30\" }\nsteps: []\n"), [RecipeProblem(step: nil, message: "Unknown day \"funday\". Use mon, tue, wed, thu, fri, sat or sun.")])
        XCTAssertEqual(problems("axel: 1\nname: T\nwhen: { every: hours, count: 25 }\nsteps: []\n"), [RecipeProblem(step: nil, message: "\"count\" must be from 1 to 24.")])
        XCTAssertEqual(problems("axel: 1\nname: T\nwhen: { every: minute }\nsteps: []\n"), [RecipeProblem(step: nil, message: "Unknown schedule \"minute\". Use day, week or hours.")])
    }

    func testUnquotedTimeIsAccepted() throws {
        let recipe = try RecipeCodec.decode("axel: 1\nname: T\nwhen: { every: day, at: 9:05 }\nsteps: []\n")

        XCTAssertEqual(recipe.trigger, .daily(TimeOfDay(hour: 9, minute: 5)))
    }

    func testMissingOrEmptyName() {
        XCTAssertEqual(problems("axel: 1\nwhen: manual\nsteps: []\n"), [RecipeProblem(step: nil, message: "The recipe needs a name.")])
        XCTAssertEqual(problems("axel: 1\nname: \"  \"\nwhen: manual\nsteps: []\n"), [RecipeProblem(step: nil, message: "The recipe needs a name.")])
    }

    func testWrongVersion() {
        XCTAssertEqual(problems("axel: 2\nname: T\nfuture: yes\nsteps: []\n"), [RecipeProblem(step: nil, message: "This recipe needs a newer version of Axel.")])
        XCTAssertEqual(problems("name: T\nsteps: []\n"), [RecipeProblem(step: nil, message: "The first line of a recipe must be \"axel: 1\".")])
    }

    func testNotYAML() {
        let found = problems("::: [")

        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].message.hasPrefix("This file is not a recipe"), found[0].message)
        XCTAssertEqual(problems("").count, 1)
        XCTAssertEqual(problems("- a\n- b\n").count, 1)
        XCTAssertEqual(problems("just text").count, 1)
    }

    func testTabsForIndentAreAProblemNotACrash() {
        let found = problems("axel: 1\nname: T\nwhen: manual\nsteps:\n\t- show: x\n")

        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].message.hasPrefix("This file is not a recipe"), found[0].message)
    }
}
