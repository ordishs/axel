import AppKit
import AxelCore
import SwiftUI

public enum SidebarSelection: Hashable {
    case recipe(String)
    case results
    case settings
}

public struct MainWindow: View {
    let model: AppModel
    let settings: SettingsModel

    @State private var selection: SidebarSelection?
    @State private var editing: EditTarget?
    @State private var onboarding: OnboardingModel

    struct EditTarget: Identifiable {
        let id = UUID()
        let recipeID: String?
        let form: RecipeFormModel
    }

    private func edit(_ file: RecipeFile?) {
        editing = EditTarget(recipeID: file?.id, form: RecipeFormModel(recipe: file?.recipe, enabled: model.settings.enabledSources))
    }

    public init(model: AppModel, settings: SettingsModel) {
        self.model = model
        self.settings = settings
        _onboarding = State(initialValue: OnboardingModel(app: model, settings: settings, memoryGB: settings.memoryGB))
    }

    private func hasUnread(_ file: RecipeFile) -> Bool {
        guard let name = file.recipe?.name else { return false }

        return model.results.contains { $0.unread && $0.outcome.recipeName == name }
    }

    public var body: some View {
        if !model.started {
            ProgressView().frame(minWidth: 760, minHeight: 480)
        } else if !model.settings.onboardingDone {
            OnboardingView(onboarding: onboarding, onFinished: {
                Task { await model.requestNotificationPermission() }
            })
        } else {
            window
        }
    }

    @ViewBuilder private var window: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Recipes") {
                    ForEach(model.recipes) { file in
                        HStack(spacing: 6) {
                            Label(file.recipe?.name ?? file.url.lastPathComponent, systemImage: "list.bullet.rectangle")

                            Spacer()

                            if !file.problems.isEmpty {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Has problems")
                            } else if model.activeRecipeID == file.id {
                                ProgressView().controlSize(.mini)
                            } else if hasUnread(file) {
                                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityLabel("Unread result")
                            }
                        }
                        .tag(SidebarSelection.recipe(file.id))
                    }

                    Button {
                        edit(nil)
                    } label: {
                        Label("New recipe", systemImage: "plus")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                Section {
                    Label("Results", systemImage: "tray.full")
                        .badge(model.unreadCount)
                        .tag(SidebarSelection.results)

                    Label("Settings", systemImage: "gearshape")
                        .tag(SidebarSelection.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            switch selection {
            case .recipe(let id):
                if let file = model.recipes.first(where: { $0.id == id }) {
                    RecipeDetailView(model: model, file: file, onEdit: { edit(file) }, onOpenSettings: { selection = .settings }).id(id)
                } else {
                    ContentUnavailableView("Recipe not found", systemImage: "questionmark.folder")
                }
            case .results:
                ResultsView(model: model)
            case .settings:
                SettingsView(settings: settings)
            case nil:
                ContentUnavailableView("Choose a recipe", systemImage: "list.bullet.rectangle")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PrivacyFooter(notice: model.privacyNotice)
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear {
            model.reload()

            if selection == nil, let first = model.recipes.first {
                selection = .recipe(first.id)
            }
        }
        .onChange(of: model.recipes.map(\.id)) {
            if selection == nil, let first = model.recipes.first {
                selection = .recipe(first.id)
            }
        }
        .onChange(of: model.openRequests, initial: true) {
            if model.focusedResultID != nil {
                selection = .results
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reload()
        }
        .sheet(item: $editing) { target in
            RecipeFormView(form: target.form, title: target.recipeID == nil ? "New recipe" : "Edit recipe", onSave: { recipe in
                selection = .recipe(try model.save(recipe, replacing: target.recipeID))
                editing = nil
            }, onCancel: {
                editing = nil
            })
        }
        .alert("Axel", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}
