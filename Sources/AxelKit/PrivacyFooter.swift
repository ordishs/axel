import AxelCore
import SwiftUI

public struct PrivacyFooter: View {
    let text: String?
    let settings: SettingsModel
    let onOpenSettings: () -> Void

    public init(text: String?, settings: SettingsModel, onOpenSettings: @escaping () -> Void) {
        self.text = text
        self.settings = settings
        self.onOpenSettings = onOpenSettings
    }

    public static func shows(text: String?, settings: SettingsModel) -> Bool {
        text != nil || settings.downloading || settings.downloadError != nil
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let text {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")

                    Text(text)
                }
                .accessibilityElement(children: .combine)
            }

            Spacer()

            if settings.downloading, let status = settings.downloadStatusText {
                Text(status).monospacedDigit().lineLimit(1)

                ProgressView(value: settings.downloadFraction)
                    .frame(width: 120)
                    .accessibilityLabel("Model download")

                Button("Stop") {
                    settings.stopDownload()
                }
                .controlSize(.small)
                .help("Axel keeps the part that is on this Mac and continues from it later.")
            } else if settings.downloadError != nil {
                Label("The model download did not complete", systemImage: "xmark.octagon.fill").foregroundStyle(.red)

                Button("Open Settings", action: onOpenSettings).controlSize(.small)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
