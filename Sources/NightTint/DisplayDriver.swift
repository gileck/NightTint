import CoreGraphics

@MainActor
protocol DisplayDriver: AnyObject {
    func apply(_ curve: ColorCurve)
    /// Puts the curve back if the system reset it, and covers newly connected displays.
    func refresh()
    /// Goes back to the normal colors.
    func restore()
}

/// Changes the color table of every connected display.
/// macOS resets the tables on its own when this process ends.
@MainActor
final class GammaDisplayDriver: DisplayDriver {
    struct Table: Equatable {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]

        static func sample(_ values: [CGGammaValue], at position: Double) -> Double {
            guard values.count > 1 else { return position }
            let x = min(max(position, 0), 1) * Double(values.count - 1)
            let low = Int(x)
            let high = min(low + 1, values.count - 1)
            return Double(values[low]) + (Double(values[high]) - Double(values[low])) * (x - Double(low))
        }

        /// Runs the curve first and then this table, so display calibration is kept.
        func applying(_ curve: ColorCurve, size: Int = 256) -> Table {
            func channel(_ base: [CGGammaValue], _ gain: Double) -> [CGGammaValue] {
                (0..<size).map { i in
                    let input = Double(i) / Double(size - 1)
                    return CGGammaValue(Self.sample(base, at: curve.output(input, gain: gain)))
                }
            }
            return Table(red: channel(red, curve.red), green: channel(green, curve.green),
                         blue: channel(blue, curve.blue))
        }

        func isClose(to other: Table) -> Bool {
            for (a, b) in [(red, other.red), (green, other.green), (blue, other.blue)] {
                for step in 0...8 {
                    let position = Double(step) / 8
                    if abs(Self.sample(a, at: position) - Self.sample(b, at: position)) > 0.02 { return false }
                }
            }
            return true
        }
    }

    private var normalTables: [CGDirectDisplayID: Table] = [:]
    private var curve: ColorCurve?

    func apply(_ curve: ColorCurve) {
        self.curve = curve
        let displays = Self.activeDisplays()
        normalTables = normalTables.filter { displays.contains($0.key) }
        for display in displays {
            write(curve, to: display)
        }
    }

    func refresh() {
        guard let curve else { return }
        for display in Self.activeDisplays() {
            if let normal = normalTables[display], let current = Self.read(display),
               current.isClose(to: normal.applying(curve)) { continue }
            write(curve, to: display)
        }
    }

    func restore() {
        guard curve != nil else { return }
        curve = nil
        normalTables = [:]
        CGDisplayRestoreColorSyncSettings()
    }

    private func write(_ curve: ColorCurve, to display: CGDirectDisplayID) {
        guard let normal = normalTables[display] ?? Self.read(display) else { return }
        normalTables[display] = normal
        let table = normal.applying(curve)
        let result = CGSetDisplayTransferByTable(display, UInt32(table.red.count), table.red, table.green, table.blue)
        if result != .success {
            NSLogError("Could not set colors on display \(display): error \(result.rawValue)")
        }
    }

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func read(_ display: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(display)
        guard capacity > 1 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success,
              count > 1 else { return nil }
        let n = Int(count)
        return Table(red: Array(red.prefix(n)), green: Array(green.prefix(n)), blue: Array(blue.prefix(n)))
    }
}
