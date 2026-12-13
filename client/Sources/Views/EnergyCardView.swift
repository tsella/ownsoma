import SwiftUI
import Charts
import HealthKit

struct EnergyDayBucket: Identifiable, Equatable, Sendable, Codable {
    var id: TimeInterval { date.timeIntervalSince1970 }
    /// Local start-of-day timestamp.
    let date: Date
    let basalKcal: Double
    let activeKcal: Double
    let stepCount: Double?

    init(date: Date, basalKcal: Double, activeKcal: Double, stepCount: Double? = nil) {
        self.date = date
        self.basalKcal = basalKcal
        self.activeKcal = activeKcal
        self.stepCount = stepCount
    }

    var tdeeKcal: Double {
        basalKcal + activeKcal
    }

    var midpoint: Date {
        date.addingTimeInterval(12 * 3600)
    }

    var basalShare: Double? {
        guard tdeeKcal > 0 else { return nil }
        return basalKcal / tdeeKcal
    }

    var activeShare: Double? {
        guard tdeeKcal > 0 else { return nil }
        return activeKcal / tdeeKcal
    }
}

struct Energy7dSummary: Equatable, Sendable, Codable {
    let days: [EnergyDayBucket]
    let today: EnergyDayBucket?
    let averageTDEE: Double?
    let averageBasal: Double?
    let averageActive: Double?
    let averagedDayCount: Int
    let averageSteps: Double?
    let averagedStepsDayCount: Int?
    let hasAnyData: Bool
    /// Precomputed once off-MainActor so SwiftUI chart rendering does zero per-frame math.
    let xAxisDomain: ClosedRange<Date>
    let yAxisDomain: ClosedRange<Double>

    func nearestDay(to date: Date) -> EnergyDayBucket? {
        days.min { lhs, rhs in
            abs(lhs.midpoint.timeIntervalSince(date)) < abs(rhs.midpoint.timeIntervalSince(date))
        }
    }

    static func formatKcal(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number)
    }

    static func formatSteps(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number)
    }

    static func build(
        dailyBasal: [Date: Double],
        dailyActive: [Date: Double],
        dailySteps: [Date: Double] = [:],
        now: Date,
        calendar: Calendar = .current
    ) -> Energy7dSummary {
        let todayStart = calendar.startOfDay(for: now)

        var normalizedBasal: [Date: Double] = [:]
        for (date, value) in dailyBasal where value.isFinite && value > 0 {
            let day = calendar.startOfDay(for: date)
            normalizedBasal[day, default: 0] += value
        }

        var normalizedActive: [Date: Double] = [:]
        for (date, value) in dailyActive where value.isFinite && value > 0 {
            let day = calendar.startOfDay(for: date)
            normalizedActive[day, default: 0] += value
        }

        var normalizedSteps: [Date: Double] = [:]
        for (date, value) in dailySteps where value.isFinite && value > 0 {
            let day = calendar.startOfDay(for: date)
            normalizedSteps[day, default: 0] += value
        }

        var days: [EnergyDayBucket] = []
        days.reserveCapacity(7)
        for offset in -6...0 {
            let dayDate = calendar.date(byAdding: .day, value: offset, to: todayStart)
                ?? todayStart.addingTimeInterval(Double(offset) * 86_400)
            let basal = max(0, normalizedBasal[dayDate] ?? 0)
            let active = max(0, normalizedActive[dayDate] ?? 0)
            let steps = normalizedSteps[dayDate] ?? 0
            days.append(EnergyDayBucket(
                date: dayDate,
                basalKcal: basal,
                activeKcal: active,
                stepCount: steps > 0 ? steps : nil
            ))
        }

        let todayBucket = days.last
        let hasAnyData = days.contains { $0.tdeeKcal > 0 || ($0.stepCount ?? 0) > 0 }

        // Average prior completed days (excluding partial today) when available so morning
        // readings don't pull down the user's true full-day TDEE average.
        let priorCompleted = days.dropLast().filter { $0.tdeeKcal > 0 }
        let averageSample: [EnergyDayBucket]
        if !priorCompleted.isEmpty {
            averageSample = priorCompleted
        } else if let todayBucket, todayBucket.tdeeKcal > 0 {
            averageSample = [todayBucket]
        } else {
            averageSample = []
        }

        let avgTDEE: Double?
        let avgBasal: Double?
        let avgActive: Double?
        if !averageSample.isEmpty {
            let count = Double(averageSample.count)
            avgTDEE = averageSample.reduce(0) { $0 + $1.tdeeKcal } / count
            avgBasal = averageSample.reduce(0) { $0 + $1.basalKcal } / count
            avgActive = averageSample.reduce(0) { $0 + $1.activeKcal } / count
        } else {
            avgTDEE = nil
            avgBasal = nil
            avgActive = nil
        }

        let priorCompletedSteps = days.dropLast().compactMap { bucket -> Double? in
            guard let s = bucket.stepCount, s > 0 else { return nil }
            return s
        }
        let avgSteps: Double?
        let avgStepsCount: Int?
        if !priorCompletedSteps.isEmpty {
            avgSteps = priorCompletedSteps.reduce(0, +) / Double(priorCompletedSteps.count)
            avgStepsCount = priorCompletedSteps.count
        } else if let todaySteps = todayBucket?.stepCount, todaySteps > 0 {
            avgSteps = todaySteps
            avgStepsCount = 1
        } else {
            avgSteps = nil
            avgStepsCount = nil
        }

        let maxDaily = max(days.map(\.tdeeKcal).max() ?? 0, avgTDEE ?? 0)
        let yMax = max(1000, ceil((maxDaily * 1.14) / 500) * 500)
        let firstDay = days.first?.date ?? todayStart
        let dayAfterToday = calendar.date(byAdding: .day, value: 1, to: todayStart)
            ?? todayStart.addingTimeInterval(86_400)

        return Energy7dSummary(
            days: days,
            today: todayBucket,
            averageTDEE: avgTDEE,
            averageBasal: avgBasal,
            averageActive: avgActive,
            averagedDayCount: averageSample.count,
            averageSteps: avgSteps,
            averagedStepsDayCount: avgStepsCount,
            hasAnyData: hasAnyData,
            xAxisDomain: firstDay...dayAfterToday,
            yAxisDomain: 0...yMax
        )
    }
}

struct EnergyCardView: View {
    let summary: Energy7dSummary?
    let isAuthorized: Bool
    let isLoading: Bool
    var vitalsStore: HealthVitalsStore? = nil
    var healthStore: HKHealthStore? = nil

    @AppStorage("cardCollapsed_energy") private var isCollapsed = false
    @ObservedObject private var designSystem = DesignSystemStore.shared
    @State private var selectedDay: EnergyDayBucket?
    @State private var explorer = PeriodExplorerState<EnergyPeriodComparisonSummary>(scale: .week)
    @State private var selectedPeriodBucket: EnergyPeriodBucket?

    private var isDefaultWindow: Bool {
        explorer.isDefaultWindow(scale: .week)
    }

    private var queryTaskKey: String {
        explorer.taskKey(authorized: isAuthorized)
    }

    var body: some View {
        let window = explorer.summary?.window ?? explorer.resolvedWindow

        CollapsibleCard(isCollapsed: $isCollapsed, accessibilityTitle: "Energy") {
            DesignCardHeader(
                title: "Energy",
                subtitle: subtitleText(window: window)
            )
        } headerTrailing: {
            if let kcal = headerReadoutKcal, kcal > 0 {
                DesignHeaderBadge(
                    text: Energy7dSummary.formatKcal(kcal),
                    unit: explorer.scale == .year && selectedPeriodBucket == nil ? "kcal/d" : "kcal",
                    tint: AppTheme.Colors.ochre
                )
                .animation(AppTheme.Animations.readoutUpdate, value: Int(kcal.rounded()))
            }
        } content: {
            if !isAuthorized {
                Text("Grant Health access to view your daily TDEE, basal, active energy, and steps.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        MetricIndicatorTile(
                            title: "Basal",
                            icon: "bolt.heart.fill",
                            tint: AppTheme.Colors.slateTeal,
                            value: basalValueText,
                            unit: basalValueText == "—" ? "" : "kcal",
                            caption: basalCaptionText
                        )

                        MetricIndicatorTile(
                            title: "Active",
                            icon: "flame.fill",
                            tint: AppTheme.Colors.ochre,
                            value: activeValueText,
                            unit: activeValueText == "—" ? "" : "kcal",
                            caption: activeCaptionText
                        )
                    }

                    MetricIndicatorTile(
                        title: "Steps",
                        icon: "figure.walk",
                        tint: AppTheme.Colors.teal,
                        value: stepsValueText,
                        unit: stepsUnitText,
                        caption: stepsCaptionText
                    )
                }
                .animation(AppTheme.Animations.readoutUpdate, value: basalValueText)
                .animation(AppTheme.Animations.readoutUpdate, value: stepsValueText)

                PeriodComparisonBar(
                    state: $explorer,
                    window: window,
                    accent: AppTheme.Colors.ochre,
                    deltaBadgeText: deltaBadgeText(window: window),
                    deltaBadgeColor: deltaBadgeColor
                )

                if isDefaultWindow {
                    if let summary, summary.hasAnyData {
                        energyChart(summary)
                            .frame(height: 185)

                        HStack(spacing: 12) {
                            VitalsLegendChip(color: AppTheme.Colors.slateTeal, label: "Basal")
                            VitalsLegendChip(color: AppTheme.Colors.ochre, label: "Active")
                            if summary.averageTDEE != nil {
                                VitalsLegendChip(color: AppTheme.Colors.coral, label: "Avg", style: .dashed)
                            }
                            Spacer(minLength: 4)
                            Text(selectedDay == nil ? "Hold & drag" : "TDEE")
                                .font(.caption2)
                                .foregroundColor(.secondary.opacity(0.85))
                                .lineLimit(1)
                        }
                        .padding(.top, 2)
                    } else if isLoading {
                        PeriodCardLoadingPlaceholder()
                    } else {
                        PeriodCardEmptyPlaceholder("No basal or active energy recorded in the last 7 days.")
                    }
                } else if let periodData = explorer.summary, periodData.hasAnyData {
                    explorerEnergyChart(periodData)
                        .frame(height: 185)

                    HStack(spacing: 12) {
                        VitalsLegendChip(color: AppTheme.Colors.slateTeal, label: "Basal")
                        VitalsLegendChip(color: AppTheme.Colors.ochre, label: "Active")
                        if window.hasComparison, let compShort = window.comparisonShortLabel {
                            VitalsLegendChip(color: AppTheme.Colors.coral, label: "vs \(compShort)", style: .dashed)
                        } else if periodData.averageTDEE != nil {
                            VitalsLegendChip(color: AppTheme.Colors.coral, label: "Avg", style: .dashed)
                        }
                        Spacer(minLength: 4)
                        Text(explorerFooterLabel(explorer: periodData, window: window))
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.85))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .padding(.top, 2)
                } else if explorer.isLoading || isLoading {
                    PeriodCardLoadingPlaceholder()
                } else {
                    PeriodCardEmptyPlaceholder("No basal or active energy recorded in \(window.primaryLabel.lowercased()).")
                }
            }
        }
        .periodExplorerTask(
            id: queryTaskKey,
            isEnabled: isAuthorized && !isDefaultWindow && vitalsStore != nil && healthStore != nil,
            state: $explorer,
            onResetSelection: {
                selectedDay = nil
                selectedPeriodBucket = nil
            }
        ) { win in
            guard let vitalsStore, let healthStore else { return nil }
            return await vitalsStore.loadEnergyComparison(healthStore: healthStore, window: win)
        }
    }

    private var displayDay: EnergyDayBucket? {
        selectedDay ?? summary?.today
    }

    private var headerReadoutKcal: Double? {
        if isDefaultWindow {
            return displayDay?.tdeeKcal
        }
        if let bucket = selectedPeriodBucket {
            return bucket.tdeeKcal
        }
        return explorer.summary?.headlineTDEE
    }

    private var basalValueText: String {
        if isDefaultWindow {
            guard let day = displayDay, day.tdeeKcal > 0 else { return "—" }
            return Energy7dSummary.formatKcal(day.basalKcal)
        }
        if let bucket = selectedPeriodBucket, bucket.tdeeKcal > 0 {
            return Energy7dSummary.formatKcal(bucket.basalKcal)
        }
        if let b = explorer.summary?.headlineBasal, b > 0 {
            return Energy7dSummary.formatKcal(b)
        }
        return "—"
    }

    private var activeValueText: String {
        if isDefaultWindow {
            guard let day = displayDay, day.tdeeKcal > 0 else { return "—" }
            return Energy7dSummary.formatKcal(day.activeKcal)
        }
        if let bucket = selectedPeriodBucket, bucket.tdeeKcal > 0 {
            return Energy7dSummary.formatKcal(bucket.activeKcal)
        }
        if let a = explorer.summary?.headlineActive, a > 0 {
            return Energy7dSummary.formatKcal(a)
        }
        return "—"
    }

    private var basalCaptionText: String {
        if isDefaultWindow {
            if let share = displayDay?.basalShare {
                return "\(Int((share * 100).rounded()))%"
            }
            return "Resting"
        }
        if let share = selectedPeriodBucket?.basalShare {
            return "\(Int((share * 100).rounded()))%"
        }
        if let b = explorer.summary?.headlineBasal, let t = explorer.summary?.headlineTDEE, t > 0 {
            return "\(Int(((b / t) * 100).rounded()))%"
        }
        return "Resting"
    }

    private var activeCaptionText: String {
        if isDefaultWindow {
            if let share = displayDay?.activeShare {
                return "\(Int((share * 100).rounded()))%"
            }
            return "Burn"
        }
        if let share = selectedPeriodBucket?.activeShare {
            return "\(Int((share * 100).rounded()))%"
        }
        if let a = explorer.summary?.headlineActive, let t = explorer.summary?.headlineTDEE, t > 0 {
            return "\(Int(((a / t) * 100).rounded()))%"
        }
        return "Burn"
    }

    private var stepsValueText: String {
        if isDefaultWindow {
            guard let steps = displayDay?.stepCount, steps > 0 else { return "—" }
            return Energy7dSummary.formatSteps(steps)
        }
        if let bucket = selectedPeriodBucket {
            guard let steps = bucket.stepCount, steps > 0 else { return "—" }
            return Energy7dSummary.formatSteps(steps)
        }
        if let steps = explorer.summary?.headlineSteps, steps > 0 {
            return Energy7dSummary.formatSteps(steps)
        }
        return "—"
    }

    private var stepsUnitText: String {
        guard stepsValueText != "—" else { return "" }
        if !isDefaultWindow {
            if explorer.scale == .year {
                return "steps/d"
            }
            if explorer.scale != .day && selectedPeriodBucket == nil {
                return "steps/d"
            }
        }
        return "steps"
    }

    private var stepsCaptionText: String {
        if isDefaultWindow {
            let avgLabel: String? = {
                guard let avg = summary?.averageSteps,
                      let count = summary?.averagedStepsDayCount,
                      count > 0 else {
                    return nil
                }
                return "\(count)d avg \(Energy7dSummary.formatSteps(avg))"
            }()

            if selectedDay != nil {
                return avgLabel ?? "Daily"
            }
            if let avgLabel {
                return "Today · \(avgLabel)"
            }
            return "Today"
        }

        if selectedPeriodBucket != nil {
            switch explorer.scale {
            case .day: return "Hour"
            case .week, .month: return "Day"
            case .year: return "Daily avg"
            }
        }
        return explorer.scale == .day ? "Total" : "Daily avg"
    }

    private func deltaBadgeText(window: ResolvedPeriodWindow) -> String? {
        guard !isDefaultWindow, let delta = explorer.summary?.deltaTDEE else { return nil }
        let rounded = Int(delta.rounded())
        let sign = rounded > 0 ? "+" : ""
        let formatted = "\(sign)\(rounded.formatted(.number)) kcal"
        if window.hasComparison, let compShort = window.comparisonShortLabel {
            return "\(formatted) vs \(compShort)"
        }
        return formatted
    }

    private var deltaBadgeColor: Color {
        guard let delta = explorer.summary?.deltaTDEE else { return .secondary }
        if abs(delta) < 25 { return .secondary }
        return delta > 0 ? AppTheme.Colors.ochre : AppTheme.Colors.slateTeal
    }

    private func subtitleText(window: ResolvedPeriodWindow) -> String {
        if isDefaultWindow {
            if let selected = selectedDay {
                let isToday = (selected.id == summary?.today?.id)
                let dayLabel = isToday
                    ? "Today"
                    : selected.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                return "\(dayLabel) · TDEE"
            }
            if let avg = summary?.averageTDEE, let count = summary?.averagedDayCount, count > 0 {
                return "Today's TDEE · \(count)d avg \(Energy7dSummary.formatKcal(avg)) kcal"
            }
            return "TDEE · Basal + Active"
        }

        if let bucket = selectedPeriodBucket {
            let label = MultiScaleComparisonLineChart.formatPointDate(bucket.date, scale: window.scale)
            return "\(label) · \(explorer.scale == .year ? "Daily avg TDEE" : "TDEE")"
        }
        if window.hasComparison,
           let p = explorer.summary?.headlineTDEE,
           let c = explorer.summary?.comparisonHeadlineTDEE,
           let compShort = window.comparisonShortLabel {
            let prefix = explorer.scale == .day ? "Total" : "Avg"
            return "\(prefix) \(Energy7dSummary.formatKcal(p)) vs \(Energy7dSummary.formatKcal(c)) (\(compShort))"
        }
        if let head = explorer.summary?.headlineTDEE {
            if explorer.scale == .day {
                return "\(window.primaryLabel) · Total \(Energy7dSummary.formatKcal(head)) kcal"
            }
            return "\(window.primaryLabel) · Avg \(Energy7dSummary.formatKcal(head)) kcal/day"
        }
        return "\(window.primaryLabel) · Basal + Active"
    }

    private func explorerFooterLabel(
        explorer: EnergyPeriodComparisonSummary,
        window: ResolvedPeriodWindow
    ) -> String {
        guard let bucket = selectedPeriodBucket else { return "Hold & drag" }
        let tol = MultiScaleComparisonLineChart.matchTolerance(for: window.scale)
        if window.hasComparison,
           let comp = explorer.nearestComparison(to: bucket.plotDate, maxDistance: tol) {
            let cDate = MultiScaleComparisonLineChart.formatPointDate(comp.originalDate, scale: window.scale)
            return "\(cDate): \(Energy7dSummary.formatKcal(comp.value)) kcal"
        }
        return self.explorer.scale == .year ? "Avg/day" : "TDEE"
    }

    private func explorerEnergyChart(_ data: EnergyPeriodComparisonSummary) -> some View {
        let unitComponent = data.window.scale.bucketCalendarStep
        let barWidthRatio: Double = data.window.scale == .month ? 0.72 : 0.62

        return Chart {
            ForEach(data.buckets) { bucket in
                let isDimmed = selectedPeriodBucket != nil && selectedPeriodBucket?.id != bucket.id

                if bucket.basalKcal > 0 {
                    BarMark(
                        x: .value("Time", bucket.date, unit: unitComponent),
                        yStart: .value("Floor", 0),
                        yEnd: .value("Basal", bucket.basalKcal),
                        width: .ratio(barWidthRatio)
                    )
                    .foregroundStyle(AppTheme.Colors.barGradient(for: AppTheme.Colors.slateTeal, dimmed: isDimmed))
                    .cornerRadius(bucket.activeKcal > 0 ? 2 : 5)
                }

                if bucket.activeKcal > 0 {
                    BarMark(
                        x: .value("Time", bucket.date, unit: unitComponent),
                        yStart: .value("Basal", bucket.basalKcal),
                        yEnd: .value("TDEE", bucket.tdeeKcal),
                        width: .ratio(barWidthRatio)
                    )
                    .foregroundStyle(AppTheme.Colors.barGradient(for: AppTheme.Colors.ochre, dimmed: isDimmed))
                    .cornerRadius(5)
                }
            }

            MultiScaleComparisonLineChart.comparisonOverlayMarks(
                points: data.comparisonPoints,
                tint: AppTheme.Colors.coral,
                opacity: 0.82
            )

            if !data.window.hasComparison, let avg = data.averageTDEE, avg > 0 {
                RuleMark(y: .value("Avg TDEE", avg))
                    .foregroundStyle(AppTheme.Colors.coral.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [4, 4]))
            }

            if let selected = selectedPeriodBucket {
                RuleMark(x: .value("Selected", selected.plotDate))
                    .foregroundStyle(AppTheme.Colors.ochre.opacity(0.40))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
            }
        }
        .chartXScale(domain: data.window.xAxisDomain)
        .chartYScale(domain: data.yAxisDomain)
        .chartXAxis {
            MultiScaleComparisonLineChart.multiScaleXAxis(scale: data.window.scale)
        }
        .chartYAxis {
            MultiScaleComparisonLineChart.trailingYAxis(format: Energy7dSummary.formatKcal)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            DateChartScrubOverlay(
                proxy: proxy,
                onScrubDate: { date in
                    let nearest = data.nearestBucket(to: date)
                    if nearest != selectedPeriodBucket {
                        selectedPeriodBucket = nearest
                    }
                },
                onEnd: {
                    if selectedPeriodBucket != nil {
                        withAnimation(AppTheme.Animations.scrubRelease) {
                            selectedPeriodBucket = nil
                        }
                    }
                }
            )
        }
        .disableChartAxisAnimations()
    }

    private func energyChart(_ data: Energy7dSummary) -> some View {
        let todayDate = data.today?.date

        return Chart {
            ForEach(data.days) { day in
                let isDimmed = selectedDay != nil && selectedDay?.id != day.id

                if day.basalKcal > 0 {
                    BarMark(
                        x: .value("Day", day.date, unit: .day),
                        yStart: .value("Floor", 0),
                        yEnd: .value("Basal", day.basalKcal),
                        width: .ratio(0.56)
                    )
                    .foregroundStyle(AppTheme.Colors.barGradient(for: AppTheme.Colors.slateTeal, dimmed: isDimmed))
                    .cornerRadius(day.activeKcal > 0 ? 3 : 6)
                }

                if day.activeKcal > 0 {
                    BarMark(
                        x: .value("Day", day.date, unit: .day),
                        yStart: .value("Basal", day.basalKcal),
                        yEnd: .value("TDEE", day.tdeeKcal),
                        width: .ratio(0.56)
                    )
                    .foregroundStyle(AppTheme.Colors.barGradient(for: AppTheme.Colors.ochre, dimmed: isDimmed))
                    .cornerRadius(6)
                }
            }

            if let avg = data.averageTDEE, avg > 0 {
                RuleMark(y: .value("Avg TDEE", avg))
                    .foregroundStyle(AppTheme.Colors.coral.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 3) {
                        Text("Avg \(Energy7dSummary.formatKcal(avg))")
                            .font(.system(size: 10, weight: .semibold, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(AppTheme.Colors.coral)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                                    .fill(AppTheme.Colors.cardSurface.opacity(0.92))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                                    .strokeBorder(AppTheme.Colors.coral.opacity(0.28), lineWidth: 0.75)
                            )
                    }
            }

            if let selected = selectedDay {
                RuleMark(x: .value("Selected", selected.midpoint))
                    .foregroundStyle(AppTheme.Colors.ochre.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
            }
        }
        .chartXScale(domain: data.xAxisDomain)
        .chartYScale(domain: data.yAxisDomain)
        .chartXAxis {
            AxisMarks(values: data.days.map(\.date)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        let isToday = todayDate.map { Calendar.current.isDate(date, inSameDayAs: $0) } ?? false
                        Text(isToday ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 10, weight: isToday ? .semibold : .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(isToday ? .primary : .secondary)
                    }
                }
            }
        }
        .chartYAxis {
            MultiScaleComparisonLineChart.trailingYAxis(format: Energy7dSummary.formatKcal)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            DateChartScrubOverlay(
                proxy: proxy,
                onScrubDate: { date in
                    let nearest = data.nearestDay(to: date)
                    if nearest != selectedDay {
                        selectedDay = nearest
                    }
                },
                onEnd: {
                    if selectedDay != nil {
                        withAnimation(AppTheme.Animations.scrubRelease) {
                            selectedDay = nil
                        }
                    }
                }
            )
        }
        .disableChartAxisAnimations()
    }
}
