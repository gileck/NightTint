import SwiftUI

extension ColorSettings {
    /// What white looks like with these settings.
    var swatch: Color {
        let curve = ColorCurve(self)
        return Color(.sRGB, red: curve.output(1, gain: curve.red),
                     green: curve.output(1, gain: curve.green),
                     blue: curve.output(1, gain: curve.blue))
    }
}

struct Swatch: View {
    let colors: ColorSettings
    var size: CGFloat = 18

    var body: some View {
        Circle()
            .fill(colors.swatch)
            .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A slider with its name and value above it.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let valueText: String
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: $value, in: range)
                .labelsHidden()
                .tint(tint)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
    }
}

struct WarmthSlider: View {
    @Binding var colors: ColorSettings

    /// The slider goes from normal (left) to warm (right).
    private var amount: Binding<Double> {
        let range = ColorSettings.warmthRange
        return Binding {
            range.upperBound - colors.warmth
        } set: {
            colors.warmth = ((range.upperBound - $0) / 50).rounded() * 50
        }
    }

    var body: some View {
        ValueSlider(title: "Warmth", value: amount,
                    range: 0...(ColorSettings.warmthRange.upperBound - ColorSettings.warmthRange.lowerBound),
                    valueText: "\(Int(colors.warmth)) K", tint: .orange)
    }
}

struct PercentSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var tint: Color?

    var body: some View {
        ValueSlider(title: title, value: $value, range: range,
                    valueText: value.formatted(.percent.precision(.fractionLength(0))), tint: tint)
    }
}
