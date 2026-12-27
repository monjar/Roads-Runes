import CoreGraphics

/// A colour as four numbers, so a palette can be compared, stored and shared
/// across threads; `cgColor` makes the drawable one when it is needed.
public struct InkColor: Hashable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(hex: UInt32, alpha: CGFloat = 1) {
        red = CGFloat((hex >> 16) & 0xFF) / 255
        green = CGFloat((hex >> 8) & 0xFF) / 255
        blue = CGFloat(hex & 0xFF) / 255
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public func opacity(_ alpha: CGFloat) -> InkColor {
        InkColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// The second block of a two-block print: one colour beside the ink. `paper`
/// is for an icon on a dark ground (a button, the tab bar).
public enum Spot: String, Hashable, Sendable, CaseIterable {
    case terracotta, sage, wizard, scribe, gold, stone, paper
}

/// Paper, ink and the spot colours, passed in rather than read from a theme,
/// so the same mark prints cream-on-ink for the phone and line-on-black for the
/// Watch, and a dark palette later is a new value, not new art.
public struct InkPalette: Hashable, Sendable {
    public var paper: InkColor
    public var paperDeep: InkColor
    public var ink: InkColor
    public var inkSoft: InkColor
    public var hatch: InkColor
    public var spots: [Spot: InkColor]
    /// How a thing on a token is made: printed on paper, or cut out as a playing piece.
    public var finish: Finish

    public enum Finish: Hashable, Sendable {
        /// A paper disc with a ring, the icon printed on it.
        case token
        /// No disc: the icon with a coloured rim and a white edge, standing on a wooden base (0.14.0).
        case piece
        /// A solid ink disc, the icon in paper on it (0.15.0).
        case solid
    }

    public init(paper: InkColor, paperDeep: InkColor, ink: InkColor, inkSoft: InkColor, hatch: InkColor, spots: [Spot: InkColor],
                finish: Finish = .token) {
        self.finish = finish
        self.paper = paper
        self.paperDeep = paperDeep
        self.ink = ink
        self.inkSoft = inkSoft
        self.hatch = hatch
        self.spots = spots
    }

    public func spot(_ spot: Spot) -> InkColor {
        spot == .paper ? paper : spots[spot] ?? ink
    }

    /// What is drawn on a token's disc: ink on paper, or paper on a solid ink one.
    var onDisc: InkColor { finish == .solid ? paper : ink }

    /// The phone: cream paper, near-black ink, the design system's hues
    /// (`ios/RoadsAndRunes/Components/Theme.swift`).
    public static let phone = InkPalette(
        paper: InkColor(hex: 0xF5EAD8),
        paperDeep: InkColor(hex: 0xEBDDC5),
        ink: InkColor(hex: 0x201E1D),
        inkSoft: InkColor(hex: 0x474238),
        hatch: InkColor(hex: 0xA19786),
        spots: [
            .terracotta: InkColor(hex: 0xC67139),
            .sage: InkColor(hex: 0x7A8A5E),
            .wizard: InkColor(hex: 0x6B5F8F),
            .scribe: InkColor(hex: 0x4F6B7A),
            .gold: InkColor(hex: 0xD9A621),
            .stone: InkColor(hex: 0xDCD3C4),
        ]
    )

    /// Lanternlight's night (0.14.0): amber line on the dark.
    public static let lanternNight = InkPalette(
        paper: InkColor(hex: 0x120D26), paperDeep: InkColor(hex: 0x2A2145), ink: InkColor(hex: 0xFFB454),
        inkSoft: InkColor(hex: 0xC9BEDB), hatch: InkColor(hex: 0x6E62A0),
        spots: [
            .terracotta: InkColor(hex: 0xFF9C45), .sage: InkColor(hex: 0x9CC79A), .wizard: InkColor(hex: 0xB9A6F0),
            .scribe: InkColor(hex: 0x8CC8D8), .gold: InkColor(hex: 0xFFD98A), .stone: InkColor(hex: 0x4B4170),
        ]
    )

    /// Lanternlight by day: burnt orange on white.
    public static let lanternDay = InkPalette(
        paper: InkColor(hex: 0xFFFFFF), paperDeep: InkColor(hex: 0xEBE4F3), ink: InkColor(hex: 0x944700),
        inkSoft: InkColor(hex: 0x5D4668), hatch: InkColor(hex: 0x9A8DB5),
        spots: [
            .terracotta: InkColor(hex: 0xC25E00), .sage: InkColor(hex: 0x3F7550), .wizard: InkColor(hex: 0x5B45A0),
            .scribe: InkColor(hex: 0x2F7F8C), .gold: InkColor(hex: 0xE09A20), .stone: InkColor(hex: 0xCFC5DE),
        ]
    )

    /// Tabletop: playing pieces.
    public static let tabletop = InkPalette(
        paper: InkColor(hex: 0xFFFFFF), paperDeep: InkColor(hex: 0xEAF1FC), ink: InkColor(hex: 0x1D3F80),
        inkSoft: InkColor(hex: 0x3B5A96), hatch: InkColor(hex: 0x8AA6D3),
        spots: [
            .terracotta: InkColor(hex: 0xF0523D), .sage: InkColor(hex: 0x1F7F43), .wizard: InkColor(hex: 0x7A4FD0),
            .scribe: InkColor(hex: 0x0F9BAA), .gold: InkColor(hex: 0xFFC93C), .stone: InkColor(hex: 0xD5E1F5),
        ],
        finish: .piece
    )

    /// Clear: black discs with a white drawing on them, and one bright colour.
    public static let clear = InkPalette(
        paper: InkColor(hex: 0xFFFFFF), paperDeep: InkColor(hex: 0xF1F3F2), ink: InkColor(hex: 0x15181A),
        inkSoft: InkColor(hex: 0x5C6468), hatch: InkColor(hex: 0x8B9498),
        spots: [
            .terracotta: InkColor(hex: 0xD81E5B), .sage: InkColor(hex: 0x15181A), .wizard: InkColor(hex: 0x33393C),
            .scribe: InkColor(hex: 0x5C6468), .gold: InkColor(hex: 0xD81E5B), .stone: InkColor(hex: 0xE3E6E6),
        ],
        finish: .solid
    )

    /// What a mark is drawn in when nobody says: the app points this at the skin worn.
    public static var standard: @Sendable () -> InkPalette = { .phone }

    /// The Watch: the same art inverted, cream line on black, so it reads on an
    /// OLED face and costs little light.
    public static let watch = InkPalette(
        paper: InkColor(hex: 0x000000),
        paperDeep: InkColor(hex: 0x1C1A18),
        ink: InkColor(hex: 0xF5EAD8),
        inkSoft: InkColor(hex: 0xC0B6A5),
        hatch: InkColor(hex: 0x645C50),
        spots: [
            .terracotta: InkColor(hex: 0xF6A06B),
            .sage: InkColor(hex: 0xAEBF92),
            .wizard: InkColor(hex: 0xB9AFD9),
            .scribe: InkColor(hex: 0xA3BCC9),
            .gold: InkColor(hex: 0xE8C25A),
            .stone: InkColor(hex: 0x3A3632),
        ]
    )

    /// Tabletop on the Watch: the same pieces, with white for what is drawn straight on the black.
    public static let tabletopWatch = InkPalette(
        paper: InkColor(hex: 0xFFFFFF), paperDeep: InkColor(hex: 0x1D4A90), ink: InkColor(hex: 0xEAF1FC),
        inkSoft: InkColor(hex: 0xC9DBF7), hatch: InkColor(hex: 0x8AA6D3),
        spots: [
            .terracotta: InkColor(hex: 0xF0523D), .sage: InkColor(hex: 0xBFE07A), .wizard: InkColor(hex: 0xB79BF5),
            .scribe: InkColor(hex: 0x4FC9D6), .gold: InkColor(hex: 0xFFC93C), .stone: InkColor(hex: 0xD5E1F5),
        ],
        finish: .piece
    )

    /// Clear on the Watch, inside out: a white disc with the drawing in black.
    public static let clearWatch = InkPalette(
        paper: InkColor(hex: 0x15181A), paperDeep: InkColor(hex: 0x2A2E30), ink: InkColor(hex: 0xFFFFFF),
        inkSoft: InkColor(hex: 0xB4BCBF), hatch: InkColor(hex: 0x8B9498),
        spots: [
            .terracotta: InkColor(hex: 0xFF5C8F), .sage: InkColor(hex: 0xFFFFFF), .wizard: InkColor(hex: 0xE3E6E6),
            .scribe: InkColor(hex: 0xB4BCBF), .gold: InkColor(hex: 0xFF5C8F), .stone: InkColor(hex: 0x5C6468),
        ],
        finish: .solid
    )
}
