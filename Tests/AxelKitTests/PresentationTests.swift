import AxelCore
import AxelKit
import XCTest

final class PresentationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)

        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!

        return calendar
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    func testTriggerTexts() {
        XCTAssertEqual(Presentation.triggerText(.manual), "Manual only")
        XCTAssertEqual(Presentation.triggerText(.daily(TimeOfDay(hour: 10, minute: 0))), "Every day at 10:00")
        XCTAssertEqual(Presentation.triggerText(.weekly([.fri, .mon, .wed], TimeOfDay(hour: 8, minute: 30))), "Mon, Wed, Fri at 08:30")
        XCTAssertEqual(Presentation.triggerText(.everyHours(4)), "Every 4 hours")
        XCTAssertEqual(Presentation.triggerText(.everyHours(1)), "Every hour")
    }

    func testRunTimeTodayYesterdayAndOlder() {
        let now = date("2026-12-12T11:00:00Z")

        XCTAssertEqual(Presentation.runTime(date("2026-12-12T09:00:00Z"), now: now, calendar: calendar), "Today 10:00")
        XCTAssertEqual(Presentation.runTime(date("2026-12-11T09:00:00Z"), now: now, calendar: calendar), "Yesterday 10:00")
        XCTAssertEqual(Presentation.runTime(date("2026-12-11T23:30:00Z"), now: now, calendar: calendar), "Today 00:30")
        XCTAssertEqual(Presentation.runTime(date("2026-12-10T22:59:00Z"), now: now, calendar: calendar), "10 Dec 23:59")
        XCTAssertEqual(Presentation.runTime(date("2026-11-02T07:05:00Z"), now: now, calendar: calendar), "2 Nov 08:05")
    }

    func testStateTexts() {
        func outcome(_ state: RunState, _ seconds: Double) -> RunOutcome {
            RunOutcome(recipeName: "R", started: Date(), seconds: seconds, state: state, text: "", modelName: "m")
        }

        XCTAssertEqual(Presentation.stateText(outcome(.completed, 9.4)), "Completed in 9 s")
        XCTAssertEqual(Presentation.stateText(outcome(.completed, 0.2)), "Completed in 1 s")
        XCTAssertEqual(Presentation.stateText(outcome(.completed, 125)), "Completed in 2 min 5 s")
        XCTAssertEqual(Presentation.stateText(outcome(.completedWithProblems, 9)), "Completed with problems")
        XCTAssertEqual(Presentation.stateText(outcome(.failed, 9)), "Failed")
    }

    func testStepProblemText() {
        XCTAssertEqual(Presentation.problemText(RecipeProblem(step: 0, message: "Unknown key \"url\".")), "Step 1: Unknown key \"url\".")
        XCTAssertEqual(Presentation.problemText(RecipeProblem(step: nil, message: "The recipe needs a name.")), "The recipe needs a name.")
    }

    func testResultSectionsSplitHeadingsAndItems() {
        let text = "TODAY'S CALENDAR\n\nREMINDERS DUE\n\nNEEDS YOUR REPLY OR ACTION\nNora via iMessage: Confirm the policy.\nAcme Tools via Mail: Book a demo by 15 December.\n\nSKIPPED\nSkipped 57 emails."

        XCTAssertEqual(Presentation.resultSections(text), [
            ResultSection(heading: "TODAY'S CALENDAR", items: []),
            ResultSection(heading: "REMINDERS DUE", items: []),
            ResultSection(heading: "NEEDS YOUR REPLY OR ACTION", items: ["Nora via iMessage: Confirm the policy.", "Acme Tools via Mail: Book a demo by 15 December."]),
            ResultSection(heading: "SKIPPED", items: ["Skipped 57 emails."]),
        ])
    }

    func testResultSectionsKeepTextWithoutAHeading() {
        XCTAssertEqual(Presentation.resultSections("  First line.  \n\n\nSecond line.\n"), [
            ResultSection(heading: nil, items: ["First line.", "Second line."]),
        ])
    }

    func testResultSectionsDoNotReadShortCapitalsOrNumbersAsHeadings() {
        XCTAssertEqual(Presentation.resultSections("NOTES\nOK\n10:00 - 11:00\nBFA sent the update."), [
            ResultSection(heading: "NOTES", items: ["OK", "10:00 - 11:00", "BFA sent the update."]),
        ])
    }

    func testResultSectionsOfEmptyTextAreEmpty() {
        XCTAssertEqual(Presentation.resultSections(" \n\n"), [])
    }

    func testMarkdownBulletsBecomeDotItems() {
        let text = "*   **System Alert:** The job failed.\n- plain *item*\n+ third\n1. first step\n2) second step"

        XCTAssertEqual(Presentation.resultSections(text), [
            ResultSection(heading: nil, items: ["• **System Alert:** The job failed.", "• plain *item*", "• third", "1. first step", "2. second step"]),
        ])
    }

    func testMarkdownHeadingsBecomeHeadings() {
        let text = "## Needs a reply\n- Ann asks for the report\n\n**Later**\nNothing.\n\n### **FYI:**\nOne note."

        XCTAssertEqual(Presentation.resultSections(text), [
            ResultSection(heading: "Needs a reply", items: ["• Ann asks for the report"]),
            ResultSection(heading: "Later", items: ["Nothing."]),
            ResultSection(heading: "FYI", items: ["One note."]),
        ])
    }

    func testALineWithBoldAtTheStartIsNotAHeading() {
        XCTAssertEqual(Presentation.resultSections("**Security:** check the password."), [
            ResultSection(heading: nil, items: ["**Security:** check the password."]),
        ])
    }

    func testRuleLinesAreDropped() {
        XCTAssertEqual(Presentation.resultSections("One\n---\n***\nTwo"), [ResultSection(heading: nil, items: ["One", "Two"])])
    }

    func testInlineMarkdownIsStyledAndMarkersAreRemoved() {
        let styled = Presentation.inline("• **System Alert:** An *error* in `run.sh`, see [the log](https://example.org/log).")

        XCTAssertEqual(String(styled.characters), "• System Alert: An error in run.sh, see the log.")

        let bold = styled.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map { String(styled[$0.range].characters) }
        let italic = styled.runs.filter { $0.inlinePresentationIntent?.contains(.emphasized) == true }.map { String(styled[$0.range].characters) }
        let code = styled.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map { String(styled[$0.range].characters) }

        XCTAssertEqual(bold, ["System Alert:"])
        XCTAssertEqual(italic, ["error"])
        XCTAssertEqual(code, ["run.sh"])
        XCTAssertEqual(styled.runs.compactMap(\.link).first?.absoluteString, "https://example.org/log")
    }

    func testInlineKeepsTextThatIsNotMarkdown() {
        XCTAssertEqual(String(Presentation.inline("2 * 3 = 6, a_b_c and 5 < 6 > 4").characters), "2 * 3 = 6, a_b_c and 5 < 6 > 4")
        XCTAssertEqual(String(Presentation.inline("Cost: **unfinished").characters), "Cost: **unfinished")
    }

    func testPlainTextHasNoMarkdownMarkers() {
        let text = "## Needs a reply\n*   **System Alert:** The job *failed*.\n\n---\nPlain line."

        XCTAssertEqual(Presentation.plain(text), "Needs a reply\n• System Alert: The job failed.\nPlain line.")
        XCTAssertEqual(Presentation.plain("One line."), "One line.")
        XCTAssertEqual(Presentation.plain(""), "")
    }
}
