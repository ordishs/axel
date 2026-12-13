import AppKit
import AxelCore
import AxelData
import AxelKit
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
}
