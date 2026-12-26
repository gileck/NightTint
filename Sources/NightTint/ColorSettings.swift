import Foundation

/// The values the user can change.
struct ColorSettings: Codable, Equatable {
    static let warmthRange = 1000.0...6500.0
    static let brightnessRange = 0.2...1.0
    static let contrastRange = 0.6...1.4
    static let levelRange = 0.0...1.0

    /// Color temperature in Kelvin. 6500 is normal, lower is warmer.
    var warmth = 6500.0
    var brightness = 1.0
    var contrast = 1.0
    var red = 1.0
    var green = 1.0
    var blue = 1.0
}

/// The math applied to every pixel value: contrast first, then a gain per channel.
struct ColorCurve: Equatable {
    static let identity = ColorCurve(red: 1, green: 1, blue: 1, contrast: 1)
    /// At least one channel always stays this bright, so the screen can never go black.
    static let minimumGain = 0.2

    var red: Double
    var green: Double
    var blue: Double
    var contrast: Double

    func output(_ input: Double, gain: Double) -> Double {
        let contrasted = min(max(0.5 + (input - 0.5) * contrast, 0), 1)
        return contrasted * gain
    }

    func mixed(with other: ColorCurve, amount: Double) -> ColorCurve {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * amount }
        return ColorCurve(red: mix(red, other.red), green: mix(green, other.green),
                          blue: mix(blue, other.blue), contrast: mix(contrast, other.contrast))
    }
}

extension ColorCurve {
    init(_ settings: ColorSettings) {
        let white = Self.whitePoint(kelvin: settings.warmth)
        var gains = [white.red * settings.red, white.green * settings.green, white.blue * settings.blue]
            .map { min(max($0 * settings.brightness, 0), 1) }

        let brightest = gains.max() ?? 0
        if brightest < 0.001 {
            gains = [Self.minimumGain, 0, 0]
        } else if brightest < Self.minimumGain {
            gains = gains.map { $0 * Self.minimumGain / brightest }
        }
        self.init(red: gains[0], green: gains[1], blue: gains[2], contrast: settings.contrast)
    }

    /// Tanner Helland's color temperature formula, scaled so 6500 K gives exactly 1, 1, 1.
    static func whitePoint(kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        func raw(_ kelvin: Double) -> (green: Double, blue: Double) {
            let t = kelvin / 100
            let green = 99.4708025861 * log(t) - 161.1195681661
            let blue = t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
            return (max(green, 0), max(blue, 0))
        }
        let normal = raw(6500)
        let value = raw(min(max(kelvin, 1000), 6500))
        return (1, min(value.green / normal.green, 1), min(value.blue / normal.blue, 1))
    }
}

struct Preset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var colors: ColorSettings

    static let starters = [
        Preset(name: "Evening", colors: ColorSettings(warmth: 3800, brightness: 0.95)),
        Preset(name: "Candle", colors: ColorSettings(warmth: 2200, brightness: 0.8)),
        Preset(name: "Ember", colors: ColorSettings(warmth: 1400, brightness: 0.65)),
        Preset(name: "Red only", colors: ColorSettings(brightness: 0.6, green: 0, blue: 0)),
        Preset(name: "Soft dim", colors: ColorSettings(warmth: 5200, brightness: 0.55, contrast: 0.9)),
        Preset(name: "Moss", colors: ColorSettings(warmth: 3600, brightness: 0.7, red: 0.75))
    ]
}
