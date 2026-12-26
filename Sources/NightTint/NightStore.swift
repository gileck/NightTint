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
    }

    private static let key = "state"
    static let previewSeconds = 3.0

    private var state: SavedState { didSet { save() } }
    let isFirstLaunch: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let driver: DisplayDriver
    @ObservationIgnored private let fadeSeconds: Double
    @ObservationIgnored private var shownCurve = ColorCurve.identity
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
        if state.isOn { show(ColorCurve(state.colors)) }
        checkSchedule(now: now)
    }

    /// Call often, and after wake or a display change.
    func tick(now: Date = Date()) {
        checkSchedule(now: now)
        driver.refresh()
    }

    func shutDown() {
        fadeTask?.cancel()
        previewTask?.cancel()
        driver.restore()
    }

    // MARK: Night mode

    var isOn: Bool { state.isOn }

    func setOn(_ on: Bool) {
        previewTask?.cancel()
        state.isOn = on
        show(on ? ColorCurve(state.colors) : .identity)
    }

    // MARK: Colors

    var colors: ColorSettings {
        get { state.colors }
        set {
            guard newValue != state.colors else { return }
            state.colors = newValue
            show(ColorCurve(newValue), fade: false)
            if !state.isOn { endPreviewLater() }
        }
    }

    /// When night mode is off, slider changes are shown for a few seconds only.
    private func endPreviewLater() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.previewSeconds))
            guard !Task.isCancelled, let self, !self.isOn else { return }
            self.show(.identity)
        }
    }

    // MARK: Presets

    var presets: [Preset] { state.presets }
    var selectedPreset: Preset? { state.presets.first { $0.id == state.selectedPresetID } }
    var hasUnsavedChanges: Bool { selectedPreset.map { $0.colors != state.colors } ?? true }

    /// Loads a preset and turns night mode on.
    func use(_ preset: Preset) {
        state.colors = preset.colors
        state.selectedPresetID = preset.id
        setOn(true)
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
        if new.isEnabled != old.isEnabled || new.start != old.start || new.end != old.end {
            // New times apply right away.
            state.handledBoundary = nil
            checkSchedule(now: now)
        } else if isOn, new.lastBoundary(at: now)?.turnsOn == true, let preset = schedulePreset {
            use(preset)
        }
    }

    private var schedulePreset: Preset? {
        state.presets.first { $0.id == state.schedule.presetID }
    }

    private func checkSchedule(now: Date) {
        guard let boundary = state.schedule.lastBoundary(at: now),
              boundary.date != state.handledBoundary else { return }
        state.handledBoundary = boundary.date
        if boundary.turnsOn, let preset = schedulePreset {
            use(preset)
        } else if boundary.turnsOn != isOn {
            setOn(boundary.turnsOn)
        }
    }

    var statusText: String {
        let schedule = state.schedule
        guard schedule.isEnabled, schedule.start != schedule.end else { return isOn ? "On" : "Off" }
        return isOn ? "On until \(Schedule.timeText(schedule.end))"
                    : "Turns on at \(Schedule.timeText(schedule.start))"
    }

    // MARK: Private

    private func show(_ target: ColorCurve, fade: Bool = true) {
        fadeTask?.cancel()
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
