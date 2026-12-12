import Foundation

public actor Scheduler {
    private let paths: AxelPaths
    private let clock: Clock
    private let calendar: Calendar
    private let run: @Sendable (Recipe) async -> Void

    private var recipes: [(id: String, recipe: Recipe)] = []
    private var lastServed: [String: Date]
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public private(set) var activeRecipeID: String?
    public private(set) var lastSaveError: String?

    public init(paths: AxelPaths, clock: Clock, calendar: Calendar, run: @escaping @Sendable (Recipe) async -> Void) {
        self.paths = paths
        self.clock = clock
        self.calendar = calendar
        self.run = run

        if let data = try? Data(contentsOf: paths.scheduleFile), let state = try? JSONDecoder().decode([String: Date].self, from: data) {
            lastServed = state
        } else {
            lastServed = [:]
        }
    }

    private func save() {
        do {
            try paths.ensure()
            try PrivateFile.write(try JSONEncoder().encode(lastServed), to: paths.scheduleFile)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }

            return
        }

        busy = true
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    public func setRecipes(_ recipes: [(id: String, recipe: Recipe)]) {
        self.recipes = recipes

        let ids = Set(recipes.map(\.id))
        let now = clock.now

        lastServed = lastServed.filter { ids.contains($0.key) }

        for id in ids where lastServed[id] == nil {
            lastServed[id] = now
        }

        save()
    }

    private func due(at now: Date) -> [(id: String, recipe: Recipe)] {
        recipes.filter { entry in
            guard let served = lastServed[entry.id], let next = Schedule.nextFire(after: served, trigger: entry.recipe.trigger, calendar: calendar) else { return false }

            return next <= now
        }.sorted { left, right in
            left.recipe.name == right.recipe.name ? left.id < right.id : left.recipe.name.localizedStandardCompare(right.recipe.name) == .orderedAscending
        }
    }

    public func tick() async {
        await acquire()

        for entry in due(at: clock.now) {
            activeRecipeID = entry.id
            await run(entry.recipe)
            activeRecipeID = nil

            if lastServed[entry.id] != nil {
                lastServed[entry.id] = clock.now
                save()
            }
        }

        release()
    }

    public func runNow(id: String) async {
        await acquire()

        if let entry = recipes.first(where: { $0.id == id }) {
            activeRecipeID = id
            await run(entry.recipe)
            activeRecipeID = nil
        }

        release()
    }

    public func nextFire() -> Date? {
        recipes.compactMap { entry in
            lastServed[entry.id].flatMap { Schedule.nextFire(after: $0, trigger: entry.recipe.trigger, calendar: calendar) }
        }.min()
    }
}
