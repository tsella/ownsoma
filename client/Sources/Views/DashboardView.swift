import SwiftUI
import Charts
import UIKit

struct SyncDataPoint: Identifiable, Equatable, Sendable {
    var id: String { "\(type)-\(Int(date.timeIntervalSince1970))" }
    let date: Date
    let type: String
    let count: Int
    var density: Double = 0.8
}

struct ServerStat: Codable, Sendable {
    let date: String
    let type: String
    let count: Int
}

struct ServerStatsResponse: Codable, Sendable {
    let stats: [ServerStat]
    let totalRecords: Int?

    enum CodingKeys: String, CodingKey {
        case stats
        case totalRecords = "total_records"
    }
}

/// Precomputed lookup tables for `DashboardView` so 60–120Hz drag scrubbing performs O(log N)
/// month snapping and O(1) totals/breakdowns without filtering or sorting inside `body`.
struct SyncHistoryIndex: Equatable, Sendable {
    let visiblePoints: [SyncDataPoint]
    let sortedMonths: [Date]
    let visibleTotalByMonth: [Date: Int]
    let countByMonthAndCategory: [Date: [String: Int]]
    let totalByCategory: [String: Int]
    let visibleTotal: Int

    static let empty = SyncHistoryIndex(
        visiblePoints: [],
        sortedMonths: [],
        visibleTotalByMonth: [:],
        countByMonthAndCategory: [:],
        totalByCategory: [:],
        visibleTotal: 0
    )

    static func build(from allPoints: [SyncDataPoint], selectedCategory: String?) -> SyncHistoryIndex {
        var byMonthAndCat: [Date: [String: Int]] = [:]
        var visible: [SyncDataPoint] = []
        visible.reserveCapacity(allPoints.count)
        var visibleTotals: [Date: Int] = [:]
        var categoryTotals: [String: Int] = [:]
        var visibleSum = 0

        for point in allPoints {
            byMonthAndCat[point.date, default: [:]][point.type, default: 0] += point.count
            categoryTotals[point.type, default: 0] += point.count
            if selectedCategory == nil || point.type == selectedCategory {
                visible.append(point)
                visibleTotals[point.date, default: 0] += point.count
                visibleSum += point.count
            }
        }

        let months = visibleTotals.keys.sorted()
        return SyncHistoryIndex(
            visiblePoints: visible,
            sortedMonths: months,
            visibleTotalByMonth: visibleTotals,
            countByMonthAndCategory: byMonthAndCat,
            totalByCategory: categoryTotals,
            visibleTotal: visibleSum
        )
    }

    func total(for month: Date) -> Int {
        visibleTotalByMonth[month] ?? 0
    }

    func count(for month: Date, category: String) -> Int? {
        countByMonthAndCategory[month]?[category]
    }

    /// Binary search for the month closest to `date` in O(log M).
    func nearestMonth(to date: Date) -> Date? {
        guard !sortedMonths.isEmpty else { return nil }
        var low = 0
        var high = sortedMonths.count - 1
        while low < high {
            let mid = (low + high) / 2
            if sortedMonths[mid] < date {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return sortedMonths[0] }
        let before = sortedMonths[low - 1]
        let after = sortedMonths[low]
        return abs(before.timeIntervalSince(date)) <= abs(after.timeIntervalSince(date)) ? before : after
    }
}

struct DashboardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("lastSyncTimestamp") private var storedLastSync: Double = 0.0
    @AppStorage("cardCollapsed_syncHistory") private var isCollapsed = false
    @ObservedObject private var designSystem = DesignSystemStore.shared
    @EnvironmentObject var healthQueryManager: HealthQueryManager
    @EnvironmentObject var serverDiscoveryManager: ServerDiscoveryManager
    @EnvironmentObject var syncEngine: SyncEngine
    @AppStorage("customServerURL") private var customServerURL = ""

    @State private var syncData: [SyncDataPoint] = []
    @State private var dailySyncData: [SyncDataPoint] = []
    @State private var index: SyncHistoryIndex = .empty
    @State private var serverTotalRecords: Int = 0
    @State private var selectedMonth: Date?
    @State private var selectedCategory: String?
    @State private var isAllTimeMode = true
    @State private var explorer = PeriodExplorerState<PeriodSyncView>(scale: .month)
    private struct PeriodViewCacheKey: Equatable {
        let requestKey: PeriodExplorerState<PeriodSyncView>.RequestKey
        let selectedCategory: String?
        let syncCount: Int
        let dailyCount: Int
    }

    @State private var selectedPeriodBucketDate: Date?
    @State private var cachedPeriodViewKey: PeriodViewCacheKey?
    @State private var cachedServerCanonical: String?
    @State private var hasLoadedDiskCache = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var dailyFetchTask: Task<Void, Never>?
    @State private var fetchGuard = FetchGenerationGuard()
    @State private var lastRefreshCount: Int = 0

    private static let cacheKey = "dashboard_cache_months"
    private static let dailyCacheKey = "dashboard_cache_days"
    private static let cacheServerKey = "dashboard_cache_server_url"
    private static let baseCategories = ["Heart Rate", "Steps", "Sleep", "Workouts"]

    private static let monthLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yyyy"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    init() {}

    private var resolvedServerCanonical: String? {
        ServerResolver.resolve(
            override: customServerURL,
            discovered: serverDiscoveryManager.activeServerURL
        ).map(ServerResolver.canonical)
    }

    private func displayedCategories(periodView: PeriodSyncView?) -> [String] {
        var cats = Self.baseCategories
        let otherCount = isAllTimeMode
            ? (index.totalByCategory["Other"] ?? 0)
            : (periodView?.totalByCategory["Other"] ?? 0)
        if otherCount > 0 || selectedCategory == "Other" {
            cats.append("Other")
        }
        return cats
    }

    private var currentPeriodViewKey: PeriodViewCacheKey {
        PeriodViewCacheKey(
            requestKey: explorer.requestKey,
            selectedCategory: selectedCategory,
            syncCount: syncData.count,
            dailyCount: dailySyncData.count
        )
    }

    var body: some View {
        let window = explorer.resolvedWindow
        let periodView: PeriodSyncView? = {
            guard !isAllTimeMode else { return nil }
            if let cached = explorer.summary, cachedPeriodViewKey == currentPeriodViewKey {
                return cached
            }
            return buildPeriodSyncView(window: window)
        }()

        CollapsibleCard(isCollapsed: $isCollapsed, accessibilityTitle: "Sync History") {
            VStack(alignment: .leading, spacing: 4) {
                DesignCardHeader(title: "Sync History")

                if isAllTimeMode, let selectedMonth {
                    Text("\(Self.monthLabelFormatter.string(from: selectedMonth).uppercased())\(selectedCategory.map { " · \($0.uppercased())" } ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppTheme.Colors.tealText)
                        .monospacedDigit()
                } else if !isAllTimeMode, let scrubDate = selectedPeriodBucketDate {
                    let lbl = MultiScaleComparisonLineChart.formatPointDate(scrubDate, scale: explorer.scale)
                    Text("\(lbl.uppercased())\(selectedCategory.map { " · \($0.uppercased())" } ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppTheme.Colors.tealText)
                        .monospacedDigit()
                } else if !isAllTimeMode {
                    Text("\(window.primaryLabel.uppercased())\(selectedCategory.map { " · \($0.uppercased())" } ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                } else if let selectedCategory {
                    Text("\(selectedCategory.uppercased()) · ALL TIME")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppTheme.Colors.tealText)
                } else {
                    syncStatusSubtitle
                }
            }
        } headerTrailing: {
            DesignHeaderBadge(
                text: Self.formatCount(displayedHeaderCount(periodView: periodView)),
                unit: "records",
                tint: AppTheme.Colors.teal,
                textColor: AppTheme.Colors.tealText
            )
            .animation(AppTheme.Animations.readoutUpdate, value: selectedMonth)
            .animation(AppTheme.Animations.readoutUpdate, value: selectedPeriodBucketDate)
        } content: {
            syncScaleBar(window: window, periodView: periodView)

            Group {
                if isAllTimeMode {
                    if index.visiblePoints.isEmpty {
                        Text("No sync history available yet.")
                            .font(.subheadline)
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 48)
                    } else {
                        syncHistoryChart
                            .frame(height: 215)
                    }
                } else if let periodView, (!periodView.bars.isEmpty || !periodView.comparisonPoints.isEmpty) {
                    periodSyncChart(periodView: periodView, window: window)
                        .frame(height: 205)
                } else {
                    Text("No synced records in \(window.primaryLabel.lowercased()).")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 44)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Layout.insetCornerRadius, style: .continuous)
                    .fill(AppTheme.Colors.insetSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.Layout.insetCornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 1)
            )

            HStack(spacing: 6) {
                ForEach(displayedCategories(periodView: periodView), id: \.self) { type in
                    categoryPill(for: type, periodView: periodView)
                }
            }
        }
        .task {
            await loadDiskCacheIfNeeded()
        }
        .onChange(of: isAllTimeMode) { _, isAll in
            selectedMonth = nil
            selectedPeriodBucketDate = nil
            rebuildPeriodSyncViewIfNeeded()
            if !isAll {
                ensureDailyStatsLoaded()
            }
        }
        .onChange(of: explorer.requestKey) { oldKey, newKey in
            selectedPeriodBucketDate = nil
            rebuildPeriodSyncViewIfNeeded()
            if !isAllTimeMode && newKey.scale != .year && oldKey.scale != newKey.scale {
                ensureDailyStatsLoaded()
            }
        }
        .onChange(of: selectedCategory) {
            rebuildPeriodSyncViewIfNeeded()
        }
        .onChange(of: syncData) {
            rebuildPeriodSyncViewIfNeeded()
        }
        .onChange(of: dailySyncData) {
            rebuildPeriodSyncViewIfNeeded()
        }
        .onAppear {
            lastRefreshCount = healthQueryManager.totalRecordsSynced
            syncServerScopeIfNeeded()
            refreshData()
        }
        .onChange(of: customServerURL) {
            syncServerScopeIfNeeded()
            refreshData()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                syncServerScopeIfNeeded()
                refreshData()
            case .background:
                cancelRefresh()
            default:
                break
            }
        }
        .onChange(of: healthQueryManager.totalRecordsSynced) { _, newTotal in
            guard healthQueryManager.isSyncing else { return }
            if newTotal < lastRefreshCount {
                lastRefreshCount = newTotal
            } else if newTotal - lastRefreshCount >= 5000 {
                lastRefreshCount = newTotal
                refreshData()
            }
        }
        .onChange(of: healthQueryManager.isSyncing) { _, isSyncing in
            if !isSyncing {
                lastRefreshCount = healthQueryManager.totalRecordsSynced
                refreshData()
            }
        }
        .onChange(of: serverDiscoveryManager.activeServerURL) { _, newURL in
            syncServerScopeIfNeeded()
            if newURL != nil {
                refreshData()
            }
        }
    }

    @ViewBuilder
    private var syncStatusSubtitle: some View {
        HStack(spacing: 6) {
            if healthQueryManager.isSyncing {
                ProgressView()
                    .controlSize(.small)
                Text("auto-sync on")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if storedLastSync > 0 {
                Text("Last synced \(Date(timeIntervalSince1970: storedLastSync).formatted(date: .omitted, time: .shortened)) · auto-sync on")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if !syncData.isEmpty {
                Text("Restored from server · auto-sync on")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("No records synced yet.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var syncHistoryChart: some View {
        Chart {
            if let selectedMonth {
                RuleMark(x: .value("Selected Month", selectedMonth, unit: .month))
                    .foregroundStyle(Color.secondary.opacity(0.22))
                    .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
            }

            ForEach(index.visiblePoints) { item in
                let baseColor = AppTheme.Colors.syncCategoryColor(for: item.type)
                let isDimmed = (selectedMonth != nil && selectedMonth != item.date)

                BarMark(
                    x: .value("Date", item.date, unit: .month),
                    y: .value("Records", item.count),
                    width: .ratio(0.76)
                )
                .foregroundStyle(AppTheme.Colors.barGradient(for: baseColor, dimmed: isDimmed))
                .cornerRadius(4)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .year)) { value in
                AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                    .foregroundStyle(AppTheme.Colors.gridLine)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(.dateTime.year()))
                            .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            MultiScaleComparisonLineChart.trailingYAxis(format: Self.formatCount)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            DateChartScrubOverlay(
                proxy: proxy,
                onScrubDate: { date in
                    let nearest = index.nearestMonth(to: date)
                    if nearest != selectedMonth {
                        selectedMonth = nearest
                    }
                },
                onEnd: {
                    if selectedMonth != nil {
                        withAnimation(AppTheme.Animations.scrubRelease) {
                            selectedMonth = nil
                        }
                    }
                }
            )
        }
        .disableChartAxisAnimations()
    }

    private func categoryPill(for type: String, periodView: PeriodSyncView?) -> some View {
        let activeDesign = designSystem.activeDesign
        let fontDesign = AppTheme.Typography.fontDesign(for: activeDesign)
        let pillRadius = AppTheme.Layout.insetCornerRadius
        let color = AppTheme.Colors.syncCategoryColor(for: type)
        let isSoloed = (selectedCategory == type)
        let isDimmed = (selectedCategory != nil && !isSoloed)
        let pillCount: Int? = {
            if isAllTimeMode {
                return selectedMonth.flatMap { index.count(for: $0, category: type) }
            }
            if let scrub = selectedPeriodBucketDate {
                return periodView?.countByBucketAndCategory[scrub]?[type]
            }
            return periodView?.totalByCategory[type]
        }()
        let shortName = (type == "Heart Rate") ? "Heart" : type

        return Button {
            withAnimation(AppTheme.Animations.collapse) {
                let nextCategory = isSoloed ? nil : type
                selectedCategory = nextCategory
                index = SyncHistoryIndex.build(from: syncData, selectedCategory: nextCategory)
            }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                    Text(shortName)
                        .font(.system(size: 10.5, weight: .semibold, design: fontDesign))
                        .foregroundColor(AppTheme.Colors.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                if let pillCount, pillCount > 0 {
                    Text(Self.formatCount(pillCount))
                        .font(.system(size: 10, weight: .semibold, design: fontDesign))
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: pillRadius, style: .continuous)
                    .fill(isSoloed ? color.opacity(0.15) : AppTheme.Colors.insetSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: pillRadius, style: .continuous)
                    .strokeBorder(isSoloed ? color.opacity(0.45) : AppTheme.Colors.cardBorder, lineWidth: 1)
            )
            .opacity(isDimmed ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Multi-Scale Sync Explorer & Period Comparison

    private struct PeriodSyncView {
        let bars: [SyncDataPoint]
        let sortedBucketDates: [Date]
        let totalByBucket: [Date: Int]
        let countByBucketAndCategory: [Date: [String: Int]]
        let totalByCategory: [String: Int]
        let primaryTotal: Int
        let comparisonTotal: Int?
        let comparisonPoints: [TimeSeriesBucketPoint]
        let yMax: Int

        /// Binary search for the bucket date closest to `date` in O(log B).
        func nearestBucketDate(to date: Date) -> Date? {
            guard !sortedBucketDates.isEmpty else { return nil }
            var low = 0
            var high = sortedBucketDates.count - 1
            while low < high {
                let mid = (low + high) / 2
                if sortedBucketDates[mid] < date {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low == 0 { return sortedBucketDates[0] }
            let before = sortedBucketDates[low - 1]
            let after = sortedBucketDates[low]
            return abs(before.timeIntervalSince(date)) <= abs(after.timeIntervalSince(date)) ? before : after
        }
    }

    private func rebuildPeriodSyncViewIfNeeded() {
        if isAllTimeMode {
            explorer.clearSummary()
            cachedPeriodViewKey = nil
        } else {
            explorer.summary = buildPeriodSyncView(window: explorer.resolvedWindow)
            cachedPeriodViewKey = currentPeriodViewKey
        }
    }

    private func displayedHeaderCount(periodView: PeriodSyncView?) -> Int {
        if isAllTimeMode {
            if let selectedMonth {
                return index.total(for: selectedMonth)
            }
            if selectedCategory != nil {
                return index.visibleTotal
            }
            return max(healthQueryManager.totalRecordsSynced, serverTotalRecords)
        }
        if let scrub = selectedPeriodBucketDate, let bucketVal = periodView?.totalByBucket[scrub] {
            return bucketVal
        }
        return periodView?.primaryTotal ?? 0
    }

    @ViewBuilder
    private func syncScaleBar(window: ResolvedPeriodWindow, periodView: PeriodSyncView?) -> some View {
        let deltaInfo: (text: String, textColor: Color, fillColor: Color)? = {
            guard window.hasComparison,
                  let compTotal = periodView?.comparisonTotal,
                  let pTotal = periodView?.primaryTotal,
                  let compShort = window.comparisonShortLabel else {
                return nil
            }
            let diff = pTotal - compTotal
            let sign = diff > 0 ? "+" : (diff < 0 ? "-" : "")
            let text = "\(sign)\(Self.formatCount(abs(diff))) vs \(compShort)"
            let fillColor: Color = diff > 0 ? AppTheme.Colors.emerald : (diff < 0 ? AppTheme.Colors.coral : AppTheme.Colors.inkSecondary)
            let textColor: Color = diff > 0 ? AppTheme.Colors.tealText : (diff < 0 ? AppTheme.Colors.coralText : AppTheme.Colors.inkSecondary)
            return (text, textColor, fillColor)
        }()

        PeriodComparisonBar(
            state: $explorer,
            window: window,
            accent: AppTheme.Colors.teal,
            deltaBadgeText: deltaInfo?.text,
            deltaBadgeColor: deltaInfo?.textColor ?? .secondary,
            deltaBadgeFillColor: deltaInfo?.fillColor,
            isAllTimeSelected: $isAllTimeMode
        )
    }

    private func buildPeriodSyncView(window: ResolvedPeriodWindow) -> PeriodSyncView {
        let cal = Calendar.current
        let sourcePoints: [SyncDataPoint] = window.scale == .year
            ? Self.convertUTCToLocalMonthPoints(syncData, calendar: cal)
            : dailySyncData

        var bars: [SyncDataPoint] = []
        var totalByBucket: [Date: Int] = [:]
        var byBucketAndCat: [Date: [String: Int]] = [:]
        var totalByCat: [String: Int] = [:]
        var pTotal = 0

        for pt in sourcePoints where pt.date >= window.primaryStart && pt.date < window.primaryEnd {
            let bDate = window.scale == .year
                ? (cal.date(from: cal.dateComponents([.year, .month], from: pt.date)) ?? pt.date)
                : cal.startOfDay(for: pt.date)
            byBucketAndCat[bDate, default: [:]][pt.type, default: 0] += pt.count
            totalByCat[pt.type, default: 0] += pt.count
            if selectedCategory == nil || pt.type == selectedCategory {
                bars.append(SyncDataPoint(date: bDate, type: pt.type, count: pt.count))
                totalByBucket[bDate, default: 0] += pt.count
                pTotal += pt.count
            }
        }

        var compPoints: [TimeSeriesBucketPoint] = []
        var compTotal: Int?
        if let cStart = window.comparisonStart, let cEnd = window.comparisonEnd, window.hasComparison {
            var compByBucket: [Date: Int] = [:]
            var cSum = 0
            for pt in sourcePoints where pt.date >= cStart && pt.date < cEnd {
                guard selectedCategory == nil || pt.type == selectedCategory else { continue }
                let bDate = window.scale == .year
                    ? (cal.date(from: cal.dateComponents([.year, .month], from: pt.date)) ?? pt.date)
                    : cal.startOfDay(for: pt.date)
                compByBucket[bDate, default: 0] += pt.count
                cSum += pt.count
            }
            compTotal = cSum
            for (bDate, count) in compByBucket {
                let plotSource = ComparisonMetricSummary.bucketPlotDate(
                    bucketStart: bDate, scale: window.scale, windowStart: cStart, windowEnd: cEnd
                )
                if let aligned = window.alignComparisonDate(plotSource, calendar: cal) {
                    compPoints.append(TimeSeriesBucketPoint(
                        date: aligned,
                        originalDate: bDate,
                        value: Double(count)
                    ))
                }
            }
            compPoints.sort { $0.date < $1.date }
        }

        let maxPrimary = totalByBucket.values.max() ?? 0
        let maxComp = Int((compPoints.map(\.value).max() ?? 0).rounded())
        let yMax = max(10, Int(ceil(Double(max(maxPrimary, maxComp)) * 1.15)))

        return PeriodSyncView(
            bars: bars,
            sortedBucketDates: totalByBucket.keys.sorted(),
            totalByBucket: totalByBucket,
            countByBucketAndCategory: byBucketAndCat,
            totalByCategory: totalByCat,
            primaryTotal: pTotal,
            comparisonTotal: compTotal,
            comparisonPoints: compPoints,
            yMax: yMax
        )
    }

    private static func convertUTCToLocalMonthPoints(_ points: [SyncDataPoint], calendar: Calendar) -> [SyncDataPoint] {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return points.compactMap { pt in
            let comps = utcCal.dateComponents([.year, .month], from: pt.date)
            guard let localMonth = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) else {
                return nil
            }
            return SyncDataPoint(date: localMonth, type: pt.type, count: pt.count)
        }
    }

    private func periodSyncChart(periodView: PeriodSyncView, window: ResolvedPeriodWindow) -> some View {
        let unitComp: Calendar.Component = window.scale == .year ? .month : .day
        let barRatio: Double = window.scale == .day ? 0.45 : (window.scale == .month ? 0.72 : 0.62)

        return Chart {
            if let scrub = selectedPeriodBucketDate {
                RuleMark(x: .value("Selected", scrub, unit: unitComp))
                    .foregroundStyle(Color.secondary.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
            }

            ForEach(periodView.bars) { item in
                let baseColor = AppTheme.Colors.syncCategoryColor(for: item.type)
                let isDimmed = (selectedPeriodBucketDate != nil && selectedPeriodBucketDate != item.date)
                BarMark(
                    x: .value("Date", item.date, unit: unitComp),
                    y: .value("Records", item.count),
                    width: .ratio(barRatio)
                )
                .foregroundStyle(AppTheme.Colors.barGradient(for: baseColor, dimmed: isDimmed))
                .cornerRadius(4)
            }

            MultiScaleComparisonLineChart.comparisonOverlayMarks(
                points: periodView.comparisonPoints,
                tint: AppTheme.Colors.slateTeal,
                pointSymbolSize: 40
            )
        }
        .chartXScale(domain: window.xAxisDomain)
        .chartYScale(domain: 0...periodView.yMax)
        .chartXAxis {
            if window.scale == .day {
                AxisMarks(values: [window.primaryStart]) { value in
                    AxisValueLabel(centered: true) {
                        if let d = value.as(Date.self) {
                            Text(d.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            } else {
                MultiScaleComparisonLineChart.multiScaleXAxis(scale: window.scale)
            }
        }
        .chartYAxis {
            MultiScaleComparisonLineChart.trailingYAxis(format: Self.formatCount)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            DateChartScrubOverlay(
                proxy: proxy,
                onScrubDate: { date in
                    let nearest = periodView.nearestBucketDate(to: date)
                    if nearest != selectedPeriodBucketDate {
                        selectedPeriodBucketDate = nearest
                    }
                },
                onEnd: {
                    if selectedPeriodBucketDate != nil {
                        withAnimation(AppTheme.Animations.scrubRelease) {
                            selectedPeriodBucketDate = nil
                        }
                    }
                }
            )
        }
        .disableChartAxisAnimations()
    }

    static func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        } else {
            return "\(count)"
        }
    }

    private func syncServerScopeIfNeeded() {
        let current = resolvedServerCanonical
        if let previous = cachedServerCanonical, let current, previous != current {
            clearCachedDashboardState()
        }
        if let current {
            cachedServerCanonical = current
        }
    }

    private func clearCachedDashboardState() {
        dailyFetchTask?.cancel()
        dailyFetchTask = nil
        syncData = []
        dailySyncData = []
        index = .empty
        serverTotalRecords = 0
        selectedMonth = nil
        selectedPeriodBucketDate = nil
        explorer.clearSummary()
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
        UserDefaults.standard.removeObject(forKey: Self.dailyCacheKey)
        UserDefaults.standard.removeObject(forKey: Self.cacheServerKey)
    }

    private func loadDiskCacheIfNeeded() async {
        guard !hasLoadedDiskCache else { return }
        hasLoadedDiskCache = true

        let targetCanonical = resolvedServerCanonical
        let storedCanonical = UserDefaults.standard.string(forKey: Self.cacheServerKey)
        if let targetCanonical, let storedCanonical, targetCanonical != storedCanonical {
            clearCachedDashboardState()
            cachedServerCanonical = targetCanonical
            return
        }
        if cachedServerCanonical == nil {
            cachedServerCanonical = targetCanonical ?? storedCanonical
        }

        let monthsData = UserDefaults.standard.data(forKey: Self.cacheKey)
        let daysData = UserDefaults.standard.data(forKey: Self.dailyCacheKey)
        guard monthsData != nil || daysData != nil else { return }

        let activeCategory = selectedCategory
        let decoded: ([SyncDataPoint]?, SyncHistoryIndex?, Int?, [SyncDataPoint]?) = await Task.detached(priority: .utility) {
            var mPoints: [SyncDataPoint]?
            var mIndex: SyncHistoryIndex?
            var mTotal: Int?
            if let monthsData,
               let response = try? JSONDecoder().decode(ServerStatsResponse.self, from: monthsData) {
                let pts = Self.buildPoints(from: response.stats, localMidnight: false)
                mPoints = pts
                mIndex = SyncHistoryIndex.build(from: pts, selectedCategory: activeCategory)
                mTotal = response.totalRecords ?? pts.reduce(0) { $0 + $1.count }
            }
            var dPoints: [SyncDataPoint]?
            if let daysData,
               let dailyResp = try? JSONDecoder().decode(ServerStatsResponse.self, from: daysData) {
                dPoints = Self.buildPoints(from: dailyResp.stats, localMidnight: true)
            }
            return (mPoints, mIndex, mTotal, dPoints)
        }.value

        guard !Task.isCancelled else { return }
        guard resolvedServerCanonical == targetCanonical,
              cachedServerCanonical == (targetCanonical ?? storedCanonical) else { return }
        // Only apply disk cache if live fetch hasn't already populated newer data.
        if syncData.isEmpty, let pts = decoded.0, let idx = decoded.1, let total = decoded.2 {
            syncData = pts
            index = (selectedCategory == activeCategory)
                ? idx
                : SyncHistoryIndex.build(from: pts, selectedCategory: selectedCategory)
            serverTotalRecords = total
        }
        if dailySyncData.isEmpty, let dPts = decoded.3 {
            dailySyncData = dPts
        }
        rebuildPeriodSyncViewIfNeeded()
    }

    private func cancelRefresh() {
        _ = fetchGuard.beginNext()
        fetchTask?.cancel()
        fetchTask = nil
        dailyFetchTask?.cancel()
        dailyFetchTask = nil
    }

    private func refreshData() {
        fetchTask?.cancel()
        dailyFetchTask?.cancel()
        dailyFetchTask = nil
        let generation = fetchGuard.beginNext()
        fetchTask = Task { @MainActor in
            await Task.yield()
            await fetchDashboardStats(generation: generation)
        }
        if !isAllTimeMode && explorer.scale != .year {
            ensureDailyStatsLoaded()
        }
    }

    private func ensureDailyStatsLoaded() {
        dailyFetchTask?.cancel()
        dailyFetchTask = Task { @MainActor in
            guard let serverURL = ServerResolver.resolve(
                override: customServerURL,
                discovered: serverDiscoveryManager.activeServerURL
            ) else { return }
            let apiKey = ServerResolver.loadApiKey()
            guard !apiKey.isEmpty else { return }
            let deviceId = ServerResolver.loadOrCreateDeviceId()
            do {
                let data = try await syncEngine.fetchStats(
                    serverURL: serverURL,
                    apiKey: apiKey,
                    timeScale: "days",
                    deviceId: deviceId,
                    scope: "all"
                )
                guard !Task.isCancelled else { return }
                let decoded: [SyncDataPoint]? = await Task.detached(priority: .utility) {
                    guard let resp = try? JSONDecoder().decode(ServerStatsResponse.self, from: data) else {
                        return nil
                    }
                    return Self.buildPoints(from: resp.stats, localMidnight: true)
                }.value
                guard !Task.isCancelled, let decoded else { return }
                let canonical = ServerResolver.canonical(serverURL)
                guard resolvedServerCanonical == canonical else { return }
                UserDefaults.standard.set(data, forKey: Self.dailyCacheKey)
                UserDefaults.standard.set(canonical, forKey: Self.cacheServerKey)
                cachedServerCanonical = canonical
                if decoded != dailySyncData {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        dailySyncData = decoded
                    }
                }
            } catch {
                if !(error is CancellationError) {
                    DataDonorLogger.shared.log(
                        "Dashboard daily stats fetch failed (\(DataDonorLogger.sanitizedErrorTag(error)))",
                        level: .warn
                    )
                }
            }
        }
    }

    @MainActor
    private func fetchDashboardStats(generation: Int) async {
        guard let serverURL = ServerResolver.resolve(
            override: customServerURL,
            discovered: serverDiscoveryManager.activeServerURL
        ) else { return }
        let apiKey = ServerResolver.loadApiKey()
        guard !apiKey.isEmpty else { return }
        let deviceId = ServerResolver.loadOrCreateDeviceId()

        do {
            let data = try await syncEngine.fetchStats(
                serverURL: serverURL,
                apiKey: apiKey,
                timeScale: "months",
                deviceId: deviceId,
                scope: "all"
            )
            guard !Task.isCancelled, fetchGuard.isCurrent(generation) else { return }

            let activeCategory = selectedCategory
            let decoded: ([SyncDataPoint], SyncHistoryIndex, Int?)? = await Task.detached(priority: .utility) {
                guard let response = try? JSONDecoder().decode(ServerStatsResponse.self, from: data) else {
                    return nil
                }
                let points = Self.buildPoints(from: response.stats, localMidnight: false)
                let builtIndex = SyncHistoryIndex.build(from: points, selectedCategory: activeCategory)
                return (points, builtIndex, response.totalRecords)
            }.value

            guard !Task.isCancelled, fetchGuard.isCurrent(generation),
                  let (newPoints, newIndex, reportedTotal) = decoded else {
                return
            }

            // Guard against an older server (pre-`scope=all`, omitting `total_records`) wiping
            // a valid cached chart when a reinstalled device reconnects with a new `device_id`.
            if newPoints.isEmpty && reportedTotal == nil && !syncData.isEmpty {
                return
            }

            if let reportedTotal {
                healthQueryManager.reconcileServerTotalRecords(reportedTotal)
            }

            let resolvedTotal = reportedTotal ?? newPoints.reduce(0) { $0 + $1.count }
            let canonical = ServerResolver.canonical(serverURL)
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
            UserDefaults.standard.set(canonical, forKey: Self.cacheServerKey)
            cachedServerCanonical = canonical
            applyUpdatedData(points: newPoints, index: newIndex, serverTotal: resolvedTotal, animated: true)
        } catch {
            if !(error is CancellationError) {
                DataDonorLogger.shared.log(
                    "Dashboard monthly stats fetch failed (\(DataDonorLogger.sanitizedErrorTag(error)))",
                    level: .warn
                )
            }
        }
    }

    nonisolated private static func normalizeSyncCategory(_ raw: String) -> String {
        switch raw {
        case "Heart Rate", "Steps", "Sleep", "Workouts", "Other":
            return raw
        default:
            break
        }
        let lower = raw.lowercased()
        if lower.contains("heart") || lower.contains("hrv") || lower.contains("pulse")
            || lower.contains("ecg") || lower.contains("vo2") || lower.contains("oxygen")
            || lower.contains("respiratory") || lower.contains("blood_pressure") {
            return "Heart Rate"
        }
        if lower.contains("step") || lower.contains("distance") || lower.contains("flight")
            || lower.contains("walk") || lower.contains("run") || lower.contains("gait")
            || lower.contains("stand") || lower.contains("stride") {
            return "Steps"
        }
        if lower.contains("sleep") || lower.contains("mindful") || lower.contains("temp") {
            return "Sleep"
        }
        if lower.contains("workout") || lower.contains("energy") || lower.contains("exercise")
            || lower.contains("calorie") || lower.contains("cycling") || lower.contains("swim") {
            return "Workouts"
        }
        return "Other"
    }

    nonisolated private static func buildPoints(from serverStats: [ServerStat], localMidnight: Bool) -> [SyncDataPoint] {
        var grouped: [Date: [String: Int]] = [:]
        for stat in serverStats {
            let parsed = localMidnight
                ? IsoDayFormatter.dateLocal(from: stat.date)
                : IsoDayFormatter.dateUTC(from: stat.date)
            if let date = parsed {
                let category = normalizeSyncCategory(stat.type)
                grouped[date, default: [:]][category, default: 0] += stat.count
            }
        }

        let categoryOrder = ["Heart Rate", "Steps", "Sleep", "Workouts", "Other"]
        var newPoints: [SyncDataPoint] = []
        for date in grouped.keys.sorted() {
            guard let counts = grouped[date] else { continue }
            for cat in categoryOrder {
                if let count = counts[cat], count > 0 {
                    newPoints.append(SyncDataPoint(date: date, type: cat, count: count))
                }
            }
        }
        return newPoints
    }

    @MainActor
    private func applyUpdatedData(
        points: [SyncDataPoint],
        index newIndex: SyncHistoryIndex,
        serverTotal: Int,
        animated: Bool
    ) {
        guard points != syncData || serverTotal != serverTotalRecords else { return }
        // Rebuild index if selectedCategory changed while decoding off-actor.
        let finalIndex = (selectedCategory == nil && newIndex.visiblePoints.count == points.count)
            ? newIndex
            : SyncHistoryIndex.build(from: points, selectedCategory: selectedCategory)

        let nextSelectedMonth: Date? = selectedMonth.flatMap {
            finalIndex.visibleTotalByMonth[$0] != nil ? $0 : nil
        }

        if animated && UIApplication.shared.applicationState == .active {
            withAnimation(AppTheme.Animations.chartUpdate) {
                syncData = points
                index = finalIndex
                serverTotalRecords = serverTotal
                selectedMonth = nextSelectedMonth
            }
        } else {
            syncData = points
            index = finalIndex
            serverTotalRecords = serverTotal
            selectedMonth = nextSelectedMonth
        }
    }
}
