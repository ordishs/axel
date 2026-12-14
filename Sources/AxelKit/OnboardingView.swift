import AppKit
import AxelCore
import AxelData
import SwiftUI

struct OnboardingPermissionRow: View {
    let onboarding: OnboardingModel
    let item: PermissionItem

    var benefit: String {
        switch item.permission {
        case .calendars: return "Include upcoming meetings in your digest."
        case .reminders: return "See tasks that are due or overdue."
        case .contacts: return "Show contact names alongside messages."
        case .fullDiskAccess:
            return "Read selected sources for your recipes: " + item.neededBy.map(\.displayName).joined(separator: ", ") + "."
        }
    }

    var blocked: [String] { onboarding.blockedRecipes(by: item.permission) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: item.state == .granted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.state == .granted ? .green : .secondary)

                Text(item.permission.displayName).fontWeight(.medium)

                Spacer()

                if item.state == .granted {
                    Text("Allowed").foregroundStyle(.secondary)
                } else {
                    Button(item.permission == .fullDiskAccess ? "Open System Settings" : "Allow…") {
                        Task {
                            if await onboarding.settings.request(item.permission) != .granted {
                                NSWorkspace.shared.open(item.settingsURL)
                            }
                        }
                    }
                }
            }

            Text(benefit).font(.callout).foregroundStyle(.secondary)

            if item.state != .granted {
                if item.permission == .fullDiskAccess {
                    Text("1. Click “Open System Settings”. 2. Turn on Axel in the list. 3. Come back here.")
                        .font(.callout)
                }

                if !blocked.isEmpty {
                    Text("Without it, these recipes cannot work: \(blocked.joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

public struct OnboardingView: View {
    let onboarding: OnboardingModel
    let onFinished: () -> Void

    @State private var error: String?
    @State private var showExternal = false

    public init(onboarding: OnboardingModel, onFinished: @escaping () -> Void) {
        self.onboarding = onboarding
        self.onFinished = onFinished
    }

    var settings: SettingsModel { onboarding.settings }

    func chooseFolder() {
        let panel = NSOpenPanel()

        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"

        if panel.runModal() == .OK, let url = panel.url {
            settings.addFolder(url)

            Task { await settings.refresh() }
        }
    }

    @ViewBuilder var welcome: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Axel").font(.largeTitle.bold())
            Text(OnboardingModel.strapline).font(.title3).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Label("Example daily digest", systemImage: "sunrise").font(.headline)
                Text("11:00  ·  Design review")
                Text("Maya asked you to confirm Friday’s delivery.")
            }
            .padding(16)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

            Text("Axel reads the sources you choose. With the built-in model, your digest is written on this Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Let Axel read your data").font(.title2).fontWeight(.semibold)

            Text("macOS asks you before an app reads your data. Axel only reads. It cannot send or change anything.")
                .foregroundStyle(.secondary)

            ForEach(settings.permissionItems, id: \.permission) { item in
                OnboardingPermissionRow(onboarding: onboarding, item: item)
            }

            Text("You can continue without a permission and allow it later in Settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder var model: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a model").font(.title2).fontWeight(.semibold)

            if let entry = settings.downloadEntry {
                Text("Download the built-in model to write digests on this Mac. Your personal data is not part of the download.")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    if settings.downloadChoices.count > 1, !settings.downloading, !settings.downloadEntryIsInstalled {
                        Picker("Model", selection: Binding(get: { entry.repo }, set: { settings.selectDownload(repo: $0) })) {
                            ForEach(settings.downloadChoices, id: \.repo) { choice in
                                Text(settings.choiceText(choice)).tag(choice.repo)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    } else {
                        Text(entry.folderName).fontWeight(.medium)
                    }

                    if settings.downloadEntryIsInstalled {
                        Label("On this Mac", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if settings.downloading {
                        let progress = settings.download

                        ProgressView(value: Double(progress?.doneBytes ?? 0), total: Double(max(progress?.totalBytes ?? 1, 1))) {
                            Text("Downloading")
                        } currentValueLabel: {
                            Text("\(SettingsModel.byteText(progress?.doneBytes ?? 0)) of \(SettingsModel.byteText(progress?.totalBytes ?? 0))").monospacedDigit()
                        }

                        Button("Stop download") {
                            settings.stopDownload()
                        }
                        .help("Axel keeps the part that is on this Mac and continues from it later.")
                    } else {
                        Button("Download (\(String(format: "%.1f", entry.sizeGB)) GB)") {
                            Task { await settings.downloadRecommended() }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if let error = settings.downloadError {
                        Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("This Mac has less than 16 GB of memory. Axel needs 16 GB to run a model on this Mac. You can use an external model server.")
            }

            HStack {
                Button("Use a model I already have…", action: chooseFolder)

                Button("Use an external model server…") {
                    settings.loadSavedExternal()
                    showExternal = true
                }
            }

            let usable = settings.models.filter { $0.support == .tested || $0.support == .notTested }

            if !usable.isEmpty {
                Text("Axel found \(usable.count == 1 ? "1 model" : "\(usable.count) models") that it can use. You can choose one in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if settings.usesExternal {
                Text(settings.app.privacyNotice.text).font(.callout).foregroundStyle(settings.app.privacyNotice.warning ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading) {
                    switch onboarding.page {
                    case .welcome: welcome
                    case .permissions: permissions
                    case .model: model
                    }
                }
                .frame(maxWidth: 560)
                .padding(28)
                .frame(maxWidth: .infinity)
            }

            Divider()

            HStack {
                if onboarding.page != .welcome {
                    Button("Back") { onboarding.back() }
                }

                Spacer()

                if onboarding.page == .model {
                    Button("Finish") {
                        do {
                            try onboarding.finish()
                            onFinished()
                        } catch {
                            self.error = (error as? OnboardingError)?.message ?? error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!onboarding.canFinish)
                } else {
                    Button(onboarding.page == .welcome ? "Start" : "Continue") { onboarding.next() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
        }
        .frame(minWidth: 760, minHeight: 480)
        .sheet(isPresented: $showExternal) {
            VStack(spacing: 0) {
                Form {
                    Section("External model server") {
                        ExternalServerForm(settings: settings)
                    }
                }
                .formStyle(.grouped)

                Divider()

                HStack {
                    Spacer()

                    Button("Done") { showExternal = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(14)
            }
            .frame(width: 560, height: 380)
        }
        .task { await settings.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await settings.refresh() }
        }
    }
}
