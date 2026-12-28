import Foundation

/// Locale-independent formatting of metres / seconds / m/s for the UI.
/// All API values are metric; this is the only place units are converted.
public struct UnitFormatter: Hashable, Sendable {
    public static let metersPerMile = 1609.344
    public static let feetPerMeter = 3.280_839_895

    public var units: Units

    public init(units: Units) {
        self.units = units
    }

    public var isImperial: Bool { units == .imperial }

    public var distanceUnitLabel: String { isImperial ? "mi" : "km" }
    public var shortDistanceUnitLabel: String { isImperial ? "ft" : "m" }
    public var speedUnitLabel: String { isImperial ? "mph" : "km/h" }

    /// "180 m", "12.6 km" / "590 ft", "7.8 mi".
    public func distance(meters: Double) -> String {
        let value = max(0, meters)
        if isImperial {
            let miles = value / Self.metersPerMile
            if miles < 0.1 {
                return "\(Int((value * Self.feetPerMeter).rounded())) ft"
            }
            return miles < 100 ? String(format: "%.1f mi", miles) : String(format: "%.0f mi", miles)
        }
        if value < 1000 {
            return "\(Int(value.rounded())) m"
        }
        let km = value / 1000
        return km < 100 ? String(format: "%.1f km", km) : String(format: "%.0f km", km)
    }

    /// A distance in a sentence, where nobody measures it to the foot: "60 m" / "200 ft".
    public func about(meters: Double) -> String {
        guard isImperial, meters / Self.metersPerMile < 0.1 else { return distance(meters: meters) }
        return "\(Int((max(0, meters) * Self.feetPerMeter / 10).rounded()) * 10) ft"
    }

    /// How far a goal asks for, as the server's sentences say it (`units.py`): in miles it is
    /// rounded up, so doing what it says is always enough. "2.5 mi", "5 mi", never "4.97".
    public func distanceGoal(meters: Double) -> String {
        guard isImperial else { return distance(meters: meters) }
        let miles = max(0, meters) / Self.metersPerMile
        guard miles >= 0.1 else { return about(meters: meters) }
        let tenths = Int((miles * 10 - 0.05).rounded(.up))
        return tenths % 10 == 0 || miles >= 100 ? "\(Int((Double(tenths) / 10).rounded())) mi" : "\(tenths / 10).\(tenths % 10) mi"
    }

    /// A climb asked for, rounded up in feet in the same way.
    public func elevationGoal(meters: Double) -> String {
        guard isImperial else { return elevation(meters: meters) }
        return "\(Int((meters * Self.feetPerMeter - 1e-6).rounded(.up))) ft"
    }

    /// What keeps a streak: "1 km" / "0.6 mi".
    public var streakGoal: String { isImperial ? "0.6 mi" : "1 km" }

    /// Ground covered: "0.8 km²", "12 km²" / "0.3 sq mi".
    public func area(squareKilometers: Double) -> String {
        let value = max(0, isImperial ? squareKilometers * 0.386_102 : squareKilometers)
        let label = isImperial ? "sq mi" : "km²"
        return value >= 10 ? "\(Int(value.rounded())) \(label)" : String(format: "%.1f %@", value, label)
    }

    /// A kind of number the server names a unit for ("km", "m"), in the rider's own; any
    /// other unit is left as it is.
    public func converted(_ value: Double, unit: String) -> (value: Double, unit: String) {
        guard isImperial else { return (value, unit) }
        switch unit {
        case "km": return (value * 1000 / Self.metersPerMile, "mi")
        case "m": return (value * Self.feetPerMeter, "ft")
        case "km/h": return (value * 1000 / Self.metersPerMile, "mph")
        default: return (value, unit)
        }
    }

    /// Elevation: "340 m" / "1115 ft".
    public func elevation(meters: Double) -> String {
        if isImperial {
            return "\(Int((meters * Self.feetPerMeter).rounded())) ft"
        }
        return "\(Int(meters.rounded())) m"
    }

    /// "2h 04m", "34 min", "45 s".
    public func duration(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours)h " + String(format: "%02ld", minutes) + "m"
        }
        if minutes > 0 {
            return "\(minutes) min"
        }
        return "\(total) s"
    }

    /// "15.5 km/h" / "9.6 mph".
    public func speed(metersPerSecond: Double) -> String {
        let value = max(0, metersPerSecond)
        if isImperial {
            return String(format: "%.1f mph", value * 3600 / Self.metersPerMile)
        }
        return String(format: "%.1f km/h", value * 3.6)
    }

    /// Numeric value only, for large ride metrics with a separate unit label.
    public func distanceValue(meters: Double) -> Double {
        isImperial ? meters / Self.metersPerMile : meters / 1000
    }

    public func speedValue(metersPerSecond: Double) -> Double {
        isImperial ? metersPerSecond * 3600 / Self.metersPerMile : metersPerSecond * 3.6
    }
}
