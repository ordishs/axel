import AxelCore
import AxelTestSupport
import XCTest

private var madridCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)

    calendar.timeZone = madrid

    return calendar
}

private func local(_ text: String) -> Date {
    let formatter = DateFormatter()

    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = madrid
    formatter.dateFormat = "yyyy-MM-dd HH:mm"

    return formatter.date(from: text)!
}

final class ScheduleTests: XCTestCase {
    private func next(_ after: String, _ trigger: Trigger) -> Date? {
        Schedule.nextFire(after: local(after), trigger: trigger, calendar: madridCalendar)
    }

    func testDailyLaterToday() {
        XCTAssertEqual(next("2026-12-12 09:00", .daily(TimeOfDay(hour: 10, minute: 0))), local("2026-12-12 10:00"))
    }

    func testDailyAlreadyPassedGoesToTomorrow() {
        XCTAssertEqual(next("2026-12-12 10:00", .daily(TimeOfDay(hour: 10, minute: 0))), local("2026-12-13 10:00"))
        XCTAssertEqual(next("2026-12-31 23:59", .daily(TimeOfDay(hour: 0, minute: 5))), local("2027-01-01 00:05"))
    }

    func testWeeklyPicksNextSelectedWeekday() {
        XCTAssertEqual(next("2026-12-12 12:00", .weekly([.mon, .wed], TimeOfDay(hour: 8, minute: 30))), local("2026-12-14 08:30"))
        XCTAssertEqual(next("2026-12-14 08:30", .weekly([.mon, .wed], TimeOfDay(hour: 8, minute: 30))), local("2026-12-16 08:30"))
        XCTAssertEqual(next("2026-12-12 07:00", .weekly([.sat], TimeOfDay(hour: 8, minute: 30))), local("2026-12-12 08:30"))
        XCTAssertEqual(next("2026-12-12 09:00", .weekly([.sat, .sun], TimeOfDay(hour: 8, minute: 30))), local("2026-12-13 08:30"))
        XCTAssertNil(next("2026-12-12 09:00", .weekly([], TimeOfDay(hour: 8, minute: 30))))
    }

    func testEveryHours() {
        XCTAssertEqual(next("2026-12-12 09:10", .everyHours(4)), local("2026-12-12 13:10"))
    }

    func testManualIsNil() {
        XCTAssertNil(next("2026-12-12 09:00", .manual))
    }

    func testNonexistentLocalTimeOnClockChangeDay() {
        XCTAssertEqual(next("2027-03-27 12:00", .daily(TimeOfDay(hour: 2, minute: 30))), local("2027-03-28 03:00"))
    }

    func testRepeatedLocalTimeInAutumnFiresOnce() {
        let first = next("2027-10-30 12:00", .daily(TimeOfDay(hour: 2, minute: 30)))
        let second = first.flatMap { Schedule.nextFire(after: $0, trigger: .daily(TimeOfDay(hour: 2, minute: 30)), calendar: madridCalendar) }

        XCTAssertEqual(first, isoDate("2027-10-31T00:30:00Z"))
        XCTAssertEqual(second, local("2027-11-01 02:30"))
    }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []
    private var active = 0
    private var overlap = false

    var runs: [String] { lock.withLock { names } }
    var overlapped: Bool { lock.withLock { overlap } }

    func run(_ recipe: Recipe) async {
        lock.withLock {
            active += 1
            overlap = overlap || active > 1
            names.append(recipe.name)
        }

        try? await Task.sleep(nanoseconds: 20_000_000)

        lock.withLock { active -= 1 }
    }
}

final class SchedulerTests: XCTestCase {
    private func recipe(_ name: String, _ trigger: Trigger = .daily(TimeOfDay(hour: 10, minute: 0))) -> Recipe {
        Recipe(name: name, trigger: trigger, steps: [])
    }

    private func make(_ paths: AxelPaths, _ clock: TestClock, _ recorder: Recorder) -> Scheduler {
        Scheduler(paths: paths, clock: clock, calendar: madridCalendar, run: { await recorder.run($0) })
    }

    private func paths() throws -> AxelPaths {
        let paths = AxelPaths(root: TestFolders.make())

        try paths.ensure()

        return paths
    }

    func testNewRecipeDoesNotRunAtOnce() async throws {
        let recorder = Recorder()
        let clock = TestClock(now: local("2026-12-12 12:00"))
        let scheduler = make(try paths(), clock, recorder)

        await scheduler.setRecipes([(id: "a", recipe: recipe("A"))])
        await scheduler.tick()

        let next = await scheduler.nextFire()

        XCTAssertEqual(recorder.runs, [])
        XCTAssertEqual(next, local("2026-12-13 10:00"))
    }

    func testRunsWhenDue() async throws {
        let recorder = Recorder()
        let clock = TestClock(now: local("2026-12-12 09:00"))
        let scheduler = make(try paths(), clock, recorder)

        await scheduler.setRecipes([(id: "a", recipe: recipe("A")), (id: "m", recipe: recipe("Manual", .manual))])
        clock.now = local("2026-12-12 09:59")
        await scheduler.tick()

        XCTAssertEqual(recorder.runs, [])

        clock.now = local("2026-12-12 10:00")
        await scheduler.tick()
        await scheduler.tick()

        let next = await scheduler.nextFire()
        let active = await scheduler.activeRecipeID

        XCTAssertEqual(recorder.runs, ["A"])
        XCTAssertEqual(next, local("2026-12-13 10:00"))
        XCTAssertNil(active)
    }

    func testThreeMissedDaysRunOnce() async throws {
        let recorder = Recorder()
        let clock = TestClock(now: local("2026-12-12 09:00"))
        let scheduler = make(try paths(), clock, recorder)

        await scheduler.setRecipes([(id: "a", recipe: recipe("A"))])
        clock.now = local("2026-12-15 16:00")
        await scheduler.tick()
        await scheduler.tick()

        XCTAssertEqual(recorder.runs, ["A"])
    }

    func testTwoDueRecipesRunOneAtATimeInNameOrder() async throws {
        let recorder = Recorder()
        let clock = TestClock(now: local("2026-12-12 09:00"))
        let scheduler = make(try paths(), clock, recorder)

        await scheduler.setRecipes([(id: "1", recipe: recipe("Zed")), (id: "2", recipe: recipe("Alpha")), (id: "3", recipe: recipe("Manual", .manual))])
        clock.now = local("2026-12-12 10:30")

        async let first: Void = scheduler.tick()
        async let second: Void = scheduler.tick()
        async let third: Void = scheduler.runNow(id: "3")

        _ = await (first, second, third)

        XCTAssertEqual(recorder.runs.filter { $0 != "Manual" }, ["Alpha", "Zed"])
        XCTAssertEqual(recorder.runs.sorted(), ["Alpha", "Manual", "Zed"])
        XCTAssertFalse(recorder.overlapped)
    }

    func testRunNowDoesNotMoveTheSchedule() async throws {
        let recorder = Recorder()
        let clock = TestClock(now: local("2026-12-12 09:00"))
        let scheduler = make(try paths(), clock, recorder)

        await scheduler.setRecipes([(id: "a", recipe: recipe("A"))])
        clock.now = local("2026-12-12 09:30")
        await scheduler.runNow(id: "a")
        await scheduler.runNow(id: "missing")

        let next = await scheduler.nextFire()

        XCTAssertEqual(recorder.runs, ["A"])
        XCTAssertEqual(next, local("2026-12-12 10:00"))

        clock.now = local("2026-12-12 10:00")
        await scheduler.tick()

        XCTAssertEqual(recorder.runs, ["A", "A"])
    }

    func testStateSurvivesANewSchedulerInstance() async throws {
        let recorder = Recorder()
        let paths = try paths()
        let clock = TestClock(now: local("2026-12-12 09:00"))

        await make(paths, clock, recorder).setRecipes([(id: "a", recipe: recipe("A"))])
        clock.now = local("2026-12-12 11:00")

        let second = make(paths, clock, recorder)

        await second.setRecipes([(id: "a", recipe: recipe("A"))])
        await second.tick()

        XCTAssertEqual(recorder.runs, ["A"])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: paths.scheduleFile.path)[.posixPermissions] as? Int, 0o600)
    }

    func testRemovedRecipeIsDroppedFromState() async throws {
        let recorder = Recorder()
        let paths = try paths()
        let clock = TestClock(now: local("2026-12-12 09:00"))
        let scheduler = make(paths, clock, recorder)

        await scheduler.setRecipes([(id: "a", recipe: recipe("A")), (id: "b", recipe: recipe("B"))])
        await scheduler.setRecipes([(id: "a", recipe: recipe("A"))])

        let state = try JSONDecoder().decode([String: Date].self, from: Data(contentsOf: paths.scheduleFile))

        XCTAssertEqual(Array(state.keys), ["a"])

        clock.now = local("2026-12-12 11:00")
        await scheduler.setRecipes([(id: "a", recipe: recipe("A")), (id: "b", recipe: recipe("B"))])
        await scheduler.tick()

        XCTAssertEqual(recorder.runs, ["A"])
    }
}
