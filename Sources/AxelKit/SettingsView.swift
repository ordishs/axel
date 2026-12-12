import AppKit
import AxelCore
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

    @State private var confirmHost: String?
    @State private var saveError: String?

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

    func save(confirmed: Bool) {
        saveError = nil

        do {
            try settings.saveExternal(confirmedRemote: confirmed)
        } catch SettingsError.needsConfirmation(let host) {
            confirmHost = host
        } catch {
            saveError = (error as? SettingsError)?.message ?? (error as? SecretStoreError)?.message ?? error.localizedDescription
        }
    }

    var body: some View {
        @Bindable var settings = settings

        Section("Model") {
            Picker("Axel uses", selection: Binding(get: { settings.usesExternal }, set: { external in
                if external {
                    settings.loadSavedExternal()
                    save(confirmed: false)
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
                    save(confirmed: false)
                }

                if let result = settings.testResult {
                    Text(result).font(.callout).textSelection(.enabled)
                }
            }

            if let saveError {
                Label(saveError, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
        .confirmationDialog("Send your data to \(confirmHost ?? "")?", isPresented: Binding(get: { confirmHost != nil }, set: { if !$0 { confirmHost = nil } })) {
            Button("Send data to \(confirmHost ?? "")", role: .destructive) {
                confirmHost = nil
                save(confirmed: true)
            }

            Button("Cancel", role: .cancel) {
                confirmHost = nil
            }
        } message: {
            Text(SettingsError.needsConfirmation(host: confirmHost ?? "").message)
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
