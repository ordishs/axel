import AppKit
import AxelCore
import AxelData
@testable import AxelKit
import SwiftUI
import XCTest

@MainActor
final class RecipeFormViewTests: XCTestCase {
    private func show(_ form: RecipeFormModel) -> NSWindow {
        let view = RecipeFormView(form: form, title: "Edit recipe", onSave: { _ in }, onCancel: {})
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 2400), styleMask: [.titled], backing: .buffered, defer: false)

        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        return window
    }

    private func settle(_ window: NSWindow) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    func testFormSurvivesTheRemovalOfEachStep() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)
        let form = RecipeFormModel(recipe: recipe, enabled: Set(Source.allCases))
        form.expandedSteps = IndexSet(form.steps.indices)
        let window = show(form)

        settle(window)

        var position = 0

        while !form.steps.isEmpty {
            let index = position % form.steps.count
            let before = form.steps.count

            form.removeStep(at: index)
            settle(window)

            XCTAssertEqual(form.steps.count, before - 1)

            position += 1
        }

        window.close()
    }

    func testFormSurvivesAMoveAndARemovalInOneUpdate() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)
        let form = RecipeFormModel(recipe: recipe, enabled: Set(Source.allCases))
        form.expandedSteps = IndexSet(form.steps.indices)
        let window = show(form)

        settle(window)

        let count = form.steps.count

        form.moveStep(from: 0, to: count - 1)
        form.removeStep(at: count - 1)
        form.removeStep(at: 0)
        settle(window)

        XCTAssertEqual(form.steps.count, count - 2)

        window.close()
    }

    private func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }

        if let found = view as? NSTextView, found.isEditable, !found.isFieldEditor { return found }

        for child in view.subviews {
            if let found = textView(in: child) { return found }
        }

        return nil
    }

    private func askText(_ form: RecipeFormModel) -> String? {
        for step in form.steps {
            if case .ask(let text, _, _) = step { return text }
        }

        return nil
    }

    func testInsertedStepOpensAndStaysExpandedWhenMoved() throws {
        let form = RecipeFormModel(recipe: try RecipeCodec.decode(StarterRecipes.dailyDigestYAML), enabled: Set(Source.allCases))
        let window = show(form)
        defer { window.close() }

        settle(window)
        XCTAssertTrue(form.expandedSteps.isEmpty)
        XCTAssertNil(textView(in: window.contentView))

        form.addStep(.ask, at: 4)
        settle(window)
        XCTAssertEqual(form.expandedSteps, IndexSet(integer: 4))
        XCTAssertEqual(textView(in: window.contentView)?.string, RecipeFormModel.defaultAsk)

        form.moveStep(from: 4, to: 5)
        settle(window)
        XCTAssertEqual(form.expandedSteps, IndexSet(integer: 5))
        XCTAssertEqual(textView(in: window.contentView)?.string, RecipeFormModel.defaultAsk)

        form.removeStep(at: 5)
        settle(window)
        XCTAssertTrue(form.expandedSteps.isEmpty)
        XCTAssertNil(textView(in: window.contentView))
    }

    func testCursorStaysInPlaceWhenTextIsTypedInTheMiddleOfARequest() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)
        let form = RecipeFormModel(recipe: recipe, enabled: Set(Source.allCases))
        form.expandedSteps = IndexSet(form.steps.indices)
        let window = show(form)

        settle(window)

        let editor = try XCTUnwrap(textView(in: window.contentView))
        let original = try XCTUnwrap(askText(form))

        XCTAssertEqual(editor.string, original)

        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 3, length: 0))

        for (offset, letter) in ["X", "Y", "Z"].enumerated() {
            editor.insertText(letter, replacementRange: editor.selectedRange())
            settle(window)

            XCTAssertEqual(editor.selectedRange(), NSRange(location: 4 + offset, length: 0))
        }

        let expected = String(original.prefix(3)) + "XYZ" + String(original.dropFirst(3))

        XCTAssertEqual(askText(form), expected)
        XCTAssertEqual(editor.string, expected)

        window.close()
    }

    private func textFields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }

        var found: [NSTextField] = []

        if let field = view as? NSTextField, field.isEditable { found.append(field) }

        for child in view.subviews {
            found += textFields(in: child)
        }

        return found
    }

    func testCursorStaysInPlaceInEachSingleLineField() throws {
        let recipe = try RecipeCodec.decode(StarterRecipes.dailyDigestYAML)
        let form = RecipeFormModel(recipe: recipe, enabled: Set(Source.allCases))
        form.expandedSteps = IndexSet(form.steps.indices)
        let window = show(form)

        settle(window)

        let count = textFields(in: window.contentView).filter { $0.stringValue.count >= 2 && Int($0.stringValue) == nil }.count

        XCTAssertGreaterThan(count, 2)

        for position in 0..<count {
            let fields = textFields(in: window.contentView).filter { $0.stringValue.count >= 2 && Int($0.stringValue) == nil }

            guard position < fields.count else { break }

            let field = fields[position]
            let original = field.stringValue

            XCTAssertTrue(window.makeFirstResponder(field))

            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)

            editor.setSelectedRange(NSRange(location: 1, length: 0))
            editor.insertText("q", replacementRange: editor.selectedRange())
            settle(window)

            XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 0), "field with text \(original)")
            XCTAssertEqual(field.stringValue, String(original.prefix(1)) + "q" + String(original.dropFirst(1)))
        }

        window.close()
    }
}
