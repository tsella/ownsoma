import Foundation

/// Selectable dashboard aggregation horizons matching Apple Health conventions (`D / W / M / Y`).
enum ChartTimeScale: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable, Codable {
    case day = "D"
    case week = "W"
    case month = "M"
    case year = "Y"

    var id: String { rawValue }

    var shortLabel: String { rawValue }

    var fullName: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        }
    }

    var sequentialComparisonTitle: String {
        switch self {
        case .day: return "Day over Day"
        case .week: return "Week over Week"
        case .month: return "Month over Month"
        case .year: return "Year over Year"
        }
    }

    var sequentialShortBadge: String {
        switch self {
        case .day: return "DoD"
        case .week: return "WoW"
        case .month: return "MoM"
        case .year: return "YoY"
        }
    }

    var supportsSamePeriodLastYear: Bool {
        self != .year
    }

    /// Bucket calendar step component corresponding to `bucketIntervalComponents`.
    var bucketCalendarStep: Calendar.Component {
        switch self {
        case .day: return .hour
        case .week, .month: return .day
        case .year: return .month
        }
    }

    /// HealthKit statistics bucket interval used for this horizon.
    var bucketIntervalComponents: DateComponents {
        switch self {
        case .day: return DateComponents(hour: 1)
        case .week, .month: return DateComponents(day: 1)
        case .year: return DateComponents(month: 1)
        }
    }
}

/// Period-over-period comparison overlay selection.
enum PeriodComparisonMode: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable, Codable {
    case off
    case previousPeriod
    case samePeriodLastYear

    var id: String { rawValue }

    /// Normalizes `.samePeriodLastYear` to `.previousPeriod` when viewing `.year` (both are YoY).
    func normalized(for scale: ChartTimeScale) -> PeriodComparisonMode {
        if self == .samePeriodLastYear && !scale.supportsSamePeriodLastYear {
            return .previousPeriod
        }
        return self
    }

    func badgeLabel(for scale: ChartTimeScale) -> String {
        switch normalized(for: scale) {
        case .off:
            return "Compare"
        case .previousPeriod:
            return scale.sequentialShortBadge
        case .samePeriodLastYear:
            return "vs 1y ago"
        }
    }

    func menuTitle(for scale: ChartTimeScale) -> String {
        switch self {
        case .off:
            return "No Comparison"
        case .previousPeriod:
            return scale.sequentialComparisonTitle
        case .samePeriodLastYear:
            return "Same Period Last Year"
        }
    }
}

/// Concrete primary `[primaryStart, primaryEnd)` and optional comparison `[comparisonStart, comparisonEnd)`
/// windows resolved for a `(scale, periodOffset, comparisonMode)` tuple, with deterministic X-axis alignment.
struct ResolvedPeriodWindow: Equatable, Sendable {
    let scale: ChartTimeScale
    /// `0` = current/latest window, `-1` = previous day / week / calendar month / calendar year, etc.
    let periodOffset: Int
    let comparisonMode: PeriodComparisonMode
    let primaryStart: Date
    let primaryEnd: Date
    let primaryQueryEnd: Date
    let primaryLabel: String
    let primaryShortLabel: String
    let comparisonStart: Date?
    let comparisonEnd: Date?
    let comparisonLabel: String?
    let comparisonShortLabel: String?

    var xAxisDomain: ClosedRange<Date> {
        let safeEnd = primaryEnd > primaryStart ? primaryEnd : primaryStart.addingTimeInterval(3600)
        return primaryStart...safeEnd
    }

    var hasComparison: Bool {
        comparisonMode != .off && comparisonStart != nil && comparisonEnd != nil
    }

    static func resolve(
        scale: ChartTimeScale,
        periodOffset rawOffset: Int,
        comparison rawComparison: PeriodComparisonMode,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ResolvedPeriodWindow {
        let offset = min(0, rawOffset)
        let mode = rawComparison.normalized(for: scale)
        let todayStart = calendar.startOfDay(for: now)

        let pStart: Date
        let pEnd: Date
        let pQueryEnd: Date
        let pLabel: String
        let pShort: String

        switch scale {
        case .day:
            let dayStart = calendar.date(byAdding: .day, value: offset, to: todayStart)
                ?? todayStart.addingTimeInterval(Double(offset) * 86_400)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
                ?? dayStart.addingTimeInterval(86_400)
            pStart = dayStart
            pEnd = nextDay
            pQueryEnd = offset == 0 ? min(now, nextDay) : nextDay
            if offset == 0 {
                pLabel = "Today"
                pShort = "Today"
            } else if offset == -1 {
                let dStr = Self.formatMonthDay(dayStart, now: now, calendar: calendar)
                pLabel = "Yesterday · \(dStr)"
                pShort = "Yesterday"
            } else {
                let dStr = Self.formatMonthDay(dayStart, now: now, calendar: calendar)
                pLabel = dStr
                pShort = dStr
            }

        case .week:
            let endDay = calendar.date(byAdding: .day, value: offset * 7, to: todayStart)
                ?? todayStart.addingTimeInterval(Double(offset * 7) * 86_400)
            let startDay = calendar.date(byAdding: .day, value: -6, to: endDay)
                ?? endDay.addingTimeInterval(-6 * 86_400)
            let afterEndDay = calendar.date(byAdding: .day, value: 1, to: endDay)
                ?? endDay.addingTimeInterval(86_400)
            pStart = startDay
            pEnd = afterEndDay
            pQueryEnd = offset == 0 ? min(now, afterEndDay) : afterEndDay
            let rangeStr = Self.formatDayRange(start: startDay, inclusiveEnd: endDay, now: now, calendar: calendar)
            if offset == 0 {
                pLabel = "Last 7 Days"
                pShort = "7d"
            } else if offset == -1 {
                pLabel = "Last Week · \(rangeStr)"
                pShort = "Last Wk"
            } else {
                pLabel = rangeStr
                pShort = rangeStr
            }

        case .month:
            if offset == 0 {
                let startDay = calendar.date(byAdding: .day, value: -29, to: todayStart)
                    ?? todayStart.addingTimeInterval(-29 * 86_400)
                let afterToday = calendar.date(byAdding: .day, value: 1, to: todayStart)
                    ?? todayStart.addingTimeInterval(86_400)
                pStart = startDay
                pEnd = afterToday
                pQueryEnd = min(now, afterToday)
                pLabel = "Last 30 Days"
                pShort = "30d"
            } else {
                let currentMonthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: todayStart))
                    ?? todayStart
                let monthStart = calendar.date(byAdding: .month, value: offset, to: currentMonthStart)
                    ?? currentMonthStart.addingTimeInterval(Double(offset) * 30 * 86_400)
                let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart)
                    ?? monthStart.addingTimeInterval(30 * 86_400)
                pStart = monthStart
                pEnd = monthEnd
                pQueryEnd = monthEnd
                let mStr = Self.formatMonthYear(monthStart, calendar: calendar)
                if offset == -1 {
                    pLabel = "Last Month · \(mStr)"
                    pShort = mStr
                } else {
                    pLabel = mStr
                    pShort = mStr
                }
            }

        case .year:
            if offset == 0 {
                let currentMonthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: todayStart))
                    ?? todayStart
                let startMonth = calendar.date(byAdding: .month, value: -11, to: currentMonthStart)
                    ?? currentMonthStart.addingTimeInterval(-335 * 86_400)
                let endMonth = calendar.date(byAdding: .month, value: 1, to: currentMonthStart)
                    ?? todayStart.addingTimeInterval(86_400)
                pStart = startMonth
                pEnd = endMonth
                pQueryEnd = min(now, endMonth)
                pLabel = "Last 12 Months"
                pShort = "12m"
            } else {
                let currentYearStart = calendar.date(from: calendar.dateComponents([.year], from: todayStart))
                    ?? todayStart
                let yearStart = calendar.date(byAdding: .year, value: offset, to: currentYearStart)
                    ?? currentYearStart.addingTimeInterval(Double(offset) * 365 * 86_400)
                let yearEnd = calendar.date(byAdding: .year, value: 1, to: yearStart)
                    ?? yearStart.addingTimeInterval(365 * 86_400)
                pStart = yearStart
                pEnd = yearEnd
                pQueryEnd = yearEnd
                let yr = calendar.component(.year, from: yearStart)
                pLabel = "\(yr)"
                pShort = "\(yr)"
            }
        }

        // Resolve optional comparison window
        var cStart: Date?
        var cEnd: Date?
        var cLabel: String?
        var cShort: String?

        switch mode {
        case .off:
            break

        case .previousPeriod:
            switch scale {
            case .day:
                let s = calendar.date(byAdding: .day, value: -1, to: pStart) ?? pStart.addingTimeInterval(-86_400)
                cStart = s
                cEnd = pStart
                let dStr = Self.formatMonthDay(s, now: now, calendar: calendar)
                cLabel = offset == 0 ? "Yesterday (\(dStr))" : dStr
                cShort = offset == 0 ? "Yesterday" : dStr

            case .week:
                let s = calendar.date(byAdding: .day, value: -7, to: pStart) ?? pStart.addingTimeInterval(-7 * 86_400)
                let incEnd = calendar.date(byAdding: .day, value: -1, to: pStart) ?? pStart.addingTimeInterval(-86_400)
                cStart = s
                cEnd = pStart
                let rStr = Self.formatDayRange(start: s, inclusiveEnd: incEnd, now: now, calendar: calendar)
                cLabel = offset == 0 ? "Prior 7d (\(rStr))" : rStr
                cShort = offset == 0 ? "Prior 7d" : rStr

            case .month:
                if offset == 0 {
                    let s = calendar.date(byAdding: .day, value: -30, to: pStart) ?? pStart.addingTimeInterval(-30 * 86_400)
                    cStart = s
                    cEnd = pStart
                    cLabel = "Prior 30 Days"
                    cShort = "Prior 30d"
                } else {
                    let s = calendar.date(byAdding: .month, value: -1, to: pStart) ?? pStart.addingTimeInterval(-30 * 86_400)
                    cStart = s
                    cEnd = pStart
                    let mStr = Self.formatMonthYear(s, calendar: calendar)
                    cLabel = mStr
                    cShort = mStr
                }

            case .year:
                let s = calendar.date(byAdding: .year, value: -1, to: pStart) ?? pStart.addingTimeInterval(-365 * 86_400)
                cStart = s
                cEnd = pStart
                if offset == 0 {
                    cLabel = "Prior 12 Months"
                    cShort = "Prior 12m"
                } else {
                    let yr = calendar.component(.year, from: s)
                    cLabel = "\(yr)"
                    cShort = "\(yr)"
                }
            }

        case .samePeriodLastYear:
            switch scale {
            case .day:
                let s = calendar.date(byAdding: .year, value: -1, to: pStart) ?? pStart.addingTimeInterval(-365 * 86_400)
                let e = calendar.date(byAdding: .day, value: 1, to: s) ?? s.addingTimeInterval(86_400)
                cStart = s
                cEnd = e
                let dStr = Self.formatMonthDay(s, now: now, calendar: calendar)
                cLabel = dStr
                cShort = dStr

            case .week:
                let s = calendar.date(byAdding: .year, value: -1, to: pStart) ?? pStart.addingTimeInterval(-365 * 86_400)
                let e = calendar.date(byAdding: .day, value: 7, to: s) ?? s.addingTimeInterval(7 * 86_400)
                let incEnd = calendar.date(byAdding: .day, value: 6, to: s) ?? s.addingTimeInterval(6 * 86_400)
                cStart = s
                cEnd = e
                let rStr = Self.formatDayRange(start: s, inclusiveEnd: incEnd, now: now, calendar: calendar)
                cLabel = rStr
                cShort = "1y ago"

            case .month:
                let s = calendar.date(byAdding: .year, value: -1, to: pStart) ?? pStart.addingTimeInterval(-365 * 86_400)
                if offset == 0 {
                    let e = calendar.date(byAdding: .day, value: 30, to: s) ?? s.addingTimeInterval(30 * 86_400)
                    cStart = s
                    cEnd = e
                    let incEnd = calendar.date(byAdding: .day, value: 29, to: s) ?? s.addingTimeInterval(29 * 86_400)
                    cLabel = Self.formatDayRange(start: s, inclusiveEnd: incEnd, now: now, calendar: calendar)
                    cShort = "1y ago"
                } else {
                    let e = calendar.date(byAdding: .month, value: 1, to: s) ?? s.addingTimeInterval(30 * 86_400)
                    cStart = s
                    cEnd = e
                    let mStr = Self.formatMonthYear(s, calendar: calendar)
                    cLabel = mStr
                    cShort = mStr
                }

            case .year:
                let s = calendar.date(byAdding: .year, value: -1, to: pStart) ?? pStart.addingTimeInterval(-365 * 86_400)
                cStart = s
                cEnd = pStart
                cLabel = "Prior Year"
                cShort = "Prior Yr"
            }
        }

        return ResolvedPeriodWindow(
            scale: scale,
            periodOffset: offset,
            comparisonMode: mode,
            primaryStart: pStart,
            primaryEnd: pEnd,
            primaryQueryEnd: pQueryEnd,
            primaryLabel: pLabel,
            primaryShortLabel: pShort,
            comparisonStart: cStart,
            comparisonEnd: cEnd,
            comparisonLabel: cLabel,
            comparisonShortLabel: cShort
        )
    }

    /// Maps a bucket timestamp inside `[comparisonStart, comparisonEnd)` onto `[primaryStart, primaryEnd)`
    /// so primary and comparison series overlay cleanly on a single shared X-axis.
    /// Returns `nil` when a longer comparison month (e.g. Jan 31) extends past a shorter primary month (e.g. Feb 28).
    func alignComparisonDate(_ date: Date, calendar: Calendar = .current) -> Date? {
        guard let cStart = comparisonStart else { return nil }

        switch scale {
        case .day:
            let elapsed = date.timeIntervalSince(cStart)
            let mapped = primaryStart.addingTimeInterval(elapsed)
            guard mapped >= primaryStart, mapped <= primaryEnd else { return nil }
            return mapped

        case .week, .month:
            let compDay = calendar.startOfDay(for: date)
            let intraDay = max(0, min(86_399, date.timeIntervalSince(compDay)))
            let dayOffset = calendar.dateComponents([.day], from: calendar.startOfDay(for: cStart), to: compDay).day ?? 0
            guard dayOffset >= 0 else { return nil }
            guard let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: primaryStart) else {
                return nil
            }
            let mapped = targetDay.addingTimeInterval(intraDay)
            guard mapped >= primaryStart, mapped < primaryEnd else { return nil }
            return mapped

        case .year:
            let compMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
            let startMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: cStart)) ?? cStart
            let monthOffset = calendar.dateComponents([.month], from: startMonth, to: compMonth).month ?? 0
            guard monthOffset >= 0,
                  let targetMonth = calendar.date(byAdding: .month, value: monthOffset, to: primaryStart) else {
                return nil
            }
            let midMonth = targetMonth.addingTimeInterval(14 * 86_400)
            guard midMonth >= primaryStart, midMonth <= primaryEnd else { return nil }
            return midMonth
        }
    }

    /// Enumerates `(bucketStart, plotDate)` slots across `[start, end)` for `scale`.
    static func mapBuckets<Result>(
        from start: Date,
        to end: Date,
        scale: ChartTimeScale,
        calendar: Calendar,
        _ build: (_ bucketStart: Date, _ plotDate: Date) -> Result
    ) -> [Result] {
        let step = scale.bucketCalendarStep
        var results: [Result] = []
        var cursor = start
        while cursor < end {
            let plot = ComparisonMetricSummary.bucketPlotDate(
                bucketStart: cursor,
                scale: scale,
                windowStart: start,
                windowEnd: end
            )
            results.append(build(cursor, plot))
            guard let next = calendar.date(byAdding: step, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return results
    }

    /// Aligns an arbitrary comparison-period series onto `primaryStart..<primaryEnd`, sorted by aligned `date`.
    func alignComparisonPoints<Element>(
        _ items: [Element],
        calendar: Calendar = .current,
        sourceDate: (Element) -> Date,
        makePoint: (Element, _ alignedDate: Date) -> TimeSeriesBucketPoint?
    ) -> [TimeSeriesBucketPoint] {
        items.compactMap { item in
            guard let aligned = alignComparisonDate(sourceDate(item), calendar: calendar) else { return nil }
            return makePoint(item, aligned)
        }.sorted { $0.date < $1.date }
    }

    /// Computes period-over-period delta (when comparing) or intra-period trend delta (last - first).
    static func computeDelta(
        hasComparison: Bool,
        primaryValue: Double?,
        comparisonValue: Double?,
        intraPeriodFirst: Double?,
        intraPeriodLast: Double?
    ) -> (delta: Double?, percentDelta: Double?) {
        if hasComparison {
            guard let p = primaryValue, let c = comparisonValue else { return (nil, nil) }
            let d = p - c
            return (d, abs(c) > 1e-9 ? ((d / c) * 100.0) : nil)
        }
        guard let first = intraPeriodFirst, let last = intraPeriodLast else { return (nil, nil) }
        let d = last - first
        return (d, abs(first) > 1e-9 ? ((d / first) * 100.0) : nil)
    }

    /// Shared nearest-element lookup by timestamp, optionally bounded by `maxDistance`.
    static func nearestElement<Element>(
        in items: [Element],
        to date: Date,
        maxDistance: TimeInterval? = nil,
        keyDate: (Element) -> Date
    ) -> Element? {
        guard let best = items.min(by: {
            abs(keyDate($0).timeIntervalSince(date)) < abs(keyDate($1).timeIntervalSince(date))
        }) else { return nil }
        if let maxDistance, abs(keyDate(best).timeIntervalSince(date)) > maxDistance {
            return nil
        }
        return best
    }

    private static func formatMonthDay(_ date: Date, now: Date, calendar: Calendar) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        if sameYear {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits))
    }

    private static func formatMonthYear(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let d = calendar.date(from: comps) ?? date
        return d.formatted(.dateTime.month(.abbreviated).year())
    }

    private static func formatDayRange(start: Date, inclusiveEnd: Date, now: Date, calendar: Calendar) -> String {
        let sameYearAsNow = calendar.component(.year, from: inclusiveEnd) == calendar.component(.year, from: now)
        let sameMonth = calendar.component(.month, from: start) == calendar.component(.month, from: inclusiveEnd)
            && calendar.component(.year, from: start) == calendar.component(.year, from: inclusiveEnd)
        if sameMonth {
            let startPart = start.formatted(.dateTime.month(.abbreviated).day())
            let endDay = calendar.component(.day, from: inclusiveEnd)
            if sameYearAsNow {
                return "\(startPart)–\(endDay)"
            }
            let yr = String(calendar.component(.year, from: inclusiveEnd) % 100)
            return "\(startPart)–\(endDay) '\(yr.count == 1 ? "0\(yr)" : yr)"
        }
        let s = formatMonthDay(start, now: now, calendar: calendar)
        let e = formatMonthDay(inclusiveEnd, now: now, calendar: calendar)
        return "\(s) – \(e)"
    }
}

/// One aggregated data point on a primary or aligned comparison curve/bar chart.
struct TimeSeriesBucketPoint: Identifiable, Equatable, Sendable, Codable {
    var id: TimeInterval { date.timeIntervalSince1970 }
    /// Plotted timestamp inside `window.xAxisDomain`.
    let date: Date
    /// True calendar timestamp in its source period (differs from `date` on comparison points).
    let originalDate: Date
    let value: Double
    let minValue: Double?
    let maxValue: Double?
    let secondaryValue: Double?
    let sampleCount: Int

    init(
        date: Date,
        originalDate: Date? = nil,
        value: Double,
        minValue: Double? = nil,
        maxValue: Double? = nil,
        secondaryValue: Double? = nil,
        sampleCount: Int = 1
    ) {
        self.date = date
        self.originalDate = originalDate ?? date
        self.value = value
        self.minValue = minValue
        self.maxValue = maxValue
        self.secondaryValue = secondaryValue
        self.sampleCount = sampleCount
    }
}

/// Complete primary + optional aligned comparison series summary for any metric and scale.
struct ComparisonMetricSummary: Equatable, Sendable {
    let window: ResolvedPeriodWindow
    let primaryPoints: [TimeSeriesBucketPoint]
    let comparisonPoints: [TimeSeriesBucketPoint]
    let primaryLatest: Double?
    let primaryAverage: Double?
    let comparisonAverage: Double?
    let primaryTotal: Double?
    let comparisonTotal: Double?
    /// When comparison is active: `primaryAverage - comparisonAverage`.
    /// When comparison is off: intra-period `last.value - first.value` (for `>= 2` points).
    let delta: Double?
    let percentDelta: Double?
    let yAxisDomain: ClosedRange<Double>

    var isEmpty: Bool { primaryPoints.isEmpty && comparisonPoints.isEmpty }
    var hasPrimaryData: Bool { !primaryPoints.isEmpty }
    var hasComparisonData: Bool { !comparisonPoints.isEmpty }

    func nearestPrimary(to date: Date) -> TimeSeriesBucketPoint? {
        Self.nearestSorted(in: primaryPoints, to: date)
    }

    func nearestComparison(to date: Date, maxDistance: TimeInterval) -> TimeSeriesBucketPoint? {
        guard let candidate = Self.nearestSorted(in: comparisonPoints, to: date) else { return nil }
        return abs(candidate.date.timeIntervalSince(date)) <= maxDistance ? candidate : nil
    }

    private static func nearestSorted(in points: [TimeSeriesBucketPoint], to date: Date) -> TimeSeriesBucketPoint? {
        guard !points.isEmpty else { return nil }
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].date < date { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return points[0] }
        let before = points[low - 1]
        let after = points[low]
        return abs(before.date.timeIntervalSince(date)) <= abs(after.date.timeIntervalSince(date)) ? before : after
    }

    /// Aggregates raw `TimedQuantitySample` arrays for primary and optional comparison windows
    /// into bucketed `TimeSeriesBucketPoint`s (mean or sum per bucket) with aligned X coordinates.
    static func buildFromSamples(
        primarySamples: [TimedQuantitySample],
        comparisonSamples: [TimedQuantitySample] = [],
        window: ResolvedPeriodWindow,
        aggregation: BucketAggregationKind = .mean,
        stepPadding: Double,
        defaultRange: ClosedRange<Double>,
        allowZero: Bool = false,
        allowNegative: Bool = false,
        includeZeroFloor: Bool = false,
        valueTransform: (Double) -> Double = { $0 },
        calendar: Calendar = .current
    ) -> ComparisonMetricSummary {
        let primaryBuckets = bucketSamples(
            primarySamples,
            windowStart: window.primaryStart,
            windowEnd: window.primaryEnd,
            scale: window.scale,
            aggregation: aggregation,
            allowZero: allowZero,
            allowNegative: allowNegative,
            valueTransform: valueTransform,
            calendar: calendar
        )

        let rawComparisonBuckets: [TimeSeriesBucketPoint]
        if let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison {
            rawComparisonBuckets = bucketSamples(
                comparisonSamples,
                windowStart: cStart,
                windowEnd: cEnd,
                scale: window.scale,
                aggregation: aggregation,
                allowZero: allowZero,
                allowNegative: allowNegative,
                valueTransform: valueTransform,
                calendar: calendar
            )
        } else {
            rawComparisonBuckets = []
        }

        let alignedComparison = window.alignComparisonPoints(rawComparisonBuckets, calendar: calendar, sourceDate: \.originalDate) { pt, aligned in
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

        return finalize(
            window: window,
            primaryPoints: primaryBuckets,
            rawComparisonUnaligned: rawComparisonBuckets,
            alignedComparisonPoints: alignedComparison,
            stepPadding: stepPadding,
            defaultRange: defaultRange,
            includeZeroFloor: includeZeroFloor,
            allowNegative: allowNegative
        )
    }

    enum BucketAggregationKind: Sendable {
        case mean
        case sum
        case minMaxMean
    }

    static func bucketSamples(
        _ samples: [TimedQuantitySample],
        windowStart: Date,
        windowEnd: Date,
        scale: ChartTimeScale,
        aggregation: BucketAggregationKind,
        allowZero: Bool,
        allowNegative: Bool = false,
        valueTransform: (Double) -> Double,
        calendar: Calendar
    ) -> [TimeSeriesBucketPoint] {
        var grouped: [Date: [Double]] = [:]
        for sample in samples {
            guard sample.date >= windowStart, sample.date < windowEnd else { continue }
            let transformed = valueTransform(sample.value)
            let isValid = transformed.isFinite && (allowNegative || (allowZero ? transformed >= 0 : transformed > 0))
            guard isValid else { continue }
            let bucketStart = Self.bucketStart(for: sample.date, scale: scale, calendar: calendar)
            grouped[bucketStart, default: []].append(transformed)
        }

        return grouped.keys.sorted().compactMap { bStart in
            guard let vals = grouped[bStart], !vals.isEmpty else { return nil }
            let anchor = Self.bucketPlotDate(bucketStart: bStart, scale: scale, windowStart: windowStart, windowEnd: windowEnd)
            let sum = vals.reduce(0, +)
            let mean = sum / Double(vals.count)
            switch aggregation {
            case .mean:
                return TimeSeriesBucketPoint(date: anchor, originalDate: anchor, value: mean, sampleCount: vals.count)
            case .sum:
                return TimeSeriesBucketPoint(date: anchor, originalDate: anchor, value: sum, sampleCount: vals.count)
            case .minMaxMean:
                return TimeSeriesBucketPoint(
                    date: anchor,
                    originalDate: anchor,
                    value: mean,
                    minValue: vals.min(),
                    maxValue: vals.max(),
                    sampleCount: vals.count
                )
            }
        }
    }

    static func bucketStart(for date: Date, scale: ChartTimeScale, calendar: Calendar) -> Date {
        switch scale {
        case .day:
            let comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            return calendar.date(from: comps) ?? date
        case .week, .month:
            return calendar.startOfDay(for: date)
        case .year:
            let comps = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
        }
    }

    static func bucketPlotDate(
        bucketStart: Date,
        scale: ChartTimeScale,
        windowStart: Date,
        windowEnd: Date
    ) -> Date {
        let offset: TimeInterval
        switch scale {
        case .day: offset = 30 * 60
        case .week, .month: offset = 12 * 3600
        case .year: offset = 14 * 86_400
        }
        let raw = bucketStart.addingTimeInterval(offset)
        let upper = windowEnd > windowStart ? windowEnd.addingTimeInterval(-1) : windowStart
        return min(upper, max(windowStart, raw))
    }

    static func finalize(
        window: ResolvedPeriodWindow,
        primaryPoints: [TimeSeriesBucketPoint],
        rawComparisonUnaligned: [TimeSeriesBucketPoint],
        alignedComparisonPoints: [TimeSeriesBucketPoint],
        stepPadding: Double,
        defaultRange: ClosedRange<Double>,
        includeZeroFloor: Bool,
        allowNegative: Bool = false
    ) -> ComparisonMetricSummary {
        let pLatest = primaryPoints.last?.value
        let pTotal: Double? = primaryPoints.isEmpty ? nil : primaryPoints.reduce(0) { $0 + $1.value }
        let pAvg: Double? = primaryPoints.isEmpty ? nil : (pTotal! / Double(primaryPoints.count))

        let cSource = rawComparisonUnaligned.isEmpty ? alignedComparisonPoints : rawComparisonUnaligned
        let cTotal: Double? = cSource.isEmpty ? nil : cSource.reduce(0) { $0 + $1.value }
        let cAvg: Double? = cSource.isEmpty ? nil : (cTotal! / Double(cSource.count))

        let (delta, pctDelta) = ResolvedPeriodWindow.computeDelta(
            hasComparison: window.hasComparison,
            primaryValue: pAvg,
            comparisonValue: cAvg,
            intraPeriodFirst: primaryPoints.count >= 2 ? primaryPoints.first?.value : nil,
            intraPeriodLast: primaryPoints.count >= 2 ? primaryPoints.last?.value : nil
        )

        var allLowCandidates: [Double] = []
        var allHighCandidates: [Double] = []
        for pt in primaryPoints + alignedComparisonPoints {
            let totalVal = pt.value + (pt.secondaryValue ?? 0)
            allLowCandidates.append(pt.minValue ?? pt.value)
            allHighCandidates.append(max(pt.maxValue ?? pt.value, totalVal))
        }
        if includeZeroFloor {
            allLowCandidates.append(0)
        }

        let safePad = max(0.01, stepPadding)
        let domain: ClosedRange<Double>
        if let lo = allLowCandidates.min(), let hi = allHighCandidates.max(), lo.isFinite, hi.isFinite {
            let rawFloor = floor((lo - safePad) / safePad) * safePad
            let low = includeZeroFloor ? min(0, allowNegative ? rawFloor : 0) : (allowNegative ? rawFloor : max(0, rawFloor))
            let high = max(low + safePad * 2, ceil((hi + safePad) / safePad) * safePad)
            domain = low...high
        } else {
            domain = defaultRange
        }

        return ComparisonMetricSummary(
            window: window,
            primaryPoints: primaryPoints,
            comparisonPoints: alignedComparisonPoints,
            primaryLatest: pLatest,
            primaryAverage: pAvg,
            comparisonAverage: cAvg,
            primaryTotal: pTotal,
            comparisonTotal: cTotal,
            delta: delta,
            percentDelta: pctDelta,
            yAxisDomain: domain
        )
    }

    /// Zero-query adapter converting a cached 30-day `CardioSeriesSummary` into a `ComparisonMetricSummary`
    /// when a card is at its default `.month` (`offset == 0`, `comparison == .off`) state.
    static func fromCachedCardioSeries(
        _ series: CardioSeriesSummary,
        window: ResolvedPeriodWindow
    ) -> ComparisonMetricSummary {
        let pts = series.points.map {
            TimeSeriesBucketPoint(
                date: $0.date,
                originalDate: $0.date,
                value: $0.value,
                sampleCount: $0.sampleCount
            )
        }
        let total = pts.isEmpty ? nil : pts.reduce(0) { $0 + $1.value }
        let pctDelta: Double?
        if let d = series.delta, let first = pts.first?.value, abs(first) > 1e-9 {
            pctDelta = (d / first) * 100.0
        } else {
            pctDelta = nil
        }
        return ComparisonMetricSummary(
            window: window,
            primaryPoints: pts,
            comparisonPoints: [],
            primaryLatest: series.latest,
            primaryAverage: series.average,
            comparisonAverage: nil,
            primaryTotal: total,
            comparisonTotal: nil,
            delta: series.delta,
            percentDelta: pctDelta,
            yAxisDomain: series.yAxisDomain
        )
    }
}

// MARK: - Multi-Scale Energy (Basal + Active = TDEE) Comparison Summary

struct EnergyPeriodBucket: Identifiable, Equatable, Sendable {
    var id: TimeInterval { date.timeIntervalSince1970 }
    let date: Date
    let plotDate: Date
    let basalKcal: Double
    let activeKcal: Double
    let stepCount: Double?

    init(
        date: Date,
        plotDate: Date,
        basalKcal: Double,
        activeKcal: Double,
        stepCount: Double? = nil
    ) {
        self.date = date
        self.plotDate = plotDate
        self.basalKcal = basalKcal
        self.activeKcal = activeKcal
        self.stepCount = stepCount
    }

    var tdeeKcal: Double { basalKcal + activeKcal }

    var basalShare: Double? {
        guard tdeeKcal > 0 else { return nil }
        return basalKcal / tdeeKcal
    }

    var activeShare: Double? {
        guard tdeeKcal > 0 else { return nil }
        return activeKcal / tdeeKcal
    }
}

struct EnergyPeriodComparisonSummary: Equatable, Sendable {
    let window: ResolvedPeriodWindow
    let buckets: [EnergyPeriodBucket]
    let comparisonPoints: [TimeSeriesBucketPoint]
    let latestBucket: EnergyPeriodBucket?
    /// On `.day`, represents total day TDEE kcal; on `.week`/`.month`/`.year`, represents average daily TDEE kcal.
    let headlineTDEE: Double?
    let headlineBasal: Double?
    let headlineActive: Double?
    /// On `.day`, represents total day steps; on `.week`/`.month`/`.year`, represents average daily steps.
    let headlineSteps: Double?
    let averageTDEE: Double?
    let comparisonHeadlineTDEE: Double?
    let deltaTDEE: Double?
    let percentDelta: Double?
    let yAxisDomain: ClosedRange<Double>
    let hasAnyData: Bool

    func nearestBucket(to date: Date) -> EnergyPeriodBucket? {
        ResolvedPeriodWindow.nearestElement(in: buckets, to: date, keyDate: \.plotDate)
    }

    func nearestComparison(to date: Date, maxDistance: TimeInterval) -> TimeSeriesBucketPoint? {
        ResolvedPeriodWindow.nearestElement(in: comparisonPoints, to: date, maxDistance: maxDistance, keyDate: \.date)
    }

    static func build(
        primaryBasal: [Date: Double],
        primaryActive: [Date: Double],
        primarySteps: [Date: Double] = [:],
        comparisonBasal: [Date: Double] = [:],
        comparisonActive: [Date: Double] = [:],
        window: ResolvedPeriodWindow,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> EnergyPeriodComparisonSummary {
        let todayStart = calendar.startOfDay(for: now)

        let primaryBuckets = buildBuckets(
            basal: primaryBasal,
            active: primaryActive,
            steps: primarySteps,
            windowStart: window.primaryStart,
            windowEnd: window.primaryEnd,
            scale: window.scale,
            isCurrentOffset: window.periodOffset == 0,
            todayStart: todayStart,
            calendar: calendar
        )

        let rawCompBuckets: [EnergyPeriodBucket]
        if let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison {
            rawCompBuckets = buildBuckets(
                basal: comparisonBasal,
                active: comparisonActive,
                steps: [:],
                windowStart: cStart,
                windowEnd: cEnd,
                scale: window.scale,
                isCurrentOffset: false,
                todayStart: todayStart,
                calendar: calendar
            )
        } else {
            rawCompBuckets = []
        }

        let alignedComp = window.alignComparisonPoints(rawCompBuckets, calendar: calendar, sourceDate: \.plotDate) { b, aligned in
            guard b.tdeeKcal > 0 else { return nil }
            return TimeSeriesBucketPoint(date: aligned, originalDate: b.plotDate, value: b.tdeeKcal)
        }

        let nonZeroPrimary = primaryBuckets.filter { $0.tdeeKcal > 0 }
        let nonZeroSteps = primaryBuckets.filter { ($0.stepCount ?? 0) > 0 }
        let hasAny = !nonZeroPrimary.isEmpty || !nonZeroSteps.isEmpty || !alignedComp.isEmpty
        let latestBucket: EnergyPeriodBucket? = window.scale == .day
            ? nonZeroPrimary.last
            : (primaryBuckets.last(where: { $0.tdeeKcal > 0 }) ?? primaryBuckets.last)

        let headTDEE: Double?
        let headBasal: Double?
        let headActive: Double?
        let headSteps: Double?
        let avgLine: Double?
        let compHeadTDEE: Double?

        if window.scale == .day {
            let sumBasal = primaryBuckets.reduce(0) { $0 + $1.basalKcal }
            let sumActive = primaryBuckets.reduce(0) { $0 + $1.activeKcal }
            let sumTotal = sumBasal + sumActive
            let sumSteps = primaryBuckets.reduce(0) { $0 + ($1.stepCount ?? 0) }
            headTDEE = sumTotal > 0 ? sumTotal : nil
            headBasal = sumTotal > 0 ? sumBasal : nil
            headActive = sumTotal > 0 ? sumActive : nil
            headSteps = sumSteps > 0 ? sumSteps : nil
            avgLine = nil

            if window.hasComparison, let cStart = window.comparisonStart {
                // Compare partial Today against matching elapsed hours of the comparison day.
                let cutoff: Date = window.periodOffset == 0
                    ? cStart.addingTimeInterval(max(0, min(86_400, now.timeIntervalSince(window.primaryStart))))
                    : (window.comparisonEnd ?? cStart.addingTimeInterval(86_400))
                let compSum = rawCompBuckets.filter { $0.date < cutoff }.reduce(0) { $0 + $1.tdeeKcal }
                compHeadTDEE = compSum > 0 ? compSum : nil
            } else {
                compHeadTDEE = nil
            }
        } else {
            // Exclude partial Today when prior completed days exist so mornings don't depress averages.
            let completedSample: [EnergyPeriodBucket] = {
                guard window.periodOffset == 0, window.scale != .year else { return nonZeroPrimary }
                let prior = nonZeroPrimary.filter { !calendar.isDate($0.date, inSameDayAs: todayStart) }
                return prior.isEmpty ? nonZeroPrimary : prior
            }()

            if !completedSample.isEmpty {
                let c = Double(completedSample.count)
                let avgT = completedSample.reduce(0) { $0 + $1.tdeeKcal } / c
                headTDEE = avgT
                headBasal = completedSample.reduce(0) { $0 + $1.basalKcal } / c
                headActive = completedSample.reduce(0) { $0 + $1.activeKcal } / c
                avgLine = avgT
            } else {
                (headTDEE, headBasal, headActive, avgLine) = (nil, nil, nil, nil)
            }

            let completedStepSample: [EnergyPeriodBucket] = {
                guard window.periodOffset == 0, window.scale != .year else { return nonZeroSteps }
                let prior = nonZeroSteps.filter { !calendar.isDate($0.date, inSameDayAs: todayStart) }
                return prior.isEmpty ? nonZeroSteps : prior
            }()
            if !completedStepSample.isEmpty {
                headSteps = completedStepSample.reduce(0) { $0 + ($1.stepCount ?? 0) } / Double(completedStepSample.count)
            } else {
                headSteps = nil
            }

            let nonZeroComp = rawCompBuckets.filter { $0.tdeeKcal > 0 }
            compHeadTDEE = nonZeroComp.isEmpty
                ? nil
                : (nonZeroComp.reduce(0) { $0 + $1.tdeeKcal } / Double(nonZeroComp.count))
        }

        let (delta, pctDelta) = ResolvedPeriodWindow.computeDelta(
            hasComparison: window.hasComparison,
            primaryValue: headTDEE,
            comparisonValue: compHeadTDEE,
            intraPeriodFirst: (nonZeroPrimary.count >= 2 && window.scale != .day) ? nonZeroPrimary.first?.tdeeKcal : nil,
            intraPeriodLast: (nonZeroPrimary.count >= 2 && window.scale != .day) ? nonZeroPrimary.last?.tdeeKcal : nil
        )

        let maxPrimary = primaryBuckets.map(\.tdeeKcal).max() ?? 0
        let maxComp = alignedComp.map(\.value).max() ?? 0
        let rawMax = max(max(maxPrimary, maxComp), avgLine ?? 0)
        let step: Double = window.scale == .day ? 50 : 500
        let minTop: Double = window.scale == .day ? 200 : 1000
        let yMax = max(minTop, ceil((rawMax * 1.14) / step) * step)

        return EnergyPeriodComparisonSummary(
            window: window,
            buckets: primaryBuckets,
            comparisonPoints: alignedComp,
            latestBucket: latestBucket,
            headlineTDEE: headTDEE,
            headlineBasal: headBasal,
            headlineActive: headActive,
            headlineSteps: headSteps,
            averageTDEE: avgLine,
            comparisonHeadlineTDEE: compHeadTDEE,
            deltaTDEE: delta,
            percentDelta: pctDelta,
            yAxisDomain: 0...yMax,
            hasAnyData: hasAny
        )
    }

    private static func accumulateByBucket(
        _ raw: [Date: Double],
        windowStart: Date,
        windowEnd: Date,
        scale: ChartTimeScale,
        calendar: Calendar
    ) -> [Date: Double] {
        var totals: [Date: Double] = [:]
        for (date, value) in raw where value.isFinite && value > 0 {
            let bucket = ComparisonMetricSummary.bucketStart(for: date, scale: scale, calendar: calendar)
            guard bucket >= windowStart, bucket < windowEnd else { continue }
            totals[bucket, default: 0] += value
        }
        return totals
    }

    private static func buildBuckets(
        basal: [Date: Double],
        active: [Date: Double],
        steps: [Date: Double],
        windowStart: Date,
        windowEnd: Date,
        scale: ChartTimeScale,
        isCurrentOffset: Bool,
        todayStart: Date,
        calendar: Calendar
    ) -> [EnergyPeriodBucket] {
        guard scale == .year else {
            let normBasal = accumulateByBucket(basal, windowStart: windowStart, windowEnd: windowEnd, scale: scale, calendar: calendar)
            let normActive = accumulateByBucket(active, windowStart: windowStart, windowEnd: windowEnd, scale: scale, calendar: calendar)
            let normSteps = accumulateByBucket(steps, windowStart: windowStart, windowEnd: windowEnd, scale: scale, calendar: calendar)
            return ResolvedPeriodWindow.mapBuckets(from: windowStart, to: windowEnd, scale: scale, calendar: calendar) { cursor, plot in
                let bucketSteps = normSteps[cursor] ?? 0
                return EnergyPeriodBucket(
                    date: cursor,
                    plotDate: plot,
                    basalKcal: normBasal[cursor] ?? 0,
                    activeKcal: normActive[cursor] ?? 0,
                    stepCount: bucketSteps > 0 ? bucketSteps : nil
                )
            }
        }

        // Roll daily sums into monthly average daily Basal + Active kcal and steps so every month
        // renders on an intuitive daily scale regardless of 28 vs 31 days.
        var dailyByMonth: [Date: [Date: (basal: Double, active: Double, steps: Double)]] = [:]
        func addDaily(_ source: [Date: Double], field: Int) {
            for (d, v) in source where v.isFinite && v > 0 {
                let day = calendar.startOfDay(for: d)
                guard day >= windowStart, day < windowEnd else { continue }
                let m = ComparisonMetricSummary.bucketStart(for: day, scale: .year, calendar: calendar)
                var entry = dailyByMonth[m, default: [:]][day] ?? (0, 0, 0)
                if field == 0 {
                    entry.basal += v
                } else if field == 1 {
                    entry.active += v
                } else {
                    entry.steps += v
                }
                dailyByMonth[m, default: [:]][day] = entry
            }
        }
        addDaily(basal, field: 0)
        addDaily(active, field: 1)
        addDaily(steps, field: 2)

        return ResolvedPeriodWindow.mapBuckets(from: windowStart, to: windowEnd, scale: .year, calendar: calendar) { cursor, plot in
            let monthDays = dailyByMonth[cursor] ?? [:]
            let allEnergyDays = monthDays.filter { ($0.value.basal + $0.value.active) > 0 }
            let energyPool: [Date: (basal: Double, active: Double, steps: Double)] = {
                guard isCurrentOffset else { return allEnergyDays }
                let withoutToday = allEnergyDays.filter { !calendar.isDate($0.key, inSameDayAs: todayStart) }
                return withoutToday.isEmpty ? allEnergyDays : withoutToday
            }()
            let count = Double(energyPool.count)
            let avgB = count > 0 ? (energyPool.values.reduce(0) { $0 + $1.basal } / count) : 0
            let avgA = count > 0 ? (energyPool.values.reduce(0) { $0 + $1.active } / count) : 0

            let allStepDays = monthDays.filter { $0.value.steps > 0 }
            let stepPool: [Date: (basal: Double, active: Double, steps: Double)] = {
                guard isCurrentOffset else { return allStepDays }
                let withoutToday = allStepDays.filter { !calendar.isDate($0.key, inSameDayAs: todayStart) }
                return withoutToday.isEmpty ? allStepDays : withoutToday
            }()
            let stepCount = Double(stepPool.count)
            let avgSteps: Double? = stepCount > 0
                ? (stepPool.values.reduce(0) { $0 + $1.steps } / stepCount)
                : nil

            return EnergyPeriodBucket(
                date: cursor,
                plotDate: plot,
                basalKcal: avgB,
                activeKcal: avgA,
                stepCount: avgSteps
            )
        }
    }
}

// MARK: - Multi-Scale Sleep Stage & Comparison Summary

struct SleepNightStageBucket: Identifiable, Equatable, Sendable {
    var id: TimeInterval { date.timeIntervalSince1970 }
    let date: Date
    let plotDate: Date
    let deepHours: Double
    let coreHours: Double
    let remHours: Double
    let awakeHours: Double
    /// Union-merged total asleep hours (never exceeds `deep + core + rem`).
    let asleepHours: Double
    let recordedNights: Int
    /// True when the winning sleep source recorded granular stages (Core/Deep/REM)
    /// rather than coarse `.asleepUnspecified` intervals.
    let hasGranularStages: Bool
    /// Per-night average asleep hours contributed strictly by nights with granular stages
    /// (equals `asleepHours` for single granular nights and `0` for coarse-only nights),
    /// preventing coarse `.asleepUnspecified` nights from diluting `restorativeShare`.
    let granularAsleepHours: Double

    init(
        date: Date,
        plotDate: Date,
        deepHours: Double,
        coreHours: Double,
        remHours: Double,
        awakeHours: Double,
        asleepHours: Double,
        recordedNights: Int,
        hasGranularStages: Bool = false,
        granularAsleepHours: Double? = nil
    ) {
        self.date = date
        self.plotDate = plotDate
        self.deepHours = deepHours
        self.coreHours = coreHours
        self.remHours = remHours
        self.awakeHours = awakeHours
        self.asleepHours = asleepHours
        self.recordedNights = recordedNights
        self.hasGranularStages = hasGranularStages
        self.granularAsleepHours = granularAsleepHours ?? (hasGranularStages ? asleepHours : 0)
    }

    var totalInBedStageHours: Double {
        deepHours + coreHours + remHours + awakeHours
    }

    var restorativeShare: Double? {
        guard hasGranularStages, granularAsleepHours > 0 else { return nil }
        return (deepHours + remHours) / granularAsleepHours
    }

    var efficiency: Double? {
        SleepScoreCalculator.efficiency(asleep: asleepHours, awake: awakeHours)
    }

    var sleepScore: Int? {
        SleepScoreCalculator.score(
            asleepHours: asleepHours,
            restorativeShare: restorativeShare,
            efficiency: efficiency
        )
    }
}

struct SleepPeriodComparisonSummary: Equatable, Sendable {
    let window: ResolvedPeriodWindow
    let buckets: [SleepNightStageBucket]
    let comparisonPoints: [TimeSeriesBucketPoint]
    let daySummary: Sleep24hSummary?
    let comparisonDaySummary: Sleep24hSummary?
    let averageAsleepSeconds: TimeInterval?
    let comparisonAverageAsleepSeconds: TimeInterval?
    let deltaAsleepSeconds: TimeInterval?
    let averageDeepSeconds: TimeInterval
    let averageCoreSeconds: TimeInterval
    let averageRemSeconds: TimeInterval
    let averageAwakeSeconds: TimeInterval
    let yAxisDomain: ClosedRange<Double>
    let hasAnyData: Bool

    var averageSleepScore: Int? {
        if let daySummary {
            return daySummary.sleepScore
        }
        guard let avgSec = averageAsleepSeconds, avgSec > 0 else { return nil }
        let recorded = buckets.filter { $0.asleepHours > 0 }
        let totalGranularRestorativeHours = recorded.reduce(0.0) { acc, bucket in
            guard bucket.hasGranularStages, bucket.granularAsleepHours > 0 else { return acc }
            let weight = Double(max(1, bucket.recordedNights))
            return acc + (bucket.deepHours + bucket.remHours) * weight
        }
        let totalGranularAsleepHours = recorded.reduce(0.0) { acc, bucket in
            guard bucket.hasGranularStages, bucket.granularAsleepHours > 0 else { return acc }
            let weight = Double(max(1, bucket.recordedNights))
            return acc + bucket.granularAsleepHours * weight
        }
        let restorativeShare: Double? = totalGranularAsleepHours > 0
            ? (totalGranularRestorativeHours / totalGranularAsleepHours)
            : nil
        let efficiency = SleepScoreCalculator.efficiency(
            asleep: avgSec,
            awake: averageAwakeSeconds
        )
        return SleepScoreCalculator.score(
            asleepHours: avgSec / 3600.0,
            restorativeShare: restorativeShare,
            efficiency: efficiency
        )
    }

    func nearestBucket(to date: Date) -> SleepNightStageBucket? {
        let nonZero = buckets.filter { $0.asleepHours > 0 }
        return ResolvedPeriodWindow.nearestElement(in: nonZero.isEmpty ? buckets : nonZero, to: date, keyDate: \.plotDate)
    }

    func nearestComparison(to date: Date, maxDistance: TimeInterval) -> TimeSeriesBucketPoint? {
        ResolvedPeriodWindow.nearestElement(in: comparisonPoints, to: date, maxDistance: maxDistance, keyDate: \.date)
    }

    static func build(
        primarySamples: [RawSleepSample],
        comparisonSamples: [RawSleepSample] = [],
        window: ResolvedPeriodWindow,
        calendar: Calendar = .current
    ) -> SleepPeriodComparisonSummary {
        if window.scale == .day {
            // Wake-day hypnogram covers 18:00 prior evening -> 18:00 of the selected day (24h).
            let dayEnd = window.periodOffset == 0
                ? window.primaryQueryEnd
                : window.primaryStart.addingTimeInterval(18 * 3600)
            let pDay = Sleep24hSummary.build(samples: primarySamples, windowEnd: dayEnd)

            let cDay: Sleep24hSummary?
            if let cStart = window.comparisonStart, window.hasComparison {
                let compEnd = window.periodOffset == 0
                    ? cStart.addingTimeInterval(max(18 * 3600, window.primaryQueryEnd.timeIntervalSince(window.primaryStart)))
                    : cStart.addingTimeInterval(18 * 3600)
                cDay = Sleep24hSummary.build(samples: comparisonSamples, windowEnd: compEnd)
            } else {
                cDay = nil
            }

            let pSec: TimeInterval? = pDay.totalAsleepSeconds > 0 ? pDay.totalAsleepSeconds : nil
            let cSec: TimeInterval? = (cDay?.totalAsleepSeconds ?? 0) > 0 ? cDay?.totalAsleepSeconds : nil
            let delta: TimeInterval? = (pSec != nil && cSec != nil) ? (pSec! - cSec!) : nil

            return SleepPeriodComparisonSummary(
                window: window,
                buckets: [],
                comparisonPoints: [],
                daySummary: pDay,
                comparisonDaySummary: cDay,
                averageAsleepSeconds: pSec,
                comparisonAverageAsleepSeconds: cSec,
                deltaAsleepSeconds: delta,
                averageDeepSeconds: pDay.deepSeconds,
                averageCoreSeconds: pDay.coreSeconds,
                averageRemSeconds: pDay.remSeconds,
                averageAwakeSeconds: pDay.awakeSeconds,
                yAxisDomain: 0...10,
                hasAnyData: !pDay.segments.isEmpty || !(cDay?.segments.isEmpty ?? true)
            )
        }

        let primaryBuckets = buildNightBuckets(
            samples: primarySamples,
            windowStart: window.primaryStart,
            windowEnd: window.primaryEnd,
            scale: window.scale,
            calendar: calendar
        )

        let rawCompBuckets: [SleepNightStageBucket]
        if let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison {
            rawCompBuckets = buildNightBuckets(
                samples: comparisonSamples,
                windowStart: cStart,
                windowEnd: cEnd,
                scale: window.scale,
                calendar: calendar
            )
        } else {
            rawCompBuckets = []
        }

        let alignedComp = window.alignComparisonPoints(rawCompBuckets, calendar: calendar, sourceDate: \.plotDate) { b, aligned in
            guard b.asleepHours > 0 else { return nil }
            return TimeSeriesBucketPoint(
                date: aligned,
                originalDate: b.plotDate,
                value: b.asleepHours,
                sampleCount: b.recordedNights
            )
        }

        let recordedPrimary = primaryBuckets.filter { $0.asleepHours > 0 }
        let recordedComp = rawCompBuckets.filter { $0.asleepHours > 0 }

        let pAvgSec: TimeInterval?
        let avgDeep: TimeInterval
        let avgCore: TimeInterval
        let avgRem: TimeInterval
        let avgAwake: TimeInterval

        if !recordedPrimary.isEmpty {
            let n = Double(recordedPrimary.count)
            pAvgSec = (recordedPrimary.reduce(0) { $0 + $1.asleepHours } / n) * 3600.0
            avgDeep = (recordedPrimary.reduce(0) { $0 + $1.deepHours } / n) * 3600.0
            avgCore = (recordedPrimary.reduce(0) { $0 + $1.coreHours } / n) * 3600.0
            avgRem = (recordedPrimary.reduce(0) { $0 + $1.remHours } / n) * 3600.0
            avgAwake = (recordedPrimary.reduce(0) { $0 + $1.awakeHours } / n) * 3600.0
        } else {
            (pAvgSec, avgDeep, avgCore, avgRem, avgAwake) = (nil, 0, 0, 0, 0)
        }

        let cAvgSec: TimeInterval? = recordedComp.isEmpty
            ? nil
            : ((recordedComp.reduce(0) { $0 + $1.asleepHours } / Double(recordedComp.count)) * 3600.0)

        let (deltaSec, _) = ResolvedPeriodWindow.computeDelta(
            hasComparison: window.hasComparison,
            primaryValue: pAvgSec,
            comparisonValue: cAvgSec,
            intraPeriodFirst: recordedPrimary.count >= 2 ? recordedPrimary.first.map { $0.asleepHours * 3600.0 } : nil,
            intraPeriodLast: recordedPrimary.count >= 2 ? recordedPrimary.last.map { $0.asleepHours * 3600.0 } : nil
        )

        let maxPrimary = primaryBuckets.map(\.totalInBedStageHours).max() ?? 0
        let maxComp = alignedComp.map(\.value).max() ?? 0
        let yTop = max(9.0, ceil(max(maxPrimary, maxComp) + 1.0))

        return SleepPeriodComparisonSummary(
            window: window,
            buckets: primaryBuckets,
            comparisonPoints: alignedComp,
            daySummary: nil,
            comparisonDaySummary: nil,
            averageAsleepSeconds: pAvgSec,
            comparisonAverageAsleepSeconds: cAvgSec,
            deltaAsleepSeconds: deltaSec,
            averageDeepSeconds: avgDeep,
            averageCoreSeconds: avgCore,
            averageRemSeconds: avgRem,
            averageAwakeSeconds: avgAwake,
            yAxisDomain: 0...yTop,
            hasAnyData: !recordedPrimary.isEmpty || !alignedComp.isEmpty
        )
    }

    private static func buildNightBuckets(
        samples: [RawSleepSample],
        windowStart: Date,
        windowEnd: Date,
        scale: ChartTimeScale,
        calendar: Calendar
    ) -> [SleepNightStageBucket] {
        struct NightTotals {
            let deepH: Double
            let coreH: Double
            let remH: Double
            let awakeH: Double
            let asleepH: Double
            let hasGranularStages: Bool
        }

        // Group raw samples by wake-morning day (+4h shift on interval midpoint so 20:00-23:59
        // pre-midnight sleep merges cleanly with post-midnight sleep of the same night).
        var samplesByWakeDay: [Date: [RawSleepSample]] = [:]
        for s in samples where s.endDate > s.startDate && SleepStageKind.from(categoryValue: s.categoryValue) != nil {
            let mid = s.startDate.addingTimeInterval(s.endDate.timeIntervalSince(s.startDate) / 2.0)
            let shifted = calendar.date(byAdding: .hour, value: 4, to: mid) ?? mid.addingTimeInterval(4 * 3600)
            let wakeDay = calendar.startOfDay(for: shifted)
            guard wakeDay >= windowStart, wakeDay < windowEnd else { continue }
            samplesByWakeDay[wakeDay, default: []].append(s)
        }

        var nightlyByDay: [Date: NightTotals] = [:]
        for (wakeDay, daySamples) in samplesByWakeDay {
            var bySource: [String: [RawSleepSample]] = [:]
            for s in daySamples {
                bySource[s.sourceKey, default: []].append(s)
            }
            guard let winnerKey = bySource.keys.max(by: { lhs, rhs in
                let l = bySource[lhs] ?? []
                let r = bySource[rhs] ?? []
                let lRank = (l.contains { SleepStageKind.isGranularStage(categoryValue: $0.categoryValue) } ? 2 : 0)
                    + (l.contains(where: \.isWatchSource) ? 1 : 0)
                let rRank = (r.contains { SleepStageKind.isGranularStage(categoryValue: $0.categoryValue) } ? 2 : 0)
                    + (r.contains(where: \.isWatchSource) ? 1 : 0)
                if lRank != rRank { return lRank < rRank }
                let lDur = Sleep24hSummary.mergeIntervals(
                    l.filter { SleepStageKind.from(categoryValue: $0.categoryValue)?.isAsleep == true }
                        .map { ($0.startDate, $0.endDate) }
                ).reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
                let rDur = Sleep24hSummary.mergeIntervals(
                    r.filter { SleepStageKind.from(categoryValue: $0.categoryValue)?.isAsleep == true }
                        .map { ($0.startDate, $0.endDate) }
                ).reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
                return lDur < rDur
            }), let chosen = bySource[winnerKey] else { continue }

            func mergedHours(for target: SleepStageKind) -> Double {
                let intervals = chosen.compactMap { s -> (Date, Date)? in
                    guard SleepStageKind.from(categoryValue: s.categoryValue) == target else { return nil }
                    return (s.startDate, s.endDate)
                }
                let secs = Sleep24hSummary.mergeIntervals(intervals).reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
                return secs / 3600.0
            }

            let deepH = mergedHours(for: .deep)
            let coreH = mergedHours(for: .core)
            let remH = mergedHours(for: .rem)
            let awakeH = mergedHours(for: .awake)
            let asleepIntervals = chosen.compactMap { s -> (Date, Date)? in
                guard SleepStageKind.from(categoryValue: s.categoryValue)?.isAsleep == true else { return nil }
                return (s.startDate, s.endDate)
            }
            let unionAsleepH = Sleep24hSummary.mergeIntervals(asleepIntervals)
                .reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) } / 3600.0
            let sumAsleep = deepH + coreH + remH
            let scaleFactor = (sumAsleep > unionAsleepH && sumAsleep > 0) ? (unionAsleepH / sumAsleep) : 1.0
            let hasGranular = chosen.contains { SleepStageKind.isGranularStage(categoryValue: $0.categoryValue) }

            nightlyByDay[wakeDay] = NightTotals(
                deepH: deepH * scaleFactor,
                coreH: coreH * scaleFactor,
                remH: remH * scaleFactor,
                awakeH: awakeH,
                asleepH: unionAsleepH,
                hasGranularStages: hasGranular
            )
        }

        if scale == .year {
            var byMonth: [Date: [NightTotals]] = [:]
            for (day, totals) in nightlyByDay where totals.asleepH > 0 {
                let m = ComparisonMetricSummary.bucketStart(for: day, scale: .year, calendar: calendar)
                byMonth[m, default: []].append(totals)
            }
            return ResolvedPeriodWindow.mapBuckets(from: windowStart, to: windowEnd, scale: .year, calendar: calendar) { cursor, plot in
                let nights = byMonth[cursor] ?? []
                guard !nights.isEmpty else {
                    return SleepNightStageBucket(
                        date: cursor, plotDate: plot,
                        deepHours: 0, coreHours: 0, remHours: 0, awakeHours: 0, asleepHours: 0,
                        recordedNights: 0, hasGranularStages: false, granularAsleepHours: 0
                    )
                }
                let c = Double(nights.count)
                return SleepNightStageBucket(
                    date: cursor,
                    plotDate: plot,
                    deepHours: nights.reduce(0) { $0 + $1.deepH } / c,
                    coreHours: nights.reduce(0) { $0 + $1.coreH } / c,
                    remHours: nights.reduce(0) { $0 + $1.remH } / c,
                    awakeHours: nights.reduce(0) { $0 + $1.awakeH } / c,
                    asleepHours: nights.reduce(0) { $0 + $1.asleepH } / c,
                    recordedNights: nights.count,
                    hasGranularStages: nights.contains(where: \.hasGranularStages),
                    granularAsleepHours: nights.reduce(0.0) { $0 + ($1.hasGranularStages ? $1.asleepH : 0.0) } / c
                )
            }
        }

        return ResolvedPeriodWindow.mapBuckets(from: windowStart, to: windowEnd, scale: scale, calendar: calendar) { cursor, plot in
            guard let n = nightlyByDay[cursor] else {
                return SleepNightStageBucket(
                    date: cursor, plotDate: plot,
                    deepHours: 0, coreHours: 0, remHours: 0, awakeHours: 0, asleepHours: 0,
                    recordedNights: 0, hasGranularStages: false
                )
            }
            return SleepNightStageBucket(
                date: cursor,
                plotDate: plot,
                deepHours: n.deepH,
                coreHours: n.coreH,
                remHours: n.remH,
                awakeHours: n.awakeH,
                asleepHours: n.asleepH,
                recordedNights: n.asleepH > 0 ? 1 : 0,
                hasGranularStages: n.hasGranularStages
            )
        }
    }
}
