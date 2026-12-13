import AxelCore
import SwiftUI

struct RecipeDetailView: View {
    let model: AppModel
    let file: RecipeFile
    let onEdit: () -> Void

    @State private var confirmDelete = false
    @Environment(\.controlActiveState) private var activeState

    var results: [StoredResult] {
        guard let name = file.recipe?.name else { return [] }

        return model.results.filter { $0.outcome.recipeName == name }
    }

    var running: Bool { model.activeRecipeID == file.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(file.recipe?.name ?? file.url.lastPathComponent)
                        .font(.largeTitle.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let recipe = file.recipe {
                        Label(Presentation.triggerText(recipe.trigger), systemImage: "clock")
                            .foregroundStyle(.secondary)
                    }
                }

                if !file.problems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("This recipe cannot run", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .fontWeight(.medium)

                        ForEach(Array(file.problems.enumerated()), id: \.offset) { _, problem in
                            Text(Presentation.problemText(problem)).textSelection(.enabled)
                        }

                        Text(file.url.lastPathComponent).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                Divider()

                if let latest = results.first {
                    ResultHeading(result: latest, showName: false)
                    ResultBody(result: latest)
                        .task(id: "\(latest.id) \(activeState != .inactive)") {
                            if latest.unread {
                                model.markSeen(latest.id, windowActive: activeState != .inactive)
                            }
                        }

                    if results.count > 1 {
                        Divider()

                        Text("Earlier runs").font(.title3.weight(.semibold))

                        ForEach(results.dropFirst()) { result in
                            ResultRow(model: model, result: result, showName: false)
                        }
                    }
                } else {
                    Text(file.recipe?.trigger == .manual ? "No result yet. Use “Run now”." : "No result yet. Use “Run now”, or wait for the schedule.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.runNow(file.id) }
                } label: {
                    Label(running ? "Running…" : "Run now", systemImage: "play.fill")
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.borderedProminent)
                .disabled(model.activeRecipeID != nil || file.recipe == nil || !file.problems.isEmpty)

                Menu {
                    Button("Edit recipe…", action: onEdit)
                        .disabled(running || file.recipe == nil)
                    Divider()
                    Button("Delete recipe…", role: .destructive) { confirmDelete = true }
                        .disabled(running)
                } label: {
                    Label("More recipe actions", systemImage: "ellipsis.circle")
                }
                .help("More recipe actions")
            }
        }
        .confirmationDialog("Delete “\(file.recipe?.name ?? file.id)”?", isPresented: $confirmDelete) {
            Button("Delete Recipe", role: .destructive) {
                do {
                    try model.deleteRecipe(file.id)
                } catch {
                    model.lastError = error.localizedDescription
                }
            }
        } message: {
            Text("Axel removes the recipe file. The results stay.")
        }
    }
}
