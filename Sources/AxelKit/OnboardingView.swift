import AppKit
import AxelCore
import AxelData
import SwiftUI

struct OnboardingPermissionRow: View {
    let onboarding: OnboardingModel
    let item: PermissionItem

    var blocked: [String] { onboarding.blockedRecipes(by: item.permission) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: item.state == .granted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.state == .granted ? .green : .secondary)

                Text(item.permission.displayName).fontWeight(.medium)

                Text("for \(item.neededBy.map(\.displayName).joined(separator: ", "))").foregroundStyle(.secondary)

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
            Image(systemName: "lock.shield").font(.system(size: 52)).foregroundStyle(.tint)

            Text("Axel").font(.system(size: 40, weight: .bold))

            Text(OnboardingModel.strapline).font(.title3).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Label("Axel reads your mail, calendar and messages for you.", systemImage: "tray.full")
                Label("A language model on this Mac writes the summary.", systemImage: "cpu")
                Label("Nothing leaves this Mac.", systemImage: "lock.fill")
            }
            .padding(.top, 12)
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

            if let entry = onboarding.recommended {
                Text("The model runs on this Mac. The download is the only time that Axel uses the internet.")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.folderName).fontWeight(.medium)

                    if settings.recommendedIsInstalled {
                        Label("On this Mac", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if settings.downloading {
                        let progress = settings.download

                        ProgressView(value: Double(progress?.doneBytes ?? 0), total: Double(max(progress?.totalBytes ?? 1, 1))) {
                            Text("Downloading")
                        } currentValueLabel: {
                            Text("\(ByteCountFormatter.string(fromByteCount: progress?.doneBytes ?? 0, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: progress?.totalBytes ?? 0, countStyle: .file))")
                        }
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
                Text("Axel uses your external model server at \(settings.app.privacy == .local ? "this Mac" : settings.app.privacy.text).").font(.callout).foregroundStyle(settings.app.privacy == .local ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Group {
                switch onboarding.page {
                case .welcome: welcome
                case .permissions: permissions
                case .model: model
                }
            }
            .frame(maxWidth: 560, maxHeight: .infinity)
            .padding(28)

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
