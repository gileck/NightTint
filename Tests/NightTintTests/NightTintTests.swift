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
    private let suite = "NightTintTests"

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

    func testPreviewWhileOffEnds() async throws {
        let store = makeStore()
        store.colors.warmth = 2000
        XCTAssertNotNil(driver.curve)
        XCTAssertFalse(store.isOn)
        try await Task.sleep(for: .seconds(NightStore.previewSeconds + 0.5))
        XCTAssertNil(driver.curve)
    }
}
