import AxelCore
import SwiftUI

struct ResultBody: View {
    let result: StoredResult

    static func styled(_ text: String) -> AttributedString {
        var output = AttributedString()

        func add(_ text: String, _ font: Font) {
            var part = AttributedString(text)

            part.font = font
            output.append(part)
        }

        for (index, section) in Presentation.resultSections(text).enumerated() {
            if index > 0 {
                add("\n\n", .title2)
            }

            if let heading = section.heading {
                add(heading, .title2.weight(.semibold))
            }

            for (position, item) in section.items.enumerated() {
                if position > 0 || section.heading != nil {
                    add("\n\n", .system(size: 6))
                }

                var styled = Presentation.inline(item)

                for run in styled.runs {
                    let intent = run.inlinePresentationIntent ?? []
                    var font = intent.contains(.code) ? Font.body.monospaced() : Font.body

                    if intent.contains(.stronglyEmphasized) {
                        font = font.bold()
                    }

                    if intent.contains(.emphasized) {
                        font = font.italic()
                    }

                    styled[run.range].font = font
                }

                output.append(styled)
            }
        }

        return output
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure = result.outcome.failure {
                Label(failure, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            if !result.outcome.text.isEmpty {
                Text(Self.styled(result.outcome.text))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !result.outcome.steps.isEmpty {
                DisclosureGroup("Run log") {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(result.outcome.steps.enumerated()), id: \.offset) { index, step in
                            Text(Presentation.runLogLine(index, step))
                                .foregroundStyle(step.problem == nil && step.note == nil ? .secondary : .primary)
                        }

                        if !result.outcome.modelName.isEmpty {
                            Text("Model: \(result.outcome.modelName)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .font(.callout)
            }
        }
    }
}

struct ResultHeading: View {
    let result: StoredResult
    let showName: Bool

    var symbol: (name: String, color: Color) {
        switch result.outcome.state {
        case .completed: return ("checkmark.circle.fill", .green)
        case .completedWithProblems: return ("exclamationmark.triangle.fill", .orange)
        case .failed: return ("xmark.octagon.fill", .red)
        }
    }

    var body: some View {
        HStack(spacing: 8) {

            if showName {
                Text(result.outcome.recipeName).fontWeight(.medium)
            }

            Text(Presentation.runTime(result.outcome.started, now: Date(), calendar: .current))
                .fontWeight(showName ? .regular : .medium)

            Label {
                Text(Presentation.stateText(result.outcome))
                    .foregroundStyle(result.outcome.state == .completed ? Color.secondary : .primary)
                    .fontWeight(result.outcome.state == .completed ? .regular : .semibold)
            } icon: {
                Image(systemName: symbol.name).foregroundStyle(symbol.color)
            }

            if result.unread {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityLabel("Unread")
            }

            Spacer()
        }
    }
}

struct ResultRow: View {
    let model: AppModel
    let result: StoredResult
    let showName: Bool

    @State private var open: Bool
    @Environment(\.controlActiveState) private var activeState

    private func seen() {
        if open, result.unread {
            model.markSeen(result.id, windowActive: activeState != .inactive)
        }
    }

    init(model: AppModel, result: StoredResult, showName: Bool, startOpen: Bool = false) {
        self.model = model
        self.result = result
        self.showName = showName
        _open = State(initialValue: startOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    open.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 12)

                    ResultHeading(result: result, showName: showName)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")

            if open {
                ResultBody(result: result)
                    .padding(.leading, 20)
                    .padding(.vertical, 6)
            }
        }
        .onChange(of: open, initial: true) {
            seen()
        }
        .onChange(of: activeState != .inactive) {
            seen()
        }
    }
}

struct ResultDetailView: View {
    let model: AppModel
    let result: StoredResult

    @Environment(\.controlActiveState) private var activeState

    private func seen() {
        if result.unread {
            model.markSeen(result.id, windowActive: activeState != .inactive)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ResultHeading(result: result, showName: true)

                Divider()

                ResultBody(result: result)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(result.outcome.recipeName)
        .onAppear {
            seen()
        }
        .onChange(of: activeState != .inactive) {
            seen()
        }
    }
}

struct ResultsView: View {
    let model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.results.isEmpty {
                        ContentUnavailableView("No results yet", systemImage: "tray", description: Text("A result appears here after a recipe runs."))
                    }

                    ForEach(model.results) { result in
                        ResultRow(model: model, result: result, showName: true, startOpen: result.id == model.focusedResultID)
                            .id(result.id + (result.id == model.focusedResultID ? "-open" : ""))

                        Divider()
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.focusedResultID, initial: true) {
                if let id = model.focusedResultID {
                    proxy.scrollTo(id + "-open", anchor: .top)
                }
            }
        }
        .navigationTitle("Results")
    }
}
