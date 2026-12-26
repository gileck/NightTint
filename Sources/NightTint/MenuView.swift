import SwiftUI

/// The panel that opens from the menu bar.
struct MenuView: View {
    @Bindable var store: NightStore
    let openWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Night mode").font(.headline)
                    Text(store.statusText).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Night mode", isOn: Binding { store.isOn } set: { store.setOn($0) })
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .labelsHidden()
            }

            if !store.presets.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(store.presets) { PresetButton(store: store, preset: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(CGFloat((store.presets.count + 1) / 2) * 40 - 6, 194))
            }

            VStack(spacing: 8) {
                WarmthSlider(colors: $store.colors)
                PercentSlider(title: "Brightness", value: $store.colors.brightness,
                              range: ColorSettings.brightnessRange)
            }

            Divider()

            HStack {
                Button("Colors and Schedule…", action: openWindow)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

private struct PresetButton: View {
    let store: NightStore
    let preset: Preset

    private var isSelected: Bool { store.selectedPreset?.id == preset.id && !store.hasUnsavedChanges }

    var body: some View {
        Button { store.use(preset) } label: {
            HStack(spacing: 8) {
                Swatch(colors: preset.colors)
                Text(preset.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(.primary.opacity(isSelected ? 0.14 : 0.05), in: .rect(cornerRadius: 8))
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("Use \(preset.name) and turn night mode on")
    }
}
