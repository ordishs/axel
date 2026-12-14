import AppKit
import AxelCore
import SwiftUI

public enum SidebarSelection: Hashable {
    case recipe(String)
    case result(String)
    case results
    case settings
}

public enum Sidebar {
    public static let latestLimit = 5

    public static func latest(_ results: [StoredResult]) -> [StoredResult] {
        Array(results.prefix(latestLimit))
    }

    public static func selection(forOpened id: String, in results: [StoredResult]) -> SidebarSelection {
        latest(results).contains { $0.id == id } ? .result(id) : .results
    }
}

struct SidebarHeader: View {
    let title: String
    @Binding var open: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .help(open ? "Hide \(title)" : "Show \(title)")
    }
}

struct SidebarResultRow: View {
    let result: StoredResult

    var body: some View {
        let symbol = ResultHeading(result: result, showName: true).symbol

        HStack(spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.outcome.recipeName).lineLimit(1)

                    Text(Presentation.runTime(result.outcome.started, now: Date(), calendar: .current))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } icon: {
                Image(systemName: symbol.name).foregroundStyle(symbol.color)
            }

            Spacer()

            if result.unread {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityLabel("Unread")
            }
        }
    }
}

public struct MainWindow: View {
    let model: AppModel
    let settings: SettingsModel

    @State private var selection: SidebarSelection?
    @State private var editing: EditTarget?
    @State private var onboarding: OnboardingModel
    @State private var deleting: RecipeFile?
    @AppStorage("sidebar.recipesOpen") private var recipesOpen = true
    @AppStorage("sidebar.resultsOpen") private var resultsOpen = true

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

    private func delete(_ file: RecipeFile) {
        do {
            try model.deleteRecipe(file.id)

            if selection == .recipe(file.id) {
                selection = model.recipes.first.map { .recipe($0.id) }
            }
        } catch {
            model.lastError = error.localizedDescription
        }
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

    private var settingsRow: some View {
        let selected = selection == .settings

        return Button {
            selection = .settings
        } label: {
            Label("Settings", systemImage: "gearshape")
                .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder private var split: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    SidebarHeader(title: "Recipes", open: $recipesOpen)

                    if recipesOpen {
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
                            .contextMenu {
                                Button("Edit recipe…") { edit(file) }
                                    .disabled(model.activeRecipeID == file.id || file.recipe == nil)

                                Divider()

                                Button("Delete recipe…", role: .destructive) { deleting = file }
                                    .disabled(model.activeRecipeID == file.id)
                            }
                        }

                        Button {
                            edit(nil)
                        } label: {
                            Label("New recipe", systemImage: "plus")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }

                Section {
                    SidebarHeader(title: "Results", open: $resultsOpen)

                    if resultsOpen {
                        ForEach(Sidebar.latest(model.results)) { result in
                            SidebarResultRow(result: result)
                                .tag(SidebarSelection.result(result.id))
                        }

                        Label("All results", systemImage: "tray.full")
                            .badge(model.unreadCount)
                            .tag(SidebarSelection.results)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                settingsRow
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
            case .result(let id):
                if let result = model.results.first(where: { $0.id == id }) {
                    ResultDetailView(model: model, result: result).id(id)
                } else {
                    ContentUnavailableView("Result not found", systemImage: "tray")
                }
            case .results:
                ResultsView(model: model)
            case .settings:
                SettingsView(settings: settings)
            case nil:
                ContentUnavailableView("Choose a recipe", systemImage: "list.bullet.rectangle")
            }
        }
    }

    @ViewBuilder private var window: some View {
        VStack(spacing: 0) {
            split

            if PrivacyFooter.shows(text: model.footerText, settings: settings) {
                PrivacyFooter(text: model.footerText, settings: settings, onOpenSettings: { selection = .settings })
            }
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
            if let id = model.focusedResultID {
                selection = Sidebar.selection(forOpened: id, in: model.results)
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
        .confirmationDialog("Delete “\(deleting?.recipe?.name ?? deleting?.id ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { file in
            Button("Delete Recipe", role: .destructive) { delete(file) }
        } message: { _ in
            Text("Axel removes the recipe file. The results stay.")
        }
        .alert("Axel", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}
