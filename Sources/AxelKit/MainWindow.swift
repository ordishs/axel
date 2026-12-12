import AxelCore
import SwiftUI

public enum SidebarItem: String, CaseIterable, Identifiable {
    case recipes = "Recipes"
    case results = "Results"
    case settings = "Settings"

    public var id: String { rawValue }

    var symbol: String {
        switch self {
        case .recipes: return "list.bullet.rectangle"
        case .results: return "tray.full"
        case .settings: return "gearshape"
        }
    }
}

public struct MainWindow: View {
    @State private var selection: SidebarItem? = .recipes

    public init() {}

    public var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            Text(selection?.rawValue ?? "")
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 720, minHeight: 460)
    }
}
