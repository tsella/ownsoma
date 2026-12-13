import SwiftUI

// MARK: - Canonical 3-Theme Design System (Shared across iOS & watchOS)

enum OwnSomaDesign: String, CaseIterable, Identifiable, Sendable {
    case warmArchival = "warm_archival"
    case botanicalJournal = "botanical_journal"
    case archivalTerminal = "archival_terminal"

    static let storageKey = "ownsomaUiDesign"

    init(rawOrDefault raw: String?) {
        if let raw, let matched = Self(rawValue: raw) {
            self = matched
        } else {
            self = .warmArchival
        }
    }

    var id: String { rawValue }

    var isTerminal: Bool { self == .archivalTerminal }

    var displayName: String {
        switch self {
        case .warmArchival:
            return "Warm Archival Instrument"
        case .botanicalJournal:
            return "Botanical Field Journal"
        case .archivalTerminal:
            return "Archival Field Terminal"
        }
    }

    var subtitle: String {
        switch self {
        case .warmArchival:
            return "Warm linen & obsidian instrument cards with viewfinder brackets and crisp tabular readouts."
        case .botanicalJournal:
            return "Warm vellum & moonlit herbarium with editorial serif headings and sage wash bars."
        case .archivalTerminal:
            return "Stone parchment & olive obsidian terminal with tracked monospace headers and segmented micro-bars."
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .warmArchival: return .default
        case .botanicalJournal: return .serif
        case .archivalTerminal: return .monospaced
        }
    }

    var tokens: DesignTokenSet {
        DesignTokenTable.tokens(for: self)
    }

    /// Three representative accent swatches for the Settings visual selector.
    var previewSwatches: [Color] {
        let t = tokens
        return [
            DesignTokenTable.hexColor(t.tealHex),
            DesignTokenTable.hexColor(t.ochreHex),
            DesignTokenTable.hexColor(t.coralHex)
        ]
    }
}

/// Canonical Watch alias backed by the exact same `OwnSomaDesign` & `DesignTokenTable`.
typealias WatchOwnSomaDesign = OwnSomaDesign

// MARK: - Single Source of Truth: DesignTokenTable

struct DesignHexPair: Equatable, Sendable {
    let light: UInt32
    let dark: UInt32
}

struct DesignAvatarPalette: Equatable, Sendable {
    let bodyTopHex: UInt32
    let bodyBottomHex: UInt32
    let recessHex: UInt32
}

struct DesignTokenSet: Equatable, Sendable {
    // Brand & semantic accents
    let tealHex: UInt32
    let tealText: DesignHexPair
    let ochreHex: UInt32
    let ochreText: DesignHexPair
    let coralHex: UInt32
    let coralText: DesignHexPair
    let coralDeepHex: UInt32
    let slateTealHex: UInt32
    let emeraldHex: UInt32
    let boneOnAccentHex: UInt32

    // Surfaces, borders & ink (light + dark WCAG AA)
    let groupedBackground: DesignHexPair
    let watchBackgroundDarkHex: UInt32
    let cardSurface: DesignHexPair
    let insetSurface: DesignHexPair
    let cardBorder: DesignHexPair
    let subtleBorder: DesignHexPair
    let inkPrimary: DesignHexPair
    let inkSecondary: DesignHexPair
    let cardShadowLightHex: UInt32
    let cardShadowLightAlpha: Double

    // Layout geometry
    let cardCornerRadius: CGFloat
    let insetCornerRadius: CGFloat
    let chipCornerRadius: CGFloat
    let buttonCornerRadius: CGFloat
    let pillCornerRadius: CGFloat
    let watchPillCornerRadius: CGFloat

    // Avatar rig surface tokens (zero raw RGB literals)
    let avatarPalette: DesignAvatarPalette
}

enum DesignTokenTable {
    // Cross-theme semantic constants
    static let sleepREMHex: UInt32 = 0x5CB3BD
    static let sleepCoreHex: UInt32 = 0x4C7FA8
    static let sleepDeepHex: UInt32 = 0x4E5C9E
    static let splashBackgroundTopHex: UInt32 = 0x101726
    static let splashBackgroundBottomHex: UInt32 = 0x0B101B
    static let splashVioletHex: UInt32 = 0x7C6DD6

    static let warmArchival = DesignTokenSet(
        tealHex: 0x227C70,
        tealText: DesignHexPair(light: 0x1B665C, dark: 0x38A394),
        ochreHex: 0xD49B35,
        ochreText: DesignHexPair(light: 0x9A6B16, dark: 0xE5A54B),
        coralHex: 0xC2563F,
        coralText: DesignHexPair(light: 0xA6412D, dark: 0xE0745C),
        coralDeepHex: 0xA6412D,
        slateTealHex: 0x678B96,
        emeraldHex: 0x2E8B6E,
        boneOnAccentHex: 0xF3EFE5,
        groupedBackground: DesignHexPair(light: 0xE9E4D7, dark: 0x141412),
        watchBackgroundDarkHex: 0x11110F,
        cardSurface: DesignHexPair(light: 0xF3EFE5, dark: 0x1D1C19),
        insetSurface: DesignHexPair(light: 0xE1DAC9, dark: 0x262420),
        cardBorder: DesignHexPair(light: 0xD3CBB8, dark: 0x2C2A25),
        subtleBorder: DesignHexPair(light: 0xDDD6C5, dark: 0x25231E),
        inkPrimary: DesignHexPair(light: 0x2A2822, dark: 0xE8E2D5),
        inkSecondary: DesignHexPair(light: 0x5B574C, dark: 0xA69F90),
        cardShadowLightHex: 0x2A2822,
        cardShadowLightAlpha: 0.04,
        cardCornerRadius: 14,
        insetCornerRadius: 10,
        chipCornerRadius: 8,
        buttonCornerRadius: 12,
        pillCornerRadius: 999,
        watchPillCornerRadius: 6,
        avatarPalette: DesignAvatarPalette(
            bodyTopHex: 0xE6DECC,
            bodyBottomHex: 0xC2B8A3,
            recessHex: 0x141717
        )
    )

    static let botanicalJournal = DesignTokenSet(
        tealHex: 0x5C8D6B,
        tealText: DesignHexPair(light: 0x3B6B4B, dark: 0x7FB890),
        ochreHex: 0xD4A35B,
        ochreText: DesignHexPair(light: 0x8F6422, dark: 0xE6B870),
        coralHex: 0xC9705C,
        coralText: DesignHexPair(light: 0xA14835, dark: 0xE48B77),
        coralDeepHex: 0xA14835,
        slateTealHex: 0x648A7C,
        emeraldHex: 0x5C8D6B,
        boneOnAccentHex: 0xFDFBF6,
        groupedBackground: DesignHexPair(light: 0xF8F4EC, dark: 0x131815),
        watchBackgroundDarkHex: 0x0E1310,
        cardSurface: DesignHexPair(light: 0xFDFBF6, dark: 0x1A221D),
        insetSurface: DesignHexPair(light: 0xEFE9DC, dark: 0x222C26),
        cardBorder: DesignHexPair(light: 0xDDD5C5, dark: 0x2D3932),
        subtleBorder: DesignHexPair(light: 0xE6DFD1, dark: 0x25302A),
        inkPrimary: DesignHexPair(light: 0x1E221F, dark: 0xF2EDE2),
        inkSecondary: DesignHexPair(light: 0x5B615A, dark: 0xA4AFA7),
        cardShadowLightHex: 0x1E221F,
        cardShadowLightAlpha: 0.035,
        cardCornerRadius: 16,
        insetCornerRadius: 12,
        chipCornerRadius: 10,
        buttonCornerRadius: 20,
        pillCornerRadius: 999,
        watchPillCornerRadius: 7,
        avatarPalette: DesignAvatarPalette(
            bodyTopHex: 0xF0E0C2,
            bodyBottomHex: 0xC7A66B,
            recessHex: 0x1C2921
        )
    )

    static let archivalTerminal = DesignTokenSet(
        tealHex: 0x2D7D72,
        tealText: DesignHexPair(light: 0x1F5E55, dark: 0x4AB0A2),
        ochreHex: 0xC99532,
        ochreText: DesignHexPair(light: 0x876016, dark: 0xE2B04D),
        coralHex: 0xB8503C,
        coralText: DesignHexPair(light: 0x943A28, dark: 0xDC725E),
        coralDeepHex: 0x943A28,
        slateTealHex: 0x5E7A78,
        emeraldHex: 0x357A63,
        boneOnAccentHex: 0xE8E3D4,
        groupedBackground: DesignHexPair(light: 0xDDD7C5, dark: 0x171815),
        watchBackgroundDarkHex: 0x121310,
        cardSurface: DesignHexPair(light: 0xE8E3D4, dark: 0x20211D),
        insetSurface: DesignHexPair(light: 0xD2CCB9, dark: 0x282A24),
        cardBorder: DesignHexPair(light: 0x9E9886, dark: 0x3E4037),
        subtleBorder: DesignHexPair(light: 0xB8B2A0, dark: 0x30322B),
        inkPrimary: DesignHexPair(light: 0x2B2A24, dark: 0xDDD7C5),
        inkSecondary: DesignHexPair(light: 0x59574B, dark: 0x9C9A8B),
        cardShadowLightHex: 0x000000,
        cardShadowLightAlpha: 0.0,
        cardCornerRadius: 3,
        insetCornerRadius: 2,
        chipCornerRadius: 2,
        buttonCornerRadius: 3,
        pillCornerRadius: 2,
        watchPillCornerRadius: 2,
        avatarPalette: DesignAvatarPalette(
            bodyTopHex: 0x2B2E26,
            bodyBottomHex: 0x2B2E26,
            recessHex: 0x121412
        )
    )

    static func tokens(for design: OwnSomaDesign) -> DesignTokenSet {
        switch design {
        case .warmArchival: return warmArchival
        case .botanicalJournal: return botanicalJournal
        case .archivalTerminal: return archivalTerminal
        }
    }

    static func hexColor(_ value: UInt32, alpha: Double = 1.0) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

// MARK: - Dark-OLED & Compact Accessors (Shared with Watch Views & Shared Canvas)

extension OwnSomaDesign {
    var cardCornerRadius: CGFloat { tokens.cardCornerRadius }
    var pillCornerRadius: CGFloat { tokens.watchPillCornerRadius }

    var background: Color { DesignTokenTable.hexColor(tokens.watchBackgroundDarkHex) }
    var cardSurface: Color { DesignTokenTable.hexColor(tokens.cardSurface.dark) }
    var insetSurface: Color { DesignTokenTable.hexColor(tokens.insetSurface.dark) }
    var cardBorder: Color { DesignTokenTable.hexColor(tokens.cardBorder.dark) }
    var inkPrimary: Color { DesignTokenTable.hexColor(tokens.inkPrimary.dark) }
    var inkSecondary: Color { DesignTokenTable.hexColor(tokens.inkSecondary.dark) }

    var teal: Color { DesignTokenTable.hexColor(tokens.tealHex) }
    var tealText: Color { DesignTokenTable.hexColor(tokens.tealText.dark) }
    var ochre: Color { DesignTokenTable.hexColor(tokens.ochreHex) }
    var ochreText: Color { DesignTokenTable.hexColor(tokens.ochreText.dark) }
    var coral: Color { DesignTokenTable.hexColor(tokens.coralHex) }
    var coralText: Color { DesignTokenTable.hexColor(tokens.coralText.dark) }
    var emerald: Color { DesignTokenTable.hexColor(tokens.emeraldHex) }

    var sleepDeep: Color { DesignTokenTable.hexColor(DesignTokenTable.sleepDeepHex) }
    var sleepCore: Color { DesignTokenTable.hexColor(DesignTokenTable.sleepCoreHex) }
    var sleepREM: Color { DesignTokenTable.hexColor(DesignTokenTable.sleepREMHex) }

    func headerTitle(_ title: String) -> String {
        isTerminal ? title.uppercased() : title
    }

    func titleFont(size: CGFloat = 13) -> Font {
        switch self {
        case .warmArchival:
            return .system(size: max(10, size), weight: .semibold, design: .default)
        case .botanicalJournal:
            return .system(size: max(10, size + 0.5), weight: .semibold, design: .serif)
        case .archivalTerminal:
            return .system(size: max(10, size - 1.5), weight: .bold, design: .monospaced)
        }
    }

    func metricFont(size: CGFloat = 24) -> Font {
        switch self {
        case .warmArchival:
            return .system(size: size, weight: .bold, design: .rounded)
        case .botanicalJournal:
            return .system(size: size, weight: .semibold, design: .serif)
        case .archivalTerminal:
            return .system(size: size - 2, weight: .bold, design: .monospaced)
        }
    }

    func captionFont(size: CGFloat = 10.5) -> Font {
        .system(size: max(10, size), weight: isTerminal ? .semibold : .medium, design: fontDesign)
    }
}
