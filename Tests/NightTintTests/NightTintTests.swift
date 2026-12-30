import XCTest
@testable import NightTint

@MainActor
final class FakeDriver: DisplayDriver {
    var curve: ColorCurve?
    func apply(_ curve: ColorCurve) { self.curve = curve }
    func refresh() {}
    func restore() { curve = nil }
}

final class ColorTests: XCTestCase {
    func testNormalSettingsChangeNothing() {
        let curve = ColorCurve(ColorSettings())
        for gain in [curve.red, curve.green, curve.blue] { XCTAssertEqual(gain, 1, accuracy: 1e-9) }
        XCTAssertEqual(curve.output(0.3, gain: 1), 0.3, accuracy: 1e-9)
    }

    func testWarmerMeansLessBlueThenLessGreen() {
        var last = ColorCurve(ColorSettings())
        for kelvin in stride(from: 6000.0, through: 1000, by: -500) {
            let curve = ColorCurve(ColorSettings(warmth: kelvin))
            XCTAssertEqual(curve.red, 1, accuracy: 1e-9)
            XCTAssertLessThan(curve.green, last.green)
            XCTAssertLessThanOrEqual(curve.blue, last.blue)
            XCTAssertLessThanOrEqual(curve.blue, curve.green)
            last = curve
        }
        XCTAssertEqual(last.blue, 0)
    }

    func testScreenNeverGoesBlack() {
        let dark = [ColorSettings(brightness: 0.2, red: 0, green: 0, blue: 0),
                    ColorSettings(warmth: 1000, red: 0, green: 0, blue: 1),
                    ColorSettings(brightness: 0.2, red: 0.1, green: 0.1, blue: 0.1)]
        for settings in dark {
            let curve = ColorCurve(settings)
            XCTAssertGreaterThanOrEqual(max(curve.red, curve.green, curve.blue), ColorCurve.minimumGain - 1e-9)
        }
    }

    @MainActor
    func testTableKeepsCalibration() {
        let base = GammaDisplayDriver.Table(red: [0, 0.4, 0.9], green: [0, 0.5, 1], blue: [0, 0.5, 1])
        let same = base.applying(.identity)
        XCTAssertTrue(same.isClose(to: base))
        let half = base.applying(ColorCurve(red: 0.5, green: 1, blue: 0, contrast: 1))
        XCTAssertEqual(half.red.last!, 0.4, accuracy: 1e-5)
        XCTAssertEqual(half.blue.last!, 0, accuracy: 1e-5)
        XCTAssertFalse(half.isClose(to: base))
    }
}

@MainActor
final class StoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var driver: FakeDriver!
    /// Tests can run at the same time, so each one gets its own settings file.
    private let suite = NSTemporaryDirectory() + "NightTintTests-\(UUID().uuidString)"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        driver = FakeDriver()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func makeStore() -> NightStore { NightStore(driver: driver, defaults: defaults, fadeSeconds: 0) }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func night(_ start: Int = 21, _ end: Int = 7) -> Schedule {
        Schedule(isEnabled: true, start: start * 60, end: end * 60)
    }

    func testToggle() {
        let store = makeStore()
        store.setOn(true)
        XCTAssertEqual(driver.curve, ColorCurve(store.colors))
        store.setOn(false)
        XCTAssertNil(driver.curve)
    }

    func testStateSurvivesRelaunch() {
        let store = makeStore()
        XCTAssertTrue(store.isFirstLaunch)
        store.colors.warmth = 2500
        store.savePreset(named: " Mine ")
        store.setOn(true)
        let again = makeStore()
        again.start()
        XCTAssertFalse(again.isFirstLaunch)
        XCTAssertTrue(again.isOn)
        XCTAssertEqual(again.selectedPreset?.name, "Mine")
        XCTAssertEqual(again.colors.warmth, 2500)
        XCTAssertEqual(driver.curve, ColorCurve(again.colors))
    }

    func testPresetEditing() {
        let store = makeStore()
        store.use(store.presets[1])
        XCTAssertTrue(store.isOn)
        XCTAssertFalse(store.hasUnsavedChanges)
        store.colors.brightness = 0.5
        XCTAssertTrue(store.hasUnsavedChanges)
        store.revertChanges()
        XCTAssertFalse(store.hasUnsavedChanges)
        store.colors.brightness = 0.5
        store.saveChangesToSelectedPreset()
        XCTAssertEqual(store.presets[1].colors.brightness, 0.5)
        store.rename(store.presets[1], to: "New name")
        XCTAssertEqual(store.presets[1].name, "New name")
        store.delete(store.presets[1])
        XCTAssertNil(store.selectedPreset)
        XCTAssertEqual(store.presets.count, Preset.starters.count - 1)
    }

    func testScheduleOverMidnight() {
        let schedule = night()
        XCTAssertEqual(schedule.lastBoundary(at: date(5, 21)), .init(date: date(5, 21), turnsOn: true))
        XCTAssertEqual(schedule.lastBoundary(at: date(5, 20, 59)), .init(date: date(5, 7), turnsOn: false))
        XCTAssertEqual(schedule.lastBoundary(at: date(6, 3)), .init(date: date(5, 21), turnsOn: true))
        XCTAssertEqual(schedule.lastBoundary(at: date(6, 7)), .init(date: date(6, 7), turnsOn: false))
        XCTAssertNil(night(8, 8).lastBoundary(at: date(5, 9)))
    }

    func testScheduleTurnsOnAndOff() {
        let store = makeStore()
        store.setSchedule(night(), now: date(5, 12))
        XCTAssertFalse(store.isOn)
        store.tick(now: date(5, 21))
        XCTAssertTrue(store.isOn)
        store.tick(now: date(6, 7))
        XCTAssertFalse(store.isOn)
    }

    func testManualChangeHoldsUntilNextBoundary() {
        let store = makeStore()
        store.setSchedule(night(), now: date(5, 22))
        XCTAssertTrue(store.isOn)
        store.setOn(false)
        store.tick(now: date(5, 23))
        XCTAssertFalse(store.isOn)
        // The Mac slept through the 7:00 end time and wakes the next night.
        store.tick(now: date(6, 22))
        XCTAssertTrue(store.isOn)
    }

    func testManualOffHoldsAfterRelaunch() {
        let store = makeStore()
        store.setSchedule(night(), now: date(5, 22))
        store.setOn(false)
        let again = makeStore()
        again.start(now: date(5, 23))
        XCTAssertFalse(again.isOn)
    }

    func testScheduleLoadsItsPreset() {
        let store = makeStore()
        var schedule = night()
        schedule.presetID = store.presets[2].id
        store.setSchedule(schedule, now: date(5, 12))
        store.tick(now: date(5, 21, 1))
        XCTAssertEqual(store.colors, store.presets[2].colors)
        store.delete(store.presets[2])
        XCTAssertNil(store.schedule.presetID)
    }

    // MARK: Gradual change

    private func gradual(full: Int = 23) -> Schedule {
        var schedule = night()
        schedule.isGradual = true
        schedule.fullAt = full * 60
        return schedule
    }

    func testStrengthGrowsFromStartToFull() {
        let schedule = gradual()
        XCTAssertEqual(schedule.strength(at: date(5, 21)), 0)
        XCTAssertEqual(schedule.strength(at: date(5, 21, 30)), 0.25, accuracy: 1e-9)
        XCTAssertEqual(schedule.strength(at: date(5, 23)), 1)
        XCTAssertEqual(schedule.strength(at: date(6, 3)), 1)
        // Full time after midnight.
        XCTAssertEqual(gradual(full: 1).strength(at: date(5, 23)), 0.5, accuracy: 1e-9)
        // Full time before the start or after the end: no slow change.
        XCTAssertEqual(gradual(full: 20).strength(at: date(5, 21, 30)), 1)
        XCTAssertEqual(gradual(full: 8).strength(at: date(5, 21, 30)), 1)
    }

    func testGradualChangeOnScreen() {
        let store = makeStore()
        store.setSchedule(gradual(), now: date(5, 12))
        store.tick(now: date(5, 21))
        XCTAssertTrue(store.isOn)
        XCTAssertEqual(driver.curve, .identity)
        store.tick(now: date(5, 22))
        XCTAssertTrue(store.isWarmingUp)
        XCTAssertEqual(driver.curve, ColorCurve.identity.mixed(with: ColorCurve(store.colors), amount: 0.5))
        store.tick(now: date(5, 23))
        XCTAssertFalse(store.isWarmingUp)
        XCTAssertEqual(driver.curve, ColorCurve(store.colors))
        store.tick(now: date(6, 7))
        XCTAssertNil(driver.curve)
    }

    func testGradualChangeContinuesAfterRelaunch() {
        let store = makeStore()
        store.setSchedule(gradual(), now: date(5, 21, 30))
        let again = makeStore()
        again.start(now: date(5, 22))
        XCTAssertEqual(again.strength, 0.5, accuracy: 1e-9)
    }

    func testSwitchingByHandShowsFullColors() {
        let store = makeStore()
        store.setSchedule(gradual(), now: date(5, 21, 30))
        XCTAssertTrue(store.isWarmingUp)
        store.use(store.presets[1])
        store.tick(now: date(5, 21, 40))
        XCTAssertFalse(store.isWarmingUp)
        XCTAssertEqual(driver.curve, ColorCurve(store.colors))
    }

    func testTurnedOnByHandBeforeStartStaysFull() {
        let store = makeStore()
        store.setSchedule(gradual(), now: date(5, 12))
        store.setOn(true)
        store.tick(now: date(5, 21))
        XCTAssertFalse(store.isWarmingUp)
        // Still on from last night after sleeping past the end: this night starts slowly.
        store.tick(now: date(6, 22))
        XCTAssertEqual(store.strength, 0.5, accuracy: 1e-9)
    }

    func testChangingSchedulePresetKeepsWarmingUp() {
        let store = makeStore()
        var schedule = gradual()
        store.setSchedule(schedule, now: date(5, 22))
        schedule.presetID = store.presets[2].id
        store.setSchedule(schedule, now: date(5, 22))
        XCTAssertEqual(store.strength, 0.5, accuracy: 1e-9)
        XCTAssertEqual(store.colors, store.presets[2].colors)
    }

    func testPreviewDuringGradualChangeEnds() async throws {
        let store = makeStore()
        store.setSchedule(gradual(), now: date(5, 22))
        store.colors.warmth = 2000
        let full = ColorCurve(store.colors)
        XCTAssertEqual(driver.curve, full)
        store.tick(now: date(5, 22))
        XCTAssertEqual(driver.curve, full)
        try await Task.sleep(for: .seconds(NightStore.previewSeconds + 0.5))
        XCTAssertEqual(driver.curve, ColorCurve.identity.mixed(with: full, amount: 0.5))
    }

    // MARK: Saved settings

    func testSettingsFromFirstVersionStillLoad() throws {
        let id = UUID()
        let old = """
        {"isOn":true,"colors":{"warmth":2500,"brightness":0.7,"contrast":1,"red":1,"green":1,"blue":1},
        "presets":[{"id":"\(id)","name":"Mine","colors":{"warmth":2500,"brightness":0.7,"contrast":1,"red":1,"green":1,"blue":1}}],
        "selectedPresetID":"\(id)","schedule":{"isEnabled":false,"start":1200,"end":400}}
        """
        defaults.set(Data(old.utf8), forKey: "state")
        let store = makeStore()
        store.start()
        XCTAssertEqual(store.presets.map(\.name), ["Mine"])
        XCTAssertTrue(store.isOn)
        XCTAssertEqual(store.schedule, Schedule(start: 1200, end: 400))
    }

    func testPreviewWhileOffEnds() async throws {
        let store = makeStore()
        store.colors.warmth = 2000
        XCTAssertNotNil(driver.curve)
        XCTAssertFalse(store.isOn)
        try await Task.sleep(for: .seconds(NightStore.previewSeconds + 0.5))
        XCTAssertNil(driver.curve)
    }
}

final class SunsetTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func check(_ zone: String, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int,
                       line: UInt = #line) throws {
        let calendar = calendar(zone)
        func date(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour, minute: minute))!
        }
        // Any time of the day must give the sunset of that same day.
        for hourOfDay in [0, 12, 23] {
            let sunset = try XCTUnwrap(Place.main(of: calendar.timeZone)?.sunset(on: date(hourOfDay, 30), calendar: calendar))
            XCTAssertEqual(sunset.timeIntervalSince(date(hour, minute)) / 60, 0, accuracy: 4, line: line)
        }
    }

    func testKnownSunsets() throws {
        try check("Europe/London", 6, 21, 21, 22)
        try check("Europe/London", 12, 21, 15, 53)
        try check("America/New_York", 12, 21, 16, 32)
        try check("America/New_York", 6, 21, 20, 31)
        try check("Asia/Jerusalem", 6, 21, 19, 48)
        try check("Asia/Jerusalem", 12, 21, 16, 39)
        try check("Australia/Sydney", 12, 21, 20, 5)
        try check("Pacific/Auckland", 12, 21, 20, 39)
    }

    func testOldTimeZoneNamesAndMissingPlaces() {
        XCTAssertEqual(Place.main(of: TimeZone(identifier: "Asia/Tel_Aviv")!)?.name, "Jerusalem")
        XCTAssertNil(Place.main(of: TimeZone(identifier: "UTC")!))
    }

    func testScheduleFromSunsetWithShift() throws {
        let calendar = calendar("Asia/Jerusalem")
        let noon = calendar.date(from: DateComponents(year: 2025, month: 12, day: 21, hour: 12))!
        var schedule = Schedule(isEnabled: true, startsAtSunset: true)
        let sunset = try XCTUnwrap(schedule.nextStart(after: noon, calendar: calendar))
        XCTAssertEqual(schedule.lastBoundary(at: noon, calendar: calendar)?.turnsOn, false)
        XCTAssertEqual(schedule.lastBoundary(at: sunset, calendar: calendar), .init(date: sunset, turnsOn: true))
        XCTAssertEqual(schedule.lastBoundary(at: sunset.addingTimeInterval(6 * 3600), calendar: calendar),
                       .init(date: sunset, turnsOn: true))
        schedule.sunsetShift = -30
        XCTAssertEqual(schedule.nextStart(after: noon, calendar: calendar), sunset.addingTimeInterval(-1800))
    }

    func testNoSunsetUsesSetTime() {
        let calendar = calendar("Arctic/Longyearbyen")
        let noon = calendar.date(from: DateComponents(year: 2025, month: 6, day: 21, hour: 12))!
        let schedule = Schedule(isEnabled: true, startsAtSunset: true)
        XCTAssertEqual(schedule.nextStart(after: noon, calendar: calendar), noon.addingTimeInterval(9 * 3600))
    }
}
