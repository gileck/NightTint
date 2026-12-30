import Foundation
import os

/// The main city of a time zone. It gives a location without asking for the location permission.
struct Place: Equatable {
    var name: String
    var latitude: Double
    var longitude: Double

    private static let folder = "/usr/share/zoneinfo/"
    private static let cache = OSAllocatedUnfairLock(initialState: [String: Place?]())

    /// All places from the time zone list that comes with macOS.
    private static let all: [String: Place] = {
        guard let text = try? String(contentsOfFile: folder + "zone.tab", encoding: .utf8) else {
            NSLogError("Could not read the time zone list, so sunset is not available")
            return [:]
        }
        var places: [String: Place] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 3, let (latitude, longitude) = coordinates(fields[1]) else { continue }
            let id = String(fields[2])
            let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
            places[id] = Place(name: city, latitude: latitude, longitude: longitude)
        }
        return places
    }()

    static func main(of zone: TimeZone) -> Place? {
        cache.withLock { cache in
            if let known = cache[zone.identifier] { return known }
            let place = all[zone.identifier] ?? sameZone(as: zone.identifier)
            cache[zone.identifier] = .some(place)
            return place
        }
    }

    /// Old names such as Asia/Tel_Aviv are not in the list, but their data file equals the listed one.
    private static func sameZone(as id: String) -> Place? {
        guard let data = FileManager.default.contents(atPath: folder + id) else { return nil }
        return all.keys.sorted().first { FileManager.default.contents(atPath: folder + $0) == data }.flatMap { all[$0] }
    }

    /// Reads "+314650+0351326" (degrees, minutes, optional seconds).
    private static func coordinates(_ text: Substring) -> (Double, Double)? {
        guard let split = text.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func degrees(_ part: Substring, degreeDigits: Int) -> Double? {
            let digits = part.dropFirst()
            guard let whole = Double(digits.prefix(degreeDigits)),
                  let minutes = Double(digits.dropFirst(degreeDigits).prefix(2)) else { return nil }
            let seconds = Double(digits.dropFirst(degreeDigits + 2)) ?? 0
            let value = whole + minutes / 60 + seconds / 3600
            return part.hasPrefix("-") ? -value : value
        }
        guard let latitude = degrees(text[..<split], degreeDigits: 2),
              let longitude = degrees(text[split...], degreeDigits: 3) else { return nil }
        return (latitude, longitude)
    }

    /// Sunset on the calendar day of `day`, rounded to the minute. nil when the sun does not set that day.
    /// Uses the standard sunrise equation, which is right to within a few minutes.
    func sunset(on day: Date, calendar: Calendar) -> Date? {
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { return nil }
        func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

        // Days since 1 January 2000, 12:00 UTC, moved to the solar noon of this place.
        let days = (noon.timeIntervalSince1970 - 946_728_000) / 86_400
        let solarDay = (days + longitude / 360).rounded() - longitude / 360
        let anomaly = radians((357.5291 + 0.98560028 * solarDay).truncatingRemainder(dividingBy: 360))
        let center = 1.9148 * sin(anomaly) + 0.02 * sin(2 * anomaly) + 0.0003 * sin(3 * anomaly)
        let sunLongitude = anomaly + radians(center + 180 + 102.9372)
        let solarNoon = solarDay + 0.0053 * sin(anomaly) - 0.0069 * sin(2 * sunLongitude)
        let sinTilt = sin(sunLongitude) * sin(radians(23.4397))
        let cosTilt = cos(asin(sinTilt))
        // -0.833 degrees covers the size of the sun and the bending of light by the air.
        let cosHour = (sin(radians(-0.833)) - sin(radians(latitude)) * sinTilt) / (cos(radians(latitude)) * cosTilt)
        guard abs(cosHour) <= 1 else { return nil }
        let seconds = (solarNoon + acos(cosHour) / (2 * .pi)) * 86_400 + 946_728_000
        return Date(timeIntervalSince1970: (seconds / 60).rounded() * 60)
    }
}
