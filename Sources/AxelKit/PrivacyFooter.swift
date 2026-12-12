import AxelCore
import SwiftUI

public struct PrivacyFooter: View {
    let state: PrivacyState

    public init(state: PrivacyState) {
        self.state = state
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state == .local ? "lock.fill" : "exclamationmark.triangle.fill")

            Text(state.text)

            Spacer()
        }
        .font(.callout)
        .foregroundStyle(state == .local ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .combine)
    }
}
