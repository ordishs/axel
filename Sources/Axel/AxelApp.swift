import AppKit
import AxelCore
import AxelData
import AxelKit
import SwiftUI

enum LaunchArguments {
    static func value(after flag: String) -> String? {
        let arguments = CommandLine.arguments

        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }

        return arguments[index + 1]
    }

    static var paths: AxelPaths {
        if let folder = value(after: "--support-dir") {
            return AxelPaths(root: URL(fileURLWithPath: folder, isDirectory: true))
        }

        return .standard
    }
}

@MainActor
enum Composition {
    static let model: AppModel = {
        let paths = LaunchArguments.paths
        let factory = ModelFactory(paths: paths, secrets: KeychainStore())
        let notifier = UserNotifier(onOpen: { id in
            Task { @MainActor in
                Composition.model.requestOpen(resultID: id)
            }
        })

        return AppModel(paths: paths, data: SwitchedData(settings: SettingsStore(paths: paths)), modelFor: { try await factory.make($0) }, notifier: notifier, loginItem: LoginItem())
    }()

    static let settings = SettingsModel(
        app: model,
        secrets: KeychainStore(),
        scanner: ModelFactory.scanner,
        downloader: ModelDownloader(),
        permissions: { PermissionChecker(enabled: $0) },
        memoryGB: ModelFactory.physicalMemoryGB
    )
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await Composition.model.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct AxelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Axel", id: "main") {
            MainWindow(model: Composition.model, settings: Composition.settings)
                .onChange(of: Composition.model.settings.appearance, initial: true) {
                    switch Composition.model.settings.appearance {
                    case .system: NSApp.appearance = nil
                    case .light: NSApp.appearance = NSAppearance(named: .aqua)
                    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Axel") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(string: OnboardingModel.strapline, attributes: [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)])])
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
            }
        }

        MenuBarExtra {
            MenuBarContent(model: Composition.model)
        } label: {
            MenuBarLabel(model: Composition.model)
        }
    }
}
