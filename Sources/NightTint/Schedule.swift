import Foundation

struct Schedule: Codable, Equatable {
    var isEnabled = false
    /// Minutes after midnight. Also used when `startsAtSunset` is on but there is no sunset to use.
    var start = 21 * 60
    var end = 7 * 60
    /// Preset to load at the start time. nil keeps the colors that are already set.
    var presetID: UUID?
    var startsAtSunset = false
    /// Minutes to add to sunset. A negative number means before sunset.
    var sunsetShift = 0
    /// Move slowly from normal colors at the start to full night colors at `fullAt`.
    var isGradual = false
    var fullAt = 20 * 60

    struct Boundary: Equatable {
        var date: Date
        var turnsOn: Bool
    }

    /// Fixed start and end times that are equal leave no night at all.
    var isEmpty: Bool { !startsAtSunset && start == end }

    // MARK: Times

    func startDate(on day: Date, calendar: Calendar = .current) -> Date? {
        if startsAtSunset,
           let sunset = Place.main(of: calendar.timeZone)?.sunset(on: day, calendar: calendar) {
            return sunset.addingTimeInterval(Double(sunsetShift) * 60)
        }
        return Self.date(on: day, minutes: start, calendar: calendar)
    }

    /// The latest start or end time that has already passed.
    func lastBoundary(at now: Date, calendar: Calendar = .current) -> Boundary? {
        guard isEnabled, !isEmpty,
              let on = lastStart(at: now, calendar: calendar),
              let off = lastEnd(at: now, calendar: calendar) else { return nil }
        return on > off ? Boundary(date: on, turnsOn: true) : Boundary(date: off, turnsOn: false)
    }

    func lastStart(at now: Date, calendar: Calendar = .current) -> Date? {
        Self.days(-2...1, around: now, calendar).compactMap { startDate(on: $0, calendar: calendar) }
            .last { $0 <= now }
    }

    func lastEnd(at now: Date, calendar: Calendar = .current) -> Date? {
        Self.days(-2...1, around: now, calendar).compactMap { Self.date(on: $0, minutes: end, calendar: calendar) }
            .last { $0 <= now }
    }

    func nextStart(after now: Date, calendar: Calendar = .current) -> Date? {
        Self.days(-1...2, around: now, calendar).compactMap { startDate(on: $0, calendar: calendar) }
            .first { $0 > now }
    }

    // MARK: Gradual change

    /// When a night that starts at `start` reaches full colors.
    /// nil when `fullAt` does not come between the start and the end of that night.
    func fullDate(forStart start: Date, calendar: Calendar = .current) -> Date? {
        func next(_ minutes: Int) -> Date? {
            Self.days(0...2, around: start, calendar)
                .compactMap { Self.date(on: $0, minutes: minutes, calendar: calendar) }
                .first { $0 > start }
        }
        guard isGradual, let full = next(fullAt), let end = next(end), full <= end else { return nil }
        return full
    }

    /// How much of the night colors to show, from 0 (normal) to 1 (full).
    func strength(at now: Date, calendar: Calendar = .current) -> Double {
        guard let boundary = lastBoundary(at: now, calendar: calendar), boundary.turnsOn,
              let full = fullDate(forStart: boundary.date, calendar: calendar) else { return 1 }
        return min(max(now.timeIntervalSince(boundary.date) / full.timeIntervalSince(boundary.date), 0), 1)
    }

    // MARK: Helpers

    private static func days(_ offsets: ClosedRange<Int>, around date: Date, _ calendar: Calendar) -> [Date] {
        offsets.compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
    }

    private static func date(on day: Date, minutes: Int, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    static func timeText(_ minutes: Int) -> String {
        timeText(date(for: minutes))
    }

    static func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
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

extension Schedule {
    /// Values missing from settings saved by an older version keep their defaults.
    init(from decoder: Decoder) throws {
        self.init()
        let box = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try box.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? isEnabled
        start = try box.decodeIfPresent(Int.self, forKey: .start) ?? start
        end = try box.decodeIfPresent(Int.self, forKey: .end) ?? end
        presetID = try box.decodeIfPresent(UUID.self, forKey: .presetID)
        startsAtSunset = try box.decodeIfPresent(Bool.self, forKey: .startsAtSunset) ?? startsAtSunset
        sunsetShift = try box.decodeIfPresent(Int.self, forKey: .sunsetShift) ?? sunsetShift
        isGradual = try box.decodeIfPresent(Bool.self, forKey: .isGradual) ?? isGradual
        fullAt = try box.decodeIfPresent(Int.self, forKey: .fullAt) ?? fullAt
    }
}
