import AppKit
import AxelCore
import AxelMCP
import AxelData
import SwiftUI

struct DividedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        ForEach(Array(children.enumerated()), id: \.offset) { index, child in
            child

            if index < children.count - 1 {
                Divider()
            }
        }
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let summary: String
    var warning = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(.subheadline.weight(.semibold))
                    .kerning(0.8)
                    .foregroundStyle(warning ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))

                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 0) {
                _VariadicView.Tree(DividedRows()) {
                    content
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))

                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            control
        }
        .padding(.vertical, 10)
    }
}

struct NoticeBox: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"
    var tint = Color.orange

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)

            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.45)))
        .padding(.vertical, 10)
    }
}

struct FieldBox: ViewModifier {
    var width: CGFloat = 260

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.body.monospacedDigit())
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(width: width)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.14)))
    }
}

struct PermissionRow: View {
    let settings: SettingsModel
    let item: PermissionItem

    var body: some View {
        let users = item.neededBy.map(\.displayName).joined(separator: ", ")

        SettingRow(title: item.permission.displayName, detail: item.state == .granted ? "Allowed. \(users) can read data." : "Not allowed. \(users) cannot work without it.") {
            if item.state == .granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).imageScale(.large)
            } else {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)

                Button("Grant…") {
                    Task {
                        if await settings.request(item.permission) != .granted {
                            NSWorkspace.shared.open(item.settingsURL)
                        }
                    }
                }
            }
        }
    }
}

struct NotificationRow: View {
    let app: AppModel

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    var body: some View {
        let status = app.notificationStatus

        SettingRow(title: "Notifications", detail: Presentation.notificationDetail(status)) {
            if let label = Presentation.notificationButton(status) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)

                Button(label) {
                    if status == .denied {
                        NSWorkspace.shared.open(Self.settingsURL)
                    } else {
                        Task { await app.requestNotificationPermission() }
                    }
                }
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).imageScale(.large)
            }
        }
    }
}

struct SourcesSection: View {
    let settings: SettingsModel

    static let sources: [(Source, String)] = [
        (.mail, "Mail in the Apple Mail app: sender, subject, date and text."),
        (.calendar, "Events in the Calendar app."),
        (.reminders, "Open reminders in the Reminders app."),
        (.messages, "iMessage and SMS in the Messages app."),
        (.whatsapp, "Chats in the WhatsApp app on this Mac."),
        (.notes, "Notes in the Notes app."),
        (.contacts, "Replace a phone number or an address with the name from your contacts."),
    ]

    var body: some View {
        SettingsCard(title: "Sources", summary: "The data that recipes can read. A source that is off is never read.") {
            ForEach(Self.sources, id: \.0) { source, detail in
                SettingRow(title: source == .contacts ? "Show contact names" : source.displayName, detail: detail) {
                    Toggle("", isOn: Binding(get: { settings.isOn(source) }, set: { settings.setSource(source, on: $0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }

        if !settings.permissionItems.isEmpty {
            SettingsCard(title: "Permissions", summary: "macOS asks for your permission before Axel can read a source. You can change a permission in System Settings.") {
                ForEach(settings.permissionItems, id: \.permission) { item in
                    PermissionRow(settings: settings, item: item)
                }
            }
        }
    }
}

struct ModelSection: View {
    let settings: SettingsModel

    @State private var showExternal = false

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
        SettingsCard(title: "Model", summary: "The model writes the text of a result. A model in Axel keeps all data on this Mac.") {
            SettingRow(title: "Axel uses", detail: "Built in: Axel runs the model itself. External: Axel sends the data to a model server that you name.") {
                Picker("", selection: Binding(get: { settings.usesExternal || showExternal }, set: { external in
                    showExternal = external

                    if !external, settings.usesExternal {
                        settings.useBuiltIn()
                    }
                })) {
                    Text("Built in").tag(false)
                    Text("External").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            if settings.models.isEmpty {
                SettingRow(title: "No model is on this Mac yet", detail: "Download a model, or add a folder that has MLX models.") {
                    EmptyView()
                }
            }

            ForEach(settings.models) { model in
                let chosen = settings.chosenModelID == model.id && !settings.usesExternal

                SettingRow(title: model.name, detail: "\(ByteCountFormatter.string(fromByteCount: model.sizeBytes, countStyle: .file)) · \(supportText(model.support))\(model.writable ? "" : " · \(model.url.deletingLastPathComponent().path)")") {
                    if chosen {
                        Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if case .notSupported = model.support {
                        EmptyView()
                    } else {
                        Button("Use") {
                            settings.chooseBuiltIn(model)
                        }
                    }
                }
            }

            if let entry = settings.downloadEntry, settings.offersRecommendedDownload, !settings.downloadEntryIsInstalled {
                if settings.downloading {
                    let progress = settings.download

                    HStack(alignment: .center, spacing: 12) {
                        ProgressView(value: Double(progress?.doneBytes ?? 0), total: Double(max(progress?.totalBytes ?? 1, 1))) {
                            Text("Downloading \(entry.folderName)")
                        } currentValueLabel: {
                            Text("\(SettingsModel.byteText(progress?.doneBytes ?? 0)) of \(SettingsModel.byteText(progress?.totalBytes ?? 0))").monospacedDigit()
                        }

                        Button("Stop download") {
                            settings.stopDownload()
                        }
                        .help("Axel keeps the part that is on this Mac and continues from it later.")
                    }
                    .padding(.vertical, 10)
                } else {
                    SettingRow(title: settings.downloadChoices.count > 1 ? "Model to download" : "Recommended model", detail: "\(settings.choiceText(entry)) Your personal data is not part of the download.") {
                        if settings.downloadChoices.count > 1 {
                            Picker("Model to download", selection: Binding(get: { entry.repo }, set: { settings.selectDownload(repo: $0) })) {
                                ForEach(settings.downloadChoices, id: \.repo) { choice in
                                    Text(choice.folderName).tag(choice.repo)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }

                        Button("Download") {
                            Task { await settings.downloadRecommended() }
                        }
                    }
                }
            } else if settings.recommended == nil {
                NoticeBox(text: "This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac. You can use an external model.")
            }

            if let error = settings.downloadError {
                NoticeBox(text: error, symbol: "xmark.octagon.fill", tint: .red)
            }

            SettingRow(title: "Model folders", detail: "Axel looks for models in these folders. It only reads a folder that you add, and never changes or deletes files there.") {
                Button("Add Folder…", action: chooseFolder)
            }

            ForEach(settings.app.settings.modelFolders, id: \.self) { folder in
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)

                    Text(folder).font(.callout.monospaced()).textSelection(.enabled)

                    Spacer()

                    Button {
                        settings.removeFolder(folder)

                        Task { await settings.refresh() }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove the folder \(folder) from the list")
                }
                .padding(.vertical, 8)
            }
        }

        if settings.usesExternal || showExternal {
            SettingsCard(title: "External model server", summary: "Use a model that another program serves, for example oMLX, Ollama or LM Studio. Axel is the client. It does not share its own model.") {
                ExternalServerRows(settings: settings)
            }
        }
    }
}

struct ExternalServerRows: View {
    let settings: SettingsModel

    var body: some View {
        @Bindable var settings = settings

        SettingRow(title: "Address", detail: "The address of the server in the OpenAI format. An address on this Mac starts with http://127.0.0.1.") {
            TextField("", text: $settings.pendingExternal.address, prompt: Text("http://127.0.0.1:8000/v1").foregroundStyle(.tertiary)).modifier(FieldBox())
        }

        SettingRow(title: "Model name", detail: "The name of the model as the server lists it.") {
            TextField("", text: $settings.pendingExternal.model).modifier(FieldBox())
        }

        SettingRow(title: "Key", detail: "Optional. Axel keeps the key in the macOS Keychain, not in a file.") {
            SecureField("", text: $settings.pendingKey).modifier(FieldBox())
        }

        SettingRow(title: "Context size", detail: "The number of tokens that the model accepts in one request. Axel cuts the data to fit.") {
            TextField("", value: $settings.pendingExternal.contextTokens, format: .number.grouping(.never)).modifier(FieldBox(width: 120))
        }

        if settings.needsRemoteConfirmation, case .remote(let host) = settings.pendingPrivacy {
            NoticeBox(text: "This address is on another machine. Your data goes to \(host).")
        }

        SettingRow(title: "Test and save", detail: settings.testResult ?? (settings.usesExternal ? "Axel uses this server now. Test sends one short request." : "Axel uses the built-in model until you click Save and use. Test sends one short request.")) {
            Button(settings.testing ? "Testing…" : "Test") {
                Task { await settings.testExternal() }
            }
            .disabled(settings.testing)

            Button("Save and use") {
                settings.requestSaveExternal(confirmed: false)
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
            NoticeBox(text: error, symbol: "xmark.octagon.fill", tint: .red)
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

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        @Bindable var settings = settings
        let on = settings.app.settings.mcpEnabled

        SettingsCard(title: "Advanced: access for other apps", summary: "Off unless you turn it on. Most users do not need it. It lets a local agent, for example localcode, read your Mac data through Axel (MCP).", warning: on) {
            SettingRow(title: "Let other apps read your data", detail: "An app on this Mac with a token can read and search the sources that are on. Access is read only.") {
                Toggle("", isOn: Binding(get: { on }, set: { value in Task { await settings.setMcp(on: value) } }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if on {
                NoticeBox(text: "Other apps with a token can read your data through Axel. Axel cannot control what they do with it.")

                SettingRow(title: "Status", detail: "The address that an app uses to connect. Only this Mac can reach it.") {
                    Text(settings.mcpStatusText)
                        .font(.callout.monospaced())
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }

                SettingRow(title: "Port", detail: settings.mcpPortError ?? "A number from 1024 to 65535. Change it only if another app uses this port.") {
                    TextField("", text: $portText, prompt: Text(String(settings.app.settings.mcpPort)).foregroundStyle(.tertiary)).modifier(FieldBox(width: 90))

                    Button("Change") {
                        Task {
                            await settings.setMcpPort(Int(portText.trimmingCharacters(in: .whitespaces)) ?? -1)

                            if settings.mcpPortError == nil {
                                portText = ""
                            }
                        }
                    }
                    .disabled(portText.isEmpty)
                }

                SettingRow(title: "New client", detail: settings.mcpClientError ?? "Each app gets its own token. Enter the name of the app, for example localcode.") {
                    TextField("", text: $settings.newClientName, prompt: Text("localcode").foregroundStyle(.tertiary)).modifier(FieldBox(width: 160))

                    Button("Add") { settings.addMcpClient() }
                        .disabled(settings.newClientName.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let token = settings.newClientToken, let config = settings.newClientConfig {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Copy the token now. Axel does not show it again.").font(.body.weight(.medium))

                        Text(config)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))

                        HStack {
                            Button("Copy configuration") { copy(config) }
                            Button("Copy token") { copy(token) }
                            Spacer()
                            Button("Done") { settings.dismissNewClient() }
                        }
                    }
                    .padding(.vertical, 10)
                }

                ForEach(settings.mcpClients, id: \.name) { client in
                    SettingRow(title: client.name, detail: "Has a token since \(client.created.formatted(date: .abbreviated, time: .omitted)). Remove it to stop the access of this app.") {
                        Button("Remove", role: .destructive) { settings.removeMcpClient(client.name) }
                    }
                }

                SettingRow(title: "Activity", detail: "The last 50 reads by other apps: time, app, tool and number of items. Axel does not record the data.") {
                    Button("Refresh") { settings.refreshMcpActivity() }
                    Button("Clear") { settings.clearMcpActivity() }
                }

                VStack(alignment: .leading, spacing: 3) {
                    if settings.mcpActivity.isEmpty {
                        Text("No app used the access yet.").foregroundStyle(.secondary)
                    }

                    ForEach(Array(settings.mcpActivity.enumerated()), id: \.offset) { _, entry in
                        Text(SettingsModel.activityLine(entry))
                            .foregroundStyle(entry.outcome == .ok ? .secondary : .primary)
                            .textSelection(.enabled)
                    }
                }
                .font(.callout.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .task { settings.refreshMcpActivity() }
            }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                SettingsCard(title: "Appearance", summary: "System follows the appearance of your Mac.") {
                    SettingRow(title: "Window appearance", detail: "Applies to Axel windows and dialogs.") {
                        Picker("Window appearance", selection: Binding(get: { settings.app.settings.appearance }, set: settings.setAppearance)) {
                            ForEach(AppAppearance.allCases, id: \.self) { appearance in
                                Text(appearance.rawValue.capitalized).tag(appearance)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                }

                SourcesSection(settings: settings)
                ModelSection(settings: settings)

                SettingsCard(title: "Results", summary: "Where Axel keeps the output of your recipes.") {
                    SettingRow(title: "Keep results", detail: "Axel deletes a result that is older than this number of days.") {
                        Text("\(settings.app.settings.retentionDays) days").monospacedDigit()

                        Stepper("", value: Binding(get: { settings.app.settings.retentionDays }, set: { settings.setRetention(days: $0) }), in: 1...365)
                            .labelsHidden()
                    }
                }

                SettingsCard(title: "General", summary: "How Axel starts and how it tells you about a result.") {
                    SettingRow(title: "Start Axel at login", detail: "Axel runs a scheduled recipe only while it is open.") {
                        Toggle("", isOn: Binding(get: { settings.loginItemEnabled }, set: { settings.setLoginItem($0) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    NotificationRow(app: settings.app)
                }

                SettingsCard(title: "Network", summary: "What Axel sends and receives on the internet.") {
                    SettingRow(title: "Recipe data", detail: settings.app.privacyNotice.text) {
                        Image(systemName: settings.app.privacyNotice.warning ? "exclamationmark.triangle.fill" : "lock.fill")
                            .foregroundStyle(settings.app.privacyNotice.warning ? Color.orange : .secondary)
                    }
                }

                McpSection(settings: settings)
                AboutSection()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Settings")
        .task {
            settings.loadSavedExternal()
            await settings.refresh()
            await settings.app.refreshNotificationStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await settings.refresh()
                await settings.app.refreshNotificationStatus()
            }
        }
        .alert("Axel", isPresented: Binding(get: { settings.lastError != nil }, set: { if !$0 { settings.lastError = nil } })) {
            Button("OK") { settings.lastError = nil }
        } message: {
            Text(settings.lastError ?? "")
        }
    }
}
