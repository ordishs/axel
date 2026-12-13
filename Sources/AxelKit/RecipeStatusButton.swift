import AppKit
import AxelCore
import AxelData
import SwiftUI

struct SourceReadStatus {
    let source: Source
    let enabled: Bool
    var read: StepLog?
    var runDate: Date?

    // Results arrive newest first. Keep a failure visible if another read of the
    // same source succeeded during that run.
    init(source: Source, enabled: Bool, results: [StoredResult]) {
        self.source = source
        self.enabled = enabled
        for result in results {
            let reads = result.outcome.steps.filter { step in
                guard step.kind == "read" else { return false }
                if let recorded = step.source { return recorded == source }
                // Older logs named the source only in read errors. Output aliases
                // can be renamed, so they cannot identify a successful read.
                return step.problem?.hasPrefix("Could not read \(source.displayName): ") == true
            }
            if let step = reads.first(where: { $0.problem != nil }) ?? reads.last {
                read = step
                runDate = result.outcome.started
                return
            }
            // An unlabelled success in a newer legacy run may have superseded
            // an older failure. Its source cannot be established retrospectively.
            let steps = result.outcome.steps
            if steps.allSatisfy({ $0.source == nil }),
               steps.contains(where: { $0.kind == "read" && $0.problem == nil }) {
                return
            }
        }
    }

    var permission: Permission? {
        if let missing = read?.missingPermission { return missing }
        // Match the exact permission failure emitted by older runners.
        return Permission.allCases.first { missing in
            read?.problem == "Could not read \(source.displayName): " + RecipeRunner.reason(DataError.permissionMissing(missing))
        }
    }

    var issue: String? {
        if !enabled { return "\(source.displayName) is off" }
        if permission != nil { return "\(source.displayName) access needed" }
        if read?.problem != nil { return "\(source.displayName) read failed" }
        return nil
    }

    var detail: String {
        if !enabled { return "Turned off in Axel Settings" }
        guard let read else { return "No recorded read" }
        if let problem = read.problem { return problem }
        guard let count = read.itemCount else { return "Read successfully" }
        let unit: String
        switch source {
        case .mail, .messages, .whatsapp: unit = count == 1 ? "message" : "messages"
        default: unit = count == 1 ? "item" : "items"
        }
        return "Read successfully · \(count) \(unit)"
    }
}

struct RecipeStatusButton: View {
    let compact: Bool
    let sources: [Source]
    let results: [StoredResult]
    let enabled: Set<Source>
    let mcp: McpStatus
    let onOpenSettings: () -> Void

    @State private var open = false

    var body: some View {
        let rows = sources.map { SourceReadStatus(source: $0, enabled: enabled.contains($0), results: results) }
        let issues = rows.compactMap(\.issue) + (mcpFailed ? ["MCP service failed"] : [])
        let title = issues.count > 1 ? "\(issues.count) issues" : issues.first ?? "Status"

        Button { open.toggle() } label: {
            Label(compact && !issues.isEmpty ? "Status" : title, systemImage: issues.isEmpty ? "waveform.path.ecg" : "exclamationmark.triangle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(issues.isEmpty ? Color.secondary : .orange)
        }
        .accessibilityLabel(issues.isEmpty ? "Status" : title)
        .help(issues.first ?? "Show recipe reads and MCP service status")
        .popover(isPresented: $open) {
            ViewThatFits(in: .vertical) {
                statusDetails(rows)
                ScrollView { statusDetails(rows) }
            }
            .frame(width: 310)
            .frame(maxHeight: 420)
        }
    }

    private func statusDetails(_ rows: [SourceReadStatus]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Status").font(.title3.weight(.semibold))
            ForEach(rows, id: \.source) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.source.displayName).font(.headline)
                    Text(row.detail).foregroundStyle(row.issue == nil ? Color.secondary : .primary)
                    if row.enabled, let date = row.runDate {
                        Text("Run: \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !row.enabled {
                        settingsButton
                    } else if let missing = row.permission {
                        Button("Open System Settings…") { NSWorkspace.shared.open(missing.settingsURL) }
                    }
                }
                Divider()
            }
            Text("MCP service").font(.headline)
            switch mcp {
            case .off: Text("Off").foregroundStyle(.secondary)
            case .running(let port): Text("Running on port \(String(port))").foregroundStyle(.secondary)
            case .failed(let reason):
                Text(reason)
                settingsButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private var mcpFailed: Bool {
        if case .failed = mcp { return true }
        return false
    }

    private var settingsButton: some View {
        Button("Open Axel Settings…") {
            open = false
            onOpenSettings()
        }
    }
}
