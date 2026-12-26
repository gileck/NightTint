import SwiftUI

struct MainView: View {
    let store: NightStore

    var body: some View {
        TabView {
            ColorsTab(store: store).tabItem { Label("Colors", systemImage: "paintpalette") }
            ScheduleTab(store: store).tabItem { Label("Schedule", systemImage: "clock") }
        }
        .padding(.top, 8)
        .frame(width: 640, height: 560)
    }
}

private struct ColorsTab: View {
    @Bindable var store: NightStore
    @State private var isNaming = false
    @State private var renaming: Preset?
    @State private var deleting: Preset?
    @State private var name = ""

    var body: some View {
        HStack(spacing: 0) {
            presetList.frame(width: 200)
            Divider()
            editor
        }
        .alert("Save as new preset", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { store.savePreset(named: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename preset", isPresented: isPresent($renaming), presenting: renaming) { preset in
            TextField("Name", text: $name)
            Button("Rename") { store.rename(preset, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete preset?", isPresented: isPresent($deleting), presenting: deleting) { preset in
            Button("Delete", role: .destructive) { store.delete(preset) }
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            Text("“\(preset.name)” will be removed. You can't undo this.")
        }
    }

    private func isPresent(_ item: Binding<Preset?>) -> Binding<Bool> {
        Binding { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } }
    }

    private var presetList: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding { store.selectedPreset?.id } set: { id in
                if let preset = store.presets.first(where: { $0.id == id }) { store.use(preset) }
            }) {
                Section("Presets") {
                    ForEach(store.presets) { preset in
                        HStack {
                            Swatch(colors: preset.colors, size: 16)
                            Text(preset.name).lineLimit(1)
                        }
                        .tag(preset.id)
                        .contextMenu {
                            Button("Rename…") { startRename(preset) }
                            Button("Delete…", role: .destructive) { deleting = preset }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)

            HStack {
                Button("Rename…") { store.selectedPreset.map(startRename) }
                Button("Delete…") { deleting = store.selectedPreset }
            }
            .controlSize(.small)
            .disabled(store.selectedPreset == nil)
            .padding(12)
        }
    }

    private func startRename(_ preset: Preset) {
        name = preset.name
        renaming = preset
    }

    private var editor: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle(isOn: Binding { store.isOn } set: { store.setOn($0) }) {
                        Text("Night mode")
                        Text(store.isOn ? store.statusText
                             : "\(store.statusText). Slider changes show for a few seconds.")
                    }
                }
                Section {
                    WarmthSlider(colors: $store.colors)
                    PercentSlider(title: "Brightness", value: $store.colors.brightness,
                                  range: ColorSettings.brightnessRange)
                    PercentSlider(title: "Contrast", value: $store.colors.contrast,
                                  range: ColorSettings.contrastRange)
                }
                Section("Color channels") {
                    PercentSlider(title: "Red", value: $store.colors.red,
                                  range: ColorSettings.levelRange, tint: .red)
                    PercentSlider(title: "Green", value: $store.colors.green,
                                  range: ColorSettings.levelRange, tint: .green)
                    PercentSlider(title: "Blue", value: $store.colors.blue,
                                  range: ColorSettings.levelRange, tint: .blue)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Reset") { store.colors = ColorSettings() }
                    .disabled(store.colors == ColorSettings())
                Spacer()
                if store.selectedPreset != nil, store.hasUnsavedChanges {
                    Button("Revert") { store.revertChanges() }
                    Button("Save Changes") { store.saveChangesToSelectedPreset() }
                }
                Button("Save as New…") {
                    name = ""
                    isNaming = true
                }
            }
            .padding(12)
        }
    }
}

private struct ScheduleTab: View {
    let store: NightStore
    @State private var login = LoginItem()

    private func binding<Value>(_ path: WritableKeyPath<Schedule, Value>) -> Binding<Value> {
        Binding { store.schedule[keyPath: path] } set: { value in
            var schedule = store.schedule
            schedule[keyPath: path] = value
            store.setSchedule(schedule)
        }
    }

    private func time(_ path: WritableKeyPath<Schedule, Int>) -> Binding<Date> {
        let minutes = binding(path)
        return Binding { Schedule.date(for: minutes.wrappedValue) } set: {
            minutes.wrappedValue = Schedule.minutes(from: $0)
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Turn night mode on and off at set times", isOn: binding(\.isEnabled))
                Group {
                    DatePicker("Turn on at", selection: time(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("Turn off at", selection: time(\.end), displayedComponents: .hourAndMinute)
                    Picker("Colors", selection: binding(\.presetID)) {
                        Text("Last used").tag(UUID?.none)
                        Divider()
                        ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                .disabled(!store.schedule.isEnabled)
            } footer: {
                if store.schedule.isEnabled, store.schedule.start == store.schedule.end {
                    Text("The two times are the same, so the schedule does nothing.").foregroundStyle(.red)
                } else {
                    Text("You can still switch night mode by hand. Your choice stays until the next set time.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Open NightTint at login", isOn: Binding { login.isOn } set: { login.set($0) })
            } footer: {
                if let error = login.errorText {
                    Text(error).foregroundStyle(.red)
                } else if login.status == .requiresApproval {
                    Text("Allow NightTint in System Settings > General > Login Items.").foregroundStyle(.red)
                } else {
                    Text("The schedule only works while NightTint is running.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { login.refresh() }
    }
}
