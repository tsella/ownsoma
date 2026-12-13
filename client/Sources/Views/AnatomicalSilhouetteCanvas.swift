import SwiftUI

// MARK: - Shared Anatomical Silhouette Palette & Geometry Primitives
// Used by both `GaitSilhouetteCanvas` (lateral walking figure) and
// `DexaFrontalSilhouetteCanvas` (frontal 7.5-head body composition plate)
// so both render with unified design-system ink, pigment, reticle, and bracket tokens.

enum AnatomicalSilhouettePalette {
    static var ink: Color { AppTheme.Colors.inkPrimary }
    static var ochre: Color { AppTheme.Colors.ochre }
    static var teal: Color { AppTheme.Colors.teal }

    /// Botanical Field Journal hand-tinted watercolor pigment trio.
    static let sageWash = Color(red: 0x5C / 255.0, green: 0x8D / 255.0, blue: 0x6B / 255.0)
    static let ochreWash = Color(red: 0xD4 / 255.0, green: 0xA3 / 255.0, blue: 0x5B / 255.0)
    static let terracottaWash = Color(red: 0xC9 / 255.0, green: 0x70 / 255.0, blue: 0x5C / 255.0)

    static func outlineColor(for design: OwnSomaDesign) -> Color {
        switch design {
        case .warmArchival: return ink.opacity(0.85)
        case .botanicalJournal: return ink.opacity(0.88)
        case .archivalTerminal: return ink.opacity(0.85)
        }
    }

    static func outlineWidth(for design: OwnSomaDesign) -> CGFloat {
        switch design {
        case .warmArchival: return 1.2
        case .botanicalJournal: return 1.1
        case .archivalTerminal: return 1.0
        }
    }

    static func outlineStrokeStyle(for design: OwnSomaDesign) -> StrokeStyle {
        StrokeStyle(lineWidth: outlineWidth(for: design), lineCap: .round, lineJoin: .round)
    }

    static func botanicalBaseGradient(
        ochreOpacity: Double,
        sageOpacity: Double,
        terracottaOpacity: Double
    ) -> Gradient {
        Gradient(colors: [
            ochreWash.opacity(ochreOpacity),
            sageWash.opacity(sageOpacity),
            terracottaWash.opacity(terracottaOpacity)
        ])
    }
}

enum AnatomicalSilhouettePrimitives {
    /// Sharp flush viewfinder corner ticks used by the Archival Field Terminal silhouette frame.
    static func drawViewfinderCornerTicks(
        in context: inout GraphicsContext,
        size: CGSize,
        pad: CGFloat,
        tickLength: CGFloat,
        color: Color,
        style: StrokeStyle = StrokeStyle(lineWidth: 0.85)
    ) {
        var ticks = Path()
        // Top-left
        ticks.move(to: CGPoint(x: pad, y: pad + tickLength))
        ticks.addLine(to: CGPoint(x: pad, y: pad))
        ticks.addLine(to: CGPoint(x: pad + tickLength, y: pad))
        // Top-right
        ticks.move(to: CGPoint(x: size.width - pad - tickLength, y: pad))
        ticks.addLine(to: CGPoint(x: size.width - pad, y: pad))
        ticks.addLine(to: CGPoint(x: size.width - pad, y: pad + tickLength))
        // Bottom-left
        ticks.move(to: CGPoint(x: pad, y: size.height - pad - tickLength))
        ticks.addLine(to: CGPoint(x: pad, y: size.height - pad))
        ticks.addLine(to: CGPoint(x: pad + tickLength, y: size.height - pad))
        // Bottom-right
        ticks.move(to: CGPoint(x: size.width - pad - tickLength, y: size.height - pad))
        ticks.addLine(to: CGPoint(x: size.width - pad, y: size.height - pad))
        ticks.addLine(to: CGPoint(x: size.width - pad, y: size.height - pad - tickLength))
        context.stroke(ticks, with: .color(color), style: style)
    }

    /// Flanking `[` / `]` stage or regional framing brackets for Warm Archival silhouette plates.
    static func drawSideBrackets(
        in context: inout GraphicsContext,
        leftX: CGFloat,
        rightX: CGFloat,
        bands: [(topY: CGFloat, bottomY: CGFloat)],
        tickLength: CGFloat,
        color: Color,
        style: StrokeStyle = StrokeStyle(lineWidth: 0.8)
    ) {
        var brackets = Path()
        for band in bands {
            // Left `[`
            brackets.move(to: CGPoint(x: leftX + tickLength, y: band.topY))
            brackets.addLine(to: CGPoint(x: leftX, y: band.topY))
            brackets.addLine(to: CGPoint(x: leftX, y: band.bottomY))
            brackets.addLine(to: CGPoint(x: leftX + tickLength, y: band.bottomY))
            // Right `]`
            brackets.move(to: CGPoint(x: rightX - tickLength, y: band.topY))
            brackets.addLine(to: CGPoint(x: rightX, y: band.topY))
            brackets.addLine(to: CGPoint(x: rightX, y: band.bottomY))
            brackets.addLine(to: CGPoint(x: rightX - tickLength, y: band.bottomY))
        }
        context.stroke(brackets, with: .color(color), style: style)
    }

    /// Concentric 2-ring tactical scan reticle with optional emphasized crosshair ticks.
    static func drawTacticalReticle(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        color: Color,
        emphasized: Bool,
        emphasizedScale: CGFloat = 1.15,
        innerRatio: CGFloat = 0.56,
        unemphasizedOuterOpacity: Double = 0.65,
        emphasizedInnerOpacity: Double = 0.78,
        unemphasizedInnerOpacity: Double = 0.50,
        unemphasizedDotOpacity: Double = 0.72
    ) {
        let outerR = emphasized ? radius * emphasizedScale : radius
        let innerR = outerR * innerRatio
        let outerRect = CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)
        let innerRect = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)

        context.stroke(
            Path(ellipseIn: outerRect),
            with: .color(color.opacity(emphasized ? 0.92 : unemphasizedOuterOpacity)),
            lineWidth: emphasized ? 1.0 : 0.75
        )
        context.stroke(
            Path(ellipseIn: innerRect),
            with: .color(color.opacity(emphasized ? emphasizedInnerOpacity : unemphasizedInnerOpacity)),
            lineWidth: 0.65
        )
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - 1.3, y: center.y - 1.3, width: 2.6, height: 2.6)),
            with: .color(color.opacity(emphasized ? 0.95 : unemphasizedDotOpacity))
        )

        if emphasized {
            var cross = Path()
            let gap = innerR + 1.5
            let ext = outerR + 3.0
            cross.move(to: CGPoint(x: center.x - ext, y: center.y))
            cross.addLine(to: CGPoint(x: center.x - gap, y: center.y))
            cross.move(to: CGPoint(x: center.x + gap, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + ext, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - ext))
            cross.addLine(to: CGPoint(x: center.x, y: center.y - gap))
            cross.move(to: CGPoint(x: center.x, y: center.y + gap))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + ext))
            context.stroke(cross, with: .color(color.opacity(0.85)), lineWidth: 0.75)
        }
    }
}
