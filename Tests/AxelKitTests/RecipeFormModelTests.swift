import AxelCore
import AxelData
import AxelKit
import XCTest

@MainActor
final class RecipeFormModelTests: XCTestCase {
    private let all = Set(Source.allCases)

    private func starter() throws -> Recipe {
        try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)
    }

    func testNewRecipeIsValidAfterAName() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        XCTAssertFalse(form.canSave)
        XCTAssertEqual(form.steps.count, 3)

        form.name = "Unread mail"

        XCTAssertEqual(form.problems, [])
        XCTAssertTrue(form.canSave)

        guard case .read(.mailList, as: "mail") = form.steps[0], case .ask(_, with: ["mail"], as: "answer") = form.steps[1], case .show("answer") = form.steps[2] else {
            return XCTFail("\(form.steps)")
        }
    }

    func testLoadedRecipeBuildsBackToTheSameValue() throws {
        let recipe = try starter()

        XCTAssertEqual(RecipeFormModel(recipe: recipe, enabled: all).build(), recipe)
    }

    func testFormToFileToFormRoundTrip() throws {
        let form = RecipeFormModel(recipe: try starter(), enabled: all)

        form.name = "  Morning notes  "
        form.trigger = .weekly([.mon, .fri], TimeOfDay(hour: 7, minute: 5))
        form.addStep(.read)
        form.addStep(.shape)

        let built = form.build()

        XCTAssertEqual(built.name, "Morning notes")
        XCTAssertEqual(try RecipeCodec.decode(try RecipeCodec.encode(built)), built)
        XCTAssertEqual(RecipeFormModel(recipe: built, enabled: all).build(), built)
    }

    func testAddStepGoesBeforeShowWithAFreeName() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.addStep(.read)
        form.addStep(.ask)

        XCTAssertEqual(form.steps.count, 5)

        guard case .read(.mailList, as: "mail2") = form.steps[2], case .ask(_, with: _, as: "answer2") = form.steps[3], case .show = form.steps[4] else {
            return XCTFail("\(form.steps)")
        }

        form.addStep(.show)

        XCTAssertEqual(form.steps.count, 5)
    }

    func testAddStepAtAPositionInsertsThere() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.addStep(.read, at: 0)

        XCTAssertEqual(form.steps.count, 4)

        guard case .read(.mailList, as: "mail2") = form.steps[0], case .read(.mailList, as: "mail") = form.steps[1] else {
            return XCTFail("\(form.steps)")
        }
    }

    func testAddAskAtAPositionUsesOnlyTheDataBeforeIt() throws {
        let form = RecipeFormModel(recipe: try starter(), enabled: all)
        let firstAsk = try XCTUnwrap(form.steps.firstIndex { if case .ask = $0 { return true } else { return false } })

        form.addStep(.ask, at: 1)

        guard case .ask(_, with: let names, as: _) = form.steps[1] else { return XCTFail("\(form.steps[1])") }

        XCTAssertEqual(names, ["mail"])
        XCTAssertEqual(form.steps.count, try starter().steps.count + 1)
        XCTAssertGreaterThan(firstAsk, 1)
    }

    func testAddStepAfterShowGoesBeforeShow() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.addStep(.shape, at: 99)
        form.addStep(.read, at: -5)

        XCTAssertEqual(form.steps.count, 5)

        guard case .read = form.steps[0], case .shape = form.steps[3], case .show = form.steps[4] else {
            return XCTFail("\(form.steps)")
        }
    }

    func testInsertPositionsStopBeforeShow() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        XCTAssertEqual(form.insertPositions, [0, 1, 2])

        form.removeStep(at: 2)

        XCTAssertEqual(form.insertPositions, [0, 1, 2])
    }

    func testRemovingAReadMakesTheAskInvalid() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.name = "X"
        form.removeStep(at: 0)

        XCTAssertFalse(form.canSave)
        XCTAssertTrue(form.problems.contains { $0.step == 0 && $0.message.contains("\"mail\"") }, "\(form.problems)")
    }

    func testMoveStepReorders() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.addStep(.read)
        form.moveStep(from: 2, to: 0)

        guard case .read(_, as: "mail2") = form.steps[0], case .read(_, as: "mail") = form.steps[1], case .ask = form.steps[2] else {
            return XCTFail("\(form.steps)")
        }

        form.moveStep(from: 9, to: 0)

        XCTAssertEqual(form.steps.count, 4)
    }

    func testEmptyNameCannotSave() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.name = "   "

        XCTAssertFalse(form.canSave)
        XCTAssertEqual(form.problems, [RecipeProblem(step: nil, message: "The recipe needs a name.")])
    }

    func testDefinedNamesSeparateDatasetsFromAskOutputs() throws {
        let form = RecipeFormModel(recipe: try starter(), enabled: all)
        let names = form.definedNames

        XCTAssertEqual(names.filter(\.isDataset).map(\.name), ["mail", "calendar", "reminders", "messages"])
        XCTAssertEqual(names.filter { !$0.isDataset }.map(\.name), ["digest"])
    }

    func testDisabledSourceIsAProblemOnItsStep() {
        let form = RecipeFormModel(recipe: nil, enabled: [.calendar])

        form.name = "X"

        XCTAssertEqual(form.problems, [RecipeProblem(step: 0, message: "Turn on Mail in Settings to use this step.")])
    }

    func testOutOfRangeValueIsAProblemOnItsStep() {
        let form = RecipeFormModel(recipe: nil, enabled: all)

        form.name = "X"
        form.steps[0] = .read(.mailList(sinceDays: 400, limit: 60, unreadOnly: false, previewChars: 400), as: "mail")

        XCTAssertFalse(form.canSave)
        XCTAssertEqual(form.problems.map(\.step), [0])
    }

    func testKindOfDatasetFollowsShapes() throws {
        let form = RecipeFormModel(recipe: try starter(), enabled: all)

        XCTAssertEqual(form.kind(of: "mail", before: 1), .mail)
        XCTAssertEqual(form.kind(of: "calendar", before: 9), .calendar)
        XCTAssertNil(form.kind(of: "calendar", before: 1))
        XCTAssertNil(form.kind(of: "digest", before: 9))
    }

    func testNewReadGivesTheDefaultsOfTheNewActions() {
        XCTAssertEqual(RecipeFormModel.newRead("mail.read", from: "mail"), .mailRead(from: "mail", limit: 5, chars: 4000))
        XCTAssertEqual(RecipeFormModel.newRead("notes.read"), .notesRead(from: "", limit: 5, chars: 4000))
        XCTAssertEqual(RecipeFormModel.newRead("messages.search"), .messagesSearch(query: "", sinceDays: 2, limit: 80))
        XCTAssertEqual(RecipeFormModel.newRead("whatsapp.search"), .whatsappSearch(query: "", sinceDays: 2, limit: 80))
    }

    func testNamesOfAKindListOnlyEarlierDataOfThatKind() {
        let form = RecipeFormModel(recipe: Recipe(name: "T", trigger: .manual, steps: [
            .read(.mailList(sinceDays: 2, limit: 60, unreadOnly: false, previewChars: 400), as: "mail"),
            .shape(.limit(3), from: "mail", as: "few"),
            .read(.notesSearch(query: "a", limit: 20), as: "notes"),
            .read(.mailRead(from: "few", limit: 5, chars: 4000), as: "full"),
            .ask(text: "x", with: ["full"], as: "out"),
            .show("out"),
        ]), enabled: Set(Source.allCases))

        XCTAssertEqual(form.names(ofKind: .mail, before: 3), ["mail", "few"])
        XCTAssertEqual(form.names(ofKind: .notes, before: 3), ["notes"])
        XCTAssertEqual(form.names(ofKind: .mail, before: 1), ["mail"])
        XCTAssertEqual(form.names(ofKind: .calendar, before: 5), [])
    }
}
