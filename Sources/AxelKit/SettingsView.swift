import AppKit
import AxelCore
import AxelMCP
import AxelData
import SwiftUI

struct PermissionLine: View {
    let settings: SettingsModel
    let item: PermissionItem

    var body: some View {
        HStack(spacing: 8) {
            switch item.state {
            case .granted:
                Label("\(item.permission.displayName): allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .denied, .notAsked:
                Label("\(item.permission.displayName): not allowed. \(item.neededBy.map(\.displayName).joined(separator: ", ")) cannot work without it.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)

                Button("Grant…") {
                    Task {
                        if await settings.request(item.permission) != .granted {
                            NSWorkspace.shared.open(item.settingsURL)
                        }
                    }
                }
            }
        }
        .font(.callout)
    }
}

struct SourcesSection: View {
    let settings: SettingsModel

    static let sources: [Source] = [.mail, .calendar, .reminders, .messages, .whatsapp, .notes, .contacts]

    var body: some View {
        Section("Sources") {
            ForEach(Self.sources, id: \.self) { source in
                Toggle(source == .contacts ? "Show contact names" : source.displayName, isOn: Binding(get: { settings.isOn(source) }, set: { settings.setSource(source, on: $0) }))
            }

            ForEach(settings.permissionItems, id: \.permission) { item in
                PermissionLine(settings: settings, item: item)
            }
        }
    }
}

struct ModelSection: View {
    let settings: SettingsModel

    func supportText(_ support: ModelSupport) -> String {
        switch support {
        case .tested: return "Tested"
        case .notTested: return "Not tested"
        case .notSupported(let reason): return "Not supported: \(reason)"
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()

        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Folder"

        if panel.runModal() == .OK, let url = panel.url {
            settings.addFolder(url)

            Task { await settings.refresh() }
        }
    }

    var body: some View {
        @Bindable var settings = settings

        Section("Model") {
            Picker("Axel uses", selection: Binding(get: { settings.usesExternal }, set: { external in
                if external {
                    settings.requestSaveExternal(confirmed: false)
                } else {
                    settings.useBuiltIn()
                }
            })) {
                Text("A model in Axel (built in)").tag(false)
                Text("An external model server").tag(true)
            }
            .pickerStyle(.radioGroup)

            if settings.models.isEmpty {
                Text("No model is on this Mac yet.").foregroundStyle(.secondary)
            }

            ForEach(settings.models) { model in
                HStack {
                    Image(systemName: settings.chosenModelID == model.id && !settings.usesExternal ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(settings.chosenModelID == model.id && !settings.usesExternal ? Color.accentColor : .secondary)

                    VStack(alignment: .leading) {
                        Text(model.name)

                        Text("\(ByteCountFormatter.string(fromByteCount: model.sizeBytes, countStyle: .file)) · \(supportText(model.support))\(model.writable ? "" : " · \(model.url.deletingLastPathComponent().path)")")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if case .notSupported = model.support {
                        EmptyView()
                    } else {
                        Button("Use") {
                            settings.chooseBuiltIn(model)
                        }
                        .disabled(settings.chosenModelID == model.id && !settings.usesExternal)
                    }
                }
            }

            if let entry = settings.recommended, !settings.recommendedIsInstalled {
                if settings.downloading {
                    let progress = settings.download

                    ProgressView(value: Double(progress?.doneBytes ?? 0), total: Double(max(progress?.totalBytes ?? 1, 1))) {
                        Text("Downloading \(entry.folderName)")
                    } currentValueLabel: {
                        Text("\(ByteCountFormatter.string(fromByteCount: progress?.doneBytes ?? 0, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: progress?.totalBytes ?? 0, countStyle: .file))")
                    }
                } else {
                    Button("Download \(entry.folderName) (\(String(format: "%.1f", entry.sizeGB)) GB)") {
                        Task { await settings.downloadRecommended() }
                    }
                }
            } else if settings.recommended == nil {
                Text("This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac. You can use an external model.")
                    .foregroundStyle(.secondary)
            }

            if let error = settings.downloadError {
                Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }

            LabeledContent("Model folders") {
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach(settings.app.settings.modelFolders, id: \.self) { folder in
                        HStack {
                            Text(folder).font(.callout).textSelection(.enabled)

                            Button {
                                settings.removeFolder(folder)

                                Task { await settings.refresh() }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove the folder \(folder) from the list")
                        }
                    }

                    Button("Add Folder…", action: chooseFolder)
                }
            }

            Text("Axel only reads a folder that you add. It never changes or deletes files there.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }

        Section("External model server") {
            ExternalServerForm(settings: settings)
        }
    }
}

public struct ExternalServerForm: View {
    let settings: SettingsModel

    public init(settings: SettingsModel) {
        self.settings = settings
    }

    public var body: some View {
        @Bindable var settings = settings

        TextField("Address", text: $settings.pendingExternal.address, prompt: Text("http://127.0.0.1:8000/v1"))
        TextField("Model name", text: $settings.pendingExternal.model)
        SecureField("Key (optional)", text: $settings.pendingKey)
        TextField("Context size (tokens)", value: $settings.pendingExternal.contextTokens, format: .number.grouping(.never))

        if settings.needsRemoteConfirmation, case .remote(let host) = settings.pendingPrivacy {
            Label("This address is on another machine. Your data goes to \(host).", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }

        HStack {
            Button(settings.testing ? "Testing…" : "Test") {
                Task { await settings.testExternal() }
            }
            .disabled(settings.testing)

            Button("Save and use") {
                settings.requestSaveExternal(confirmed: false)
            }

            if let result = settings.testResult {
                Text(result).font(.callout).textSelection(.enabled)
            }
        }
        .confirmationDialog("Send your data to \(settings.confirmHost ?? "")?", isPresented: Binding(get: { settings.confirmHost != nil }, set: { if !$0 { settings.confirmHost = nil } })) {
            Button("Send data to \(settings.confirmHost ?? "")", role: .destructive) {
                settings.requestSaveExternal(confirmed: true)
            }

            Button("Cancel", role: .cancel) {
                settings.confirmHost = nil
            }
        } message: {
            Text(SettingsError.needsConfirmation(host: settings.confirmHost ?? "").message)
        }

        if let error = settings.externalError {
            Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}

struct McpWarningSheet: View {
    let settings: SettingsModel
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Give other apps access to your data?", systemImage: "exclamationmark.triangle.fill")
                .font(.title3.bold())
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(settings.mcpWarningLines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Toggle("I understand that Axel cannot keep this data private after another app reads it.", isOn: $understood)
                .toggleStyle(.checkbox)

            HStack {
                Spacer()

                Button("Cancel", role: .cancel) {
                    Task { await settings.confirmMcp(understood: false) }
                }
                .keyboardShortcut(.cancelAction)

                Button("Turn on access") {
                    Task { await settings.confirmMcp(understood: understood) }
                }
                .disabled(!understood)
            }
        }
        .padding(22)
        .frame(width: 540)
    }
}

struct McpSection: View {
    let settings: SettingsModel
    @State private var portText = ""
    @State private var showActivity = false

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        @Bindable var settings = settings

        Section {
            Toggle("Let other apps on this Mac read your data (MCP)", isOn: Binding(get: { settings.app.settings.mcpEnabled }, set: { on in Task { await settings.setMcp(on: on) } }))

            if settings.app.settings.mcpEnabled {
                Label("Other apps with a token can read your data through Axel. Axel cannot control what they do with it.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)

                LabeledContent("Status") {
                    Text(settings.mcpStatusText).textSelection(.enabled)
                }

                HStack {
                    TextField("Port", text: $portText, prompt: Text(String(settings.app.settings.mcpPort)))
                        .frame(maxWidth: 160)

                    Button("Change port") {
                        Task {
                            await settings.setMcpPort(Int(portText.trimmingCharacters(in: .whitespaces)) ?? -1)

                            if settings.mcpPortError == nil {
                                portText = ""
                            }
                        }
                    }
                    .disabled(portText.isEmpty)

                    if let error = settings.mcpPortError {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }

                ForEach(settings.mcpClients, id: \.name) { client in
                    HStack {
                        Image(systemName: "key.fill").foregroundStyle(.secondary)
                        Text(client.name)
                        Text("since \(client.created.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) { settings.removeMcpClient(client.name) }
                    }
                }

                HStack {
                    TextField("New client", text: $settings.newClientName, prompt: Text("Name of the app, for example localcode"))

                    Button("Add client") { settings.addMcpClient() }
                        .disabled(settings.newClientName.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let error = settings.mcpClientError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }

                if let token = settings.newClientToken, let config = settings.newClientConfig {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Copy the token now. Axel does not show it again.").font(.callout.bold())

                        Text(config)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))

                        HStack {
                            Button("Copy configuration") { copy(config) }
                            Button("Copy token") { copy(token) }
                            Spacer()
                            Button("Done") { settings.dismissNewClient() }
                        }
                    }
                }

                DisclosureGroup("Activity", isExpanded: $showActivity) {
                    VStack(alignment: .leading, spacing: 3) {
                        if settings.mcpActivity.isEmpty {
                            Text("No app used the access yet.").foregroundStyle(.secondary)
                        }

                        ForEach(Array(settings.mcpActivity.enumerated()), id: \.offset) { _, entry in
                            Text(SettingsModel.activityLine(entry))
                                .foregroundStyle(entry.outcome == .ok ? .secondary : .primary)
                                .textSelection(.enabled)
                        }

                        HStack {
                            Button("Refresh") { settings.refreshMcpActivity() }
                            Button("Clear") { settings.clearMcpActivity() }
                        }
                        .padding(.top, 4)
                    }
                    .font(.callout.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: showActivity) { _, open in
                    if open { settings.refreshMcpActivity() }
                }
            }
        } header: {
            Text("Advanced: access for other apps")
        } footer: {
            Text("This is off unless you turn it on. Most users do not need it. It lets a local agent, for example localcode, use Axel to read your Mac data.")
        }
        .sheet(isPresented: Binding(get: { settings.showMcpWarning }, set: { open in if !open { settings.showMcpWarning = false } })) {
            McpWarningSheet(settings: settings)
        }
    }
}

public struct SettingsView: View {
    let settings: SettingsModel

    public init(settings: SettingsModel) {
        self.settings = settings
    }

    public var body: some View {
        Form {
            SourcesSection(settings: settings)
            ModelSection(settings: settings)

            Section("Results") {
                Stepper("Keep results for \(settings.app.settings.retentionDays) days", value: Binding(get: { settings.app.settings.retentionDays }, set: { settings.setRetention(days: $0) }), in: 1...365)
            }

            Section("General") {
                Toggle("Start Axel at login", isOn: Binding(get: { settings.loginItemEnabled }, set: { settings.setLoginItem($0) }))
            }

            Section("Network") {
                Text("Axel uses the internet for one thing: the model download. Your data is not part of it.")
            }

            McpSection(settings: settings)
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .task {
            settings.loadSavedExternal()
            await settings.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await settings.refresh() }
        }
        .alert("Axel", isPresented: Binding(get: { settings.lastError != nil }, set: { if !$0 { settings.lastError = nil } })) {
            Button("OK") { settings.lastError = nil }
        } message: {
            Text(settings.lastError ?? "")
        }
    }
}
