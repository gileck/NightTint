import Foundation

struct Schedule: Codable, Equatable {
    var isEnabled = false
    /// Minutes after midnight.
    var start = 21 * 60
    var end = 7 * 60
    /// Preset to load at the start time. nil keeps the colors that are already set.
    var presetID: UUID?

    struct Boundary: Equatable {
        var date: Date
        var turnsOn: Bool
    }

    /// The latest start or end time that has already passed.
    func lastBoundary(at now: Date, calendar: Calendar = .current) -> Boundary? {
        guard isEnabled, start != end else { return nil }
        // The search leaves out its own start date, so step forward to include "now".
        let from = now.addingTimeInterval(1)
        func last(_ minutes: Int) -> Date? {
            calendar.nextDate(after: from,
                              matching: DateComponents(hour: minutes / 60, minute: minutes % 60, second: 0),
                              matchingPolicy: .nextTime, direction: .backward)
        }
        guard let on = last(start), let off = last(end) else { return nil }
        return on > off ? Boundary(date: on, turnsOn: true) : Boundary(date: off, turnsOn: false)
    }

    static func timeText(_ minutes: Int) -> String {
        date(for: minutes).formatted(date: .omitted, time: .shortened)
    }

    /// A date with this time of day, for the time pickers. It uses a fixed day with no clock change.
    static func date(for minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15,
                                                   hour: minutes / 60, minute: minutes % 60)) ?? Date()
    }

    static func minutes(from date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
