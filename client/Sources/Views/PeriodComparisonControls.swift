import SwiftUI
import Charts

/// Reusable Period Explorer state container shared across multi-scale dashboard cards
/// (`scale`, `periodOffset`, `comparisonMode`, `summary`, `isLoading`, and `requestKey`).
struct PeriodExplorerState<Summary> {
    var scale: ChartTimeScale = .day
    var periodOffset: Int = 0
    var comparisonMode: PeriodComparisonMode = .off
    var summary: Summary? = nil
    var isLoading: Bool = false

    struct RequestKey: Equatable, Sendable {
        let scale: ChartTimeScale
        let periodOffset: Int
        let comparisonMode: PeriodComparisonMode
    }

    var requestKey: RequestKey {
        RequestKey(scale: scale, periodOffset: periodOffset, comparisonMode: comparisonMode)
    }

    var isExploringHistory: Bool {
        scale != .day || periodOffset < 0 || comparisonMode != .off
    }

    var resolvedWindow: ResolvedPeriodWindow {
        ResolvedPeriodWindow.resolve(
            scale: scale,
            periodOffset: periodOffset,
            comparison: comparisonMode
        )
    }

    func isDefaultWindow(scale defaultScale: ChartTimeScale = .day) -> Bool {
        scale == defaultScale && periodOffset == 0 && comparisonMode == .off
    }

    func taskKey(authorized: Bool, extra: String = "") -> String {
        "\(extra)|\(scale.rawValue)|\(periodOffset)|\(comparisonMode.rawValue)|\(authorized)"
    }

    mutating func clearSummary() {
        summary = nil
        isLoading = false
    }

    mutating func setScale(_ next: ChartTimeScale) {
        scale = next
        periodOffset = 0
        comparisonMode = comparisonMode.normalized(for: next)
    }

    mutating func stepPeriod(by delta: Int) {
        periodOffset = min(0, periodOffset + delta)
    }

    mutating func resetToCurrent() {
        periodOffset = 0
    }

    mutating func setComparisonMode(_ mode: PeriodComparisonMode) {
        comparisonMode = mode.normalized(for: scale)
    }
}

/// Reusable compact chart legend chip (`dot`, `line`, `dashedDot`, or `square` swatch + label).
struct ChartLegendChip: View {
    enum SwatchStyle: Equatable, Sendable {
        case dot
        case line
        case dashedDot
        case square
    }

    let label: String
    let tint: Color
    var textColor: Color? = nil
    var swatch: SwatchStyle = .dot

    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        let activeDesign = designSystem.activeDesign
        HStack(spacing: 5) {
            switch swatch {
            case .dot:
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            case .line:
                Rectangle()
                    .fill(tint)
                    .frame(width: 10, height: 1.8)
            case .dashedDot:
                Circle()
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.3, dash: [2, 2]))
                    .frame(width: 7, height: 7)
            case .square:
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(tint)
                    .frame(width: 7, height: 7)
            }
            AppTheme.Typography.styledLabel(label, role: .caption, design: activeDesign)
                .foregroundColor(textColor ?? AppTheme.Colors.inkPrimary)
        }
    }
}

/// Shared polygonal radar chart canvas supporting concentric rings, geodesic overrides,
/// optional terminal corner brackets, multiple filled/stroked layers, vertex dots, and axis labels.
struct PolygonRadarLayer {
    let values: [Double]
    let fillColor: Color
    let strokeColor: Color
    var lineWidth: CGFloat = 1.3
    var lineCap: CGLineCap = .round
    var lineJoin: CGLineJoin = .round
    var dash: [CGFloat] = []
    var vertexDotColor: Color? = nil
    var vertexDotRadius: CGFloat = 1.8
    var minRadiusFraction: Double = 0.0
    var maxRadiusFraction: Double = 1.0
    var selectedVertexDotRadius: CGFloat? = nil
    var vertexDotFillColor: Color? = nil
    var vertexDotStrokeWidth: CGFloat = 0
    var selectedVertexDotStrokeWidth: CGFloat? = nil
    var presentMask: [Bool]? = nil
}

struct PolygonRadarCanvas: View {
    let labels: [String]
    let layers: [PolygonRadarLayer]
    var ringFractions: [CGFloat] = [0.33, 0.66, 1.0]
    var radiusScale: CGFloat = 0.34
    var labelRadiusScale: CGFloat = 0.45
    var meshStrokeColor: Color = AppTheme.Colors.inkSecondary.opacity(0.24)
    var showOuterCircle: Bool = false
    var showTerminalBrackets: Bool = false
    var ringPolygonSpec: ((Int) -> (sides: Int, angleOffset: CGFloat))? = nil
    var accessibilitySummary: String = "Radar chart"
    var labelGutter: CGSize? = nil
    var labelFontSize: CGFloat = 8.5
    var labelFontDesign: Font.Design = .monospaced
    var clampLabels: Bool = false
    var maxScaleTickText: String? = nil
    var selectedSpokeIndex: Int? = nil
    var selectedSpokeColor: Color = AppTheme.Colors.teal.opacity(0.75)
    var onTapSpoke: ((Int?) -> Void)? = nil

    var body: some View {
        Canvas { context, size in
            let count = labels.count
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, count >= 3 else {
                return
            }

            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius: CGFloat = {
                if let gutter = labelGutter {
                    return max(min((size.width - gutter.width * 2) * 0.5, (size.height - gutter.height * 2) * 0.5), 28)
                }
                return min(size.width, size.height) * radiusScale
            }()
            let labelRadius = min(size.width, size.height) * labelRadiusScale

            func spokeAngle(_ index: Int) -> CGFloat {
                CGFloat(-Double.pi / 2.0) + CGFloat(index) * (2.0 * .pi / CGFloat(count))
            }

            func vertex(_ index: Int, _ r: CGFloat) -> CGPoint {
                let theta = spokeAngle(index)
                return CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
            }

            if showTerminalBrackets {
                let pad: CGFloat = 6
                let arm: CGFloat = 12
                let bracketColor = AppTheme.Colors.inkSecondary.opacity(0.32)
                var brackets = Path()
                brackets.move(to: CGPoint(x: pad, y: pad + arm))
                brackets.addLine(to: CGPoint(x: pad, y: pad))
                brackets.addLine(to: CGPoint(x: pad + arm, y: pad))
                brackets.move(to: CGPoint(x: size.width - pad - arm, y: pad))
                brackets.addLine(to: CGPoint(x: size.width - pad, y: pad))
                brackets.addLine(to: CGPoint(x: size.width - pad, y: pad + arm))
                brackets.move(to: CGPoint(x: pad, y: size.height - pad - arm))
                brackets.addLine(to: CGPoint(x: pad, y: size.height - pad))
                brackets.addLine(to: CGPoint(x: pad + arm, y: size.height - pad))
                brackets.move(to: CGPoint(x: size.width - pad - arm, y: size.height - pad))
                brackets.addLine(to: CGPoint(x: size.width - pad, y: size.height - pad))
                brackets.addLine(to: CGPoint(x: size.width - pad, y: size.height - pad - arm))
                context.stroke(brackets, with: .color(bracketColor), lineWidth: 1.0)
            }

            if showOuterCircle {
                let outerRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                context.stroke(Path(ellipseIn: outerRect), with: .color(meshStrokeColor), lineWidth: 0.75)
            }

            for (ringIdx, frac) in ringFractions.enumerated() {
                let spec = ringPolygonSpec?(ringIdx) ?? (sides: count, angleOffset: 0)
                var poly = Path()
                for i in 0..<spec.sides {
                    let theta = CGFloat(-Double.pi / 2.0) + spec.angleOffset + CGFloat(i) * (2.0 * .pi / CGFloat(spec.sides))
                    let p = CGPoint(x: center.x + cos(theta) * radius * frac, y: center.y + sin(theta) * radius * frac)
                    if i == 0 { poly.move(to: p) } else { poly.addLine(to: p) }
                }
                poly.closeSubpath()
                let isOuter = frac >= 0.99
                context.stroke(
                    poly,
                    with: .color(meshStrokeColor.opacity(isOuter ? 1.0 : 0.65)),
                    lineWidth: isOuter ? 0.85 : 0.6
                )
            }

            for i in 0..<count {
                let isSelSpoke = (selectedSpokeIndex == i)
                var spoke = Path()
                spoke.move(to: center)
                spoke.addLine(to: vertex(i, radius))
                context.stroke(
                    spoke,
                    with: .color(isSelSpoke ? selectedSpokeColor : meshStrokeColor.opacity(0.72)),
                    lineWidth: isSelSpoke ? 1.4 : 0.65
                )
            }

            for layer in layers where layer.values.count == count {
                var path = Path()
                var pts: [CGPoint] = []
                for (i, raw) in layer.values.enumerated() {
                    let clamped = max(layer.minRadiusFraction, min(layer.maxRadiusFraction, raw.isFinite ? raw : layer.minRadiusFraction))
                    let p = vertex(i, radius * CGFloat(clamped))
                    pts.append(p)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                context.fill(path, with: .color(layer.fillColor))
                context.stroke(
                    path,
                    with: .color(layer.strokeColor),
                    style: StrokeStyle(
                        lineWidth: layer.lineWidth,
                        lineCap: layer.lineCap,
                        lineJoin: layer.lineJoin,
                        dash: layer.dash
                    )
                )
                if let dotColor = layer.vertexDotColor {
                    for (i, p) in pts.enumerated() {
                        if let mask = layer.presentMask, i < mask.count, !mask[i] { continue }
                        let isSel = (selectedSpokeIndex == i)
                        let r = isSel ? (layer.selectedVertexDotRadius ?? layer.vertexDotRadius) : layer.vertexDotRadius
                        let dotRect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                        let dotPath = Path(ellipseIn: dotRect)
                        if layer.vertexDotStrokeWidth > 0 {
                            context.fill(dotPath, with: .color(layer.vertexDotFillColor ?? AppTheme.Colors.cardSurface))
                            let sw = isSel ? (layer.selectedVertexDotStrokeWidth ?? layer.vertexDotStrokeWidth) : layer.vertexDotStrokeWidth
                            context.stroke(dotPath, with: .color(dotColor), lineWidth: sw)
                        } else {
                            context.fill(dotPath, with: .color(dotColor))
                        }
                    }
                }
            }

            if let maxScaleTickText {
                let tick = context.resolve(
                    Text(maxScaleTickText)
                        .font(.system(size: 8.5, weight: .regular, design: labelFontDesign))
                        .monospacedDigit()
                        .foregroundColor(AppTheme.Colors.inkSecondary.opacity(0.85))
                )
                let measured = tick.measure(in: CGSize(width: 60, height: 14))
                let safeCount = max(count, 3)
                let halfSector = CGFloat.pi / CGFloat(safeCount)
                let offset = halfSector * 0.84
                let tickAngle = -CGFloat.pi / 2.0 + offset
                let denom = max(cos(halfSector - offset), 0.25)
                let edgeR = min(radius * cos(halfSector) / denom, radius)
                let tickR = min(edgeR + 9.0, radius + 10.0)
                let rawX = center.x + cos(tickAngle) * tickR
                let rawY = center.y + sin(tickAngle) * tickR
                let halfW = measured.width * 0.5 + 3.0
                let halfH = measured.height * 0.5 + 1.5
                let clampedX = min(max(rawX, halfW + 4.0), max(halfW + 4.0, size.width - halfW - 4.0))
                let clampedY = min(max(rawY, halfH + 2.0), max(halfH + 2.0, size.height - halfH - 2.0))
                let pillRect = CGRect(
                    x: clampedX - halfW,
                    y: clampedY - halfH,
                    width: halfW * 2.0,
                    height: halfH * 2.0
                )
                context.fill(
                    Path(roundedRect: pillRect, cornerRadius: 3.0),
                    with: .color(AppTheme.Colors.cardSurface.opacity(0.82))
                )
                context.draw(tick, at: CGPoint(x: clampedX, y: clampedY), anchor: .center)
            }

            for (i, label) in labels.enumerated() {
                let isSelSpoke = (selectedSpokeIndex == i)
                if clampLabels {
                    let resolved = context.resolve(
                        Text(label)
                            .font(.system(size: labelFontSize, weight: isSelSpoke ? .bold : .medium, design: labelFontDesign))
                            .foregroundColor(isSelSpoke ? AppTheme.Colors.inkPrimary : AppTheme.Colors.inkSecondary)
                    )
                    let measured = resolved.measure(in: CGSize(width: 90, height: 18))
                    let theta = spokeAngle(i)
                    let cosA = cos(theta)
                    let sinA = sin(theta)
                    let anchorX = center.x + (radius + 10) * cosA
                    let anchorY = center.y + (radius + 10) * sinA
                    let drawX: CGFloat = abs(cosA) < 0.22
                        ? anchorX
                        : (cosA > 0 ? (anchorX + measured.width * 0.5) : (anchorX - measured.width * 0.5))
                    let clampedX = min(max(drawX, measured.width * 0.5 + 4), size.width - measured.width * 0.5 - 4)
                    let clampedY = min(max(anchorY, measured.height * 0.5 + 2), size.height - measured.height * 0.5 - 2)
                    context.draw(resolved, at: CGPoint(x: clampedX, y: clampedY), anchor: .center)
                } else {
                    let lp = vertex(i, labelRadius)
                    let labelView = Text(label)
                        .font(.system(size: labelFontSize, weight: isSelSpoke ? .bold : .semibold, design: labelFontDesign))
                        .foregroundColor(isSelSpoke ? AppTheme.Colors.inkPrimary : AppTheme.Colors.inkSecondary)
                    context.draw(labelView, at: lp, anchor: .center)
                }
            }
        }
        .overlay {
            if let onTapSpoke, labels.count >= 3 {
                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    let dx = Double(value.location.x - geo.size.width * 0.5)
                                    let dy = Double(value.location.y - geo.size.height * 0.5)
                                    guard hypot(dx, dy) >= 10 else {
                                        onTapSpoke(nil)
                                        return
                                    }
                                    var theta = atan2(dy, dx) + Double.pi * 0.5
                                    if theta < 0 { theta += Double.pi * 2.0 }
                                    let step = (Double.pi * 2.0) / Double(labels.count)
                                    let idx = Int((theta / step).rounded()) % labels.count
                                    onTapSpoke(idx)
                                }
                        )
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }
}

/// Compact, intuitive two-row control bar for any dashboard card:
/// - Row 1: optional `All` + `D · W · M · Y` segmented horizon selector + `Compare` menu pill (`DoD`/`WoW`/`MoM`/`YoY`,
///   `Same Period Last Year`, plus one-tap presets).
/// - Row 2 (hidden when `isAllTimeSelected` is true): `‹ Period Label ›` navigator (tap label to jump back to Current)
///   + live comparison delta pill.
struct PeriodComparisonBar: View {
    @Binding var scale: ChartTimeScale
    @Binding var periodOffset: Int
    @Binding var comparisonMode: PeriodComparisonMode

    let window: ResolvedPeriodWindow
    let accent: Color
    var deltaBadgeText: String? = nil
    var deltaBadgeColor: Color = .secondary
    var deltaBadgeFillColor: Color? = nil
    var isAllTimeSelected: Binding<Bool>? = nil

    @ObservedObject private var designSystem = DesignSystemStore.shared

    private var activeDesign: OwnSomaDesign { designSystem.activeDesign }
    private var isTerminal: Bool { activeDesign == .archivalTerminal }
    private var controlFontDesign: Font.Design { AppTheme.Typography.fontDesign(for: activeDesign) }
    private var pillCornerRadius: CGFloat { AppTheme.Layout.pillCornerRadius }
    private var allTimeActive: Bool { isAllTimeSelected?.wrappedValue == true }

    var body: some View {
        let chipRadius = AppTheme.Layout.chipCornerRadius

        VStack(spacing: 8) {
            HStack(spacing: 8) {
                scaleSegmentedControl

                Spacer(minLength: 4)

                compareMenuPill
            }

            if !allTimeActive {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(AppTheme.Animations.chartUpdate) {
                            periodOffset -= 1
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(AppTheme.Colors.inkPrimary.opacity(0.8))
                            .frame(width: 26, height: 24)
                            .background(AppTheme.Colors.insetSurface)
                            .clipShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                                    .strokeBorder(isTerminal ? AppTheme.Colors.cardBorder : Color.clear, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous \(scale.fullName)")

                    Button {
                        guard periodOffset < 0 else { return }
                        withAnimation(AppTheme.Animations.chartUpdate) {
                            periodOffset = 0
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(window.primaryLabel)
                                .font(.system(size: 11.5, weight: .semibold, design: controlFontDesign))
                                .foregroundColor(AppTheme.Colors.inkPrimary)
                                .monospacedDigit()
                                .lineLimit(1)
                            if periodOffset < 0 {
                                Image(systemName: "arrow.uturn.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(accent)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                    .disabled(periodOffset == 0)
                    .accessibilityLabel(periodOffset < 0 ? "\(window.primaryLabel), tap to return to current period" : window.primaryLabel)

                    Button {
                        guard periodOffset < 0 else { return }
                        withAnimation(AppTheme.Animations.chartUpdate) {
                            periodOffset = min(0, periodOffset + 1)
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(periodOffset < 0 ? AppTheme.Colors.inkPrimary.opacity(0.8) : AppTheme.Colors.inkSecondary.opacity(0.35))
                            .frame(width: 26, height: 24)
                            .background(AppTheme.Colors.insetSurface)
                            .clipShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                                    .strokeBorder(isTerminal ? AppTheme.Colors.cardBorder : Color.clear, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(periodOffset >= 0)
                    .accessibilityLabel("Next \(scale.fullName)")

                    Spacer(minLength: 4)

                    if let deltaBadgeText {
                        Text(deltaBadgeText)
                            .font(.system(size: 10.5, weight: .semibold, design: controlFontDesign))
                            .foregroundColor(deltaBadgeColor)
                            .monospacedDigit()
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
                                    .fill((deltaBadgeFillColor ?? deltaBadgeColor).opacity(0.13))
                            )
                    } else if let compShort = window.comparisonShortLabel, window.hasComparison {
                        Text("vs \(compShort)")
                            .font(.system(size: 10.5, weight: .medium, design: controlFontDesign))
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var scaleSegmentedControl: some View {
        let outerRadius = AppTheme.Layout.insetCornerRadius
        let innerRadius = AppTheme.Layout.chipCornerRadius
        let itemWidth: CGFloat = isAllTimeSelected != nil ? 28 : 32

        return HStack(spacing: 3) {
            if let allTimeBinding = isAllTimeSelected {
                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        allTimeBinding.wrappedValue = true
                    }
                } label: {
                    Text("All")
                        .font(.system(size: 11.5, weight: allTimeActive ? .bold : .semibold, design: controlFontDesign))
                        .foregroundColor(allTimeActive ? AppTheme.Colors.boneOnAccent : AppTheme.Colors.inkSecondary)
                        .frame(width: 34, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .fill(allTimeActive ? accent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("All time aggregation")
            }

            ForEach(ChartTimeScale.allCases) { item in
                let isSelected = (!allTimeActive && scale == item)
                Button {
                    guard !isSelected else { return }
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        isAllTimeSelected?.wrappedValue = false
                        scale = item
                        periodOffset = 0
                        comparisonMode = comparisonMode.normalized(for: item)
                    }
                } label: {
                    Text(item.shortLabel)
                        .font(.system(size: 11.5, weight: isSelected ? .bold : .semibold, design: controlFontDesign))
                        .foregroundColor(isSelected ? AppTheme.Colors.boneOnAccent : AppTheme.Colors.inkSecondary)
                        .frame(width: itemWidth, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .fill(isSelected ? accent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.fullName) aggregation")
            }
        }
        .padding(3)
        .designCardInset(cornerRadius: outerRadius)
    }

    private var compareMenuPill: some View {
        let effectiveMode = allTimeActive ? .off : comparisonMode.normalized(for: scale)
        let isActive = (effectiveMode != .off)

        return Menu {
            Section("Period Comparison") {
                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        comparisonMode = .off
                    }
                } label: {
                    if effectiveMode == .off {
                        Label("Off", systemImage: "checkmark")
                    } else {
                        Text("Off")
                    }
                }

                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        if allTimeActive {
                            isAllTimeSelected?.wrappedValue = false
                            scale = .month
                            periodOffset = 0
                        }
                        comparisonMode = .previousPeriod
                    }
                } label: {
                    let title = allTimeActive ? "Month over Month" : PeriodComparisonMode.previousPeriod.menuTitle(for: scale)
                    if effectiveMode == .previousPeriod {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }

                if allTimeActive || scale.supportsSamePeriodLastYear {
                    Button {
                        withAnimation(AppTheme.Animations.chartUpdate) {
                            if allTimeActive {
                                isAllTimeSelected?.wrappedValue = false
                                scale = .month
                                periodOffset = 0
                            }
                            comparisonMode = .samePeriodLastYear
                        }
                    } label: {
                        let title = PeriodComparisonMode.samePeriodLastYear.menuTitle(for: scale)
                        if effectiveMode == .samePeriodLastYear {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }

            Section("Quick Presets") {
                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        isAllTimeSelected?.wrappedValue = false
                        scale = .month
                        periodOffset = -1
                        comparisonMode = .samePeriodLastYear
                    }
                } label: {
                    Label("Last Month vs Year Ago", systemImage: "calendar.badge.clock")
                }

                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        isAllTimeSelected?.wrappedValue = false
                        scale = .month
                        periodOffset = -1
                        comparisonMode = .previousPeriod
                    }
                } label: {
                    Label("Last Month vs Prior Month", systemImage: "arrow.left.arrow.right")
                }

                Button {
                    withAnimation(AppTheme.Animations.chartUpdate) {
                        isAllTimeSelected?.wrappedValue = false
                        scale = .week
                        periodOffset = 0
                        comparisonMode = .previousPeriod
                    }
                } label: {
                    Label("This Week vs Last Week", systemImage: "chart.line.uptrend.xyaxis")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                Text(effectiveMode.badgeLabel(for: scale))
                    .font(.system(size: 11, weight: .semibold, design: controlFontDesign))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundColor(isActive ? accent : AppTheme.Colors.inkSecondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
                    .fill(isActive ? accent.opacity(0.15) : AppTheme.Colors.insetSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
                    .strokeBorder(isActive ? accent.opacity(0.45) : AppTheme.Colors.cardBorder, lineWidth: 1)
            )
        }
        .accessibilityLabel("Period comparison options")
    }
}

extension PeriodComparisonBar {
    init<Summary>(
        state: Binding<PeriodExplorerState<Summary>>,
        window: ResolvedPeriodWindow,
        accent: Color,
        deltaBadgeText: String? = nil,
        deltaBadgeColor: Color = .secondary,
        deltaBadgeFillColor: Color? = nil,
        isAllTimeSelected: Binding<Bool>? = nil
    ) {
        self.init(
            scale: state.scale,
            periodOffset: state.periodOffset,
            comparisonMode: state.comparisonMode,
            window: window,
            accent: accent,
            deltaBadgeText: deltaBadgeText,
            deltaBadgeColor: deltaBadgeColor,
            deltaBadgeFillColor: deltaBadgeFillColor,
            isAllTimeSelected: isAllTimeSelected
        )
    }
}

/// Shared compact legend chip for vitals/period cards (dot, dashed line, or shaded typical band).
struct VitalsLegendChip: View {
    enum Style {
        case dot
        case dashed
        case band
    }

    let color: Color
    let label: String
    var style: Style = .dot

    var body: some View {
        HStack(spacing: style == .band ? 5 : 6) {
            switch style {
            case .dot:
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
            case .dashed:
                HStack(spacing: 2) {
                    Capsule().fill(color).frame(width: 5, height: 2)
                    Capsule().fill(color).frame(width: 5, height: 2)
                }
            case .band:
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(color.opacity(0.55), lineWidth: 0.75))
                    .frame(width: 11, height: 7)
            }
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundColor(.secondary)
        }
    }
}

/// Shared centered loading spinner placeholder for period-explorer dashboard cards.
struct PeriodCardLoadingPlaceholder: View {
    var verticalPadding: CGFloat = 48

    var body: some View {
        HStack {
            Spacer()
            ProgressView()
                .padding(.vertical, verticalPadding)
            Spacer()
        }
    }
}

/// Shared centered empty-state message placeholder for period-explorer dashboard cards.
struct PeriodCardEmptyPlaceholder: View {
    let message: String
    var font: Font = .subheadline
    var verticalPadding: CGFloat = 36

    init(_ message: String, font: Font = .subheadline, verticalPadding: CGFloat = 36) {
        self.message = message
        self.font = font
        self.verticalPadding = verticalPadding
    }

    var body: some View {
        Text(message)
            .font(font)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, verticalPadding)
    }
}

extension View {
    /// Drives period-explorer data loading with automatic cancellation, selection reset, and chart animations.
    @MainActor
    func periodExplorerTask<Summary>(
        id taskKey: String,
        isEnabled: Bool,
        state: Binding<PeriodExplorerState<Summary>>,
        onResetSelection: @escaping @MainActor () -> Void = {},
        load: @escaping @MainActor (ResolvedPeriodWindow) async -> Summary?
    ) -> some View {
        self
            .onChange(of: taskKey) {
                onResetSelection()
            }
            .task(id: taskKey) {
                guard isEnabled else {
                    state.wrappedValue.clearSummary()
                    return
                }
                state.wrappedValue.isLoading = true
                let loaded = await load(state.wrappedValue.resolvedWindow)
                guard !Task.isCancelled else { return }
                withAnimation(AppTheme.Animations.chartUpdate) {
                    state.wrappedValue.summary = loaded
                    state.wrappedValue.isLoading = false
                }
            }
    }
}

/// Reusable Swift Charts view rendering a primary line/area (or min–max range) series alongside
/// an optional aligned comparison period overlay, with synchronized hold-and-drag scrubbing.
struct MultiScaleComparisonLineChart: View {
    let summary: ComparisonMetricSummary
    let seriesTitle: String
    let accent: Color
    var showMinMaxRangeBars: Bool = false
    var sleepWindows: [HeartRateSleepWindow] = []
    var workoutWindows: [HeartRateWorkoutWindow] = []
    let formatValue: (Double) -> String
    let formatAxisValue: (Double) -> String
    @Binding var selectedPoint: TimeSeriesBucketPoint?
    @ObservedObject private var designSystem = DesignSystemStore.shared

    var body: some View {
        let yFloor = summary.yAxisDomain.lowerBound
        let yCeiling = summary.yAxisDomain.upperBound
        let latestPrimary = summary.primaryPoints.last
        let maxMatchDist = Self.matchTolerance(for: summary.window.scale)
        let matchedComp: TimeSeriesBucketPoint? = selectedPoint.flatMap {
            summary.nearestComparison(to: $0.date, maxDistance: maxMatchDist)
        }
        let activeWorkout: HeartRateWorkoutWindow? = selectedPoint.flatMap { pt in
            workoutWindows.first { pt.date >= $0.start && pt.date <= $0.end }
        }
        let activeSleep: HeartRateSleepWindow? = selectedPoint.flatMap { pt in
            sleepWindows.first { pt.date >= $0.start && pt.date <= $0.end }
        }

        Chart {
            // 0. Optional shaded Sleep & Workout bands on Day views (behind traces)
            if summary.window.scale == .day {
                ForEach(sleepWindows) { sleep in
                    let isHighlighted = (activeWorkout == nil && activeSleep?.id == sleep.id)
                    RectangleMark(
                        xStart: .value("Sleep Start", sleep.start),
                        xEnd: .value("Sleep End", sleep.end),
                        yStart: .value("Floor", yFloor),
                        yEnd: .value("Ceiling", yCeiling)
                    )
                    .foregroundStyle(
                        isHighlighted
                            ? AppTheme.Colors.sleepBandHighlightedGradient
                            : AppTheme.Colors.sleepBandGradient
                    )
                    .cornerRadius(4)
                }

                ForEach(workoutWindows) { workout in
                    let isHighlighted = (activeWorkout?.id == workout.id)
                    RectangleMark(
                        xStart: .value("Workout Start", workout.start),
                        xEnd: .value("Workout End", workout.end),
                        yStart: .value("Floor", yFloor),
                        yEnd: .value("Ceiling", yCeiling)
                    )
                    .foregroundStyle(
                        isHighlighted
                            ? AppTheme.Colors.workoutBandHighlightedGradient
                            : AppTheme.Colors.workoutBandGradient
                    )
                    .cornerRadius(4)
                }
            }

            // 1. Comparison period dashed trace + markers (rendered behind primary)
            if summary.comparisonPoints.count >= 2 {
                ForEach(summary.comparisonPoints) { compPt in
                    LineMark(
                        x: .value("Date", compPt.date),
                        y: .value("Comparison", compPt.value),
                        series: .value("Period", "Comparison")
                    )
                    .foregroundStyle(AppTheme.Colors.slateTeal.opacity(0.68))
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(summary.comparisonPoints) { compPt in
                let isMatched = (matchedComp?.id == compPt.id)
                PointMark(
                    x: .value("Date", compPt.date),
                    y: .value("Comparison", compPt.value)
                )
                .foregroundStyle(isMatched ? AppTheme.Colors.slateTeal : AppTheme.Colors.slateTeal.opacity(0.55))
                .symbolSize(isMatched ? 56 : 16)
            }

            // 2. Primary area fill
            if summary.primaryPoints.count >= 2 && !showMinMaxRangeBars {
                ForEach(summary.primaryPoints) { pt in
                    AreaMark(
                        x: .value("Date", pt.date),
                        yStart: .value("Floor", yFloor),
                        yEnd: .value(seriesTitle, pt.value),
                        series: .value("Period", "PrimaryArea")
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(AppTheme.Colors.trendAreaGradient(for: accent))
                }
            }

            // 3. Optional min-max range bars (e.g. Heart Rate W/M/Y)
            if showMinMaxRangeBars {
                ForEach(summary.primaryPoints) { pt in
                    if let lo = pt.minValue, let hi = pt.maxValue, hi - lo >= 1.0 {
                        let isSelected = (selectedPoint?.id == pt.id)
                        BarMark(
                            x: .value("Date", pt.date),
                            yStart: .value("Min", lo),
                            yEnd: .value("Max", hi),
                            width: .fixed(isSelected ? 8 : 5)
                        )
                        .foregroundStyle(accent.opacity(isSelected ? 0.55 : 0.28))
                        .cornerRadius(3)
                    }
                }
            }

            // 4. Primary average dashed RuleMark (when comparison is off so chart stays uncluttered)
            if !summary.window.hasComparison, let avg = summary.primaryAverage {
                RuleMark(y: .value("Avg", avg))
                    .foregroundStyle(AppTheme.Colors.slateTeal.opacity(0.70))
                    .lineStyle(StrokeStyle(lineWidth: 1.15, dash: [4, 4]))
            }

            // 5. Primary line + points
            if summary.primaryPoints.count >= 2 {
                ForEach(summary.primaryPoints) { pt in
                    LineMark(
                        x: .value("Date", pt.date),
                        y: .value(seriesTitle, pt.value),
                        series: .value("Period", "Primary")
                    )
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(summary.primaryPoints) { pt in
                let isSelected = (selectedPoint?.id == pt.id)
                let isLatest = (selectedPoint == nil && latestPrimary?.id == pt.id)

                if isLatest {
                    PointMark(
                        x: .value("Date", pt.date),
                        y: .value(seriesTitle, pt.value)
                    )
                    .foregroundStyle(accent.opacity(0.22))
                    .symbolSize(125)
                }

                PointMark(
                    x: .value("Date", pt.date),
                    y: .value(seriesTitle, pt.value)
                )
                .foregroundStyle(isSelected ? AppTheme.Colors.cardSurface : accent)
                .symbolSize(isSelected ? 80 : (isLatest ? 36 : 20))

                if isSelected {
                    PointMark(
                        x: .value("Date", pt.date),
                        y: .value(seriesTitle, pt.value)
                    )
                    .foregroundStyle(accent)
                    .symbolSize(40)
                }
            }

            if let selected = selectedPoint {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(accent.opacity(0.40))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
            }
        }
        .chartXScale(domain: summary.window.xAxisDomain)
        .chartYScale(domain: summary.yAxisDomain)
        .chartXAxis {
            Self.multiScaleXAxis(scale: summary.window.scale)
        }
        .chartYAxis {
            Self.trailingYAxis(format: formatAxisValue)
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            DateChartScrubOverlay(
                proxy: proxy,
                onScrubDate: { date in
                    let nearest = summary.nearestPrimary(to: date)
                        ?? summary.nearestComparison(to: date, maxDistance: .infinity)
                    if nearest != selectedPoint {
                        selectedPoint = nearest
                    }
                },
                onEnd: {
                    if selectedPoint != nil {
                        withAnimation(AppTheme.Animations.scrubRelease) {
                            selectedPoint = nil
                        }
                    }
                }
            )
        }
        .disableChartAxisAnimations()
    }

    static func matchTolerance(for scale: ChartTimeScale) -> TimeInterval {
        switch scale {
        case .day: return 90 * 60
        case .week, .month: return 18 * 3600
        case .year: return 20 * 86_400
        }
    }

    @ChartContentBuilder
    static func comparisonOverlayMarks(
        points: [TimeSeriesBucketPoint],
        tint: Color,
        opacity: Double = 0.85,
        pointSymbolSize: CGFloat = 36
    ) -> some ChartContent {
        if points.count >= 2 {
            ForEach(points) { compPt in
                LineMark(
                    x: .value("Date", compPt.date),
                    y: .value("Comparison", compPt.value),
                    series: .value("Overlay", "Comparison")
                )
                .foregroundStyle(tint.opacity(opacity))
                .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                .interpolationMethod(.catmullRom)
            }
        } else if points.count == 1, let only = points.first {
            PointMark(
                x: .value("Date", only.date),
                y: .value("Comparison", only.value)
            )
            .foregroundStyle(tint)
            .symbolSize(pointSymbolSize)
        }
    }

    @AxisContentBuilder
    static func trailingYAxis<Value: Plottable>(format: @escaping (Value) -> String) -> some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                .foregroundStyle(AppTheme.Colors.gridLine)
            AxisValueLabel {
                if let val = value.as(Value.self) {
                    Text(format(val))
                        .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    @AxisContentBuilder
    static func multiScaleXAxis(scale: ChartTimeScale) -> some AxisContent {
        switch scale {
        case .day:
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                    .foregroundStyle(AppTheme.Colors.gridLine)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated))))
                            .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(.secondary)
                    }
                }
            }
        case .week:
            AxisMarks(values: .stride(by: .day, count: 1)) { value in
                AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                    .foregroundStyle(AppTheme.Colors.gridLine)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(.secondary)
                    }
                }
            }
        case .month:
            AxisMarks(values: .stride(by: .day, count: 7)) { value in
                AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                    .foregroundStyle(AppTheme.Colors.gridLine)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(.secondary)
                    }
                }
            }
        case .year:
            AxisMarks(values: .stride(by: .month, count: 2)) { value in
                AxisGridLine(stroke: AppTheme.Layout.gridStroke)
                    .foregroundStyle(AppTheme.Colors.gridLine)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date.formatted(.dateTime.month(.abbreviated)))
                            .font(.system(size: 10, weight: .medium, design: AppTheme.Typography.fontDesign))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    static func formatPointDate(_ date: Date, scale: ChartTimeScale) -> String {
        switch scale {
        case .day:
            return date.formatted(date: .omitted, time: .shortened)
        case .week:
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .month:
            return date.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits))
        case .year:
            return date.formatted(.dateTime.month(.abbreviated).year())
        }
    }
}
