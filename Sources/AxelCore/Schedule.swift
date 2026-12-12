import Foundation

public enum Schedule {
    static func weekdayNumber(_ day: Weekday) -> Int {
        switch day {
        case .sun: return 1
        case .mon: return 2
        case .tue: return 3
        case .wed: return 4
        case .thu: return 5
        case .fri: return 6
        case .sat: return 7
        }
    }

    static func next(after date: Date, matching components: DateComponents, calendar: Calendar) -> Date? {
        let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]

        guard let found = calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime) else { return nil }

        if calendar.dateComponents(units, from: found) == calendar.dateComponents(units, from: date) {
            return calendar.nextDate(after: found, matching: components, matchingPolicy: .nextTime)
        }

        return found
    }

    public static func nextFire(after date: Date, trigger: Trigger, calendar: Calendar) -> Date? {
        switch trigger {
        case .manual:
            return nil
        case .daily(let time):
            return next(after: date, matching: DateComponents(hour: time.hour, minute: time.minute, second: 0), calendar: calendar)
        case .weekly(let days, let time):
            return days.compactMap { day in
                next(after: date, matching: DateComponents(hour: time.hour, minute: time.minute, second: 0, weekday: weekdayNumber(day)), calendar: calendar)
            }.min()
        case .everyHours(let count):
            return date.addingTimeInterval(Double(max(1, count)) * 3600)
        }
    }
}
