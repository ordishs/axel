import AxelCore
import AxelData
import XCTest

final class RecipeValidatorTests: XCTestCase {
    private let all = Set(Source.allCases)
    private let mail = Step.read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail")

    private func messages(_ steps: [Step], enabled: Set<Source>? = nil) -> [RecipeProblem] {
        RecipeValidator.problems(Recipe(name: "T", trigger: .manual, steps: steps), enabled: enabled ?? all)
    }

    func testValidRecipeHasNoProblems() {
        XCTAssertEqual(RecipeValidator.problems(RecipeCodecTests.digest, enabled: all), [])
    }

    func testNameUsedBeforeDefinition() {
        let found = messages([
            .shape(.limit(5), from: "mail", as: "few"),
            mail,
            .ask(text: "x", with: ["mail", "later"], as: "out"),
            .show("out"),
        ])

        XCTAssertEqual(found, [
            RecipeProblem(step: 0, message: "\"mail\" is not the output of an earlier step."),
            RecipeProblem(step: 2, message: "\"later\" is not the output of an earlier step."),
        ])
    }

    func testDuplicateAsNameIsAllowedOnlyForShapeOfItsOwnInput() {
        XCTAssertEqual(messages([mail, .shape(.limit(5), from: "mail", as: "mail"), .ask(text: "x", with: ["mail"], as: "out"), .show("out")]), [])

        let found = messages([
            mail,
            mail,
            .read(.calendarEvents(.today), as: "calendar"),
            .shape(.limit(5), from: "calendar", as: "mail"),
            .ask(text: "x", with: ["mail"], as: "calendar"),
            .ask(text: "x", with: ["mail"], as: "out"),
            .show("out"),
        ])

        XCTAssertEqual(found, [
            RecipeProblem(step: 1, message: "The name \"mail\" is already in use."),
            RecipeProblem(step: 3, message: "The name \"mail\" is already in use."),
            RecipeProblem(step: 4, message: "The name \"calendar\" is already in use."),
        ])
    }

    func testExactlyOneShowAndItIsLast() {
        let ask = Step.ask(text: "x", with: ["mail"], as: "out")

        XCTAssertEqual(messages([mail, ask]), [RecipeProblem(step: nil, message: "The recipe needs one show step, and it is the last step.")])
        XCTAssertEqual(messages([mail, ask, .show("out"), .show("out")]), [RecipeProblem(step: 2, message: "A recipe has only one show step, and it is the last step.")])
        XCTAssertEqual(messages([mail, ask, .show("out"), .read(.calendarEvents(.today), as: "calendar")]), [RecipeProblem(step: 2, message: "A recipe has only one show step, and it is the last step.")])
    }

    func testShowMustNameAnAskOutput() {
        XCTAssertEqual(messages([mail, .show("mail")]), [RecipeProblem(step: 1, message: "A show step needs the output of an ask step. \"mail\" is data.")])
        XCTAssertEqual(messages([mail, .show("nothing")]), [RecipeProblem(step: 1, message: "\"nothing\" is not the output of an earlier step.")])
    }

    func testAskWithMustNameDatasets() {
        let found = messages([
            mail,
            .ask(text: "x", with: ["mail"], as: "first"),
            .ask(text: "y", with: ["first"], as: "second"),
            .ask(text: "z", with: [], as: "third"),
            .shape(.limit(1), from: "first", as: "cut"),
            .show("second"),
        ])

        XCTAssertEqual(found, [
            RecipeProblem(step: 2, message: "\"first\" is text from an ask step. This step needs data from a read step."),
            RecipeProblem(step: 3, message: "An ask step needs data. Add one name or more to \"with\"."),
            RecipeProblem(step: 4, message: "\"first\" is text from an ask step. This step needs data from a read step."),
        ])
    }

    func testDisabledSourceNamesTheSwitch() {
        let steps: [Step] = [mail, .read(.whatsappRecent(sinceHours: 24, limit: 80), as: "wa"), .ask(text: "x", with: ["mail", "wa"], as: "out"), .show("out")]

        XCTAssertEqual(messages(steps, enabled: []), [
            RecipeProblem(step: 0, message: "Turn on Mail in Settings to use this step."),
            RecipeProblem(step: 1, message: "Turn on WhatsApp in Settings to use this step."),
        ])
        XCTAssertEqual(messages(steps, enabled: [.mail, .whatsapp]), [])
    }

    func testEmptySteps() {
        XCTAssertEqual(messages([]), [RecipeProblem(step: nil, message: "The recipe has no steps.")])
    }
}
