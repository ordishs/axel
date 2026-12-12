import AppKit
import AxelCore
import SwiftUI

public struct MenuBarLabel: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) {
        self.model = model
    }

    var symbol: String {
        if model.activeRecipeID != nil { return "arrow.triangle.2.circlepath.circle" }

        return model.unreadCount > 0 ? "a.circle.fill" : "a.circle"
    }

    public var body: some View {
        Image(systemName: symbol)
            .accessibilityLabel(model.unreadCount > 0 ? "Axel, \(model.unreadCount) unread results" : "Axel")
            .onChange(of: model.openRequests) {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
    }
}

public struct MenuBarContent: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if let active = model.activeRecipeID, let name = model.recipes.first(where: { $0.id == active })?.recipe?.name {
            Text("Running \(name)…")

            Divider()
        }

        ForEach(model.results.prefix(5)) { result in
            Button("\(result.unread ? "● " : "")\(result.outcome.recipeName), \(Presentation.runTime(result.outcome.started, now: Date(), calendar: .current))") {
                model.requestOpen(resultID: result.id)
            }
        }

        if !model.results.isEmpty {
            Divider()
        }

        Menu("Run now") {
            ForEach(model.recipes.filter { $0.recipe != nil && $0.problems.isEmpty }) { file in
                Button(file.recipe?.name ?? file.id) {
                    Task { await model.runNow(file.id) }
                }
            }
        }
        .disabled(model.activeRecipeID != nil)

        Button("Open Axel") {
            model.requestOpen(resultID: nil)
        }

        Divider()

        Button("Quit Axel") {
            NSApplication.shared.terminate(nil)
        }
    }
}
