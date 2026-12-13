import Foundation
import HealthKit
import SwiftUI
import UIKit

extension HKSample {
    /// Canonical Apple Watch source detection shared across workouts, sleep, and future channels.
    nonisolated var isAppleWatchSource: Bool {
        Self.isAppleWatchSource(
            productType: sourceRevision.productType,
            sourceName: sourceRevision.source.name
        )
    }

    nonisolated static func isAppleWatchSource(productType: String?, sourceName: String) -> Bool {
        if let productType, productType.hasPrefix("Watch") {
            return true
        }
        return sourceName.localizedCaseInsensitiveContains("watch")
    }
}

/// Explicit HealthKit unit and boundary-conversion catalog.
///
/// HealthKit `.percent()` quantities always return `0.0...1.0` fractions, and length quantities
/// convert natively via `.meterUnit(with: .centi)`. Applying `boundaryScale` strictly once at
/// the HealthKit ingestion boundary eliminates downstream magnitude-guessing heuristics
/// (`<= 1.0 ? * 100` / `< 3.0 ? * 100`) that amplified genuine small percentages like `0.8%`
/// walking asymmetry into `80%`.
struct HealthKitMetricDescriptor: Sendable {
    let identifier: HKQuantityTypeIdentifier
    let unit: HKUnit
    let boundaryScale: Double

    init(identifier: HKQuantityTypeIdentifier, unit: HKUnit, boundaryScale: Double = 1.0) {
        self.identifier = identifier
        self.unit = unit
        self.boundaryScale = boundaryScale
    }

    nonisolated func convert(quantity: HKQuantity) -> Double? {
        guard quantity.is(compatibleWith: unit) else { return nil }
        let raw = quantity.doubleValue(for: unit)
        guard raw.isFinite else { return nil }
        return raw * boundaryScale
    }

    nonisolated func convertRawValue(_ raw: Double) -> Double {
        raw * boundaryScale
    }

    static let oxygenSaturationPercent = HealthKitMetricDescriptor(
        identifier: .oxygenSaturation,
        unit: .percent(),
        boundaryScale: 100.0
    )
    static let bodyFatPercent = HealthKitMetricDescriptor(
        identifier: .bodyFatPercentage,
        unit: .percent(),
        boundaryScale: 100.0
    )
    static let walkingSpeedMps = HealthKitMetricDescriptor(
        identifier: .walkingSpeed,
        unit: HKUnit.meter().unitDivided(by: .second())
    )
    static let walkingStepLengthCm = HealthKitMetricDescriptor(
        identifier: .walkingStepLength,
        unit: .meterUnit(with: .centi)
    )
    static let walkingAsymmetryPercent = HealthKitMetricDescriptor(
        identifier: .walkingAsymmetryPercentage,
        unit: .percent(),
        boundaryScale: 100.0
    )
    static let walkingDoubleSupportPercent = HealthKitMetricDescriptor(
        identifier: .walkingDoubleSupportPercentage,
        unit: .percent(),
        boundaryScale: 100.0
    )
    static let appleWalkingSteadinessPercent = HealthKitMetricDescriptor(
        identifier: .appleWalkingSteadiness,
        unit: .percent(),
        boundaryScale: 100.0
    )
}

struct TimedQuantitySample: Equatable, Sendable {
    let date: Date
    let value: Double
}

struct BloodPressureReading: Equatable, Sendable, Codable {
    let systolic: Double
    let diastolic: Double
}

struct SleepNightlyTotal: Equatable, Sendable, Codable {
    let date: Date
    let asleepHours: Double
}

struct HealthVitalsSnapshot: Equatable, Sendable, Codable {
    let heartRate: HeartRate24hSummary
    let sleep: Sleep24hSummary
    let recent7dSleep: [SleepNightlyTotal]
    let readiness: ReadinessSummary
    let energy: Energy7dSummary
    let cardioFitness: CardioFitness30dSummary
    let overnightVitals: OvernightVitals7dSummary
    let gait: GaitBiomechanics30dSummary
    let chronologicalAgeYears: Double?
    let biologicalSexRawValue: Int?
    let latestBloodPressure: BloodPressureReading?

    /// Builds all vitals card summaries from one deduplicated set of HealthKit samples so
    /// Heart Rate, Sleep, Overnight Vitals, Readiness, Energy, Cardio Fitness, and Gait
    /// share identical figures without redundant HealthKit queries or MainActor work.
    static func build(
        heartRate24h: [HeartRateSamplePoint],
        workouts36h: [HeartRateWorkoutWindow] = [],
        rhr14d: [TimedQuantitySample],
        hrv14d: [TimedQuantitySample],
        sleep36h: [RawSleepSample],
        sleep7d: [RawSleepSample] = [],
        wristTemp14d: [TimedQuantitySample],
        respiratoryRate14d: [TimedQuantitySample] = [],
        bloodOxygen14d: [TimedQuantitySample] = [],
        breathingDisturbances14d: [TimedQuantitySample] = [],
        dailyBasal7d: [Date: Double] = [:],
        dailyActive7d: [Date: Double] = [:],
        dailySteps7d: [Date: Double] = [:],
        vo2Max30d: [TimedQuantitySample] = [],
        heartRateRecovery30d: [TimedQuantitySample] = [],
        walkingHeartRate30d: [TimedQuantitySample] = [],
        walkingSpeed30d: [TimedQuantitySample] = [],
        stepLength30d: [TimedQuantitySample] = [],
        asymmetry30d: [TimedQuantitySample] = [],
        doubleSupport30d: [TimedQuantitySample] = [],
        steadiness30d: [TimedQuantitySample] = [],
        detectedBodyProfile: DetectedBodyProfile = .empty,
        chronologicalAgeYears: Double? = nil,
        biologicalSexRawValue: Int? = nil,
        latestBloodPressure: BloodPressureReading? = nil,
        windowEnd: Date
    ) -> HealthVitalsSnapshot {
        let start24h = windowEnd.addingTimeInterval(-24 * 60 * 60)
        let start48h = windowEnd.addingTimeInterval(-48 * 60 * 60)

        let rhrLatest = rhr14d.filter { $0.date >= start48h }.last?.value
        let rhrPrior = rhr14d.filter { $0.date < start24h }.map(\.value)
        let rhrBaseline = mean(rhrPrior.count >= 3 ? rhrPrior : rhr14d.map(\.value))

        let hrvRecent24 = hrv14d.filter { $0.date >= start24h }.map(\.value)
        let hrvFallback48 = hrv14d.filter { $0.date >= start48h }.last?.value
        let hrvToday: Double? = hrvRecent24.isEmpty
            ? hrvFallback48
            : (hrvRecent24.reduce(0, +) / Double(hrvRecent24.count))
        let hrvPrior = hrv14d.filter { $0.date < start24h }.map(\.value)
        let hrvBaseline = mean(hrvPrior.count >= 3 ? hrvPrior : hrv14d.map(\.value))

        let (tempToday, tempBaseline) = OvernightVitals7dSummary.wristTemperatureReadinessInputs(
            samples: wristTemp14d,
            now: windowEnd
        )

        let sleepSummary = Sleep24hSummary.build(
            samples: sleep36h,
            windowEnd: windowEnd
        )

        let heartRateSummary = HeartRate24hSummary.build(
            samples: heartRate24h,
            workouts: workouts36h,
            sleepWindows: HeartRateSleepWindow.windows(from: sleepSummary.segments),
            restingHeartRateBPM: rhrLatest,
            hrvSamples24h: hrvRecent24,
            fallbackHRV: hrvFallback48,
            windowEnd: windowEnd
        )

        let sleepHours: Double? = sleepSummary.totalAsleepSeconds > 0 ? sleepSummary.totalAsleepHours : nil

        // Compute real last-7-days average readiness factor scores for radar baseline underlay.
        let start7d = windowEnd.addingTimeInterval(-7 * 24 * 60 * 60)
        let hrv7dAvg = mean(hrv14d.filter { $0.date >= start7d }.map(\.value))
        let rhr7dAvg = mean(rhr14d.filter { $0.date >= start7d }.map(\.value))
        let temp7dAvg = mean(wristTemp14d.filter { $0.date >= start7d }.map(\.value))
        var nightlyHours: [Double] = []
        var nightlyTotals: [SleepNightlyTotal] = []
        var nightlyRestorative: [Double] = []
        var nightlyEfficiency: [Double] = []
        if !sleep7d.isEmpty {
            let calendar = Calendar.current
            for dayOffset in (0..<7).reversed() {
                let dayEnd = calendar.date(byAdding: .day, value: -dayOffset, to: windowEnd)
                    ?? windowEnd.addingTimeInterval(Double(-dayOffset) * 24 * 60 * 60)
                let dayStart = dayEnd.addingTimeInterval(-36 * 60 * 60)
                let daySamples = sleep7d.filter { $0.endDate >= dayStart && $0.startDate <= dayEnd }
                let daySummary = Sleep24hSummary.build(samples: daySamples, windowEnd: dayEnd)
                if daySummary.totalAsleepSeconds > 0 {
                    nightlyHours.append(daySummary.totalAsleepHours)
                    nightlyTotals.append(SleepNightlyTotal(date: dayEnd, asleepHours: daySummary.totalAsleepHours))
                    if let share = daySummary.restorativeShare {
                        nightlyRestorative.append(share)
                    }
                    if let eff = daySummary.efficiency {
                        nightlyEfficiency.append(eff)
                    }
                }
            }
        }
        let sleep7dAvgHours = mean(nightlyHours)
        let sleep7dAvgRestorative = mean(nightlyRestorative)
        let sleep7dAvgEfficiency = mean(nightlyEfficiency)
        let avg7dSummary = ReadinessSummary.build(
            hrvToday: hrv7dAvg,
            hrvBaseline14d: hrvBaseline,
            rhrToday: rhr7dAvg,
            rhrBaseline14d: rhrBaseline,
            sleepHours24h: sleep7dAvgHours,
            restorativeSleepShare: sleep7dAvgRestorative,
            sleepEfficiency: sleep7dAvgEfficiency,
            wristTempTodayC: temp7dAvg,
            wristTempBaseline14dC: tempBaseline
        )
        var sevenDayMap: [String: Double] = [:]
        for factor in avg7dSummary.factors where factor.score.isFinite {
            sevenDayMap[factor.id] = factor.score
        }
        if let overall7d = avg7dSummary.score {
            sevenDayMap["overall"] = Double(overall7d)
        }

        let readinessSummary = ReadinessSummary.build(
            hrvToday: hrvToday,
            hrvBaseline14d: hrvBaseline,
            rhrToday: rhrLatest,
            rhrBaseline14d: rhrBaseline,
            sleepHours24h: sleepHours,
            restorativeSleepShare: sleepSummary.restorativeShare,
            sleepEfficiency: sleepSummary.efficiency,
            wristTempTodayC: tempToday,
            wristTempBaseline14dC: tempBaseline,
            sevenDayFactorScores: sevenDayMap.isEmpty ? nil : sevenDayMap
        )

        let energySummary = Energy7dSummary.build(
            dailyBasal: dailyBasal7d,
            dailyActive: dailyActive7d,
            dailySteps: dailySteps7d,
            now: windowEnd
        )

        let cardioFitnessSummary = CardioFitness30dSummary.build(
            vo2Max30d: vo2Max30d,
            heartRateRecovery30d: heartRateRecovery30d,
            walkingHeartRate30d: walkingHeartRate30d,
            windowEnd: windowEnd
        )

        let overnightVitalsSummary = OvernightVitals7dSummary.build(
            wristTemp14d: wristTemp14d,
            respiratoryRate14d: respiratoryRate14d,
            bloodOxygen14d: bloodOxygen14d,
            breathingDisturbances14d: breathingDisturbances14d,
            now: windowEnd
        )

        let gaitSummary = GaitBiomechanics30dSummary.build(
            walkingSpeed30d: walkingSpeed30d,
            stepLength30d: stepLength30d,
            asymmetry30d: asymmetry30d,
            doubleSupport30d: doubleSupport30d,
            steadiness30d: steadiness30d,
            detectedBodyProfile: detectedBodyProfile,
            windowEnd: windowEnd
        )

        return HealthVitalsSnapshot(
            heartRate: heartRateSummary,
            sleep: sleepSummary,
            recent7dSleep: nightlyTotals,
            readiness: readinessSummary,
            energy: energySummary,
            cardioFitness: cardioFitnessSummary,
            overnightVitals: overnightVitalsSummary,
            gait: gaitSummary,
            chronologicalAgeYears: chronologicalAgeYears,
            biologicalSexRawValue: biologicalSexRawValue,
            latestBloodPressure: latestBloodPressure
        )
    }

    private static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

/// File-backed encrypted cache for computed vitals summaries (`Library/Caches/vitals_snapshot_cache.json`).
///
/// Uses `NSFileProtectionComplete` (matching HealthKit's own device-lock encryption) and
/// expires snapshots older than 48 hours so cold launches never flash stale multi-day charts.
struct VitalsSnapshotCache: Sendable {
    private static let writeQueue = DispatchQueue(label: "com.ownsoma.canary.vitalscache", qos: .utility)

    private struct Envelope: Codable {
        static let currentSchemaVersion = 14
        let schemaVersion: Int
        let cachedAt: Date
        let snapshot: HealthVitalsSnapshot
    }

    let fileURL: URL
    let maxAge: TimeInterval

    init(fileURL: URL? = nil, maxAge: TimeInterval = 48 * 60 * 60) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = caches.appendingPathComponent("vitals_snapshot_cache.json")
        }
        self.maxAge = maxAge
    }

    func load(now: Date = Date()) -> HealthVitalsSnapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.schemaVersion == Envelope.currentSchemaVersion else {
            return nil
        }
        // Reject stale snapshots and far-future clock-skewed timestamps (allow 5m NTP drift).
        let age = now.timeIntervalSince(envelope.cachedAt)
        guard age >= -300, age <= maxAge else {
            return nil
        }
        return envelope.snapshot
    }

    func save(_ snapshot: HealthVitalsSnapshot, now: Date = Date()) {
        let envelope = Envelope(
            schemaVersion: Envelope.currentSchemaVersion,
            cachedAt: now,
            snapshot: snapshot
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    /// Serializes background disk writes on one utility queue so rapid refreshes cannot
    /// overwrite a newer snapshot with an older one out of order.
    func saveAsync(_ snapshot: HealthVitalsSnapshot, now: Date = Date()) {
        Self.writeQueue.async {
            self.save(snapshot, now: now)
        }
    }
}

/// Shared loader for all on-device HealthKit vitals cards (Heart Rate, Sleep, Readiness).
///
/// Seeds immediately from `VitalsSnapshotCache` so cold launches render every chart on the
/// first frame, then runs one deduplicated parallel HealthKit fetch + off-MainActor
/// aggregation and smoothly animates any refreshed values into place.
@MainActor
final class HealthVitalsStore: ObservableObject {
    @Published private(set) var heartRate: HeartRate24hSummary?
    @Published private(set) var sleep: Sleep24hSummary?
    @Published private(set) var recent7dSleep: [SleepNightlyTotal] = []
    @Published private(set) var readiness: ReadinessSummary?
    @Published private(set) var energy: Energy7dSummary?
    @Published private(set) var cardioFitness: CardioFitness30dSummary?
    @Published private(set) var overnightVitals: OvernightVitals7dSummary?
    @Published private(set) var gait: GaitBiomechanics30dSummary?
    @Published private(set) var chronologicalAgeYears: Double?
    @Published private(set) var biologicalSex: HKBiologicalSex?
    @Published private(set) var latestBloodPressure: (systolic: Double, diastolic: Double)?
    @Published private(set) var isLoading = false

    private let cache: VitalsSnapshotCache
    private let fetcher: @Sendable (HKHealthStore) async throws -> HealthVitalsSnapshot
    private var fetchTask: Task<Void, Never>?
    private var fetchGuard = FetchGenerationGuard()
    private var isFetchInFlight = false
    private var lastRefreshCompletedAt: Date = .distantPast

    // In-memory explorer caches cleared whenever a fresh HealthKit snapshot applies,
    // making repeated D/W/M/Y toggles and comparison switches instant.
    private var explorerMetricCache: [String: ComparisonMetricSummary] = [:]
    private var explorerEnergyCache: [String: EnergyPeriodComparisonSummary] = [:]
    private var explorerSleepCache: [String: SleepPeriodComparisonSummary] = [:]

    init(
        cache: VitalsSnapshotCache = VitalsSnapshotCache(),
        fetcher: @escaping @Sendable (HKHealthStore) async throws -> HealthVitalsSnapshot = { store in
            try await HealthVitalsStore.fetchAndCompute(healthStore: store)
        }
    ) {
        self.cache = cache
        self.fetcher = fetcher
        if let cached = cache.load() {
            self.heartRate = cached.heartRate
            self.sleep = cached.sleep
            self.recent7dSleep = cached.recent7dSleep
            self.readiness = cached.readiness
            self.energy = cached.energy
            self.cardioFitness = cached.cardioFitness
            self.overnightVitals = cached.overnightVitals
            self.gait = cached.gait
            self.chronologicalAgeYears = cached.chronologicalAgeYears
            self.biologicalSex = cached.biologicalSexRawValue.flatMap { HKBiologicalSex(rawValue: $0) }
            self.latestBloodPressure = cached.latestBloodPressure.map { ($0.systolic, $0.diastolic) }
        }
    }

    internal nonisolated static func readChronologicalAgeYears(from healthStore: HKHealthStore, now: Date = Date()) -> Double? {
        guard let dobComponents = try? healthStore.dateOfBirthComponents() else {
            return nil
        }
        return chronologicalAgeYears(from: dobComponents, now: now)
    }

    internal nonisolated static func chronologicalAgeYears(from dobComponents: DateComponents, now: Date = Date()) -> Double? {
        guard dobComponents.year != nil else { return nil }
        let sourceCalendar = dobComponents.calendar ?? Calendar(identifier: .gregorian)
        guard dobComponents.isValidDate(in: sourceCalendar),
              let birthDate = sourceCalendar.date(from: dobComponents) else {
            return nil
        }
        let years = now.timeIntervalSince(birthDate) / (365.2425 * 86_400.0)
        guard years.isFinite, (10.0...120.0).contains(years) else { return nil }
        return (years * 100.0).rounded() / 100.0
    }

    internal nonisolated static func readSyncCharacteristics(
        from healthStore: HKHealthStore,
        now: Date = Date()
    ) -> [String: String] {
        let dobComponents = try? healthStore.dateOfBirthComponents()
        let bioSex = Self.readBiologicalSex(from: healthStore)
        return syncCharacteristics(
            dobComponents: dobComponents,
            biologicalSex: bioSex,
            heightCm: nil,
            deviceTimeZoneIdentifier: TimeZone.current.identifier,
            now: now
        )
    }

    /// Reads Apple Health DOB, biological sex, latest height sample (in cm, bounded `50.0...260.0`),
    /// and the device's live IANA timezone identifier for sync upload. If HealthKit is locked or no
    /// valid height sample exists, `"height_cm"` is omitted rather than sending an empty or zero value.
    internal nonisolated static func readSyncCharacteristicsAsync(
        from healthStore: HKHealthStore,
        now: Date = Date()
    ) async -> [String: String] {
        let dobComponents = try? healthStore.dateOfBirthComponents()
        let bioSex = Self.readBiologicalSex(from: healthStore)
        let latestHeightCm = await Self.queryLatestQuantityValue(
            healthStore: healthStore,
            identifier: .height,
            unit: .meterUnit(with: .centi)
        )
        return syncCharacteristics(
            dobComponents: dobComponents,
            biologicalSex: bioSex,
            heightCm: latestHeightCm,
            deviceTimeZoneIdentifier: TimeZone.current.identifier,
            now: now
        )
    }

    /// Maps Apple Health DOB components, biological sex, optional latest height (cm), and optional
    /// device IANA timezone into canonical server keys (`date_of_birth` in Gregorian `YYYY-MM-DD`,
    /// `birth_year`, `biological_sex`, `height_cm`, `device_timezone`), preserving calendar date
    /// without UTC timezone shift, converting non-Gregorian calendars safely, and omitting invalid/nil values.
    internal nonisolated static func syncCharacteristics(
        dobComponents: DateComponents?,
        biologicalSex: HKBiologicalSex?,
        heightCm: Double? = nil,
        deviceTimeZoneIdentifier: String? = nil,
        now: Date = Date()
    ) -> [String: String] {
        var out: [String: String] = [:]
        let posix = Locale(identifier: "en_US_POSIX")
        var utcGregorian = Calendar(identifier: .gregorian)
        utcGregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let currentYear = utcGregorian.component(.year, from: now)

        if let dob = dobComponents, dob.year != nil {
            let gregorianYear: Int?
            let gregorianMonth: Int?
            let gregorianDay: Int?

            if dob.calendar == nil || dob.calendar?.identifier == .gregorian {
                gregorianYear = dob.year
                gregorianMonth = dob.month
                gregorianDay = dob.day
            } else if let sourceCal = dob.calendar {
                let hasMonthAndDay = (dob.month != nil && dob.day != nil)
                let isYearOnly = (dob.month == nil && dob.day == nil)
                if hasMonthAndDay || isYearOnly {
                    // Use local noon to avoid midnight/DST boundary shifts when converting calendars,
                    // then extract Gregorian Y/M/D in the same timezone so UTC+ users never shift -1 day.
                    var noonComps = dob
                    noonComps.hour = 12
                    noonComps.minute = 0
                    noonComps.second = 0
                    if noonComps.isValidDate(in: sourceCal),
                       let resolvedDate = sourceCal.date(from: noonComps) {
                        var sameTzGregorian = Calendar(identifier: .gregorian)
                        sameTzGregorian.timeZone = dob.timeZone ?? sourceCal.timeZone
                        let parts = sameTzGregorian.dateComponents([.year, .month, .day], from: resolvedDate)
                        gregorianYear = parts.year
                        gregorianMonth = hasMonthAndDay ? parts.month : nil
                        gregorianDay = hasMonthAndDay ? parts.day : nil
                    } else {
                        gregorianYear = nil
                        gregorianMonth = nil
                        gregorianDay = nil
                    }
                } else {
                    gregorianYear = nil
                    gregorianMonth = nil
                    gregorianDay = nil
                }
            } else {
                gregorianYear = nil
                gregorianMonth = nil
                gregorianDay = nil
            }

            if let year = gregorianYear, (1900...2100).contains(year), year <= currentYear {
                if let month = gregorianMonth, let day = gregorianDay {
                    if (1...12).contains(month), (1...31).contains(day) {
                        var checkComps = DateComponents()
                        checkComps.calendar = utcGregorian
                        checkComps.timeZone = utcGregorian.timeZone
                        checkComps.year = year
                        checkComps.month = month
                        checkComps.day = day
                        if let resolvedUTC = utcGregorian.date(from: checkComps) {
                            let roundTrip = utcGregorian.dateComponents([.year, .month, .day], from: resolvedUTC)
                            let todayStart = utcGregorian.startOfDay(for: now)
                            if roundTrip.year == year, roundTrip.month == month, roundTrip.day == day,
                               resolvedUTC <= todayStart {
                                out["date_of_birth"] = String(
                                    format: "%04d-%02d-%02d",
                                    locale: posix,
                                    year,
                                    month,
                                    day
                                )
                                out["birth_year"] = String(year)
                            }
                        }
                    }
                } else if gregorianMonth == nil && gregorianDay == nil {
                    out["birth_year"] = String(year)
                }
            }
        }

        if let sex = biologicalSex {
            switch sex {
            case .female:
                out["biological_sex"] = "female"
            case .male:
                out["biological_sex"] = "male"
            case .other:
                out["biological_sex"] = "other"
            case .notSet:
                break
            @unknown default:
                break
            }
        }

        if let h = heightCm, h.isFinite, (50.0...250.0).contains(h) {
            out["height_cm"] = String(format: "%.1f", locale: posix, h)
        }

        if let rawTz = deviceTimeZoneIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTz.isEmpty,
           TimeZone(identifier: rawTz) != nil {
            out["device_timezone"] = rawTz
        }

        return out
    }

    private nonisolated static func readBiologicalSex(from healthStore: HKHealthStore) -> HKBiologicalSex? {
        guard let bioSex = try? healthStore.biologicalSex().biologicalSex,
              bioSex != .notSet else {
            return nil
        }
        return bioSex
    }

    /// Coalesces overlapping lifecycle triggers (such as `.task` + `scenePhase == .active`
    /// firing back-to-back on cold launch) so the 19-query HealthKit fan-out runs once.
    func refreshIfNeeded(
        healthStore: HKHealthStore,
        isAuthorized: Bool,
        minInterval: TimeInterval = 2.0
    ) {
        guard isAuthorized, HKHealthStore.isHealthDataAvailable() else { return }
        if isFetchInFlight { return }
        if Date().timeIntervalSince(lastRefreshCompletedAt) < minInterval { return }
        refresh(healthStore: healthStore, isAuthorized: isAuthorized)
    }

    func refresh(healthStore: HKHealthStore, isAuthorized: Bool) {
        guard isAuthorized, HKHealthStore.isHealthDataAvailable() else { return }

        if let age = Self.readChronologicalAgeYears(from: healthStore) {
            chronologicalAgeYears = age
        }
        if let sex = Self.readBiologicalSex(from: healthStore) {
            biologicalSex = sex
        }

        fetchTask?.cancel()
        let generation = fetchGuard.beginNext()
        let hadData = (heartRate != nil || sleep != nil || readiness != nil || energy != nil || cardioFitness != nil || overnightVitals != nil || gait != nil)
        let cache = self.cache
        let fetcher = self.fetcher
        isFetchInFlight = true

        fetchTask = Task { @MainActor in
            if !hadData {
                isLoading = true
            }
            defer {
                if fetchGuard.isCurrent(generation) {
                    isLoading = false
                    isFetchInFlight = false
                }
            }

            do {
                let snapshot = try await fetcher(healthStore)
                guard !Task.isCancelled, fetchGuard.isCurrent(generation) else { return }

                lastRefreshCompletedAt = Date()
                cache.saveAsync(snapshot)
                apply(snapshot, animated: UIApplication.shared.applicationState == .active)
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                // Preserve any existing cached snapshot rather than wiping the UI with empty
                // data if HealthKit is momentarily locked or returns a transient read error.
                DataDonorLogger.shared.log(
                    "Vitals refresh failed (preserving cached state) (\(DataDonorLogger.sanitizedErrorTag(error)))",
                    level: .debug)
            }
        }
    }

    internal func apply(_ snapshot: HealthVitalsSnapshot, animated: Bool) {
        let heartChanged = (heartRate != snapshot.heartRate)
        let sleepChanged = (sleep != snapshot.sleep)
        let recent7dSleepChanged = (recent7dSleep != snapshot.recent7dSleep)
        let readinessChanged = (readiness != snapshot.readiness)
        let energyChanged = (energy != snapshot.energy)
        let cardioChanged = (cardioFitness != snapshot.cardioFitness)
        let overnightChanged = (overnightVitals != snapshot.overnightVitals)
        let gaitChanged = (gait != snapshot.gait)
        let ageChanged = (chronologicalAgeYears != snapshot.chronologicalAgeYears)
        let incomingSex = snapshot.biologicalSexRawValue.flatMap { HKBiologicalSex(rawValue: $0) }
        let sexChanged = (biologicalSex != incomingSex)
        let currentBP = latestBloodPressure.map { BloodPressureReading(systolic: $0.systolic, diastolic: $0.diastolic) }
        let bpChanged = (currentBP != snapshot.latestBloodPressure)
        guard heartChanged || sleepChanged || recent7dSleepChanged || readinessChanged || energyChanged || cardioChanged || overnightChanged || gaitChanged || ageChanged || sexChanged || bpChanged else { return }

        let updates = {
            self.explorerMetricCache.removeAll()
            self.explorerEnergyCache.removeAll()
            self.explorerSleepCache.removeAll()
            self.explorerHeartRateCache.removeAll()
            if heartChanged { self.heartRate = snapshot.heartRate }
            if sleepChanged { self.sleep = snapshot.sleep }
            if recent7dSleepChanged { self.recent7dSleep = snapshot.recent7dSleep }
            if readinessChanged { self.readiness = snapshot.readiness }
            if energyChanged { self.energy = snapshot.energy }
            if cardioChanged { self.cardioFitness = snapshot.cardioFitness }
            if overnightChanged { self.overnightVitals = snapshot.overnightVitals }
            if gaitChanged { self.gait = snapshot.gait }
            if ageChanged { self.chronologicalAgeYears = snapshot.chronologicalAgeYears }
            if sexChanged { self.biologicalSex = incomingSex }
            if bpChanged { self.latestBloodPressure = snapshot.latestBloodPressure.map { ($0.systolic, $0.diastolic) } }
        }

        if animated {
            withAnimation(AppTheme.Animations.chartUpdate) {
                updates()
            }
        } else {
            updates()
        }
    }

    func cancel() {
        _ = fetchGuard.beginNext()
        fetchTask?.cancel()
        fetchTask = nil
        isFetchInFlight = false
        isLoading = false
    }

    // MARK: - Deduplicated HealthKit Queries

    private nonisolated static func isDatabaseInaccessible(_ error: Error) -> Bool {
        if let hkError = error as? HKError, hkError.code == .errorDatabaseInaccessible {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == HKErrorDomain &&
            nsError.code == HKError.Code.errorDatabaseInaccessible.rawValue
    }

    private nonisolated static func fetchAndCompute(healthStore: HKHealthStore) async throws -> HealthVitalsSnapshot {
        let now = Date()
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let start7d = calendar.date(byAdding: .day, value: -6, to: todayStart)
            ?? todayStart.addingTimeInterval(-6 * 86_400)
        let start24h = now.addingTimeInterval(-24 * 60 * 60)
        let start36h = now.addingTimeInterval(-36 * 60 * 60)
        let start14d = now.addingTimeInterval(-14 * 24 * 60 * 60)
        let start30d = now.addingTimeInterval(-30 * 24 * 60 * 60)

        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let msUnit = HKUnit.secondUnit(with: .milli)
        let celsiusUnit = HKUnit.degreeCelsius()
        let vo2Unit = HKUnit(from: "ml/(kg*min)")
        let countUnit = HKUnit.count()

        async let hr24h = queryQuantitySamples(
            healthStore: healthStore, identifier: .heartRate,
            start: start24h, end: now, unit: bpmUnit
        )
        async let rhr14d = queryQuantitySamples(
            healthStore: healthStore, identifier: .restingHeartRate,
            start: start14d, end: now, unit: bpmUnit
        )
        async let hrv14d = queryQuantitySamples(
            healthStore: healthStore, identifier: .heartRateVariabilitySDNN,
            start: start14d, end: now, unit: msUnit
        )
        let sleep7dQueryStart = start7d.addingTimeInterval(-36 * 60 * 60)
        async let sleep7d = querySleepSamples(
            healthStore: healthStore, start: sleep7dQueryStart, end: now
        )
        async let workouts36h = queryWorkouts(
            healthStore: healthStore, start: start36h, end: now
        )
        async let temp14d = queryWristTempSamples(
            healthStore: healthStore, start: start14d, end: now, unit: celsiusUnit
        )
        async let resp14d = queryOptionalQuantitySamples(
            healthStore: healthStore, identifier: .respiratoryRate,
            start: start14d, end: now, unit: bpmUnit
        )
        async let spo2_14d = queryOptionalQuantitySamples(
            healthStore: healthStore,
            descriptor: .oxygenSaturationPercent,
            start: start14d,
            end: now
        )
        async let breathing14d = queryBreathingDisturbanceSamples(
            healthStore: healthStore, start: start14d, end: now, unit: countUnit
        )
        async let basal7d = queryDailyCumulativeSum(
            healthStore: healthStore, identifier: .basalEnergyBurned,
            unit: .kilocalorie(), start: start7d, end: now
        )
        async let active7d = queryDailyCumulativeSum(
            healthStore: healthStore, identifier: .activeEnergyBurned,
            unit: .kilocalorie(), start: start7d, end: now
        )
        async let steps7d: [Date: Double] = (try? await queryDailyCumulativeSum(
            healthStore: healthStore, identifier: .stepCount,
            unit: countUnit, start: start7d, end: now
        )) ?? [:]
        async let vo2_30d = queryOptionalQuantitySamples(
            healthStore: healthStore, identifier: .vo2Max,
            start: start30d, end: now, unit: vo2Unit
        )
        async let hrr_30d = queryOptionalQuantitySamples(
            healthStore: healthStore, identifier: .heartRateRecoveryOneMinute,
            start: start30d, end: now, unit: bpmUnit
        )
        async let walkHR_30d = queryOptionalQuantitySamples(
            healthStore: healthStore, identifier: .walkingHeartRateAverage,
            start: start30d, end: now, unit: bpmUnit
        )
        async let walkSpeed30d = queryOptionalDailyDiscreteAverage(
            healthStore: healthStore,
            descriptor: .walkingSpeedMps,
            start: start30d,
            end: now
        )
        async let stepLen30d = queryOptionalDailyDiscreteAverage(
            healthStore: healthStore,
            descriptor: .walkingStepLengthCm,
            start: start30d,
            end: now
        )
        async let asym30d = queryOptionalDailyDiscreteAverage(
            healthStore: healthStore,
            descriptor: .walkingAsymmetryPercent,
            start: start30d,
            end: now
        )
        async let doubleSup30d = queryOptionalDailyDiscreteAverage(
            healthStore: healthStore,
            descriptor: .walkingDoubleSupportPercent,
            start: start30d,
            end: now
        )
        async let steadiness30d = queryOptionalQuantitySamples(
            healthStore: healthStore,
            descriptor: .appleWalkingSteadinessPercent,
            start: start30d,
            end: now
        )
        let start90d = now.addingTimeInterval(-90 * 24 * 60 * 60)
        async let latestHeightCm = queryLatestQuantityValue(
            healthStore: healthStore, identifier: .height, unit: .meterUnit(with: .centi)
        )
        async let latestWeightKg = queryLatestQuantityValue(
            healthStore: healthStore, identifier: .bodyMass, unit: .gramUnit(with: .kilo)
        )
        async let latestBMI = queryLatestQuantityValue(
            healthStore: healthStore, identifier: .bodyMassIndex, unit: countUnit
        )
        async let latestBodyFat = queryLatestQuantityValue(
            healthStore: healthStore, descriptor: .bodyFatPercent
        )
        async let latestBP = queryLatestBloodPressure(
            healthStore: healthStore, since: start90d
        )

        let rawBioSex = Self.readBiologicalSex(from: healthStore)
        let detectedAgeYears = Self.readChronologicalAgeYears(from: healthStore, now: now)
        let detectedSex: GaitBodyForm? = {
            guard let rawBioSex else { return nil }
            switch rawBioSex {
            case .female: return .female
            case .male: return .male
            default: return nil
            }
        }()

        let (hr, rhr, hrv, sleepAll7d, workouts, temp, resp, spo2) = try await (
            hr24h, rhr14d, hrv14d, sleep7d, workouts36h, temp14d, resp14d, spo2_14d
        )
        let (breathing, basal, active, steps, vo2, hrr, walkHR) = try await (
            breathing14d, basal7d, active7d, steps7d, vo2_30d, hrr_30d, walkHR_30d
        )
        let (walkSpeed, stepLen, asym, doubleSup, steadiness) = try await (
            walkSpeed30d, stepLen30d, asym30d, doubleSup30d, steadiness30d
        )
        let (heightCm, weightKg, bmiVal, bodyFatVal, bloodPressure) = await (
            latestHeightCm, latestWeightKg, latestBMI, latestBodyFat, latestBP
        )
        let bodyProfile = DetectedBodyProfile.fromHealthReadings(
            sex: detectedSex,
            heightCm: heightCm,
            weightKg: weightKg,
            bmi: bmiVal,
            bodyFatRaw: bodyFatVal
        )

        // Run bucketing, interval union-merging, and readiness scoring off the MainActor.
        return await Task.detached(priority: .userInitiated) {
            let hrPoints = hr.map { HeartRateSamplePoint(date: $0.date, bpm: $0.value) }
            let sleepRecent36h = sleepAll7d.filter { $0.endDate >= start36h }
            return HealthVitalsSnapshot.build(
                heartRate24h: hrPoints,
                workouts36h: workouts,
                rhr14d: rhr,
                hrv14d: hrv,
                sleep36h: sleepRecent36h,
                sleep7d: sleepAll7d,
                wristTemp14d: temp,
                respiratoryRate14d: resp,
                bloodOxygen14d: spo2,
                breathingDisturbances14d: breathing,
                dailyBasal7d: basal,
                dailyActive7d: active,
                dailySteps7d: steps,
                vo2Max30d: vo2,
                heartRateRecovery30d: hrr,
                walkingHeartRate30d: walkHR,
                walkingSpeed30d: walkSpeed,
                stepLength30d: stepLen,
                asymmetry30d: asym,
                doubleSupport30d: doubleSup,
                steadiness30d: steadiness,
                detectedBodyProfile: bodyProfile,
                chronologicalAgeYears: detectedAgeYears,
                biologicalSexRawValue: rawBioSex?.rawValue,
                latestBloodPressure: bloodPressure,
                windowEnd: now
            )
        }.value
    }

    private nonisolated static func queryLatestBloodPressure(
        healthStore: HKHealthStore,
        since: Date
    ) async -> BloodPressureReading? {
        if let correlated = await queryLatestBloodPressureCorrelation(healthStore: healthStore, since: since) {
            return correlated
        }

        // Fallback for standalone samples written outside an HKCorrelation:
        // only pair systolic & diastolic when their timestamps are within 60 seconds.
        let mmHgUnit = HKUnit.millimeterOfMercury()
        async let latestSys = queryLatestTimedQuantitySample(
            healthStore: healthStore, identifier: .bloodPressureSystolic, unit: mmHgUnit, since: since
        )
        async let latestDia = queryLatestTimedQuantitySample(
            healthStore: healthStore, identifier: .bloodPressureDiastolic, unit: mmHgUnit, since: since
        )
        let (sys, dia) = await (latestSys, latestDia)
        guard let sys, let dia,
              abs(sys.date.timeIntervalSince(dia.date)) <= 60.0,
              (60.0...260.0).contains(sys.value),
              (35.0...160.0).contains(dia.value),
              sys.value > dia.value else {
            return nil
        }
        return BloodPressureReading(systolic: sys.value, diastolic: dia.value)
    }

    private nonisolated static func queryLatestBloodPressureCorrelation(
        healthStore: HKHealthStore,
        since: Date
    ) async -> BloodPressureReading? {
        guard let correlationType = HKCorrelationType.correlationType(forIdentifier: .bloodPressure),
              let systolicType = HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic),
              let diastolicType = HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic) else {
            return nil
        }
        let mmHgUnit = HKUnit.millimeterOfMercury()
        let predicate = HKQuery.predicateForSamples(withStart: since, end: nil, options: .strictStartDate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.correlation(type: correlationType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)]
        )
        guard let correlations = try? await descriptor.result(for: healthStore) else { return nil }
        for correlation in correlations {
            guard let sysSample = correlation.objects(for: systolicType).first as? HKQuantitySample,
                  let diaSample = correlation.objects(for: diastolicType).first as? HKQuantitySample,
                  sysSample.quantity.is(compatibleWith: mmHgUnit),
                  diaSample.quantity.is(compatibleWith: mmHgUnit) else {
                continue
            }
            let sys = sysSample.quantity.doubleValue(for: mmHgUnit)
            let dia = diaSample.quantity.doubleValue(for: mmHgUnit)
            if sys.isFinite, dia.isFinite,
               (60.0...260.0).contains(sys),
               (35.0...160.0).contains(dia),
               sys > dia {
                return BloodPressureReading(systolic: sys, diastolic: dia)
            }
        }
        return nil
    }

    private nonisolated static func queryLatestTimedQuantitySample(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        since: Date? = nil
    ) async -> TimedQuantitySample? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = since.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        guard let sample = (try? await descriptor.result(for: healthStore))?.first,
              sample.quantity.is(compatibleWith: unit) else {
            return nil
        }
        let raw = sample.quantity.doubleValue(for: unit)
        guard raw.isFinite && raw > 0 else { return nil }
        return TimedQuantitySample(date: sample.endDate, value: raw)
    }

    internal nonisolated static func queryLatestQuantityValue(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        since: Date? = nil
    ) async -> Double? {
        await queryLatestTimedQuantitySample(
            healthStore: healthStore,
            identifier: identifier,
            unit: unit,
            since: since
        )?.value
    }

    private nonisolated static func queryLatestQuantityValue(
        healthStore: HKHealthStore,
        descriptor: HealthKitMetricDescriptor,
        since: Date? = nil
    ) async -> Double? {
        guard let raw = await queryLatestQuantityValue(
            healthStore: healthStore,
            identifier: descriptor.identifier,
            unit: descriptor.unit,
            since: since
        ) else {
            return nil
        }
        return descriptor.convertRawValue(raw)
    }

    private nonisolated static func queryBreathingDisturbanceSamples(
        healthStore: HKHealthStore,
        start: Date,
        end: Date,
        unit: HKUnit
    ) async throws -> [TimedQuantitySample] {
        if #available(iOS 18.0, *) {
            return try await queryOptionalQuantitySamples(
                healthStore: healthStore,
                identifier: .appleSleepingBreathingDisturbances,
                start: start,
                end: end,
                unit: unit
            )
        }
        return []
    }

    private nonisolated static func queryOptionalQuantitySamples(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        start: Date,
        end: Date,
        unit: HKUnit,
        boundaryScale: Double = 1.0
    ) async throws -> [TimedQuantitySample] {
        do {
            return try await queryQuantitySamples(
                healthStore: healthStore,
                identifier: identifier,
                start: start,
                end: end,
                unit: unit,
                boundaryScale: boundaryScale
            )
        } catch {
            if isDatabaseInaccessible(error) || error is CancellationError { throw error }
            return []
        }
    }

    private nonisolated static func queryOptionalQuantitySamples(
        healthStore: HKHealthStore,
        descriptor: HealthKitMetricDescriptor,
        start: Date,
        end: Date
    ) async throws -> [TimedQuantitySample] {
        try await queryOptionalQuantitySamples(
            healthStore: healthStore,
            identifier: descriptor.identifier,
            start: start,
            end: end,
            unit: descriptor.unit,
            boundaryScale: descriptor.boundaryScale
        )
    }

    /// Aggregates high-frequency per-bout metrics (such as 30-day walking speed, step length,
    /// asymmetry, and double support) inside `healthd` via `HKStatisticsCollectionQueryDescriptor`
    /// so XPC transfers at most 31 daily deduplicated points instead of tens of thousands of samples.
    private nonisolated static func queryOptionalDailyDiscreteAverage(
        healthStore: HKHealthStore,
        descriptor: HealthKitMetricDescriptor,
        start: Date,
        end: Date
    ) async throws -> [TimedQuantitySample] {
        guard let type = HKObjectType.quantityType(forIdentifier: descriptor.identifier) else { return [] }
        let anchorDate = Calendar.current.startOfDay(for: start)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: .discreteAverage,
            anchorDate: anchorDate,
            intervalComponents: DateComponents(day: 1)
        )
        do {
            let collection = try await query.result(for: healthStore)
            var points: [TimedQuantitySample] = []
            collection.enumerateStatistics(from: start, to: end) { stats, _ in
                if let avg = stats.averageQuantity(), let converted = descriptor.convert(quantity: avg) {
                    let clampedDate = min(end, max(start, stats.startDate.addingTimeInterval(12 * 3600)))
                    points.append(TimedQuantitySample(date: clampedDate, value: converted))
                }
            }
            return points
        } catch {
            if isDatabaseInaccessible(error) || error is CancellationError { throw error }
            return []
        }
    }

    private nonisolated static func queryDailyCumulativeSum(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit = .kilocalorie(),
        start: Date,
        end: Date
    ) async throws -> [Date: Double] {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return [:] }
        // Omit `.strictStartDate` so HealthKit proportionally splits cumulative samples that
        // straddle the leading midnight boundary of the 7-day window.
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await query.result(for: healthStore)
        var daily: [Date: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            if let value = stats.sumQuantity()?.doubleValue(for: unit), value.isFinite, value > 0 {
                daily[stats.startDate] = value
            }
        }
        return daily
    }

    private nonisolated static func queryWorkouts(
        healthStore: HKHealthStore,
        start: Date,
        end: Date
    ) async throws -> [HeartRateWorkoutWindow] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let activeEnergyType = HKQuantityType(.activeEnergyBurned)
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let workouts = try await query.result(for: healthStore)
        return workouts.compactMap { workout in
            guard workout.endDate > workout.startDate else { return nil }
            let descriptor = HeartRateWorkoutWindow.descriptor(for: workout.workoutActivityType)
            let durationMinutes = max(1, Int((workout.duration / 60.0).rounded()))
            let kcal = workout.statistics(for: activeEnergyType)?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())
                .rounded()
            return HeartRateWorkoutWindow(
                start: workout.startDate,
                end: workout.endDate,
                activityName: descriptor.name,
                symbolName: descriptor.symbol,
                durationMinutes: durationMinutes,
                activeKilocalories: kcal.map(Int.init),
                isWatchSource: workout.isAppleWatchSource
            )
        }
    }

    private nonisolated static func queryWristTempSamples(
        healthStore: HKHealthStore,
        start: Date,
        end: Date,
        unit: HKUnit
    ) async throws -> [TimedQuantitySample] {
        if #available(iOS 16.0, *) {
            return try await queryOptionalQuantitySamples(
                healthStore: healthStore,
                identifier: .appleSleepingWristTemperature,
                start: start,
                end: end,
                unit: unit
            )
        }
        return []
    }

    private nonisolated static func queryQuantitySamples(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        start: Date,
        end: Date,
        unit: HKUnit,
        boundaryScale: Double = 1.0
    ) async throws -> [TimedQuantitySample] {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let samples = try await query.result(for: healthStore)
        return samples.compactMap { sample in
            guard sample.quantity.is(compatibleWith: unit) else { return nil }
            return TimedQuantitySample(
                date: sample.startDate,
                value: sample.quantity.doubleValue(for: unit) * boundaryScale
            )
        }
    }

    private nonisolated static func querySleepSamples(
        healthStore: HKHealthStore,
        start: Date,
        end: Date
    ) async throws -> [RawSleepSample] {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let samples = try await query.result(for: healthStore)
        return samples.map { sample in
            RawSleepSample(
                startDate: sample.startDate,
                endDate: sample.endDate,
                categoryValue: sample.value,
                sourceKey: sample.sourceRevision.source.name,
                isWatchSource: sample.isAppleWatchSource
            )
        }
    }

    // MARK: - Multi-Scale Explorer & Period-over-Period Comparison Queries

    struct HeartRatePeriodComparisonSummary: Equatable, Sendable {
        let heartRate: ComparisonMetricSummary
        let restingHeartRateAverage: Double?
        let hrvAverage: Double?
        let sleepWindows: [HeartRateSleepWindow]
        let workouts: [HeartRateWorkoutWindow]
        let totalSleepSeconds: TimeInterval
        let averageSleepSecondsPerNight: TimeInterval?
        let sleepNightsCount: Int
        let comparisonAverageSleepSeconds: TimeInterval?
        let totalWorkoutSeconds: TimeInterval
        let averageWorkoutSecondsPerDay: TimeInterval?
        let workoutCount: Int
        let comparisonAverageWorkoutSeconds: TimeInterval?

        func workout(at date: Date) -> HeartRateWorkoutWindow? {
            workouts.first { date >= $0.start && date <= $0.end }
        }

        func sleepWindow(at date: Date) -> HeartRateSleepWindow? {
            sleepWindows.first { date >= $0.start && date <= $0.end }
        }

        private static func periodDayCount(
            start: Date,
            end: Date,
            queryEnd: Date,
            calendar: Calendar
        ) -> Int {
            let effectiveEnd = min(end, queryEnd)
            let startDay = calendar.startOfDay(for: start)
            let endDay = calendar.startOfDay(for: effectiveEnd)
            let diff = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
            let includesPartialEndDay = effectiveEnd.timeIntervalSince(endDay) > 60
            return max(1, diff + (includesPartialEndDay ? 1 : 0))
        }

        static func build(
            heartRate: ComparisonMetricSummary,
            restingHeartRateAverage: Double?,
            hrvAverage: Double?,
            primarySleepSamples: [RawSleepSample],
            comparisonSleepSamples: [RawSleepSample],
            primaryWorkouts: [HeartRateWorkoutWindow],
            comparisonWorkouts: [HeartRateWorkoutWindow],
            window: ResolvedPeriodWindow,
            calendar: Calendar = .current
        ) -> HeartRatePeriodComparisonSummary {
            let dedupedPrimaryWorkouts = HeartRate24hSummary.deduplicateAndClipWorkouts(
                primaryWorkouts,
                windowStart: window.primaryStart,
                windowEnd: window.primaryEnd
            )
            let totalWorkoutSec = Sleep24hSummary.mergeIntervals(
                dedupedPrimaryWorkouts.map { ($0.start, $0.end) }
            ).reduce(0.0) { $0 + max(0, $1.1.timeIntervalSince($1.0)) }

            let primaryDays = periodDayCount(
                start: window.primaryStart,
                end: window.primaryEnd,
                queryEnd: window.primaryQueryEnd,
                calendar: calendar
            )
            let avgWorkoutPerDay: TimeInterval? = window.scale == .day
                ? nil
                : (totalWorkoutSec / Double(primaryDays))

            var compAvgWorkoutSec: TimeInterval?
            if window.hasComparison, let cStart = window.comparisonStart, let cEnd = window.comparisonEnd {
                let dedupedComp = HeartRate24hSummary.deduplicateAndClipWorkouts(
                    comparisonWorkouts,
                    windowStart: cStart,
                    windowEnd: cEnd
                )
                let compTotal = Sleep24hSummary.mergeIntervals(
                    dedupedComp.map { ($0.start, $0.end) }
                ).reduce(0.0) { $0 + max(0, $1.1.timeIntervalSince($1.0)) }
                if window.scale == .day {
                    compAvgWorkoutSec = compTotal
                } else {
                    let compDays = periodDayCount(start: cStart, end: cEnd, queryEnd: cEnd, calendar: calendar)
                    compAvgWorkoutSec = compTotal / Double(compDays)
                }
            }

            if window.scale == .day {
                let sleepDay = Sleep24hSummary.build(
                    samples: primarySleepSamples,
                    windowEnd: window.primaryEnd
                )
                let clippedSleep = HeartRate24hSummary.clipSleepWindows(
                    HeartRateSleepWindow.windows(from: sleepDay.segments),
                    windowStart: window.primaryStart,
                    windowEnd: window.primaryEnd
                )
                let totalSleepSec = clippedSleep.reduce(0.0) { $0 + $1.asleepSeconds }

                var compSleepSec: TimeInterval?
                if window.hasComparison, let cStart = window.comparisonStart, let cEnd = window.comparisonEnd {
                    let compDay = Sleep24hSummary.build(
                        samples: comparisonSleepSamples,
                        windowEnd: cEnd
                    )
                    let clippedComp = HeartRate24hSummary.clipSleepWindows(
                        HeartRateSleepWindow.windows(from: compDay.segments),
                        windowStart: cStart,
                        windowEnd: cEnd
                    )
                    let sec = clippedComp.reduce(0.0) { $0 + $1.asleepSeconds }
                    if sec > 0 { compSleepSec = sec }
                }

                return HeartRatePeriodComparisonSummary(
                    heartRate: heartRate,
                    restingHeartRateAverage: restingHeartRateAverage,
                    hrvAverage: hrvAverage,
                    sleepWindows: clippedSleep,
                    workouts: dedupedPrimaryWorkouts,
                    totalSleepSeconds: totalSleepSec,
                    averageSleepSecondsPerNight: totalSleepSec > 0 ? totalSleepSec : nil,
                    sleepNightsCount: totalSleepSec > 0 ? 1 : 0,
                    comparisonAverageSleepSeconds: compSleepSec,
                    totalWorkoutSeconds: totalWorkoutSec,
                    averageWorkoutSecondsPerDay: nil,
                    workoutCount: dedupedPrimaryWorkouts.count,
                    comparisonAverageWorkoutSeconds: compAvgWorkoutSec
                )
            } else {
                let sleepComp = SleepPeriodComparisonSummary.build(
                    primarySamples: primarySleepSamples,
                    comparisonSamples: comparisonSleepSamples,
                    window: window,
                    calendar: calendar
                )
                let nights = sleepComp.buckets.reduce(0) { $0 + $1.recordedNights }
                let avgSleepSec = sleepComp.averageAsleepSeconds
                let totalSleepSec = (avgSleepSec ?? 0) * Double(nights)
                let compAvgSleepSec = sleepComp.comparisonAverageAsleepSeconds

                return HeartRatePeriodComparisonSummary(
                    heartRate: heartRate,
                    restingHeartRateAverage: restingHeartRateAverage,
                    hrvAverage: hrvAverage,
                    sleepWindows: [],
                    workouts: dedupedPrimaryWorkouts,
                    totalSleepSeconds: totalSleepSec,
                    averageSleepSecondsPerNight: avgSleepSec,
                    sleepNightsCount: nights,
                    comparisonAverageSleepSeconds: compAvgSleepSec,
                    totalWorkoutSeconds: totalWorkoutSec,
                    averageWorkoutSecondsPerDay: avgWorkoutPerDay,
                    workoutCount: dedupedPrimaryWorkouts.count,
                    comparisonAverageWorkoutSeconds: compAvgWorkoutSec
                )
            }
        }
    }

    private var explorerHeartRateCache: [String: HeartRatePeriodComparisonSummary] = [:]

    private static func explorerKey(_ prefix: String, window: ResolvedPeriodWindow) -> String {
        "\(prefix)|\(window.scale.rawValue)|\(window.periodOffset)|\(window.comparisonMode.rawValue)|\(Int(window.primaryStart.timeIntervalSince1970))"
    }

    func loadCardioComparison(
        healthStore: HKHealthStore,
        metric: CardioMetricKind,
        window: ResolvedPeriodWindow
    ) async -> ComparisonMetricSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("cardio.\(metric.rawValue)", window: window)
        if let cached = explorerMetricCache[key] { return cached }

        let identifier: HKQuantityTypeIdentifier
        let unit: HKUnit
        let pad: Double
        let defRange: ClosedRange<Double>
        switch metric {
        case .vo2Max:
            identifier = .vo2Max
            unit = HKUnit(from: "ml/(kg*min)")
            pad = 4
            defRange = 25...60
        case .heartRateRecovery:
            identifier = .heartRateRecoveryOneMinute
            unit = HKUnit.count().unitDivided(by: .minute())
            pad = 5
            defRange = 10...55
        case .walkingHeartRate:
            identifier = .walkingHeartRateAverage
            unit = HKUnit.count().unitDivided(by: .minute())
            pad = 5
            defRange = 70...120
        }

        let built = await Self.fetchDiscreteComparison(
            healthStore: healthStore,
            identifier: identifier,
            unit: unit,
            window: window,
            stepPadding: pad,
            defaultRange: defRange
        )
        guard !Task.isCancelled else { return nil }
        explorerMetricCache[key] = built
        return built
    }

    func loadOvernightComparison(
        healthStore: HKHealthStore,
        kind: OvernightVitalKind,
        window: ResolvedPeriodWindow
    ) async -> ComparisonMetricSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("overnight.\(kind.rawValue)", window: window)
        if let cached = explorerMetricCache[key] { return cached }

        let built: ComparisonMetricSummary
        switch kind {
        case .wristTemp:
            if #available(iOS 16.0, *) {
                built = await Self.fetchDiscreteComparison(
                    healthStore: healthStore,
                    identifier: .appleSleepingWristTemperature,
                    unit: .degreeCelsius(),
                    window: window,
                    stepPadding: 0.25,
                    defaultRange: -1.0...1.0,
                    relativeToSharedBaseline: true
                )
            } else {
                return nil
            }
        case .respiratoryRate:
            built = await Self.fetchDiscreteComparison(
                healthStore: healthStore,
                identifier: .respiratoryRate,
                unit: HKUnit.count().unitDivided(by: .minute()),
                window: window,
                stepPadding: 2.0,
                defaultRange: 10...22
            )
        case .bloodOxygen:
            let descriptor = HealthKitMetricDescriptor.oxygenSaturationPercent
            built = await Self.fetchDiscreteComparison(
                healthStore: healthStore,
                identifier: descriptor.identifier,
                unit: descriptor.unit,
                window: window,
                stepPadding: 2.0,
                defaultRange: 92...100,
                valueTransform: { descriptor.convertRawValue($0) }
            )
        case .breathingDisturbances:
            if #available(iOS 18.0, *) {
                built = await Self.fetchDiscreteComparison(
                    healthStore: healthStore,
                    identifier: .appleSleepingBreathingDisturbances,
                    unit: .count(),
                    window: window,
                    stepPadding: 2.0,
                    defaultRange: 0...12,
                    allowZero: true,
                    includeZeroFloor: true
                )
            } else {
                return nil
            }
        }

        guard !Task.isCancelled else { return nil }
        explorerMetricCache[key] = built
        return built
    }

    func loadGaitComparison(
        healthStore: HKHealthStore,
        kind: GaitMetricKind,
        window: ResolvedPeriodWindow
    ) async -> ComparisonMetricSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("gait.\(kind.rawValue)", window: window)
        if let cached = explorerMetricCache[key] { return cached }

        let descriptor: HealthKitMetricDescriptor
        let pad: Double
        let defRange: ClosedRange<Double>
        var allowZero = false
        var zeroFloor = false

        switch kind {
        case .speed:
            descriptor = .walkingSpeedMps
            pad = 0.15
            defRange = 0.8...1.8
        case .stepLength:
            descriptor = .walkingStepLengthCm
            pad = 5.0
            defRange = 45...90
        case .asymmetry:
            descriptor = .walkingAsymmetryPercent
            pad = 1.0
            defRange = 0...10
            allowZero = true
            zeroFloor = true
        case .doubleSupport:
            descriptor = .walkingDoubleSupportPercent
            pad = 2.0
            defRange = 20...40
        case .steadiness:
            descriptor = .appleWalkingSteadinessPercent
            pad = 5.0
            defRange = 50...100
        }

        let built = await Self.fetchDiscreteComparison(
            healthStore: healthStore,
            identifier: descriptor.identifier,
            unit: descriptor.unit,
            window: window,
            stepPadding: pad,
            defaultRange: defRange,
            allowZero: allowZero,
            includeZeroFloor: zeroFloor,
            valueTransform: { descriptor.convertRawValue($0) }
        )
        guard !Task.isCancelled else { return nil }
        explorerMetricCache[key] = built
        return built
    }

    func loadHeartRateComparison(
        healthStore: HKHealthStore,
        window: ResolvedPeriodWindow
    ) async -> HeartRatePeriodComparisonSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("heartRate", window: window)
        if let cached = explorerHeartRateCache[key] { return cached }

        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let msUnit = HKUnit.secondUnit(with: .milli)
        let pSleepStart = window.primaryStart.addingTimeInterval(-12 * 3600)
        let pSleepEnd = window.primaryQueryEnd

        async let hrComp = Self.fetchDiscreteComparison(
            healthStore: healthStore,
            identifier: .heartRate,
            unit: bpmUnit,
            window: window,
            includeMinMax: true,
            stepPadding: 10,
            defaultRange: 50...130
        )
        async let rhrAvg = Self.queryWindowScalarAverage(
            healthStore: healthStore,
            identifier: .restingHeartRate,
            start: window.primaryStart,
            end: window.primaryQueryEnd,
            unit: bpmUnit
        )
        async let hrvAvg = Self.queryWindowScalarAverage(
            healthStore: healthStore,
            identifier: .heartRateVariabilitySDNN,
            start: window.primaryStart,
            end: window.primaryQueryEnd,
            unit: msUnit
        )
        async let pSleep: [RawSleepSample] = (try? await Self.querySleepSamples(
            healthStore: healthStore,
            start: pSleepStart,
            end: pSleepEnd
        )) ?? []
        async let pWorkouts: [HeartRateWorkoutWindow] = (try? await Self.queryWorkouts(
            healthStore: healthStore,
            start: window.primaryStart,
            end: window.primaryQueryEnd
        )) ?? []
        async let cSleep: [RawSleepSample] = {
            guard window.hasComparison, let cStart = window.comparisonStart, let cEnd = window.comparisonEnd else {
                return []
            }
            return (try? await Self.querySleepSamples(
                healthStore: healthStore,
                start: cStart.addingTimeInterval(-12 * 3600),
                end: cEnd
            )) ?? []
        }()
        async let cWorkouts: [HeartRateWorkoutWindow] = {
            guard window.hasComparison, let cStart = window.comparisonStart, let cEnd = window.comparisonEnd else {
                return []
            }
            return (try? await Self.queryWorkouts(
                healthStore: healthStore,
                start: cStart,
                end: cEnd
            )) ?? []
        }()

        let (hr, rhr, hrv, ps, pw, cs, cw) = await (hrComp, rhrAvg, hrvAvg, pSleep, pWorkouts, cSleep, cWorkouts)
        guard !Task.isCancelled else { return nil }
        let summary = await Task.detached(priority: .userInitiated) {
            HeartRatePeriodComparisonSummary.build(
                heartRate: hr,
                restingHeartRateAverage: rhr,
                hrvAverage: hrv,
                primarySleepSamples: ps,
                comparisonSleepSamples: cs,
                primaryWorkouts: pw,
                comparisonWorkouts: cw,
                window: window
            )
        }.value
        guard !Task.isCancelled else { return nil }
        explorerHeartRateCache[key] = summary
        return summary
    }

    func loadEnergyComparison(
        healthStore: HKHealthStore,
        window: ResolvedPeriodWindow
    ) async -> EnergyPeriodComparisonSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("energy", window: window)
        if let cached = explorerEnergyCache[key] { return cached }

        let interval: DateComponents = window.scale == .day
            ? DateComponents(hour: 1)
            : DateComponents(day: 1)

        async let pBasal = Self.queryCumulativeBuckets(
            healthStore: healthStore,
            identifier: .basalEnergyBurned,
            start: window.primaryStart,
            end: window.primaryQueryEnd,
            windowEnd: window.primaryEnd,
            interval: interval
        )
        async let pActive = Self.queryCumulativeBuckets(
            healthStore: healthStore,
            identifier: .activeEnergyBurned,
            start: window.primaryStart,
            end: window.primaryQueryEnd,
            windowEnd: window.primaryEnd,
            interval: interval
        )
        async let pSteps = Self.queryCumulativeBuckets(
            healthStore: healthStore,
            identifier: .stepCount,
            unit: .count(),
            start: window.primaryStart,
            end: window.primaryQueryEnd,
            windowEnd: window.primaryEnd,
            interval: interval
        )
        async let cBasal: [Date: Double] = {
            guard let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison else {
                return [:]
            }
            return await Self.queryCumulativeBuckets(
                healthStore: healthStore,
                identifier: .basalEnergyBurned,
                start: cStart,
                end: cEnd,
                windowEnd: cEnd,
                interval: interval
            )
        }()
        async let cActive: [Date: Double] = {
            guard let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison else {
                return [:]
            }
            return await Self.queryCumulativeBuckets(
                healthStore: healthStore,
                identifier: .activeEnergyBurned,
                start: cStart,
                end: cEnd,
                windowEnd: cEnd,
                interval: interval
            )
        }()

        let (pb, pa, ps, cb, ca) = await (pBasal, pActive, pSteps, cBasal, cActive)
        guard !Task.isCancelled else { return nil }

        let built = await Task.detached(priority: .userInitiated) {
            EnergyPeriodComparisonSummary.build(
                primaryBasal: pb,
                primaryActive: pa,
                primarySteps: ps,
                comparisonBasal: cb,
                comparisonActive: ca,
                window: window,
                now: Date()
            )
        }.value
        guard !Task.isCancelled else { return nil }
        explorerEnergyCache[key] = built
        return built
    }

    func loadSleepComparison(
        healthStore: HKHealthStore,
        window: ResolvedPeriodWindow
    ) async -> SleepPeriodComparisonSummary? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let key = Self.explorerKey("sleep", window: window)
        if let cached = explorerSleepCache[key] { return cached }

        // Lead query start by 12 hours so pre-midnight sleep (e.g. 21:00 prior evening)
        // belonging to the first wake-morning of the window is included.
        let pQueryStart = window.primaryStart.addingTimeInterval(-12 * 3600)
        let pQueryEnd = window.scale == .day && window.periodOffset < 0
            ? window.primaryStart.addingTimeInterval(18 * 3600)
            : window.primaryQueryEnd

        async let pSamples: [RawSleepSample] = (try? await Self.querySleepSamples(
            healthStore: healthStore,
            start: pQueryStart,
            end: pQueryEnd
        )) ?? []

        async let cSamples: [RawSleepSample] = {
            guard let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison else {
                return []
            }
            let cs = cStart.addingTimeInterval(-12 * 3600)
            let ce = window.scale == .day
                ? cStart.addingTimeInterval(18 * 3600)
                : cEnd
            return (try? await Self.querySleepSamples(healthStore: healthStore, start: cs, end: ce)) ?? []
        }()

        let (ps, cs) = await (pSamples, cSamples)
        guard !Task.isCancelled else { return nil }

        let built = await Task.detached(priority: .userInitiated) {
            SleepPeriodComparisonSummary.build(
                primarySamples: ps,
                comparisonSamples: cs,
                window: window
            )
        }.value
        guard !Task.isCancelled else { return nil }
        explorerSleepCache[key] = built
        return built
    }

    // MARK: - Low-Level Multi-Scale Statistics Collection Helpers

    private nonisolated static func fetchDiscreteComparison(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        window: ResolvedPeriodWindow,
        includeMinMax: Bool = false,
        stepPadding: Double,
        defaultRange: ClosedRange<Double>,
        allowZero: Bool = false,
        includeZeroFloor: Bool = false,
        relativeToSharedBaseline: Bool = false,
        valueTransform: @Sendable @escaping (Double) -> Double = { $0 }
    ) async -> ComparisonMetricSummary {
        async let primaryRaw = queryDiscreteBuckets(
            healthStore: healthStore,
            identifier: identifier,
            unit: unit,
            windowStart: window.primaryStart,
            queryEnd: window.primaryQueryEnd,
            windowEnd: window.primaryEnd,
            scale: window.scale,
            includeMinMax: includeMinMax,
            allowZero: allowZero,
            valueTransform: valueTransform
        )
        async let compRaw: [TimeSeriesBucketPoint] = {
            guard let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison else {
                return []
            }
            return await queryDiscreteBuckets(
                healthStore: healthStore,
                identifier: identifier,
                unit: unit,
                windowStart: cStart,
                queryEnd: cEnd,
                windowEnd: cEnd,
                scale: window.scale,
                includeMinMax: includeMinMax,
                allowZero: allowZero,
                valueTransform: valueTransform
            )
        }()

        let (pRaw, cRaw) = await (primaryRaw, compRaw)

        return await Task.detached(priority: .userInitiated) {
            let calendar = Calendar.current
            let primaryPoints: [TimeSeriesBucketPoint]
            let rawCompUnaligned: [TimeSeriesBucketPoint]

            if relativeToSharedBaseline {
                let allValues = (pRaw + cRaw).map(\.value)
                if let ref = allValues.isEmpty ? nil : (allValues.reduce(0, +) / Double(allValues.count)) {
                    let shift: (TimeSeriesBucketPoint) -> TimeSeriesBucketPoint = {
                        TimeSeriesBucketPoint(
                            date: $0.date,
                            originalDate: $0.originalDate,
                            value: $0.value - ref,
                            minValue: $0.minValue.map { $0 - ref },
                            maxValue: $0.maxValue.map { $0 - ref },
                            sampleCount: $0.sampleCount
                        )
                    }
                    primaryPoints = pRaw.map(shift)
                    rawCompUnaligned = cRaw.map(shift)
                } else {
                    primaryPoints = []
                    rawCompUnaligned = []
                }
            } else {
                primaryPoints = pRaw
                rawCompUnaligned = cRaw
            }

            let alignedComp = window.alignComparisonPoints(rawCompUnaligned, calendar: calendar, sourceDate: \.originalDate) { pt, aligned in
                TimeSeriesBucketPoint(
                    date: aligned,
                    originalDate: pt.originalDate,
                    value: pt.value,
                    minValue: pt.minValue,
                    maxValue: pt.maxValue,
                    secondaryValue: pt.secondaryValue,
                    sampleCount: pt.sampleCount
                )
            }

            return ComparisonMetricSummary.finalize(
                window: window,
                primaryPoints: primaryPoints,
                rawComparisonUnaligned: rawCompUnaligned,
                alignedComparisonPoints: alignedComp,
                stepPadding: stepPadding,
                defaultRange: defaultRange,
                includeZeroFloor: includeZeroFloor,
                allowNegative: relativeToSharedBaseline
            )
        }.value
    }

    private nonisolated static func queryDiscreteBuckets(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        windowStart: Date,
        queryEnd: Date,
        windowEnd: Date,
        scale: ChartTimeScale,
        includeMinMax: Bool,
        allowZero: Bool,
        valueTransform: @Sendable @escaping (Double) -> Double
    ) async -> [TimeSeriesBucketPoint] {
        guard queryEnd > windowStart,
              let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return []
        }

        let calendar = Calendar.current
        let anchorDate: Date
        if scale == .year {
            anchorDate = calendar.date(from: calendar.dateComponents([.year, .month], from: windowStart))
                ?? calendar.startOfDay(for: windowStart)
        } else {
            anchorDate = calendar.startOfDay(for: windowStart)
        }

        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: queryEnd, options: .strictStartDate)
        let options: HKStatisticsOptions = includeMinMax
            ? [.discreteAverage, .discreteMin, .discreteMax]
            : .discreteAverage
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: options,
            anchorDate: anchorDate,
            intervalComponents: scale.bucketIntervalComponents
        )
        guard let collection = try? await query.result(for: healthStore) else { return [] }

        var points: [TimeSeriesBucketPoint] = []
        let enumEnd = max(windowStart, queryEnd.addingTimeInterval(-0.001))
        collection.enumerateStatistics(from: windowStart, to: enumEnd) { stats, _ in
            guard stats.startDate >= windowStart, stats.startDate < windowEnd,
                  let avgQ = stats.averageQuantity(), avgQ.is(compatibleWith: unit) else {
                return
            }
            let val = valueTransform(avgQ.doubleValue(for: unit))
            guard val.isFinite, (allowZero ? val >= 0 : val > 0) else { return }

            let lo = includeMinMax
                ? stats.minimumQuantity().flatMap { $0.is(compatibleWith: unit) ? valueTransform($0.doubleValue(for: unit)) : nil }
                : nil
            let hi = includeMinMax
                ? stats.maximumQuantity().flatMap { $0.is(compatibleWith: unit) ? valueTransform($0.doubleValue(for: unit)) : nil }
                : nil

            let plotDate = ComparisonMetricSummary.bucketPlotDate(
                bucketStart: stats.startDate,
                scale: scale,
                windowStart: windowStart,
                windowEnd: windowEnd
            )
            points.append(TimeSeriesBucketPoint(
                date: plotDate,
                originalDate: plotDate,
                value: val,
                minValue: lo,
                maxValue: hi,
                sampleCount: 1
            ))
        }
        return points
    }

    private nonisolated static func queryCumulativeBuckets(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit = .kilocalorie(),
        start: Date,
        end: Date,
        windowEnd: Date,
        interval: DateComponents
    ) async -> [Date: Double] {
        guard end > start,
              let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return [:]
        }
        let anchorDate = Calendar.current.startOfDay(for: start)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: .cumulativeSum,
            anchorDate: anchorDate,
            intervalComponents: interval
        )
        guard let collection = try? await query.result(for: healthStore) else { return [:] }

        var buckets: [Date: Double] = [:]
        let enumEnd = max(start, end.addingTimeInterval(-0.001))
        collection.enumerateStatistics(from: start, to: enumEnd) { stats, _ in
            guard stats.startDate >= start, stats.startDate < windowEnd,
                  let value = stats.sumQuantity()?.doubleValue(for: unit),
                  value.isFinite, value > 0 else {
                return
            }
            buckets[stats.startDate] = value
        }
        return buckets
    }

    private nonisolated static func queryWindowScalarAverage(
        healthStore: HKHealthStore,
        identifier: HKQuantityTypeIdentifier,
        start: Date,
        end: Date,
        unit: HKUnit
    ) async -> Double? {
        guard end > start,
              let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: .discreteAverage
        )
        guard let stats = try? await query.result(for: healthStore) else { return nil }
        return stats.averageQuantity().flatMap {
            $0.is(compatibleWith: unit) ? $0.doubleValue(for: unit) : nil
        }
    }
}
