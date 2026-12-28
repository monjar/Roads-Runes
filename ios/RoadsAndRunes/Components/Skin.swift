import Observation
import RoadsAndRunesArt
import SwiftUI

/// How the app looks (0.14.0). Four designs side by side so testers can say which
/// one they like: `docs/SKINS.md`. Every colour, letter and corner in `Theme` reads
/// the skin worn here, so a screen drawn from the theme changes with it at once.
enum Skin: String, CaseIterable, Identifiable {
    /// The cream-and-ink look the app has always had, cleaned up.
    case today
    /// A city at night: dark ground, amber lamps. It has a day form too.
    case lanternlight
    /// A board game: hexes, cards and playing pieces.
    case tabletop
    /// A white page, black words, big numbers and one bright colour (0.15.0).
    case clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .lanternlight: return "Lanternlight"
        case .tabletop: return "Tabletop"
        case .clear: return "Clear"
        }
    }

    var line: String {
        switch self {
        case .today: return "Ink on cream paper"
        case .lanternlight: return "A city by lamplight"
        case .tabletop: return "Cards, hexes and playing pieces"
        case .clear: return "White, black and one bright colour"
        }
    }

    /// What the App Store's app wears, and any other until a tester picks: chosen 28 December 2026.
    static let house: Skin = .tabletop

    /// The skin being worn, for code outside a view's body (the map, a renderer).
    static var current: Skin { SkinStore.shared.skin }
}

/// When Lanternlight is dark.
enum LanternHours: String, CaseIterable, Identifiable {
    case night, day, phone
    var id: String { rawValue }

    var title: String {
        switch self {
        case .night: return "Night"
        case .day: return "Day"
        case .phone: return "As my phone"
        }
    }
}

/// The skin worn, kept between launches. Views that read the theme are watching this,
/// so changing it redraws them where they stand: nobody is thrown out of Settings.
@Observable
final class SkinStore {
    static let shared = SkinStore()

    private static let skinKey = "skin.worn"
    private static let hoursKey = "skin.lanternHours"
    @ObservationIgnored private let defaults: UserDefaults

    var skin: Skin { didSet { defaults.set(skin.rawValue, forKey: Self.skinKey) } }
    var lanternHours: LanternHours { didSet { defaults.set(lanternHours.rawValue, forKey: Self.hoursKey) } }
    /// What the phone itself is set to, told by the root view.
    var phoneIsDark = true

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments,
         offered: Bool = SkinStore.isOffered) {
        self.defaults = defaults
        // A skin picked in a test build must not stay on where there is no switch to undo it.
        guard offered else {
            skin = .house
            lanternHours = .night
            return
        }
        // `-skin tabletop` for UI tests and pictures; it wins over what was saved.
        var forced: Skin?
        if let index = arguments.firstIndex(of: "-skin"), arguments.indices.contains(index + 1) {
            forced = Skin(rawValue: arguments[index + 1])
        }
        var hours: LanternHours?
        if let index = arguments.firstIndex(of: "-lanternHours"), arguments.indices.contains(index + 1) {
            hours = LanternHours(rawValue: arguments[index + 1])
        }
        skin = forced ?? defaults.string(forKey: Self.skinKey).flatMap(Skin.init(rawValue:)) ?? .house
        lanternHours = hours ?? defaults.string(forKey: Self.hoursKey).flatMap(LanternHours.init(rawValue:)) ?? .night
    }

    /// Lanternlight after sunrise.
    var isLanternDay: Bool {
        guard skin == .lanternlight else { return false }
        switch lanternHours {
        case .night: return false
        case .day: return true
        case .phone: return !phoneIsDark
        }
    }

    /// What the system's own controls, and the clock, should be drawn for. Tabletop's
    /// page is a blue that wants white words; its cards turn the light back on.
    var colorScheme: ColorScheme {
        switch skin {
        case .today, .clear: return .light
        case .lanternlight: return isLanternDay ? .light : .dark
        case .tabletop: return .dark
        }
    }

    /// Whether the switch is shown. For testers only: development and TestFlight builds,
    /// never one bought from the App Store, nor any build made with RR_TESTER_TOOLS=NO (docs/SKINS.md).
    static let isOffered: Bool = {
        guard Config.testerTools else { return false }
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }()
}

// MARK: - Palettes

/// One skin's colours. Two values where the page and a card on it need different ones
/// (Tabletop: white words on the blue page, navy ones on a white card).
struct SkinPalette {
    struct Tone {
        let page: UInt32
        let card: UInt32
        init(_ both: UInt32) { page = both; card = both }
        init(page: UInt32, card: UInt32) { self.page = page; self.card = card }

        /// The page is drawn in the dark scheme and a card in the light one, only where they differ.
        var color: Color {
            guard page != card else { return Color(hex: page) }
            let page = UIColor(hex: page), card = UIColor(hex: card)
            return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? page : card })
        }
    }

    var ground, surface, track, line, hatch: Tone
    var ink, inkSoft, muted, mutedLight: Tone
    var accent, accentDeep, accentLight, accentTint, accentText, onAccent: Tone
    var sage, sageDeep, sageLight, sageTint, sageText: Tone
    var wizard, wizardLight, scribe, scribeLight, gold, heart: Tone
    /// The one main button.
    var primary, primaryEdge, onPrimary: Tone
    /// What a row says at its right-hand end.
    var value: Tone
    /// A hard lower edge, or a card's outline.
    var edge: Tone

    static var worn: SkinPalette {
        let store = SkinStore.shared
        switch store.skin {
        case .today: return .today
        case .lanternlight: return store.isLanternDay ? .lanternDay : .lanternNight
        case .tabletop: return .tabletop
        case .clear: return .clear
        }
    }

    static let today = SkinPalette(
        ground: .init(0xF5EAD8), surface: .init(0xEBDDC5), track: .init(0xDCD3C4), line: .init(0xC9BFAF), hatch: .init(0xA19786),
        ink: .init(0x201E1D), inkSoft: .init(0x474238), muted: .init(0x645C50), mutedLight: .init(0x82796A),
        accent: .init(0xA8521F), accentDeep: .init(0x8C491A), accentLight: .init(0xF6A06B), accentTint: .init(0xFFE1D0), accentText: .init(0x643312), onAccent: .init(0xFFF6E8),
        sage: .init(0x6C7C50), sageDeep: .init(0x56633F), sageLight: .init(0xAEBF92), sageTint: .init(0xE1EECC), sageText: .init(0x3D472B),
        wizard: .init(0x6B5F8F), wizardLight: .init(0xB9AFD9), scribe: .init(0x4F6B7A), scribeLight: .init(0xA3BCC9), gold: .init(0xD9A621), heart: .init(0xFF8F8F),
        primary: .init(0xA8521F), primaryEdge: .init(0x8C491A), onPrimary: .init(0xFFF6E8),
        value: .init(0x56633F), edge: .init(0xD3C4A8)
    )

    static let lanternNight = SkinPalette(
        ground: .init(0x17112E), surface: .init(0x221A3F), track: .init(0x0D0920), line: .init(0x3B3260), hatch: .init(0x8A7DB5),
        ink: .init(0xFFF6E4), inkSoft: .init(0xEFE4CF), muted: .init(0xC9BEDB), mutedLight: .init(0xA79CC7),
        accent: .init(0xFFB454), accentDeep: .init(0xFFB454), accentLight: .init(0xFFC67A), accentTint: .init(0x3A2A3C), accentText: .init(0xFFC67A), onAccent: .init(0x17112E),
        sage: .init(0x9CC79A), sageDeep: .init(0xB4D8A8), sageLight: .init(0x5E8A66), sageTint: .init(0x1D3A3F), sageText: .init(0xB4D8A8),
        wizard: .init(0xB9A6F0), wizardLight: .init(0x6E5CA8), scribe: .init(0x8CC8D8), scribeLight: .init(0x3E7C90), gold: .init(0xFFC36B), heart: .init(0xFF8F8F),
        primary: .init(0xFFB454), primaryEdge: .init(0xA8651B), onPrimary: .init(0x17112E),
        value: .init(0xFFB454), edge: .init(0x4B4170)
    )

    static let lanternDay = SkinPalette(
        ground: .init(0xF6F3FA), surface: .init(0xFFFFFF), track: .init(0xDDD5E8), line: .init(0xCFC5DE), hatch: .init(0x9A8DB5),
        ink: .init(0x231A40), inkSoft: .init(0x3B3260), muted: .init(0x5D4668), mutedLight: .init(0x786889),
        accent: .init(0x944700), accentDeep: .init(0x944700), accentLight: .init(0xFFB454), accentTint: .init(0xFFE7C4), accentText: .init(0x7A3A00), onAccent: .init(0xFFF6E4),
        sage: .init(0x3F7550), sageDeep: .init(0x2F6340), sageLight: .init(0xB9DDBE), sageTint: .init(0xDDF0DE), sageText: .init(0x2F6340),
        wizard: .init(0x5B45A0), wizardLight: .init(0xC9BCEE), scribe: .init(0x2F7F8C), scribeLight: .init(0xAEDCE4), gold: .init(0xC98312), heart: .init(0xC9403C),
        primary: .init(0xFFB454), primaryEdge: .init(0xA8651B), onPrimary: .init(0x231A40),
        value: .init(0x944700), edge: .init(0xB9ABCF)
    )

    static let tabletop = SkinPalette(
        ground: .init(page: 0x2B63B8, card: 0xEAF1FC), surface: .init(0xFFFFFF), track: .init(page: 0x1D4A90, card: 0xD5E1F5), line: .init(page: 0x6E9CE0, card: 0xD5E1F5), hatch: .init(page: 0x9CC0F5, card: 0x8AA6D3),
        ink: .init(page: 0xFFFFFF, card: 0x1D3F80), inkSoft: .init(page: 0xEAF1FC, card: 0x2A4B8A), muted: .init(page: 0xE3EDFC, card: 0x3B5A96), mutedLight: .init(page: 0xC9DBF7, card: 0x56729F),
        accent: .init(page: 0xFFC93C, card: 0xC5341F), accentDeep: .init(page: 0xFFE08A, card: 0xC5341F), accentLight: .init(page: 0xFFD96B, card: 0xF0523D),
        accentTint: .init(0xFFE4DE), accentText: .init(0xA82A17), onAccent: .init(page: 0x4A2A00, card: 0xFFFFFF),
        sage: .init(page: 0xBFE07A, card: 0x1F7F43), sageDeep: .init(page: 0xD3EFA0, card: 0x1F7F43), sageLight: .init(0xBFE07A), sageTint: .init(0xE2F5D0), sageText: .init(0x17602F),
        wizard: .init(page: 0xD9C8FF, card: 0x7A4FD0), wizardLight: .init(0xD9C8FF), scribe: .init(page: 0xA9E5E0, card: 0x0F7A86), scribeLight: .init(0xA9E5E0), gold: .init(page: 0xFFC93C, card: 0xB87400), heart: .init(0xF0523D),
        primary: .init(0xFFC93C), primaryEdge: .init(0xA86400), onPrimary: .init(0x4A2A00),
        value: .init(page: 0xFFE08A, card: 0xC5341F), edge: .init(0x12305F)
    )

    /// One bright colour, for what starts a ride and for the ride itself; all else is black on white.
    static let clear = SkinPalette(
        ground: .init(0xFFFFFF), surface: .init(0xF1F3F2), track: .init(0xE3E6E6), line: .init(0xE3E6E6), hatch: .init(0x8B9498),
        ink: .init(0x15181A), inkSoft: .init(0x33393C), muted: .init(0x5C6468), mutedLight: .init(0x6A7377),
        accent: .init(0xD81E5B), accentDeep: .init(0xB8134A), accentLight: .init(0xFF8FB1), accentTint: .init(0xFCE4EC), accentText: .init(0x9C0F3E), onAccent: .init(0xFFFFFF),
        sage: .init(0x15181A), sageDeep: .init(0x15181A), sageLight: .init(0xB4BCBF), sageTint: .init(0xE3E6E6), sageText: .init(0x15181A),
        wizard: .init(0x33393C), wizardLight: .init(0xB4BCBF), scribe: .init(0x5C6468), scribeLight: .init(0xB4BCBF), gold: .init(0xD81E5B), heart: .init(0xD81E5B),
        primary: .init(0xD81E5B), primaryEdge: .init(0xB8134A), onPrimary: .init(0xFFFFFF),
        value: .init(0x15181A), edge: .init(0xE3E6E6)
    )
}
