import AxelCore
import AxelData
import Foundation
import Observation

public struct OnboardingError: Error, Equatable {
    public let message = "Axel needs a model before you can finish."
}

@MainActor @Observable public final class OnboardingModel {
    public enum Page: Int, Sendable {
        case welcome, permissions, model
    }

    public static let strapline = "Your secrets are safe with me"

    public private(set) var page: Page = .welcome

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored public let settings: SettingsModel
    @ObservationIgnored private let memoryGB: Int

    public init(app: AppModel, settings: SettingsModel, memoryGB: Int) {
        self.app = app
        self.settings = settings
        self.memoryGB = memoryGB
    }

    public var recommended: CatalogEntry? {
        ModelCatalog.recommended(memoryGB: memoryGB)
    }

    public var canFinish: Bool {
        settings.hasUsableModel || settings.usesExternal
    }

    public func next() {
        page = Page(rawValue: page.rawValue + 1) ?? page
    }

    public func back() {
        page = Page(rawValue: page.rawValue - 1) ?? page
    }

    public func blockedRecipes(by permission: Permission) -> [String] {
        app.recipes.compactMap { file in
            guard let recipe = file.recipe else { return nil }

            let needs = recipe.steps.contains { step in
                if case .read(let action, _) = step { return action.source.permission == permission }

                return false
            }

            return needs ? recipe.name : nil
        }
    }

    public func finish() throws {
        guard canFinish else { throw OnboardingError() }

        try app.update { $0.onboardingDone = true }
        app.setLoginItem(true)
    }
}
