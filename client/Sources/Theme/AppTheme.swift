import SwiftUI
import UIKit
import Charts

// MARK: - Design System Selection & Store (OwnSomaDesign & DesignTokenTable live in Shared/DesignTokens.swift)

@MainActor
final class DesignSystemStore: ObservableObject {
    static let shared = DesignSystemStore()

    private nonisolated static let snapshotLock = NSLock()
    private nonisolated(unsafe) static var _currentDesignSnapshot: OwnSomaDesign = {
        let raw = UserDefaults.standard.string(forKey: OwnSomaDesign.storageKey)
        return raw.flatMap(OwnSomaDesign.init(rawValue:)) ?? .warmArchival
    }()

    /// Thread-safe synchronous snapshot read by `AppTheme.Colors` and `AppTheme.Layout`.
    nonisolated static var currentDesignSnapshot: OwnSomaDesign {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return _currentDesignSnapshot
    }

    private nonisolated static func setCurrentDesignSnapshot(_ design: OwnSomaDesign) {
        snapshotLock.lock()
        _currentDesignSnapshot = design
        snapshotLock.unlock()
    }

    @Published var activeDesign: OwnSomaDesign

    private init() {
        let initial = Self.currentDesignSnapshot
        self.activeDesign = initial
    }

    func select(_ design: OwnSomaDesign) {
        guard activeDesign != design else { return }
        Self.setCurrentDesignSnapshot(design)
        UserDefaults.standard.set(design.rawValue, forKey: OwnSomaDesign.storageKey)
        activeDesign = design
    }
}

// MARK: - Theme Tokens (Backed by Shared `DesignTokenTable`)

/// Single source of truth for OwnSoma's 3-theme design tokens, card metrics, and animations.
enum AppTheme {
    enum Colors {
        private static var design: OwnSomaDesign {
            DesignSystemStore.currentDesignSnapshot
        }

        private static var tokens: DesignTokenSet {
            DesignTokenTable.tokens(for: design)
        }

        private static func adaptive(_ pair: DesignHexPair, alpha: CGFloat = 1.0) -> Color {
            Color(uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
                return UIColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: alpha
                )
            })
        }

        private static func hex(_ value: UInt32, alpha: Double = 1.0) -> Color {
            DesignTokenTable.hexColor(value, alpha: alpha)
        }

        // Brand & semantic accents (reactive to active OwnSomaDesign)
        static var teal: Color { hex(tokens.tealHex) }
        static var tealText: Color { adaptive(tokens.tealText) }
        static var ochre: Color { hex(tokens.ochreHex) }
        static var ochreText: Color { adaptive(tokens.ochreText) }
        static var coral: Color { hex(tokens.coralHex) }
        static var coralText: Color { adaptive(tokens.coralText) }
        static var coralDeep: Color { hex(tokens.coralDeepHex) }
        static var slateTeal: Color { hex(tokens.slateTealHex) }
        static var emerald: Color { hex(tokens.emeraldHex) }
        static var boneOnAccent: Color { hex(tokens.boneOnAccentHex) }

        // Sleep stages
        static var sleepAwake: Color { coral }
        static let sleepREM = DesignTokenTable.hexColor(DesignTokenTable.sleepREMHex)
        static let sleepCore = DesignTokenTable.hexColor(DesignTokenTable.sleepCoreHex)
        static let sleepDeep = DesignTokenTable.hexColor(DesignTokenTable.sleepDeepHex)

        // Adaptive archival surfaces, borders & ink (Light + Dark WCAG AA for all 3 designs)
        static var groupedBackground: Color { adaptive(tokens.groupedBackground) }
        static var cardSurface: Color { adaptive(tokens.cardSurface) }
        static var insetSurface: Color { adaptive(tokens.insetSurface) }
        static var cardBorder: Color { adaptive(tokens.cardBorder) }
        static var subtleBorder: Color { adaptive(tokens.subtleBorder) }
        static var inkPrimary: Color { adaptive(tokens.inkPrimary) }
        static var inkSecondary: Color { adaptive(tokens.inkSecondary) }

        static var cardShadow: Color {
            let active = design
            let activeTokens = DesignTokenTable.tokens(for: active)
            return Color(uiColor: UIColor { traits in
                if traits.userInterfaceStyle == .dark || activeTokens.cardShadowLightAlpha <= 0 {
                    return UIColor.clear
                }
                let hex = activeTokens.cardShadowLightHex
                return UIColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: CGFloat(activeTokens.cardShadowLightAlpha)
                )
            })
        }

        static var gridLine: Color { inkSecondary.opacity(0.20) }
        static var gridLineSoft: Color { inkSecondary.opacity(0.14) }
        static var trackFill: Color { inkPrimary.opacity(0.08) }
        static var destructive: Color { coral }
        static var warning: Color { ochre }
        static var typicalBandFill: Color { emerald.opacity(0.11) }

        // Splash screen palette
        static let splashBackgroundTop = DesignTokenTable.hexColor(DesignTokenTable.splashBackgroundTopHex)
        static let splashBackgroundBottom = DesignTokenTable.hexColor(DesignTokenTable.splashBackgroundBottomHex)
        static let splashViolet = DesignTokenTable.hexColor(DesignTokenTable.splashVioletHex)
        static let splashGlassSurface = Color.white.opacity(0.08)
        static let splashGlassBorder = Color.white.opacity(0.18)
        static let splashTitlePrimary = Color.white
        static let splashTitleSecondary = Color.white.opacity(0.68)
        static let splashBackdropGradient = LinearGradient(
            colors: [splashBackgroundTop, splashBackgroundBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        static func splashRingGradient(angle: Angle) -> AngularGradient {
            AngularGradient(
                colors: [splashViolet, teal, emerald, coral, ochre, splashViolet],
                center: .center,
                angle: angle
            )
        }

        // Dynamic gradients adapted to active theme accents
        static var heartLineGradient: LinearGradient {
            LinearGradient(
                colors: [coral, coralDeep],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var heartAreaGradient: LinearGradient {
            LinearGradient(
                colors: [coral.opacity(0.24), coral.opacity(0.06), coral.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var heartRangeGradient: LinearGradient {
            LinearGradient(
                colors: [coral.opacity(0.36), coral.opacity(0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var heartRangeHighlightedGradient: LinearGradient {
            LinearGradient(
                colors: [coral.opacity(0.65), coral.opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var workoutBandGradient: LinearGradient {
            LinearGradient(
                colors: [ochre.opacity(0.24), ochre.opacity(0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var workoutBandHighlightedGradient: LinearGradient {
            LinearGradient(
                colors: [ochre.opacity(0.38), ochre.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var sleepBandGradient: LinearGradient {
            LinearGradient(
                colors: [sleepDeep.opacity(0.18), sleepCore.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        static var sleepBandHighlightedGradient: LinearGradient {
            LinearGradient(
                colors: [sleepDeep.opacity(0.32), sleepCore.opacity(0.11)],
                startPoint: .top,
                endPoint: .bottom
            )
        }

        static var syncCategoryColors: [String: Color] {
            [
                "Heart Rate": coral,
                "Steps": slateTeal,
                "Sleep": emerald,
                "Workouts": ochre,
                "Other": teal
            ]
        }

        static func syncCategoryColor(for category: String) -> Color {
            if let exact = syncCategoryColors[category] {
                return exact
            }
            let lower = category.lowercased()
            if lower.contains("heart") || lower.contains("hrv") || lower.contains("pulse")
                || lower.contains("ecg") || lower.contains("vo2") || lower.contains("oxygen")
                || lower.contains("respiratory") || lower.contains("blood_pressure") {
                return coral
            }
            if lower.contains("step") || lower.contains("distance") || lower.contains("flight")
                || lower.contains("walk") || lower.contains("run") || lower.contains("gait")
                || lower.contains("stand") || lower.contains("stride") {
                return slateTeal
            }
            if lower.contains("sleep") || lower.contains("mindful") || lower.contains("temp") {
                return emerald
            }
            if lower.contains("workout") || lower.contains("energy") || lower.contains("exercise")
                || lower.contains("calorie") || lower.contains("cycling") || lower.contains("swim") {
                return ochre
            }
            return teal
        }

        static func barGradient(for color: Color, dimmed: Bool) -> LinearGradient {
            LinearGradient(
                colors: [
                    color.opacity(dimmed ? 0.28 : 0.96),
                    color.opacity(dimmed ? 0.16 : 0.72)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }

        static func trendAreaGradient(for color: Color) -> LinearGradient {
            LinearGradient(
                colors: [color.opacity(0.24), color.opacity(0.05), color.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    enum Layout {
        private static var design: OwnSomaDesign {
            DesignSystemStore.currentDesignSnapshot
        }

        static let screenHorizontalPadding: CGFloat = 20
        static let cardPadding: CGFloat = 20
        static let cardContentSpacing: CGFloat = 18
        static let cardStackSpacing: CGFloat = 20
        static let gridStroke = StrokeStyle(lineWidth: 0.5, dash: [3, 3])

        static var cardCornerRadius: CGFloat { DesignTokenTable.tokens(for: design).cardCornerRadius }
        static var insetCornerRadius: CGFloat { DesignTokenTable.tokens(for: design).insetCornerRadius }
        static var chipCornerRadius: CGFloat { DesignTokenTable.tokens(for: design).chipCornerRadius }
        static var buttonCornerRadius: CGFloat { DesignTokenTable.tokens(for: design).buttonCornerRadius }
        static var pillCornerRadius: CGFloat { DesignTokenTable.tokens(for: design).pillCornerRadius }
    }

    enum Typography {
        enum LabelRole: Equatable, Sendable {
            case sectionHeader
            case chip
            case caption
            case metricUnit
            case metadata
        }

        private static var design: OwnSomaDesign {
            DesignSystemStore.currentDesignSnapshot
        }

        static var fontDesign: Font.Design {
            fontDesign(for: design)
        }

        static func fontDesign(for activeDesign: OwnSomaDesign) -> Font.Design {
            activeDesign.fontDesign
        }

        static func numericFont(_ style: Font.TextStyle = .title3, weight: Font.Weight = .bold) -> Font {
            let active = design
            let resolvedWeight: Font.Weight = (active == .botanicalJournal && weight == .bold) ? .semibold : weight
            return .system(style, design: fontDesign(for: active)).weight(resolvedWeight)
        }

        static func numericFont(size: CGFloat, weight: Font.Weight = .bold) -> Font {
            let active = design
            let resolvedWeight: Font.Weight = (active == .botanicalJournal && weight == .bold) ? .semibold : weight
            return .system(size: size, weight: resolvedWeight, design: fontDesign(for: active))
        }

        /// Design-adaptive semantic label styling (`styledLabel(_:role:)`) eliminating repeated
        /// `isTerminal ? text.uppercased() : text` + tracking/font-design switches across cards.
        static func styledLabel(
            _ text: String,
            role: LabelRole,
            design overrideDesign: OwnSomaDesign? = nil
        ) -> Text {
            let active = overrideDesign ?? design
            let isTerminal = active.isTerminal
            let display = (isTerminal || role == .sectionHeader) ? text.uppercased() : text
            switch role {
            case .sectionHeader:
                return Text(display)
                    .font(.system(size: 10, weight: .semibold, design: isTerminal ? .monospaced : .default))
                    .tracking(isTerminal ? 1.0 : 0.6)
            case .chip:
                return Text(display)
                    .font(.system(size: 10.5, weight: .semibold, design: active.fontDesign))
                    .tracking(isTerminal ? 0.5 : 0)
            case .caption:
                return Text(display)
                    .font(.system(size: 10, weight: .medium, design: active.fontDesign))
            case .metricUnit:
                return Text(display)
                    .font(.system(size: 10, weight: .medium, design: isTerminal ? .monospaced : .default))
            case .metadata:
                return Text(display)
                    .font(.system(size: 11, weight: .medium, design: active.fontDesign))
            }
        }
    }

    enum Animations {
        /// Critically damped (`dampingFraction: 1.0`) so animating Swift Charts `BarMark` /
        /// `RectangleMark` heights and collapsible card frames never overshoots below zero
        /// (which triggers `[SwiftUI] Invalid frame dimension (negative or non-finite).`).
        static let collapse = Animation.spring(response: 0.32, dampingFraction: 1.0)
        static let chartUpdate = Animation.spring(response: 0.50, dampingFraction: 1.0)
        static let scrubRelease = Animation.easeOut(duration: 0.18)
        static let readoutUpdate = Animation.easeOut(duration: 0.14)
    }
}

// MARK: - Core Reusable Design Elements

/// Design-adaptive card section header that switches cleanly between Warm Archival Instrument,
/// Botanical Field Journal (editorial serif), and Archival Field Terminal (tracked mono + rule).
struct DesignCardHeader: View {
    let title: String
    var subtitle: String? = nil
    var accent: Color? = nil

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        switch designSystem.activeDesign {
        case .warmArchival:
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(.system(size: 11.5, weight: .bold, design: .default))
                    .tracking(1.2)
                    .foregroundColor(accent ?? AppTheme.Colors.inkSecondary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                }
            }

        case .botanicalJournal:
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundColor(accent ?? AppTheme.Colors.inkPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular, design: .serif).italic())
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                }
            }

        case .archivalTerminal:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(terminalHeading)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundColor(accent ?? AppTheme.Colors.inkPrimary)
                        .fixedSize(horizontal: true, vertical: false)
                    Rectangle()
                        .fill(AppTheme.Colors.cardBorder)
                        .frame(height: 1)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                }
            }
        }
    }

    private var terminalHeading: String {
        title.uppercased()
    }
}

/// Design-adaptive card header trailing badge/readout:
/// - Archival Terminal: crisp `28pt`-tall bordered rectangular pill (`pillCornerRadius`) matching `CardCollapseButton`
/// - Warm Archival / Botanical Journal: soft rounded pill when `alwaysPill == true`, or clean numeric readout + unit caption when `alwaysPill == false`.
struct DesignHeaderBadge: View {
    let text: String
    var unit: String? = nil
    var icon: String? = nil
    let tint: Color
    var textColor: Color? = nil
    var alwaysPill: Bool = false

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        let activeDesign = designSystem.activeDesign
        let resolvedTextColor = textColor ?? tint

        switch activeDesign {
        case .archivalTerminal:
            badgePill(isTerminal: true, resolvedTextColor: resolvedTextColor)

        case .warmArchival, .botanicalJournal:
            if alwaysPill {
                badgePill(isTerminal: false, resolvedTextColor: resolvedTextColor)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if let icon, !icon.isEmpty {
                        Image(systemName: icon)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(resolvedTextColor)
                    }
                    Text(text)
                        .font(AppTheme.Typography.numericFont(.title3, weight: .bold))
                        .foregroundColor(resolvedTextColor)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                    if let unit, !unit.isEmpty {
                        Text(unit)
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 1)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private func badgePill(isTerminal: Bool, resolvedTextColor: Color) -> some View {
        HStack(spacing: 4) {
            if let icon, !icon.isEmpty {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(resolvedTextColor)
            }
            Text(isTerminal ? text.uppercased() : text)
                .font(.system(
                    size: 11,
                    weight: isTerminal ? .bold : .semibold,
                    design: isTerminal ? .monospaced : AppTheme.Typography.fontDesign
                ))
                .foregroundColor(resolvedTextColor)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
            if let unit, !unit.isEmpty {
                Text(isTerminal ? unit.uppercased() : unit)
                    .font(.system(
                        size: isTerminal ? 9.5 : 10,
                        weight: isTerminal ? .semibold : .medium,
                        design: isTerminal ? .monospaced : AppTheme.Typography.fontDesign
                    ))
                    .foregroundColor(AppTheme.Colors.inkSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: 28)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                .fill(tint.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Design-adaptive horizontal progress bar:
/// - Warm Archival: crisp rounded fill bar
/// - Botanical Journal: translucent watercolor-wash capsule with subtle ink border
/// - Archival Terminal: segmented micro-bar level meter (`|||||||||......`)
struct DesignProgressBar: View {
    let progress: Double
    let tint: Color
    var height: CGFloat = 5
    var segmentCount: Int = 14

    @ObservedObject private var designSystem = DesignSystemStore.shared

    private var clampedProgress: Double {
        min(max(progress.isFinite ? progress : 0, 0), 1)
    }

    var body: some View {
        switch designSystem.activeDesign {
        case .warmArchival:
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: height * 0.5, style: .continuous)
                        .fill(AppTheme.Colors.trackFill)
                    RoundedRectangle(cornerRadius: height * 0.5, style: .continuous)
                        .fill(tint)
                        .frame(width: max(0, geo.size.width * clampedProgress))
                }
            }
            .frame(height: height)

        case .botanicalJournal:
            let barHeight = height + 2
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AppTheme.Colors.trackFill)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.45), tint.opacity(0.82)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, geo.size.width * clampedProgress))
                }
                .overlay(
                    Capsule()
                        .strokeBorder(tint.opacity(0.35), lineWidth: 0.6)
                )
            }
            .frame(height: barHeight)

        case .archivalTerminal:
            let count = max(4, segmentCount)
            let filled = Int((clampedProgress * Double(count)).rounded(.toNearestOrAwayFromZero))
            HStack(spacing: 2) {
                ForEach(0..<count, id: \.self) { idx in
                    Rectangle()
                        .fill(idx < filled ? tint : AppTheme.Colors.trackFill)
                        .frame(width: 3, height: max(8, height + 5))
                }
            }
            .frame(height: max(8, height + 5), alignment: .leading)
        }
    }
}

/// Design-adaptive clinical range track with optimal zone highlight and current marker dot.
struct DesignRangeTrack: View {
    let fraction: Double
    let optimalStart: Double
    let optimalEnd: Double
    let tint: Color
    let dotColor: Color

    @ObservedObject private var designSystem = DesignSystemStore.shared

    private var clampedFraction: Double {
        min(max(fraction.isFinite ? fraction : 0.5, 0), 1)
    }

    private var clampedStart: Double {
        min(max(optimalStart.isFinite ? optimalStart : 0.25, 0), 1)
    }

    private var clampedEnd: Double {
        min(max(optimalEnd.isFinite ? optimalEnd : 0.75, clampedStart), 1)
    }

    var body: some View {
        switch designSystem.activeDesign {
        case .warmArchival:
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let trackHeight: CGFloat = 8
                let dotDiameter: CGFloat = 8
                let xStart = width * clampedStart
                let xEnd = width * clampedEnd
                let dotX = min(max(width * clampedFraction, dotDiameter * 0.5), width - dotDiameter * 0.5)

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(AppTheme.Colors.trackFill)
                        .frame(height: trackHeight)

                    // Optimal zone wash
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(tint.opacity(0.24))
                        .frame(width: max(2, xEnd - xStart), height: trackHeight)
                        .offset(x: xStart)

                    // Crisp vertical zone divider ticks
                    Rectangle()
                        .fill(AppTheme.Colors.inkSecondary.opacity(0.55))
                        .frame(width: 1, height: trackHeight + 2)
                        .offset(x: xStart)

                    Rectangle()
                        .fill(AppTheme.Colors.inkSecondary.opacity(0.55))
                        .frame(width: 1, height: trackHeight + 2)
                        .offset(x: xEnd)

                    // Solid indicator dot with subtle surface ring
                    Circle()
                        .fill(dotColor)
                        .frame(width: dotDiameter, height: dotDiameter)
                        .overlay(
                            Circle()
                                .strokeBorder(AppTheme.Colors.cardSurface, lineWidth: 1.25)
                        )
                        .offset(x: dotX - dotDiameter * 0.5)
                }
                .frame(height: 14, alignment: .center)
            }
            .frame(height: 14)

        case .botanicalJournal:
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let trackHeight: CGFloat = 9
                let dotDiameter: CGFloat = 9
                let xStart = width * clampedStart
                let xEnd = width * clampedEnd
                let dotX = min(max(width * clampedFraction, dotDiameter * 0.5), width - dotDiameter * 0.5)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AppTheme.Colors.trackFill)
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.28), tint.opacity(0.52)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, xEnd - xStart), height: trackHeight)
                        .offset(x: xStart)

                    Circle()
                        .fill(dotColor)
                        .frame(width: dotDiameter, height: dotDiameter)
                        .overlay(
                            Circle()
                                .strokeBorder(AppTheme.Colors.inkPrimary.opacity(0.75), lineWidth: 1.1)
                        )
                        .offset(x: dotX - dotDiameter * 0.5)
                }
                .frame(height: 14, alignment: .center)
            }
            .frame(height: 14)

        case .archivalTerminal:
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let trackHeight: CGFloat = 5
                let markerSize: CGFloat = 7
                let xStart = width * clampedStart
                let xEnd = width * clampedEnd
                let fillWidth = max(2, width * clampedFraction)
                let markerX = min(max(width * clampedFraction, markerSize * 0.5), width - markerSize * 0.5)

                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(AppTheme.Colors.trackFill)
                        .frame(height: trackHeight)
                        .overlay(
                            Rectangle()
                                .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 0.75)
                        )

                    Rectangle()
                        .fill(tint.opacity(0.85))
                        .frame(width: fillWidth, height: trackHeight)

                    Rectangle()
                        .fill(AppTheme.Colors.inkPrimary.opacity(0.55))
                        .frame(width: 1, height: trackHeight + 4)
                        .offset(x: xStart)

                    Rectangle()
                        .fill(AppTheme.Colors.inkPrimary.opacity(0.55))
                        .frame(width: 1, height: trackHeight + 4)
                        .offset(x: xEnd)

                    Rectangle()
                        .fill(dotColor)
                        .frame(width: markerSize, height: markerSize)
                        .overlay(
                            Rectangle()
                                .strokeBorder(AppTheme.Colors.cardSurface, lineWidth: 0.8)
                        )
                        .offset(x: markerX - markerSize * 0.5)
                }
                .frame(height: 14, alignment: .center)
            }
            .frame(height: 14)
        }
    }
}

/// Design-adaptive action button:
/// - Warm Archival: solid teal pill (primary) / bordered inset pill (secondary)
/// - Botanical Journal: soft sage-tinted capsule with crisp 1pt ink outline
/// - Archival Terminal: sharp 3pt corner mono `[ TITLE ]` button
struct DesignActionButton: View {
    let title: String
    var isPrimary: Bool = true
    var isDisabled: Bool = false
    var isCompact: Bool = false
    /// Optional widest-string template (e.g. `"Confirm (10s)"`) kept hidden behind the live
    /// title so ticking countdowns maintain a constant width with zero layout jitter.
    var widthTemplate: String? = nil
    let action: () -> Void

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        Button(action: action) {
            buttonLabel
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
    }

    @ViewBuilder
    private func stableLabelText(_ displayTitle: String, template: String?) -> some View {
        ZStack {
            if let template, template != displayTitle {
                Text(template)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .accessibilityHidden(true)
            }
            Text(displayTitle)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var buttonLabel: some View {
        switch designSystem.activeDesign {
        case .warmArchival:
            stableLabelText(title, template: widthTemplate)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(isPrimary ? AppTheme.Colors.boneOnAccent : AppTheme.Colors.inkPrimary)
                .padding(.horizontal, isCompact ? 12 : 16)
                .padding(.vertical, 9)
                .background(
                    Capsule()
                        .fill(isPrimary ? AppTheme.Colors.teal : AppTheme.Colors.insetSurface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isPrimary ? Color.clear : AppTheme.Colors.cardBorder,
                            lineWidth: 1
                        )
                )

        case .botanicalJournal:
            stableLabelText(title, template: widthTemplate)
                .font(.system(size: 14, weight: .medium, design: .serif))
                .foregroundColor(AppTheme.Colors.inkPrimary)
                .padding(.horizontal, isCompact ? 13 : 18)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(isPrimary ? AppTheme.Colors.teal.opacity(0.24) : Color.clear)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(AppTheme.Colors.inkPrimary.opacity(0.72), lineWidth: 1)
                )

        case .archivalTerminal:
            stableLabelText(
                "[ \(title.uppercased()) ]",
                template: widthTemplate.map { "[ \($0.uppercased()) ]" }
            )
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .tracking(0.8)
            .foregroundColor(isPrimary ? AppTheme.Colors.cardSurface : AppTheme.Colors.inkPrimary)
            .padding(.horizontal, isCompact ? 10 : 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isPrimary ? AppTheme.Colors.inkPrimary : AppTheme.Colors.insetSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 1)
            )
        }
    }
}

/// Tracks monotonic request generations so an older, slower async fetch cannot overwrite
/// newer UI state after a refresh supersedes it.
struct FetchGenerationGuard: Sendable {
    private(set) var current: Int = 0

    mutating func beginNext() -> Int {
        current += 1
        return current
    }

    func isCurrent(_ generation: Int) -> Bool {
        generation == current
    }
}

/// Subtle 8pt archival viewfinder corner ticks (`┌ ┐ └ ┘`) for instrument-grade framing.
struct ArchivalCornerBrackets: View {
    var length: CGFloat = 8
    var lineWidth: CGFloat = 1
    var inset: CGFloat = 0
    var color: Color? = nil

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        if designSystem.activeDesign != .botanicalJournal {
            let strokeColor = color ?? AppTheme.Colors.inkSecondary.opacity(0.38)
            BracketsShape(length: length, inset: inset)
                .stroke(strokeColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .square, lineJoin: .miter))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct BracketsShape: Shape {
        let length: CGFloat
        let inset: CGFloat

        func path(in rect: CGRect) -> Path {
            let minX = rect.minX + inset
            let maxX = rect.maxX - inset
            let minY = rect.minY + inset
            let maxY = rect.maxY - inset
            let l = min(length, max(0, (maxX - minX) * 0.3), max(0, (maxY - minY) * 0.3))

            var path = Path()
            // Top-left ┌
            path.move(to: CGPoint(x: minX, y: minY + l))
            path.addLine(to: CGPoint(x: minX, y: minY))
            path.addLine(to: CGPoint(x: minX + l, y: minY))

            // Top-right ┐
            path.move(to: CGPoint(x: maxX - l, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY + l))

            // Bottom-left └
            path.move(to: CGPoint(x: minX, y: maxY - l))
            path.addLine(to: CGPoint(x: minX, y: maxY))
            path.addLine(to: CGPoint(x: minX + l, y: maxY))

            // Bottom-right ┘
            path.move(to: CGPoint(x: maxX - l, y: maxY))
            path.addLine(to: CGPoint(x: maxX, y: maxY))
            path.addLine(to: CGPoint(x: maxX, y: maxY - l))

            return path
        }
    }
}

/// Shared fold/collapse toggle button used in the header of every main card.
struct CardCollapseButton: View {
    @Binding var isCollapsed: Bool
    let cardTitle: String

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        let isTerminal = designSystem.activeDesign == .archivalTerminal

        Button {
            withAnimation(AppTheme.Animations.collapse) {
                isCollapsed.toggle()
            }
        } label: {
            Image(systemName: "chevron.up")
                .font(.caption.weight(.semibold))
                .foregroundColor(AppTheme.Colors.inkSecondary)
                .rotationEffect(.degrees(isCollapsed ? 180 : 0))
                .frame(width: 28, height: 28)
                .background(AppTheme.Colors.insetSurface)
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: isTerminal ? 3 : 14,
                        style: .continuous
                    )
                )
                .overlay(
                    RoundedRectangle(
                        cornerRadius: isTerminal ? 3 : 14,
                        style: .continuous
                    )
                    .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: isTerminal ? 1.0 : 0.75)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCollapsed ? "Expand \(cardTitle)" : "Collapse \(cardTitle)")
    }
}

/// Reusable design-adaptive card container with active theme surface, border, corner radius,
/// shadow, header alignment, and persistent fold/collapse affordance.
struct CollapsibleCard<HeaderLeading: View, HeaderTrailing: View, BodyContent: View>: View {
    @Binding var isCollapsed: Bool
    let accessibilityTitle: String
    let contentSpacing: CGFloat
    @ViewBuilder let headerLeading: () -> HeaderLeading
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let content: () -> BodyContent

    @ObservedObject private var designSystem = DesignSystemStore.shared

    init(
        isCollapsed: Binding<Bool>,
        accessibilityTitle: String,
        contentSpacing: CGFloat = AppTheme.Layout.cardContentSpacing,
        @ViewBuilder headerLeading: @escaping () -> HeaderLeading,
        @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing,
        @ViewBuilder content: @escaping () -> BodyContent
    ) {
        self._isCollapsed = isCollapsed
        self.accessibilityTitle = accessibilityTitle
        self.contentSpacing = contentSpacing
        self.headerLeading = headerLeading
        self.headerTrailing = headerTrailing
        self.content = content
    }

    var body: some View {
        let cornerRadius = AppTheme.Layout.cardCornerRadius
        let isTerminal = designSystem.activeDesign == .archivalTerminal

        VStack(alignment: .leading, spacing: isCollapsed ? 0 : contentSpacing) {
            HStack(alignment: .top, spacing: 12) {
                headerLeading()
                Spacer(minLength: 8)
                headerTrailing()
                CardCollapseButton(isCollapsed: $isCollapsed, cardTitle: accessibilityTitle)
            }

            if !isCollapsed {
                content()
            }
        }
        .padding(AppTheme.Layout.cardPadding)
        .background(AppTheme.Colors.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 1)
        )
        .shadow(
            color: AppTheme.Colors.cardShadow,
            radius: isTerminal ? 0 : 8,
            x: 0,
            y: isTerminal ? 0 : 3
        )
    }
}

/// Reusable compact vitals KPI tile (used in Heart Rate for RHR/HRV and Energy for Basal/Active).
struct MetricIndicatorTile: View {
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let unit: String
    let caption: String

    @ObservedObject private var designSystem = DesignSystemStore.shared

    private var valueFont: Font {
        let _ = designSystem.activeDesign
        return AppTheme.Typography.numericFont(.title3, weight: .bold)
    }

    private var titleFont: Font {
        switch designSystem.activeDesign {
        case .warmArchival:
            return .caption.weight(.semibold)
        case .botanicalJournal:
            return .system(size: 12, weight: .medium, design: .serif)
        case .archivalTerminal:
            return .system(size: 10.5, weight: .semibold, design: .monospaced)
        }
    }

    var body: some View {
        let isTerminal = designSystem.activeDesign == .archivalTerminal

        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: AppTheme.Layout.chipCornerRadius, style: .continuous)
                    .fill(tint.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(isTerminal ? title.uppercased() : title)
                        .font(titleFont)
                        .foregroundColor(AppTheme.Colors.inkPrimary.opacity(0.85))
                    if !caption.isEmpty {
                        Text("· \(caption)")
                            .font(isTerminal ? .system(size: 10, design: .monospaced) : .caption2)
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(valueFont)
                        .foregroundColor(AppTheme.Colors.inkPrimary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !unit.isEmpty {
                        Text(isTerminal ? unit.uppercased() : unit)
                            .font(isTerminal ? .system(size: 10, weight: .medium, design: .monospaced) : .caption2.weight(.medium))
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .designCardInset()
    }
}

/// Reusable iOS 16+ chart press-and-drag scrub overlay that translates touch X into a Date
/// without hijacking vertical `ScrollView` swipes.
struct DateChartScrubOverlay: View {
    let proxy: ChartProxy
    let onScrubDate: (Date) -> Void
    let onEnd: () -> Void

    @GestureState private var isScrubbing = false

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .gesture(
                    LongPressGesture(minimumDuration: 0.15)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .updating($isScrubbing) { value, state, _ in
                            if case .second(true, _) = value {
                                state = true
                            }
                        }
                        .onChanged { value in
                            guard case .second(true, let drag) = value,
                                  let location = drag?.location,
                                  let plotFrame = proxy.plotFrame else {
                                return
                            }
                            let origin = geometry[plotFrame].origin
                            let locationX = location.x - origin.x
                            guard locationX >= 0, locationX <= proxy.plotSize.width,
                                  let date = proxy.value(atX: locationX, as: Date.self) else {
                                return
                            }
                            onScrubDate(date)
                        }
                        .onEnded { _ in
                            onEnd()
                        }
                )
        }
        .onChange(of: isScrubbing) { _, active in
            if !active {
                onEnd()
            }
        }
    }
}

extension View {
    /// Applies standard OwnSoma inset surface chrome (`insetSurface` fill + `cardBorder` stroke)
    /// with a continuous rounded rectangle matching `AppTheme.Layout.insetCornerRadius`.
    func designCardInset(
        cornerRadius: CGFloat = AppTheme.Layout.insetCornerRadius,
        borderColor: Color = AppTheme.Colors.cardBorder,
        lineWidth: CGFloat = 1
    ) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppTheme.Colors.insetSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: lineWidth)
            )
    }

    /// Standard OwnSoma modal Form/List sheet chrome: hides default grouped background,
    /// applies `AppTheme.Colors.groupedBackground`, and tints controls with `AppTheme.Colors.tealText`.
    func themedFormSheet(ignoresSafeArea: Bool = false) -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(
                Group {
                    if ignoresSafeArea {
                        AppTheme.Colors.groupedBackground.ignoresSafeArea()
                    } else {
                        AppTheme.Colors.groupedBackground
                    }
                }
            )
            .tint(AppTheme.Colors.tealText)
    }

    /// Prevents parent SwiftUI `withAnimation` transactions from animating Swift Charts'
    /// internal `AxisMarks` scale-domain transitions, which otherwise log
    /// `[SwiftUI] Invalid frame dimension (negative or non-finite).` on every animated frame.
    func disableChartAxisAnimations() -> some View {
        transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}
