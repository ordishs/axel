import AxelCore
import SwiftUI

public struct PrivacyFooter: View {
    let notice: (text: String, warning: Bool)

    public init(notice: (text: String, warning: Bool)) {
        self.notice = notice
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: notice.warning ? "exclamationmark.triangle.fill" : "lock.fill")

            Text(notice.text)

            Spacer()
        }
        .font(.callout)
        .foregroundStyle(notice.warning ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .combine)
    }
}
