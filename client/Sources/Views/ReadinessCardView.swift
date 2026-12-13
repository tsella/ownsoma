import SwiftUI

enum ReadinessTier: String, Equatable, Sendable, Codable {
    case optimal = "Optimal"
    case good = "Good"
    case fair = "Fair"
    case recover = "Take It Easy"

    var color: Color {
        switch self {
        case .optimal: return AppTheme.Colors.emerald
        case .good: return AppTheme.Colors.slateTeal
        case .fair: return AppTheme.Colors.ochre
        case .recover: return AppTheme.Colors.coral
        }
    }

    var textColor: Color {
        switch self {
        case .optimal, .good: return AppTheme.Colors.tealText
        case .fair: return AppTheme.Colors.ochreText
        case .recover: return AppTheme.Colors.coralText
        }
    }

    static func forScore(_ score: Int) -> ReadinessTier {
        switch score {
        case 85...100: return .optimal
        case 70...84: return .good
        case 55...69: return .fair
        default: return .recover
        }
    }
}

enum ReadinessFactorKind: String, Equatable, Sendable, Codable {
    case hrv
    case rhr
    case sleep
    case temp
}

struct ReadinessFactor: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let kind: ReadinessFactorKind?
    let title: String
    let icon: String
    let valueText: String
    let detailText: String
    let score: Double // 0...100
    let weight: Double
    let tier: ReadinessTier
    let rawNumericValue: Double?

    init(
        id: String,
        kind: ReadinessFactorKind? = nil,
        title: String,
        icon: String,
        valueText: String,
        detailText: String,
        score: Double,
        weight: Double,
        tier: ReadinessTier,
        rawNumericValue: Double? = nil
    ) {
        self.id = id
        self.kind = kind ?? ReadinessFactorKind(rawValue: id)
        self.title = title
        self.icon = icon
        self.valueText = valueText
        self.detailText = detailText
        self.score = score
        self.weight = weight
        self.tier = tier
        self.rawNumericValue = rawNumericValue
    }

    var resolvedKind: ReadinessFactorKind? {
        kind ?? ReadinessFactorKind(rawValue: id)
    }

    func displayValue(units: MeasurementUnitPreference) -> String {
        guard resolvedKind == .temp else { return valueText }
        if let deltaC = rawNumericValue, deltaC.isFinite {
            return units.formatTempDelta(deltaC: deltaC)
        }
        return valueText
    }
}

struct ReadinessSummary: Equatable, Sendable, Codable {
    let score: Int?
    let tier: ReadinessTier
    let insight: String
    let factors: [ReadinessFactor]
    let sevenDayFactorScores: [String: Double]?

    init(
        score: Int?,
        tier: ReadinessTier,
        insight: String,
        factors: [ReadinessFactor],
        sevenDayFactorScores: [String: Double]? = nil
    ) {
        self.score = score
        self.tier = tier
        self.insight = insight
        self.factors = factors
        self.sevenDayFactorScores = sevenDayFactorScores
    }

    var availableFactorCount: Int { factors.count }

    private static func clamp(_ value: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(hi, Swift.max(lo, value))
    }

    static func build(
        hrvToday: Double?,
        hrvBaseline14d: Double?,
        rhrToday: Double?,
        rhrBaseline14d: Double?,
        sleepHours24h: Double?,
        restorativeSleepShare: Double?,
        sleepEfficiency: Double? = nil,
        wristTempTodayC: Double?,
        wristTempBaseline14dC: Double?,
        sevenDayFactorScores: [String: Double]? = nil
    ) -> ReadinessSummary {
        var factors: [ReadinessFactor] = []

        if let hrv = hrvToday, hrv > 0 {
            let score: Double
            let detail: String
            if let base = hrvBaseline14d, base > 0 {
                let ratio = hrv / base
                score = clamp(78.0 + (ratio - 1.0) * 110.0, min: 15, max: 100)
                let pct = Int(((ratio - 1.0) * 100.0).rounded())
                detail = abs(pct) <= 2 ? "at 14d avg" : "\(pct > 0 ? "+" : "")\(pct)% vs 14d"
            } else {
                score = clamp(50.0 + (hrv - 30.0) * 0.9, min: 25, max: 95)
                detail = "24h avg"
            }
            factors.append(ReadinessFactor(
                id: ReadinessFactorKind.hrv.rawValue,
                kind: .hrv,
                title: "HRV",
                icon: "waveform.path.ecg",
                valueText: "\(Int(hrv.rounded())) ms",
                detailText: detail,
                score: score,
                weight: 0.30,
                tier: ReadinessTier.forScore(Int(score.rounded()))
            ))
        }

        if let rhr = rhrToday, rhr > 0 {
            let score: Double
            let detail: String
            if let base = rhrBaseline14d, base > 0 {
                let delta = rhr - base
                score = clamp(80.0 - delta * 6.0, min: 15, max: 100)
                let roundedDelta = Int(delta.rounded())
                detail = roundedDelta == 0 ? "at 14d avg" : "\(roundedDelta > 0 ? "+" : "")\(roundedDelta) bpm vs 14d"
            } else {
                score = clamp(95.0 - max(0, rhr - 55.0) * 1.4, min: 30, max: 95)
                detail = "Latest"
            }
            factors.append(ReadinessFactor(
                id: ReadinessFactorKind.rhr.rawValue,
                kind: .rhr,
                title: "RHR",
                icon: "heart.fill",
                valueText: "\(Int(rhr.rounded())) bpm",
                detailText: detail,
                score: score,
                weight: 0.25,
                tier: ReadinessTier.forScore(Int(score.rounded()))
            ))
        }

        if let hours = sleepHours24h,
           let finalSleepScore = SleepScoreCalculator.continuousScore(
               asleepHours: hours,
               restorativeShare: restorativeSleepShare,
               efficiency: sleepEfficiency
           ) {
            let detail: String
            if let share = restorativeSleepShare, share.isFinite {
                detail = "\(Int((share * 100).rounded()))% deep+REM"
            } else {
                detail = "Last 24h"
            }
            factors.append(ReadinessFactor(
                id: ReadinessFactorKind.sleep.rawValue,
                kind: .sleep,
                title: "Sleep",
                icon: "bed.double.fill",
                valueText: Sleep24hSummary.formatDuration(hours * 3600.0),
                detailText: detail,
                score: finalSleepScore,
                weight: 0.30,
                tier: ReadinessTier.forScore(Int(finalSleepScore.rounded()))
            ))
        }

        if let temp = wristTempTodayC, let base = wristTempBaseline14dC {
            let delta = temp - base
            let absDelta = abs(delta)
            let score = clamp(100.0 - max(0, absDelta - 0.15) * 85.0, min: 15, max: 100)
            let formattedDelta = MeasurementUnitPreference.metric.formatTempDelta(deltaC: delta)
            factors.append(ReadinessFactor(
                id: ReadinessFactorKind.temp.rawValue,
                kind: .temp,
                title: "Wrist Temp",
                icon: "thermometer.medium",
                valueText: formattedDelta,
                detailText: absDelta <= 0.25 ? "within baseline" : "vs 14d avg",
                score: score,
                weight: 0.15,
                tier: ReadinessTier.forScore(Int(score.rounded())),
                rawNumericValue: delta
            ))
        }

        guard !factors.isEmpty else {
            return ReadinessSummary(
                score: nil,
                tier: .fair,
                insight: "Need recent HRV, RHR, or sleep data to calculate readiness.",
                factors: []
            )
        }

        let totalWeight = factors.reduce(0.0) { $0 + $1.weight }
        let weighted = factors.reduce(0.0) { $0 + $1.score * $1.weight } / totalWeight
        let finalScore = Int(clamp(weighted.rounded(), min: 0, max: 100))
        let tier = ReadinessTier.forScore(finalScore)

        return ReadinessSummary(
            score: finalScore,
            tier: tier,
            insight: buildInsight(tier: tier, factors: factors),
            factors: factors,
            sevenDayFactorScores: sevenDayFactorScores
        )
    }

    private static func buildInsight(tier: ReadinessTier, factors: [ReadinessFactor]) -> String {
        let lowest = factors.min { $0.score < $1.score }
        let highest = factors.max { $0.score < $1.score }

        switch tier {
        case .optimal:
            if let top = highest {
                return "Strong recovery led by \(top.title) (\(top.detailText)) — primed for peak effort."
            }
            return "All recovery signals look strong — primed for peak effort."
        case .good:
            return "Recovery signals are steady — ready for a normal training day."
        case .fair:
            if let low = lowest {
                return "\(low.title) is trailing (\(low.detailText)) — consider moderate intensity today."
            }
            return "Moderate recovery — keep effort steady today."
        case .recover:
            if let low = lowest {
                return "\(low.title) signals strain (\(low.detailText)) — prioritize rest and recovery."
            }
            return "Recovery signals show strain — prioritize rest today."
        }
    }
}

struct ReadinessCardView: View {
    let summary: ReadinessSummary?
    let isAuthorized: Bool
    let isLoading: Bool

    @AppStorage("cardCollapsed_readiness") private var isCollapsed = false
    @MeasurementUnitsSetting private var unitPref
    @ObservedObject private var designSystem = DesignSystemStore.shared

    private struct RadarAxis: Identifiable {
        let id: String
        let label: String
        let normalizedScore: Double // 0.0...1.0
    }

    var body: some View {
        let activeDesign = designSystem.activeDesign
        let hasExpandedHeroTitle = !isCollapsed
            && isAuthorized
            && summary?.score != nil
            && (activeDesign == .warmArchival || activeDesign == .botanicalJournal)

        CollapsibleCard(
            isCollapsed: $isCollapsed,
            accessibilityTitle: "Readiness",
            contentSpacing: hasExpandedHeroTitle ? 6 : AppTheme.Layout.cardContentSpacing
        ) {
            if !hasExpandedHeroTitle {
                DesignCardHeader(
                    title: "Readiness",
                    subtitle: isCollapsed ? subtitleText : nil,
                    accent: activeDesign == .botanicalJournal ? AppTheme.Colors.inkPrimary : nil
                )
            }
        } headerTrailing: {
            if isCollapsed, let score = summary?.score, let tier = summary?.tier {
                DesignHeaderBadge(
                    text: "\(score)",
                    unit: "/100",
                    tint: tier.color,
                    textColor: tier.textColor
                )
            }
        } content: {
            if !isAuthorized {
                Text("Grant Health access to calculate your personal readiness score.")
                    .font(.subheadline)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
                    .padding(.vertical, 8)
            } else if let summary, let score = summary.score {
                switch activeDesign {
                case .warmArchival:
                    warmArchivalBody(summary: summary, score: score)
                case .botanicalJournal:
                    botanicalJournalBody(summary: summary, score: score)
                case .archivalTerminal:
                    archivalTerminalBody(summary: summary, score: score)
                }
            } else if isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 44)
                    Spacer()
                }
            } else {
                Text("Not enough recent HealthKit data yet to score readiness.")
                    .font(.subheadline)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 32)
            }
        }
    }

    // MARK: - 1. Warm Archival Instrument Layout

    @ViewBuilder
    private func warmArchivalBody(summary: ReadinessSummary, score: Int) -> some View {
        let currentAxes = radarAxes(for: summary, overallScore: score)
        let avg7dAxes = radarBaselineAxes(for: summary)

        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        warmArchivalHeroLeft(summary: summary, score: score)
                        if avg7dAxes != nil {
                            radarLegendRow(isTerminal: false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HexagonalReadinessRadar(axes: currentAxes, baselineAxes: avg7dAxes)
                        .frame(width: 124, height: 124)
                }

                VStack(alignment: .leading, spacing: 14) {
                    warmArchivalHeroLeft(summary: summary, score: score)
                    if avg7dAxes != nil {
                        radarLegendRow(isTerminal: false)
                    }
                    HStack {
                        Spacer()
                        HexagonalReadinessRadar(axes: currentAxes, baselineAxes: avg7dAxes)
                            .frame(width: 124, height: 124)
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .clipShape(Rectangle())
            .overlay(
                ArchivalCornerBrackets(length: 9, lineWidth: 1.0, inset: 0)
            )

            Rectangle()
                .fill(AppTheme.Colors.subtleBorder)
                .frame(height: 1)

            let primaryFactors = primaryStripFactors(from: summary)
            if !primaryFactors.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(primaryFactors) { factor in
                        warmArchivalMetricColumn(factor)
                    }
                }
            }

            let extraFactors = summary.factors.filter { !["hrv", "rhr", "sleep"].contains($0.id) }
            if !extraFactors.isEmpty {
                VStack(spacing: 8) {
                    ForEach(extraFactors) { factor in
                        factorRow(factor)
                    }
                }
            }
        }
    }

    private func warmArchivalHeroLeft(summary: ReadinessSummary, score: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("READINESS")
                .font(.system(size: 11, weight: .bold, design: .default))
                .tracking(1.2)
                .foregroundColor(AppTheme.Colors.inkSecondary)

            Text("\(score)")
                .font(.system(size: 52, weight: .bold, design: .default))
                .foregroundColor(AppTheme.Colors.inkPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(calmStatusLine(for: summary))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(summary.tier.textColor)
                .monospacedDigit()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func warmArchivalMetricColumn(_ factor: ReadinessFactor) -> some View {
        let fraction = factor.score.isFinite ? max(0.06, min(1.0, factor.score / 100.0)) : 0.06
        let shortTitle = factor.id == "sleep" ? "SLEEP" : factor.title.uppercased()
        let displayVal = factor.displayValue(units: unitPref)

        return VStack(alignment: .leading, spacing: 5) {
            Text(shortTitle)
                .font(.system(size: 10.5, weight: .semibold, design: .default))
                .tracking(0.8)
                .foregroundColor(AppTheme.Colors.inkSecondary)
                .lineLimit(1)

            Text(displayVal)
                .font(.system(size: 16, weight: .bold, design: .default))
                .foregroundColor(AppTheme.Colors.inkPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)

            DesignProgressBar(progress: fraction, tint: factor.tier.color, height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 2. Botanical Field Journal Layout

    @ViewBuilder
    private func botanicalJournalBody(summary: ReadinessSummary, score: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Readiness")
                        .font(.system(size: 20, weight: .semibold, design: .serif))
                        .foregroundColor(AppTheme.Colors.inkPrimary)

                    Text("\(score)")
                        .font(.system(size: 54, weight: .regular, design: .serif))
                        .foregroundColor(AppTheme.Colors.inkPrimary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)

                    Text(botanicalCaption(for: summary))
                        .font(.system(size: 12.5, weight: .regular, design: .serif).italic())
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BotanicalSprigIllustration(readinessScore: score)
                    .frame(width: 96, height: 108)
            }

            Rectangle()
                .fill(AppTheme.Colors.subtleBorder)
                .frame(height: 1)

            let primaryFactors = primaryStripFactors(from: summary)
            if !primaryFactors.isEmpty {
                HStack(alignment: .center, spacing: 0) {
                    ForEach(Array(primaryFactors.enumerated()), id: \.element.id) { index, factor in
                        if index > 0 {
                            Rectangle()
                                .fill(AppTheme.Colors.subtleBorder)
                                .frame(width: 1, height: 32)
                                .padding(.horizontal, 8)
                        }
                        let displayVal = factor.displayValue(units: unitPref)
                        VStack(alignment: .center, spacing: 3) {
                            Text(factor.id == "sleep" ? "Sleep" : factor.title)
                                .font(.system(size: 11.5, weight: .medium, design: .serif))
                                .foregroundColor(AppTheme.Colors.inkSecondary)
                            Text(displayVal)
                                .font(.system(size: 15, weight: .semibold, design: .serif))
                                .foregroundColor(AppTheme.Colors.inkPrimary)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            let extraFactors = summary.factors.filter { !["hrv", "rhr", "sleep"].contains($0.id) }
            if !extraFactors.isEmpty {
                VStack(spacing: 8) {
                    ForEach(extraFactors) { factor in
                        factorRow(factor)
                    }
                }
            }
        }
    }

    private func botanicalCaption(for summary: ReadinessSummary) -> String {
        let lead: String
        switch summary.tier {
        case .optimal: lead = "resting steadily"
        case .good: lead = "recovering calmly"
        case .fair: lead = "holding steady"
        case .recover: lead = "seeking quiet rest"
        }
        if let hrv = summary.factors.first(where: { $0.id == "hrv" }) {
            return "\(lead) · \(hrv.detailText)"
        }
        if let first = summary.factors.first {
            return "\(lead) · \(first.detailText)"
        }
        return lead
    }

    // MARK: - 3. Archival Field Terminal Layout

    @ViewBuilder
    private func archivalTerminalBody(summary: ReadinessSummary, score: Int) -> some View {
        let currentAxes = radarAxes(for: summary, overallScore: score)
        let avg7dAxes = radarBaselineAxes(for: summary)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                TerminalGeodesicOrb(axes: currentAxes, baselineAxes: avg7dAxes)
                    .frame(width: 126, height: 126)
                    .padding(6)
                    .clipShape(Rectangle())
                    .overlay(
                        ArchivalCornerBrackets(length: 9, lineWidth: 1.0, inset: 0)
                    )

                VStack(alignment: .leading, spacing: 5) {
                    Text("READINESS INDEX")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .tracking(1.3)
                        .foregroundColor(AppTheme.Colors.inkSecondary)

                    HStack(alignment: .center, spacing: 10) {
                        Text("\(score)")
                            .font(.system(size: 50, weight: .bold, design: .monospaced))
                            .foregroundColor(AppTheme.Colors.inkPrimary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Circle()
                            .fill(summary.tier.color)
                            .frame(width: 8, height: 8)
                    }

                    Text(summary.tier.rawValue.uppercased())
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundColor(summary.tier.textColor)

                    if avg7dAxes != nil {
                        radarLegendRow(isTerminal: true)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            DesignCardHeader(title: "Vitals")

            VStack(spacing: 8) {
                ForEach(summary.factors) { factor in
                    terminalVitalRow(factor)
                }
            }
        }
    }

    private func terminalVitalRow(_ factor: ReadinessFactor) -> some View {
        let fraction = factor.score.isFinite ? max(0.06, min(1.0, factor.score / 100.0)) : 0.06
        let shortCode: String = {
            switch factor.id {
            case "hrv": return "HRV"
            case "rhr": return "RHR"
            case "sleep": return "SLEEP"
            case "temp": return "TEMP"
            default: return factor.title.uppercased()
            }
        }()

        let displayVal = factor.displayValue(units: unitPref)
        return HStack(spacing: 8) {
            Text(shortCode)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(AppTheme.Colors.inkSecondary)
                .frame(width: 46, alignment: .leading)

            Text(displayVal.uppercased())
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(AppTheme.Colors.inkPrimary)
                .monospacedDigit()
                .frame(minWidth: 62, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 4)

            DesignProgressBar(progress: fraction, tint: factor.tier.color, height: 5, segmentCount: 14)
        }
    }

    private var subtitleText: String {
        if let summary, summary.score != nil {
            return "\(summary.tier.rawValue) · vs 14-day baseline"
        }
        return "Daily recovery score"
    }

    private func calmStatusLine(for summary: ReadinessSummary) -> String {
        if let hrv = summary.factors.first(where: { $0.id == "hrv" }) {
            return "\(summary.tier.rawValue) · \(hrv.detailText)"
        }
        if let first = summary.factors.first {
            return "\(summary.tier.rawValue) · \(first.detailText)"
        }
        return "\(summary.tier.rawValue) · \(summary.availableFactorCount) signal\(summary.availableFactorCount == 1 ? "" : "s")"
    }

    private func radarAxes(for summary: ReadinessSummary, overallScore: Int) -> [RadarAxis] {
        let base = max(0.0, min(100.0, Double(overallScore)))
        func factorScore(_ id: String) -> Double? {
            guard let s = summary.factors.first(where: { $0.id == id })?.score, s.isFinite else { return nil }
            return max(0.0, min(100.0, s))
        }
        func norm(_ score: Double) -> Double {
            guard score.isFinite else { return 0.5 }
            return max(0.12, min(1.0, score / 100.0))
        }

        let hrv = factorScore("hrv")
        let rhr = factorScore("rhr")
        let sleep = factorScore("sleep")
        let temp = factorScore("temp")

        let autonomicScores = [hrv, rhr].compactMap { $0 }
        let strainBalance: Double = autonomicScores.isEmpty
            ? base
            : autonomicScores.reduce(0, +) / Double(autonomicScores.count)

        return [
            RadarAxis(id: "hrv", label: "HRV", normalizedScore: norm(hrv ?? base)),
            RadarAxis(id: "rhr", label: "RHR", normalizedScore: norm(rhr ?? base)),
            RadarAxis(id: "slp", label: "SLP", normalizedScore: norm(sleep ?? base)),
            RadarAxis(id: "tmp", label: "TMP", normalizedScore: norm(temp ?? base)),
            RadarAxis(id: "str", label: "STR", normalizedScore: norm(strainBalance)),
            RadarAxis(id: "rec", label: "REC", normalizedScore: norm(base))
        ]
    }

    private func radarBaselineAxes(for summary: ReadinessSummary) -> [RadarAxis]? {
        guard let map = summary.sevenDayFactorScores, !map.isEmpty else { return nil }
        func score(_ id: String) -> Double? {
            guard let v = map[id], v.isFinite else { return nil }
            return max(0.0, min(100.0, v))
        }
        func norm(_ s: Double) -> Double {
            guard s.isFinite else { return 0.5 }
            return max(0.12, min(1.0, s / 100.0))
        }
        let overall = score("overall") ?? {
            let vals = [score("hrv"), score("rhr"), score("sleep"), score("temp")].compactMap { $0 }
            return vals.isEmpty ? 75.0 : vals.reduce(0, +) / Double(vals.count)
        }()
        let hrv = score("hrv")
        let rhr = score("rhr")
        let sleep = score("sleep")
        let temp = score("temp")
        let autonomic = [hrv, rhr].compactMap { $0 }
        let strain = autonomic.isEmpty ? overall : autonomic.reduce(0, +) / Double(autonomic.count)

        return [
            RadarAxis(id: "hrv", label: "HRV", normalizedScore: norm(hrv ?? overall)),
            RadarAxis(id: "rhr", label: "RHR", normalizedScore: norm(rhr ?? overall)),
            RadarAxis(id: "slp", label: "SLP", normalizedScore: norm(sleep ?? overall)),
            RadarAxis(id: "tmp", label: "TMP", normalizedScore: norm(temp ?? overall)),
            RadarAxis(id: "str", label: "STR", normalizedScore: norm(strain)),
            RadarAxis(id: "rec", label: "REC", normalizedScore: norm(overall))
        ]
    }

    @ViewBuilder
    private func radarLegendRow(isTerminal: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(isTerminal ? AppTheme.Colors.inkPrimary.opacity(0.85) : AppTheme.Colors.teal)
                    .frame(width: 8, height: 2)
                Text(isTerminal ? "TODAY" : "Today")
                    .font(.system(size: 9.5, weight: .semibold, design: isTerminal ? .monospaced : .default))
                    .foregroundColor(AppTheme.Colors.inkSecondary)
            }
            HStack(spacing: 4) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 1))
                    p.addLine(to: CGPoint(x: 10, y: 1))
                }
                .stroke(
                    AppTheme.Colors.ochre,
                    style: StrokeStyle(lineWidth: 1.4, dash: [2.5, 2])
                )
                .frame(width: 10, height: 2)
                Text(isTerminal ? "7D AVG" : "7d avg")
                    .font(.system(size: 9.5, weight: .semibold, design: isTerminal ? .monospaced : .default))
                    .foregroundColor(AppTheme.Colors.inkSecondary)
            }
        }
    }

    private func primaryStripFactors(from summary: ReadinessSummary) -> [ReadinessFactor] {
        let order = ["hrv", "rhr", "sleep"]
        return order.compactMap { id in
            summary.factors.first(where: { $0.id == id })
        }
    }

    internal static func scoreRingProgress(for score: Int) -> Double {
        max(0.0, min(1.0, Double(score) / 100.0))
    }

    private func factorRow(_ factor: ReadinessFactor) -> some View {
        let factorColor = factor.tier.color
        let fraction = factor.score.isFinite ? max(0.06, min(1.0, factor.score / 100.0)) : 0.06
        let isBotanical = designSystem.activeDesign == .botanicalJournal
        let displayVal = factor.displayValue(units: unitPref)

        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: factor.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(factor.tier.textColor)
                    .frame(width: 16)

                Text(isBotanical ? factor.title : factor.title.uppercased())
                    .font(isBotanical ? .system(size: 12, weight: .medium, design: .serif) : .system(size: 10.5, weight: .semibold))
                    .tracking(isBotanical ? 0 : 0.6)
                    .foregroundColor(AppTheme.Colors.inkSecondary)

                Text(factor.detailText)
                    .font(.caption2)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
                    .lineLimit(1)

                Spacer()

                Text(displayVal)
                    .font(isBotanical ? .system(size: 13, weight: .semibold, design: .serif) : .system(.caption, design: .default).weight(.bold))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
                    .monospacedDigit()
            }

            DesignProgressBar(progress: fraction, tint: factorColor, height: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .designCardInset()
    }

    // MARK: - Native 6-Axis Hexagonal Radar (Warm Archival)

    private struct HexagonalReadinessRadar: View {
        let axes: [RadarAxis]
        var baselineAxes: [RadarAxis]? = nil

        private var layers: [PolygonRadarLayer] {
            guard axes.count == 6 else { return [] }
            var result: [PolygonRadarLayer] = []
            if let baselineAxes, baselineAxes.count == 6 {
                result.append(
                    PolygonRadarLayer(
                        values: baselineAxes.map(\.normalizedScore),
                        fillColor: AppTheme.Colors.ochre.opacity(0.14),
                        strokeColor: AppTheme.Colors.ochre.opacity(0.82),
                        lineWidth: 1.15,
                        dash: [3, 2.5],
                        minRadiusFraction: 0.12,
                        maxRadiusFraction: 1.0
                    )
                )
            }
            result.append(
                PolygonRadarLayer(
                    values: axes.map(\.normalizedScore),
                    fillColor: AppTheme.Colors.teal.opacity(0.42),
                    strokeColor: AppTheme.Colors.teal,
                    lineWidth: 1.4,
                    vertexDotColor: AppTheme.Colors.teal,
                    vertexDotRadius: 1.8,
                    minRadiusFraction: 0.12,
                    maxRadiusFraction: 1.0
                )
            )
            return result
        }

        var body: some View {
            PolygonRadarCanvas(
                labels: axes.count == 6 ? axes.map(\.label) : [],
                layers: layers,
                ringFractions: [0.33, 0.66, 1.0],
                radiusScale: 0.31,
                labelRadiusScale: 0.43,
                meshStrokeColor: AppTheme.Colors.inkSecondary.opacity(0.26),
                accessibilitySummary: "6-axis readiness radar chart with 7-day average"
            )
        }
    }

    // MARK: - Delicate Botanical Sprig Illustration (Botanical Field Journal)

    private struct BotanicalSprigIllustration: View {
        let readinessScore: Int

        var body: some View {
            let vibrancy = max(0.45, min(1.0, Double(readinessScore) / 100.0))

            Canvas { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let w = size.width
                let h = size.height

                func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
                    CGPoint(x: nx * w, y: ny * h)
                }

                let ink = AppTheme.Colors.inkPrimary.opacity(0.75)
                let sageWash = AppTheme.Colors.teal.opacity(0.28 + 0.34 * vibrancy)
                let sageHighlight = AppTheme.Colors.ochre.opacity(0.18 * vibrancy)

                // Graceful S-curved main stem
                var stem = Path()
                stem.move(to: pt(0.30, 0.94))
                stem.addCurve(
                    to: pt(0.58, 0.12),
                    control1: pt(0.46, 0.70),
                    control2: pt(0.42, 0.34)
                )
                context.stroke(
                    stem,
                    with: .color(ink),
                    style: StrokeStyle(lineWidth: 1.15, lineCap: .round)
                )

                // 7 watercolor-wash leaves with fine ink outline and midrib vein
                struct LeafSpec {
                    let base: CGPoint
                    let tip: CGPoint
                    let width: CGFloat
                }

                let leaves: [LeafSpec] = [
                    LeafSpec(base: pt(0.39, 0.78), tip: pt(0.14, 0.64), width: 0.12),
                    LeafSpec(base: pt(0.42, 0.72), tip: pt(0.72, 0.63), width: 0.13),
                    LeafSpec(base: pt(0.44, 0.58), tip: pt(0.15, 0.45), width: 0.13),
                    LeafSpec(base: pt(0.47, 0.52), tip: pt(0.80, 0.42), width: 0.13),
                    LeafSpec(base: pt(0.49, 0.38), tip: pt(0.24, 0.25), width: 0.11),
                    LeafSpec(base: pt(0.52, 0.32), tip: pt(0.82, 0.24), width: 0.11),
                    LeafSpec(base: pt(0.57, 0.16), tip: pt(0.60, 0.03), width: 0.09)
                ]

                for (idx, leaf) in leaves.enumerated() {
                    let dx = leaf.tip.x - leaf.base.x
                    let dy = leaf.tip.y - leaf.base.y
                    let len = max(1, hypot(dx, dy))
                    let nx = -dy / len
                    let ny = dx / len
                    let bulge = min(w, h) * leaf.width

                    let midX = (leaf.base.x + leaf.tip.x) * 0.5
                    let midY = (leaf.base.y + leaf.tip.y) * 0.5

                    let c1 = CGPoint(x: midX + nx * bulge, y: midY + ny * bulge)
                    let c2 = CGPoint(x: midX - nx * bulge, y: midY - ny * bulge)

                    var leafPath = Path()
                    leafPath.move(to: leaf.base)
                    leafPath.addQuadCurve(to: leaf.tip, control: c1)
                    leafPath.addQuadCurve(to: leaf.base, control: c2)
                    leafPath.closeSubpath()

                    context.fill(
                        leafPath,
                        with: .linearGradient(
                            Gradient(colors: [
                                idx % 3 == 0 ? sageHighlight : sageWash,
                                sageWash
                            ]),
                            startPoint: leaf.base,
                            endPoint: leaf.tip
                        )
                    )
                    context.stroke(
                        leafPath,
                        with: .color(ink),
                        style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)
                    )

                    var vein = Path()
                    vein.move(to: leaf.base)
                    vein.addLine(to: CGPoint(x: leaf.base.x + dx * 0.72, y: leaf.base.y + dy * 0.72))
                    context.stroke(
                        vein,
                        with: .color(ink.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 0.6, lineCap: .round)
                    )
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Botanical readiness sprig")
        }
    }

    // MARK: - Wireframe Geodesic / Radar Orb (Archival Field Terminal)

    private struct TerminalGeodesicOrb: View {
        let axes: [RadarAxis]
        var baselineAxes: [RadarAxis]? = nil

        private var layers: [PolygonRadarLayer] {
            guard axes.count == 6 else { return [] }
            var result: [PolygonRadarLayer] = []
            if let baselineAxes, baselineAxes.count == 6 {
                result.append(
                    PolygonRadarLayer(
                        values: baselineAxes.map(\.normalizedScore),
                        fillColor: AppTheme.Colors.ochre.opacity(0.15),
                        strokeColor: AppTheme.Colors.ochre.opacity(0.85),
                        lineWidth: 1.15,
                        lineCap: .square,
                        lineJoin: .miter,
                        dash: [3, 2.5],
                        minRadiusFraction: 0.16,
                        maxRadiusFraction: 0.96
                    )
                )
            }
            result.append(
                PolygonRadarLayer(
                    values: axes.map(\.normalizedScore),
                    fillColor: AppTheme.Colors.teal.opacity(0.24),
                    strokeColor: AppTheme.Colors.inkPrimary.opacity(0.90),
                    lineWidth: 1.25,
                    lineCap: .square,
                    lineJoin: .miter,
                    vertexDotColor: AppTheme.Colors.inkPrimary.opacity(0.9),
                    vertexDotRadius: 1.5,
                    minRadiusFraction: 0.16,
                    maxRadiusFraction: 0.96
                )
            )
            return result
        }

        var body: some View {
            PolygonRadarCanvas(
                labels: axes.count == 6 ? axes.map(\.label) : [],
                layers: layers,
                ringFractions: [0.38, 0.70, 1.0],
                radiusScale: 0.31,
                labelRadiusScale: 0.435,
                meshStrokeColor: AppTheme.Colors.inkSecondary.opacity(0.30),
                showOuterCircle: true,
                showTerminalBrackets: false,
                ringPolygonSpec: { ringIdx in
                    (sides: ringIdx == 0 ? 6 : 12, angleOffset: ringIdx == 1 ? .pi / 12.0 : 0)
                },
                accessibilitySummary: "Geodesic readiness radar with 7-day average"
            )
        }
    }
}
