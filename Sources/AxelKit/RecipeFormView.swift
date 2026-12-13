import AxelCore
import SwiftUI

enum TriggerMode: String, CaseIterable {
    case manual = "Manual only"
    case daily = "Every day"
    case weekly = "Selected weekdays"
    case hours = "Every few hours"

    init(_ trigger: Trigger) {
        switch trigger {
        case .manual: self = .manual
        case .daily: self = .daily
        case .weekly: self = .weekly
        case .everyHours: self = .hours
        }
    }
}

struct TriggerEditor: View {
    @Binding var trigger: Trigger

    var time: TimeOfDay {
        switch trigger {
        case .daily(let time), .weekly(_, let time): return time
        default: return TimeOfDay(hour: 10, minute: 0)
        }
    }

    var days: Set<Weekday> {
        if case .weekly(let days, _) = trigger { return days }

        return [.mon, .tue, .wed, .thu, .fri]
    }

    func setTime(_ time: TimeOfDay) {
        if case .weekly(let days, _) = trigger {
            trigger = .weekly(days, time)
        } else {
            trigger = .daily(time)
        }
    }

    var body: some View {
        Picker("When", selection: Binding(get: { TriggerMode(trigger) }, set: { mode in
            switch mode {
            case .manual: trigger = .manual
            case .daily: trigger = .daily(time)
            case .weekly: trigger = .weekly(days, time)
            case .hours: trigger = .everyHours(4)
            }
        })) {
            ForEach(TriggerMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }

        switch trigger {
        case .manual:
            EmptyView()
        case .daily, .weekly:
            if case .weekly(let chosen, let at) = trigger {
                HStack {
                    Text("Days")

                    Spacer()

                    ForEach(Weekday.allCases, id: \.self) { day in
                        Toggle(day.rawValue.capitalized, isOn: Binding(get: { chosen.contains(day) }, set: { on in
                            var changed = chosen

                            if on { changed.insert(day) } else { changed.remove(day) }

                            trigger = .weekly(changed, at)
                        }))
                        .toggleStyle(.button)
                    }
                }
            }

            HStack {
                Text("Time")

                Spacer()

                Picker("Hour", selection: Binding(get: { time.hour }, set: { setTime(TimeOfDay(hour: $0, minute: time.minute)) })) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                }
                .labelsHidden()
                .frame(width: 70)

                Text(":")

                Picker("Minute", selection: Binding(get: { time.minute }, set: { setTime(TimeOfDay(hour: time.hour, minute: $0)) })) {
                    ForEach(Array(Set(stride(from: 0, to: 60, by: 5)).union([time.minute])).sorted(), id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                }
                .labelsHidden()
                .frame(width: 70)
            }
        case .everyHours(let count):
            IntRow(title: "Hours between runs", value: Binding(get: { count }, set: { trigger = .everyHours($0) }), range: RecipeLimits.hoursCount)
        }
    }
}

struct StepCard: View {
    let form: RecipeFormModel
    let index: Int
    let problems: [RecipeProblem]

    var step: Step? { form.steps.indices.contains(index) ? form.steps[index] : nil }

    private var liveAskText: String? {
        guard case .ask(let text, _, _) = step else { return nil }

        return text
    }

    private func title(_ step: Step) -> String {
        switch step {
        case .read(let action, _):
            let source = action.source.displayName
            switch action {
            case .sinceLastRun: return "Read \(source) · Since last run"
            case .mailList(let days, _, _, _): return "Read \(source) · Past \(days) d"
            case .messagesRecent(let hours, _), .whatsappRecent(let hours, _): return "Read \(source) · Past \(hours) h"
            case .calendarEvents(let range): return "Read \(source) · \(ReadTitles.range(range))"
            case .remindersList(let due): return "Read \(source) · \(ReadTitles.due(due))"
            default: return ReadTitles.title(action.name)
            }
        case .shape(let action, let from, _): return "\(action.name.capitalized) \(from)"
        case .ask: return "Ask the model"
        case .show(let name): return "Show \(name)"
        }
    }

    private func symbol(_ step: Step) -> String {
        switch step {
        case .read: return "tray.and.arrow.down"
        case .shape: return "line.3.horizontal.decrease.circle"
        case .ask: return "text.bubble"
        case .show: return "eye"
        }
    }

    private func set(_ step: Step) {
        guard form.steps.indices.contains(index) else { return }

        form.steps[index] = step
    }

    var body: some View {
        if let step {
            card(step)
        }
    }

    private func card(_ step: Step) -> some View {
        let before = form.names(before: index)
        let datasets = before.filter(\.isDataset).map(\.name)

        let expanded = Binding(get: { form.expandedSteps.contains(index) }, set: { open in
            if open { form.expandedSteps.insert(index) } else { form.expandedSteps.remove(index) }
        })

        return DisclosureGroup(isExpanded: expanded) {
            VStack(alignment: .leading, spacing: 10) {
                switch step {
                case .read(let action, let name):
                    ReadStepForm(action: Binding(get: { action }, set: { set(.read($0, as: name == RecipeFormModel.baseName(action) ? form.freeNameKeeping(RecipeFormModel.baseName($0), at: index) : name)) }), name: Binding(get: { name }, set: { set(.read(action, as: $0)) }), sources: { form.names(ofKind: $0, before: index) })
                case .shape(let action, let from, let name):
                    ShapeStepForm(action: Binding(get: { action }, set: { set(.shape($0, from: from, as: name)) }), from: Binding(get: { from }, set: { set(.shape(action, from: $0, as: name)) }), name: Binding(get: { name }, set: { set(.shape(action, from: from, as: $0)) }), datasets: datasets, kind: form.kind(of: from, before: index))
                case .ask(let text, let with, let name):
                    AskStepForm(text: Binding(get: { liveAskText ?? text }, set: { set(.ask(text: $0, with: with, as: name)) }), with: Binding(get: { with }, set: { set(.ask(text: text, with: $0, as: name)) }), name: Binding(get: { name }, set: { set(.ask(text: text, with: with, as: $0)) }), datasets: datasets)
                case .show(let name):
                    ShowStepForm(name: Binding(get: { name }, set: { set(.show($0)) }), answers: before.filter { !$0.isDataset }.map(\.name))
                }

                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }

                HStack {
                    Spacer()

                    Button {
                        form.moveStep(from: index, to: index - 1)
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(index == 0)
                    .accessibilityLabel("Move step \(index + 1) up")

                    Button {
                        form.moveStep(from: index, to: index + 1)
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .disabled(index == form.steps.count - 1)
                    .accessibilityLabel("Move step \(index + 1) down")

                    Button(role: .destructive) {
                        form.removeStep(at: index)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Remove step \(index + 1)")
                }
                .buttonStyle(.borderless)
            }
            .padding(.top, 8)
        } label: {
            Label("\(index + 1). \(title(step))", systemImage: symbol(step))
                .fontWeight(.medium)
        }
        .onChange(of: problems.isEmpty, initial: true) {
            if !problems.isEmpty { form.expandedSteps.insert(index) }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct InsertStepMenu: View {
    let form: RecipeFormModel
    let position: Int

    var body: some View {
        HStack(spacing: 8) {
            VStack { Divider() }

            Menu {
                Button("Read data") { form.addStep(.read, at: position) }
                Button("Shape data") { form.addStep(.shape, at: position) }
                Button("Ask the model") { form.addStep(.ask, at: position) }

                if !form.hasShow {
                    Button("Show the result") { form.addStep(.show) }
                }
            } label: {
                Label("Add step here", systemImage: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("Add a new step at this position")

            VStack { Divider() }
        }
    }
}

public struct RecipeFormView: View {
    let form: RecipeFormModel
    let title: String
    let onSave: (Recipe) throws -> Void
    let onCancel: () -> Void

    @State private var saveError: String?

    public init(form: RecipeFormModel, title: String, onSave: @escaping (Recipe) throws -> Void, onCancel: @escaping () -> Void) {
        self.form = form
        self.title = title
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        @Bindable var form = form
        let problems = form.problems

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title).font(.title2).fontWeight(.semibold)

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Name of the recipe", text: $form.name)
                            .textFieldStyle(.roundedBorder)

                        TriggerEditor(trigger: $form.trigger)
                    }

                    ForEach(Array(problems.filter { $0.step == nil }.enumerated()), id: \.offset) { _, problem in
                        Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }

                    Text("Steps").font(.headline)

                    ForEach(Array(form.steps.enumerated()), id: \.offset) { index, _ in
                        if form.insertPositions.contains(index) {
                            InsertStepMenu(form: form, position: index)
                        }

                        StepCard(form: form, index: index, problems: problems.filter { $0.step == index })
                    }

                    if form.insertPositions.contains(form.steps.count) {
                        InsertStepMenu(form: form, position: form.steps.count)
                    }

                    if let saveError {
                        Label(saveError, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
                .padding(20)
            }

            Divider()

            HStack {
                Text("A recipe reads and shows. It cannot send or change your data.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Save") {
                    do {
                        try onSave(form.build())
                    } catch {
                        saveError = (error as? RecipeStoreError)?.message ?? error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!problems.isEmpty)
            }
            .padding(14)
        }
        .frame(minWidth: 620, idealWidth: 660, minHeight: 560, idealHeight: 680)
    }
}
