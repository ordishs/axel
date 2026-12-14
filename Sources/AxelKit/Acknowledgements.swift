import Foundation
import SwiftUI

public struct AcknowledgementPart: Equatable, Identifiable, Sendable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    public var id: String { title }
}

public enum Acknowledgements {
    public static let fileName = "ACKNOWLEDGEMENTS.md"

    public static func text(in folder: URL?) -> String? {
        guard let folder else { return nil }

        return try? String(contentsOf: folder.appendingPathComponent(fileName), encoding: .utf8)
    }

    public static func parts(of text: String) -> [AcknowledgementPart] {
        var parts: [AcknowledgementPart] = []
        var title: String?
        var lines: [String] = []
        var fenced = false

        func close() {
            guard let title else { return }

            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append(AcknowledgementPart(title: title, body: body))
        }

        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                fenced.toggle()

                continue
            }

            if !fenced, line.hasPrefix("## ") {
                close()
                title = String(line.dropFirst(3))
                lines = []

                continue
            }

            lines.append(line)
        }

        close()

        return parts
    }
}

struct AcknowledgementsSheet: View {
    let parts: [AcknowledgementPart]
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Acknowledgements")
                .font(.title3.bold())
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 12)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if parts.isEmpty {
                        Text("Axel cannot find the acknowledgements file in this copy of the app.")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(parts) { part in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(part.title).font(.headline)

                            Text(part.body)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack {
                Spacer()

                Button("Close", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: 680, height: 560)
    }
}

struct AboutSection: View {
    @State private var showAcknowledgements = false

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        SettingsCard(title: "About", summary: "The version of Axel and the software it uses.") {
            SettingRow(title: "Version", detail: "The version of this copy of Axel.") {
                Text(version).monospacedDigit()
            }

            SettingRow(title: "Acknowledgements", detail: "The open source software in Axel, with its licences.") {
                Button("Show…") { showAcknowledgements = true }
            }
        }
        .sheet(isPresented: $showAcknowledgements) {
            AcknowledgementsSheet(parts: Acknowledgements.parts(of: Acknowledgements.text(in: Bundle.main.resourceURL) ?? "")) {
                showAcknowledgements = false
            }
        }
    }
}
