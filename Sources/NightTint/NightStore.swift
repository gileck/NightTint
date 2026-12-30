import Foundation
import Observation

/// Holds all app state, saves it, and tells the display driver what to show.
@MainActor
@Observable
final class NightStore {
    struct SavedState: Codable {
        var isOn = false
        var colors = Preset.starters[0].colors
        var presets = Preset.starters
        var selectedPresetID: UUID? = Preset.starters[0].id
        var schedule = Schedule()
        /// The last start or end time that was acted on.
        /// A manual change stays in place until the next one.
        var handledBoundary: Date?
        /// True while the schedule controls the strength. Switching by hand ends it.
        /// Optional because older saved settings do not have it.
        var followsGradualChange: Bool?
    }

    private static let key = "state"
    static let previewSeconds = 3.0

    private var state: SavedState { didSet { save() } }
    let isFirstLaunch: Bool
    /// How much of the night colors is shown, from 0 to 1. Below 1 only during a gradual change.
    private(set) var strength = 1.0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let driver: DisplayDriver
    @ObservationIgnored private let fadeSeconds: Double
    @ObservationIgnored private var shownCurve = ColorCurve.identity
    /// Where the current fade ends.
    @ObservationIgnored private var targetCurve = ColorCurve.identity
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    init(driver: DisplayDriver, defaults: UserDefaults = .standard, fadeSeconds: Double = 0.6) {
        self.driver = driver
        self.defaults = defaults
        self.fadeSeconds = fadeSeconds
        let data = defaults.data(forKey: Self.key)
        isFirstLaunch = data == nil
        var loaded = SavedState()
        if let data {
            do {
                loaded = try JSONDecoder().decode(SavedState.self, from: data)
            } catch {
                // Keep a copy so presets are not lost when the new state is saved.
                defaults.set(data, forKey: Self.key + ".unreadable")
                NSLogError("Could not read saved settings: \(error)")
            }
        }
        state = loaded
    }

    /// Call once after launch.
    func start(now: Date = Date()) {
        if isFirstLaunch { save() }
        updateStrength(now: now)
        if state.isOn { show(nightCurve) }
        checkSchedule(now: now)
    }

    /// Call often, and after wake or a display change.
    func tick(now: Date = Date()) {
        checkSchedule(now: now)
        updateStrength(now: now)
        if isOn, !isPreviewing, nightCurve != targetCurve { show(nightCurve, fade: false) }
        driver.refresh()
    }

    func shutDown() {
        fadeTask?.cancel()
        previewTask?.cancel()
        driver.restore()
    }

    // MARK: Night mode

    var isOn: Bool { state.isOn }

    /// Switches by hand. Turning on shows the full colors right away.
    func setOn(_ on: Bool) {
        turn(on, gradually: false, now: Date())
    }

    private func turn(_ on: Bool, gradually: Bool, now: Date) {
        endPreview()
        state.followsGradualChange = on && gradually
        state.isOn = on
        updateStrength(now: now)
        show(on ? nightCurve : .identity)
    }

    // MARK: Gradual change

    var isWarmingUp: Bool { isOn && strength < 1 }

    private var nightCurve: ColorCurve {
        let full = ColorCurve(state.colors)
        return strength < 1 ? ColorCurve.identity.mixed(with: full, amount: strength) : full
    }

    private func updateStrength(now: Date) {
        let new = state.isOn && state.followsGradualChange == true ? state.schedule.strength(at: now) : 1
        if new != strength { strength = new }
    }

    // MARK: Colors

    var colors: ColorSettings {
        get { state.colors }
        set {
            guard newValue != state.colors else { return }
            state.colors = newValue
            show(ColorCurve(newValue), fade: false)
            if !state.isOn || isWarmingUp { endPreviewLater() }
        }
    }

    private var isPreviewing: Bool { previewTask != nil }

    private func endPreview() {
        previewTask?.cancel()
        previewTask = nil
    }

    /// When night mode is off or still warming up, slider changes show at full strength for a few seconds only.
    private func endPreviewLater() {
        endPreview()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.previewSeconds))
            guard !Task.isCancelled, let self else { return }
            self.previewTask = nil
            self.show(self.isOn ? self.nightCurve : .identity)
        }
    }

    // MARK: Presets

    var presets: [Preset] { state.presets }
    var selectedPreset: Preset? { state.presets.first { $0.id == state.selectedPresetID } }
    var hasUnsavedChanges: Bool { selectedPreset.map { $0.colors != state.colors } ?? true }

    /// Loads a preset and turns night mode on at full strength.
    func use(_ preset: Preset) {
        load(preset)
        setOn(true)
    }

    private func load(_ preset: Preset) {
        state.colors = preset.colors
        state.selectedPresetID = preset.id
    }

    func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = Preset(name: trimmed, colors: state.colors)
        state.presets.append(preset)
        state.selectedPresetID = preset.id
    }

    func saveChangesToSelectedPreset() {
        guard let index = state.presets.firstIndex(where: { $0.id == state.selectedPresetID }) else { return }
        state.presets[index].colors = state.colors
    }

    func revertChanges() {
        if let selectedPreset { colors = selectedPreset.colors }
    }

    func rename(_ preset: Preset, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = state.presets.firstIndex(where: { $0.id == preset.id }) else { return }
        state.presets[index].name = trimmed
    }

    func delete(_ preset: Preset) {
        state.presets.removeAll { $0.id == preset.id }
        if state.selectedPresetID == preset.id { state.selectedPresetID = nil }
        if state.schedule.presetID == preset.id { state.schedule.presetID = nil }
    }

    // MARK: Schedule

    var schedule: Schedule { state.schedule }

    func setSchedule(_ new: Schedule, now: Date = Date()) {
        let old = state.schedule
        guard new != old else { return }
        state.schedule = new
        guard new.isEnabled else {
            state.handledBoundary = nil
            return
        }
        var oldTimes = old
        oldTimes.presetID = new.presetID
        if new != oldTimes {
            // New times apply right away.
            state.handledBoundary = nil
            checkSchedule(now: now)
        } else if isOn, new.lastBoundary(at: now)?.turnsOn == true, let preset = schedulePreset {
            load(preset)
            turn(true, gradually: isWarmingUp, now: now)
        }
    }

    private var schedulePreset: Preset? {
        state.presets.first { $0.id == state.schedule.presetID }
    }

    private func checkSchedule(now: Date) {
        let schedule = state.schedule
        guard let boundary = schedule.lastBoundary(at: now),
              boundary.date != state.handledBoundary else { return }
        // If the user turned night mode on by hand before the start time, the screen already has the
        // full colors. Starting again from normal colors would look wrong, so keep them.
        // This does not count when an end time was missed since then, for example during sleep.
        let missedEnd = state.handledBoundary.map { handled in
            schedule.lastEnd(at: now).map { $0 > handled } ?? false
        } ?? true
        let alreadyOn = isOn && !missedEnd
        state.handledBoundary = boundary.date

        guard boundary.turnsOn else {
            if isOn { turn(false, gradually: false, now: now) }
            return
        }
        if let schedulePreset { load(schedulePreset) }
        turn(true, gradually: schedule.isGradual && !alreadyOn, now: now)
    }

    var statusText: String {
        let schedule = state.schedule
        guard schedule.isEnabled, !schedule.isEmpty else { return isOn ? "On" : "Off" }
        if isWarmingUp {
            let percent = strength.formatted(.percent.precision(.fractionLength(0)))
            return "Warming up: \(percent), full at \(Schedule.timeText(schedule.fullAt))"
        }
        if isOn { return "On until \(Schedule.timeText(schedule.end))" }
        return schedule.nextStart(after: Date()).map { "Turns on at \(Schedule.timeText($0))" } ?? "Off"
    }

    // MARK: Private

    private func show(_ target: ColorCurve, fade: Bool = true) {
        fadeTask?.cancel()
        targetCurve = target
        guard fade, fadeSeconds > 0 else {
            finish(target)
            return
        }
        let from = shownCurve
        fadeTask = Task { [weak self, fadeSeconds] in
            let steps = max(Int(fadeSeconds * 60), 1)
            for step in 1..<max(steps, 2) {
                guard !Task.isCancelled, let self else { return }
                let curve = from.mixed(with: target, amount: Double(step) / Double(steps))
                self.shownCurve = curve
                self.driver.apply(curve)
                try? await Task.sleep(for: .seconds(1.0 / 60))
            }
            guard !Task.isCancelled, let self else { return }
            self.finish(target)
        }
    }

    private func finish(_ target: ColorCurve) {
        shownCurve = target
        if target == .identity, !isOn {
            driver.restore()
        } else {
            driver.apply(target)
        }
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.key)
        } catch {
            NSLogError("Could not save settings: \(error)")
        }
    }
}
