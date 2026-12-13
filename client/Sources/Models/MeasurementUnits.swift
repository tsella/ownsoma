import Foundation
import SwiftUI

// MARK: - Shared Locale-Safe Decimal Parsing

public extension Double {
    /// Parses a user-entered decimal string accepting both `.` and locale `,` decimal separators.
    /// Returns `nil` for empty, non-numeric, or non-finite inputs.
    static func parseLocaleDecimal(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty, let value = Double(normalized), value.isFinite else {
            return nil
        }
        return value
    }
}

// MARK: - Tokenized Unit Preference Storage & Conversion Constants

let MeasurementUnitsStorageKey = "measurementUnitsPreference"

/// SwiftUI property wrapper backed by `@AppStorage(MeasurementUnitsStorageKey)` that exposes
/// a typed `MeasurementUnitPreference` value and `Binding<MeasurementUnitPreference>`.
@propertyWrapper
struct MeasurementUnitsSetting: DynamicProperty {
    @AppStorage(MeasurementUnitsStorageKey) private var rawValue = MeasurementUnitPreference.auto.rawValue

    var wrappedValue: MeasurementUnitPreference {
        get { MeasurementUnitPreference(rawValue: rawValue) ?? .auto }
        nonmutating set { rawValue = newValue.rawValue }
    }

    var projectedValue: Binding<MeasurementUnitPreference> {
        Binding(
            get: { MeasurementUnitPreference(rawValue: rawValue) ?? .auto },
            set: { rawValue = $0.rawValue }
        )
    }
}
let poundsPerKilogram: Double = 2.2046226218
let centimetersPerInch: Double = 2.54
let milesPerKilometer: Double = 0.6213711922
let mphPerMetersPerSecond: Double = 2.2369362921
let fahrenheitDeltaPerCelsiusDelta: Double = 1.8

private let fahrenheitZeroOffset: Double = 32.0
private let inchesPerFoot: Int = 12
private let missingValuePlaceholder = "--"

// MARK: - Shared Measurement Unit Preference (iOS 17+ & watchOS 11.6+)

enum MeasurementUnitPreference: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case imperial
    case metric

    static let storageKey = MeasurementUnitsStorageKey

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .imperial: return "Imperial"
        case .metric: return "Metric"
        }
    }

    static var current: MeasurementUnitPreference {
        let raw = UserDefaults.standard.string(forKey: MeasurementUnitsStorageKey) ?? Self.auto.rawValue
        return MeasurementUnitPreference(rawValue: raw) ?? .auto
    }

    var resolvedIsImperial: Bool {
        resolvedIsImperial(locale: .current)
    }

    func resolvedIsImperial(locale: Locale) -> Bool {
        switch self {
        case .imperial:
            return true
        case .metric:
            return false
        case .auto:
            let system = locale.measurementSystem
            return system == .us || system == .uk
        }
    }

    /// Raw preference value for persistence or API preference sync (`"auto"`, `"imperial"`, `"metric"`).
    var apiWireValue: String {
        rawValue
    }

    /// Resolved effective unit system for server/agent rendering (`"imperial"` or `"metric"`).
    var resolvedWireValue: String {
        resolvedIsImperial ? "imperial" : "metric"
    }

    // MARK: - Unit Labels

    var massUnitLabel: String {
        resolvedIsImperial ? "lb" : "kg"
    }

    var speedUnitLabel: String {
        resolvedIsImperial ? "mph" : "m/s"
    }

    var shortLengthUnitLabel: String {
        resolvedIsImperial ? "in" : "cm"
    }

    var distanceUnitLabel: String {
        resolvedIsImperial ? "mi" : "km"
    }

    var tempDeltaUnitLabel: String {
        resolvedIsImperial ? "°F" : "°C"
    }

    var tempUnitLabel: String {
        resolvedIsImperial ? "°F" : "°C"
    }

    // MARK: - Mass Conversions & Formatting

    func massDisplayValue(kg: Double) -> Double {
        resolvedIsImperial ? kg * poundsPerKilogram : kg
    }

    /// Converts a user-entered display mass (`lb` when Imperial, `kg` when Metric) back to canonical kilograms.
    func kgFromDisplayMass(_ value: Double) -> Double {
        resolvedIsImperial ? value / poundsPerKilogram : value
    }

    func formatMass(kg: Double, decimals: Int = 1, signed: Bool = false) -> String {
        guard kg.isFinite else { return missingValuePlaceholder }
        let display = massDisplayValue(kg: kg)
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: signed)
        return "\(formatted) \(massUnitLabel)"
    }

    // MARK: - Height Formatting

    func formatHeight(cm: Double) -> String {
        guard cm.isFinite, cm > 0 else { return missingValuePlaceholder }
        if resolvedIsImperial {
            let totalInches = Int((cm / centimetersPerInch).rounded())
            let feet = totalInches / inchesPerFoot
            let inches = totalInches % inchesPerFoot
            return "\(feet)'\(inches)\""
        }
        return "\(Int(cm.rounded())) cm"
    }

    // MARK: - Step Length Conversions & Formatting

    func stepLengthDisplayValue(cm: Double) -> Double {
        resolvedIsImperial ? cm / centimetersPerInch : cm
    }

    func formatStepLength(cm: Double, signed: Bool = false) -> String {
        guard cm.isFinite else { return missingValuePlaceholder }
        let display = stepLengthDisplayValue(cm: cm)
        let decimals = resolvedIsImperial ? 1 : 0
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: signed)
        return "\(formatted) \(shortLengthUnitLabel)"
    }

    // MARK: - Speed Conversions & Formatting

    func speedDisplayValue(metersPerSecond: Double) -> Double {
        resolvedIsImperial ? metersPerSecond * mphPerMetersPerSecond : metersPerSecond
    }

    func formatSpeed(metersPerSecond: Double, signed: Bool = false) -> String {
        guard metersPerSecond.isFinite else { return missingValuePlaceholder }
        let display = speedDisplayValue(metersPerSecond: metersPerSecond)
        let decimals = resolvedIsImperial ? 1 : 2
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: signed)
        return "\(formatted) \(speedUnitLabel)"
    }

    // MARK: - Distance Conversions & Formatting

    func distanceDisplayValue(km: Double) -> Double {
        resolvedIsImperial ? km * milesPerKilometer : km
    }

    func formatDistance(km: Double, decimals: Int = 1) -> String {
        guard km.isFinite else { return missingValuePlaceholder }
        let display = distanceDisplayValue(km: km)
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: false)
        return "\(formatted) \(distanceUnitLabel)"
    }

    // MARK: - Temperature Delta & Absolute Temperature Conversions & Formatting

    /// Converts a temperature *delta* in °C to °F when Imperial (`deltaC * 1.8`, NEVER adding 32).
    func tempDeltaDisplayValue(deltaC: Double) -> Double {
        resolvedIsImperial ? deltaC * fahrenheitDeltaPerCelsiusDelta : deltaC
    }

    /// Formats a temperature delta with an explicit `+`/`-` sign (never `-0.0`) and `°F`/`°C`.
    func formatTempDelta(deltaC: Double, decimals: Int = 1) -> String {
        guard deltaC.isFinite else { return missingValuePlaceholder }
        let display = tempDeltaDisplayValue(deltaC: deltaC)
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: true)
        return "\(formatted)\(tempDeltaUnitLabel)"
    }

    /// Compact chart axis label for temperature deltas (e.g., `+0.4°`, `-0.2°`, `0°`).
    func formatTempDeltaAxis(deltaC: Double) -> String {
        guard deltaC.isFinite else { return missingValuePlaceholder }
        let display = tempDeltaDisplayValue(deltaC: deltaC)
        let rounded = (display * 10.0).rounded() / 10.0
        if rounded == 0 {
            return "0°"
        }
        return String(format: "%@%.1f°", rounded > 0 ? "+" : "", rounded)
    }

    func absoluteTempDisplayValue(celsius: Double) -> Double {
        resolvedIsImperial ? (celsius * fahrenheitDeltaPerCelsiusDelta + fahrenheitZeroOffset) : celsius
    }

    func formatAbsoluteTemp(celsius: Double, decimals: Int = 0) -> String {
        guard celsius.isFinite else { return missingValuePlaceholder }
        let display = absoluteTempDisplayValue(celsius: celsius)
        let formatted = Self.formatDecimal(display, decimals: decimals, signed: false)
        return "\(formatted)\(tempUnitLabel)"
    }

    // MARK: - Private Formatting Helpers

    private static func formatDecimal(_ value: Double, decimals: Int, signed: Bool) -> String {
        let clampedDecimals = max(0, decimals)
        let factor = pow(10.0, Double(clampedDecimals))
        let rounded = (value * factor).rounded() / factor
        let normalized = rounded == 0 ? 0.0 : rounded
        let prefix = (signed && normalized > 0) ? "+" : ""
        if clampedDecimals == 0 {
            return "\(prefix)\(Int(normalized.rounded()))"
        }
        return String(format: "%@%.\(clampedDecimals)f", prefix, normalized)
    }
}
