import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Design tokens. Since 0.14.0 every one reads the skin being worn (`Skin.swift`):
/// today's cream and ink, Lanternlight's night and Tabletop's blue table. The names are
/// still the first design's: `cream` is the page, `ink` what is written on it,
/// `terracotta` the accent and `sage` the calm second voice, whatever their hue.
///
/// The accent is kept for *the* route and the primary action; sage is "you" and success.
/// Class colour touches emblems, quest markers and XP bars only. `voice` sets titles,
/// quest and route names and buttons; `text` everything else.
enum Theme {
    enum Colors {
        private static var worn: SkinPalette { .worn }

        // Ground and surfaces
        static var cream: Color { worn.ground.color }
        static var surface: Color { worn.surface.color }
        static var track: Color { worn.track.color }
        static var line: Color { worn.line.color }
        static var hatch: Color { worn.hatch.color }

        // Ink
        static var ink: Color { worn.ink.color }
        static var inkSoft: Color { worn.inkSoft.color }
        static var muted: Color { worn.muted.color }
        static var mutedLight: Color { worn.mutedLight.color }

        // Terracotta: the route, the primary action, the Warrior
        static var terracotta: Color { worn.accent.color }
        static var terracottaDeep: Color { worn.accentDeep.color }
        static var terracottaLight: Color { worn.accentLight.color }
        static var terracottaTint: Color { worn.accentTint.color }
        static var terracottaText: Color { worn.accentText.color }
        /// Words on terracotta, sage or a class's colour.
        static var onAccent: Color { worn.onAccent.color }
        /// The same two on a card filled with ink. At night, and on Tabletop's page, ink is the light one.
        static var accentOnInk: Color {
            switch Skin.current {
            case .today: return terracottaLight
            case .lanternlight: return SkinStore.shared.isLanternDay ? terracottaLight : Color(hex: 0x944700)
            case .tabletop: return SkinPalette.Tone(page: 0xC5341F, card: 0xFFD96B).color
            case .clear: return terracottaLight
            }
        }
        static var sageOnInk: Color {
            switch Skin.current {
            case .today: return sageLight
            case .lanternlight: return SkinStore.shared.isLanternDay ? sageLight : Color(hex: 0x2F6340)
            case .tabletop: return SkinPalette.Tone(page: 0x1F7F43, card: 0xBFE07A).color
            case .clear: return sageLight
            }
        }

        // Sage: you, success, the Explorer
        static var sage: Color { worn.sage.color }
        static var sageDeep: Color { worn.sageDeep.color }
        static var sageLight: Color { worn.sageLight.color }
        static var sageTint: Color { worn.sageTint.color }
        static var sageText: Color { worn.sageText.color }
        static var compactGravel: Color { sage }

        // Other class hues
        static var wizard: Color { worn.wizard.color }
        static var wizardLight: Color { worn.wizardLight.color }
        static var scribe: Color { worn.scribe.color }
        static var scribeLight: Color { worn.scribeLight.color }
        static var heartRate: Color { worn.heart.color }
        /// The bounty, and anything within reach: one gold, not three.
        static var gold: Color { worn.gold.color }

        // The main button, a row's right-hand value, a card's edge
        static var primary: Color { worn.primary.color }
        static var primaryEdge: Color { worn.primaryEdge.color }
        static var onPrimary: Color { worn.onPrimary.color }
        static var value: Color { worn.value.color }
        static var edge: Color { worn.edge.color }
        /// What is lit, in Lanternlight, and the dark it stands in.
        static var lamp: Color { Skin.current == .lanternlight && !SkinStore.shared.isLanternDay ? Color(hex: 0xFFB454) : terracotta }
        static var well: Color { Skin.current == .lanternlight ? (SkinStore.shared.isLanternDay ? Color(hex: 0xFFF6E4) : Color(hex: 0x120D26)) : cream }
        static var goldLine: Color { Color(hex: 0xB98A4C) }
        /// Whatever floats over a map.
        static var floating: Color {
            switch Skin.current {
            case .today: return cream.opacity(0.97)
            case .lanternlight: return cream.opacity(0.92)
            case .tabletop, .clear: return .white
            }
        }

        /// The sheet that rises over a map: the page's cream, or Tabletop's white card.
        static var sheet: Color { Skin.current == .tabletop ? .white : cream }
        /// A chosen chip and the words on it.
        static var chip: Color {
            switch Skin.current {
            case .today, .clear: return ink
            case .lanternlight, .tabletop: return primary
            }
        }
        static var onChip: Color { Skin.current == .today || Skin.current == .clear ? cream : onPrimary }

        // Semantic aliases
        static var ember: Color { terracottaDeep }
        static var textPrimary: Color { ink }
        static var textSecondary: Color { muted }

        static func difficulty(_ difficulty: String) -> Color {
            switch difficulty {
            case "EASY": return sageText
            case "MODERATE", "HARD": return terracottaText
            case "EPIC": return cream
            default: return muted
            }
        }

        static func difficultyTint(_ difficulty: String) -> Color {
            switch difficulty {
            case "EASY": return sageTint
            case "MODERATE", "HARD": return terracottaTint
            case "EPIC": return ink
            default: return surface
            }
        }
    }

    enum Typography {
        enum Weight { case regular, semibold, bold }

        /// The companion voice, for titles, quest and route names, primary buttons:
        /// Caprasimo, Grenze Gotisch, Lilita One or Barlow.
        static func voice(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
            switch Skin.current {
            case .today: return .custom("Caprasimo-Regular", size: size, relativeTo: style)
            case .lanternlight: return .custom("GrenzeGotisch-Bold", size: size * 1.3, relativeTo: style)
            case .tabletop: return .custom("LilitaOne", size: size * 1.1, relativeTo: style)
            // Plain letters look bigger than drawn ones, most of all in a page's title.
            case .clear: return .custom("Barlow-Bold", size: size * (size > 30 ? 0.82 : 0.96), relativeTo: style)
            }
        }

        /// Everything else: Figtree, Alegreya Sans, Nunito or Barlow.
        static func text(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
            let name: String, scale: CGFloat
            switch (Skin.current, weight) {
            case (.today, .regular): (name, scale) = ("Figtree-Regular", 1)
            case (.today, .semibold): (name, scale) = ("Figtree-SemiBold", 1)
            case (.today, .bold): (name, scale) = ("Figtree-Bold", 1)
            case (.lanternlight, .regular): (name, scale) = ("AlegreyaSans-Bold", 1.08)
            case (.lanternlight, .semibold): (name, scale) = ("AlegreyaSans-Bold", 1.08)
            case (.lanternlight, .bold): (name, scale) = ("AlegreyaSans-ExtraBold", 1.08)
            case (.tabletop, .regular): (name, scale) = ("Nunito-Bold", 1)
            case (.tabletop, .semibold): (name, scale) = ("Nunito-ExtraBold", 1)
            case (.tabletop, .bold): (name, scale) = ("Nunito-Black", 1)
            case (.clear, .regular): (name, scale) = ("Barlow-Medium", 1.05)
            case (.clear, .semibold): (name, scale) = ("Barlow-SemiBold", 1.05)
            case (.clear, .bold): (name, scale) = ("Barlow-Bold", 1.05)
            }
            return .custom(name, size: size * scale, relativeTo: style)
        }

        /// Numbers: Figtree on cream, narrow and large in Clear, the title letters in the other two.
        static func figure(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
            switch Skin.current {
            case .today: return text(size, .bold, relativeTo: style)
            case .lanternlight, .tabletop: return voice(size, relativeTo: style)
            case .clear: return .custom("BarlowSemiCondensed-Bold", size: size * 1.2, relativeTo: style).monospacedDigit()
            }
        }

        static var display: Font { voice(38, relativeTo: .largeTitle) }
        static var title: Font { voice(26, relativeTo: .title) }
        static var heading: Font { voice(21, relativeTo: .title2) }
        static var cardTitle: Font { voice(17, relativeTo: .title3) }
        static var button: Font { voice(20, relativeTo: .title3) }
        static var buttonSmall: Font { voice(16, relativeTo: .headline) }
        /// A row's name: plain text, but the title letters in Tabletop.
        static var rowTitle: Font { Skin.current == .tabletop ? voice(16.5, relativeTo: .headline) : text(16.5, .semibold, relativeTo: .headline) }

        static var body: Font { text(15) }
        static var bodyStrong: Font { text(15, .semibold) }
        static var label: Font { text(14, .bold, relativeTo: .subheadline) }
        static var caption: Font { text(13.5, relativeTo: .caption) }
        static var captionStrong: Font { text(13, .semibold, relativeTo: .caption) }
        static var eyebrow: Font { text(13, .semibold, relativeTo: .caption) }
        static var tab: Font { text(11, .semibold, relativeTo: .caption2) }

        static var number: Font { figure(22) }
        static var numberLarge: Font { figure(30, relativeTo: .title) }
        static var numberHero: Font { figure(56, relativeTo: .largeTitle) }
        static var xpHero: Font { figure(64, relativeTo: .largeTitle) }
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let card: CGFloat = 24
        static let row: CGFloat = 22
        static let tile: CGFloat = 20
        static var sheet: CGFloat {
            switch Skin.current {
            case .today: return 34
            case .lanternlight: return 0
            case .tabletop: return 28
            case .clear: return 18
            }
        }

        /// A corner as this skin cuts it: as asked, nearly square, or a card's.
        static func fitted(_ radius: CGFloat) -> CGFloat {
            switch Skin.current {
            case .today: return radius
            case .lanternlight: return min(radius, 4)
            case .tabletop: return min(radius, 18)
            case .clear: return min(radius, 12)
            }
        }
    }

    enum Layout {
        static let tabBarHeight: CGFloat = 62
        /// The gap under the tab bar, above the home indicator: Tabletop's stands on the screen's edge.
        static var tabBarBottomPadding: CGFloat { Skin.current == .today ? 8 : 0 }
        /// Bottom padding that keeps scrolling content clear of the tab bar and its Ride button.
        static let tabBarClearance: CGFloat = 104
        static let primaryButtonHeight: CGFloat = 56
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Heraldic accents: Explorer · sage · compass star; Wizard · dusk violet · arcane
/// ring; Warrior · terracotta · shield; Scribe · ink blue · drop.
enum ClassStyle {
    static func color(_ characterClass: CharacterClass) -> Color {
        switch characterClass {
        case .wizard: return Theme.Colors.wizard
        case .warrior: return Theme.Colors.terracotta
        case .scribe: return Theme.Colors.scribe
        default: return Theme.Colors.sage
        }
    }

    /// Readable on cream: the darker cousin of the class hue.
    static func textColor(_ characterClass: CharacterClass) -> Color {
        switch characterClass {
        case .wizard: return Theme.Colors.wizard
        case .warrior: return Theme.Colors.terracottaDeep
        case .scribe: return Theme.Colors.scribe
        default: return Theme.Colors.sageDeep
        }
    }

    /// Readable on ink: the lighter cousin of the class hue.
    static func lightColor(_ characterClass: CharacterClass) -> Color {
        switch characterClass {
        case .wizard: return Theme.Colors.wizardLight
        case .warrior: return Theme.Colors.terracottaLight
        case .scribe: return Theme.Colors.scribeLight
        default: return Theme.Colors.sageLight
        }
    }

    static func name(_ characterClass: CharacterClass) -> String {
        switch characterClass {
        case .unknown: return "Adventurer"
        case .any: return "Open"  // "Open quest": one anyone can take
        default: return characterClass.rawValue.capitalized
        }
    }
}

// MARK: - Styles

struct CardStyle: ViewModifier {
    var background: Color = Theme.Colors.surface
    var radius: CGFloat = Theme.Radius.card

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .panel(radius: radius, fill: background)
    }
}

extension View {
    func card(_ background: Color = Theme.Colors.surface, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(CardStyle(background: background, radius: radius))
    }

    /// The page's own colour behind the clock, on a page that scrolls under it with no
    /// navigation bar: its text was printed over the time.
    func statusBarBacking() -> some View {
        overlay(alignment: .top) {
            // The page itself, not a flat band of its colour: the lamp's light and the
            // table's hexes go on behind the clock.
            GeometryReader { geo in
                let top = geo.safeAreaInsets.top
                PageGround()
                    .frame(width: geo.size.width, height: geo.size.height + top + geo.safeAreaInsets.bottom)
                    .mask(alignment: .top) { Rectangle().frame(height: top) }
                    .offset(y: -top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Behind the clock where a map or a picture runs under it. Tabletop's clock is white
    /// and its map is not, so the table's blue fades in there; and in every skin, once a
    /// sheet marked with `marksSheetTop` has been scrolled up that far, the page's own ground.
    func clockShade() -> some View { modifier(ClockShade()) }

    /// Tells `clockShade` where the top of a scrolling sheet is.
    func marksSheetTop() -> some View {
        background(GeometryReader { Color.clear.preference(key: SheetTopKey.self, value: $0.frame(in: .global).minY) })
    }

    /// The sheet that rises over a map or a picture: cream with round shoulders, a white
    /// card in Tabletop, and in Lanternlight only the night fading up.
    @ViewBuilder
    func sheetSurface() -> some View {
        switch Skin.current {
        case .lanternlight:
            background(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream], startPoint: .top, endPoint: .bottom).frame(height: 40).offset(y: -30)
                    Theme.Colors.cream.padding(.top, -30)
                }
                .ignoresSafeArea(edges: .bottom)
            }
        case .today, .tabletop, .clear:
            // Down past the home bar: the page behind must not show under it.
            background {
                UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, topTrailingRadius: Theme.Radius.sheet, style: .continuous)
                    .fill(Theme.Colors.sheet)
                    .ignoresSafeArea(edges: .bottom)
            }
            .onCard()
        }
    }

    /// What stands behind a page's pinned buttons, so the last line never shows between them.
    func actionBacking() -> some View {
        onCard()
            .background(Theme.Colors.sheet.ignoresSafeArea())
            .background(alignment: .top) {
                LinearGradient(colors: [Theme.Colors.sheet.opacity(0), Theme.Colors.sheet], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20).offset(y: -20).allowsHitTesting(false)
            }
    }
}

/// The one primary action on a screen: a terracotta pill, an amber plate, a yellow tile.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = Theme.Layout.primaryButtonHeight
    var font: Font = Theme.Typography.button

    func makeBody(configuration: Configuration) -> some View {
        let sinks = Skin.current == .tabletop && configuration.isPressed
        configuration.label
            .font(font)
            .foregroundStyle(Theme.Colors.onPrimary)
            .tint(Theme.Colors.onPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .offset(y: sinks ? 3 : 0)
            .background(PrimaryPlate(pressed: sinks))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed && !sinks ? 0.85 : 1)
            .padding(.bottom, Skin.current == .tabletop ? 4 : 0)
            .dimmedWhenDisabled()
    }
}

/// The quiet second action beside a primary one.
struct SecondaryButtonStyle: ButtonStyle {
    var expands = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Skin.current == .today ? Theme.Typography.text(15, .semibold) : Theme.Typography.voice(16, relativeTo: .headline))
            .onCard()
            .foregroundStyle(Skin.current == .tabletop ? Color(hex: 0x1D3F80) : Theme.Colors.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 18)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(height: Theme.Layout.primaryButtonHeight)
            .background(SecondaryPlate())
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .padding(.bottom, Skin.current == .tabletop ? 4 : 0)
            .dimmedWhenDisabled()
    }
}

/// A chip: map filters, "All". Chosen is ink, amber or yellow; not chosen is a card's colour.
struct InkPillButtonStyle: ButtonStyle {
    var selected = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.text(13, .semibold, relativeTo: .caption))
            .foregroundStyle(selected ? Theme.Colors.onChip : Theme.Colors.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(selected ? Theme.Colors.chip : Theme.Colors.surface, in: PillShape())
            // On a card of its own colour it read as plain text (docs/BUGS.md, A9).
            .overlay(PillShape().strokeBorder(Theme.Colors.ink.opacity(selected ? 0 : 0.22), lineWidth: 1))
            .tapRoom()
            .opacity(configuration.isPressed ? 0.8 : 1)
            .onCard()
            .dimmedWhenDisabled()
    }
}

/// Success actions (Resume, "Added ✓").
struct SageButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.buttonSmall)
            .foregroundStyle(Skin.current == .tabletop ? Color.white : Theme.Colors.onAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background {
                if Skin.current == .tabletop {
                    PillShape().fill(Color(hex: 0x0F5229)).offset(y: 4)
                    PillShape().fill(Color(hex: 0x1F7F43))
                } else {
                    PillShape().fill(Theme.Colors.sageDeep)
                }
            }
            .contentShape(PillShape())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .dimmedWhenDisabled()
    }
}

/// The small main button on a card ("Go", "Start quest" in a list): the primary in little,
/// green on Tabletop so it does not shout over the yellow one.
struct GoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.buttonSmall)
            .foregroundStyle(Skin.current == .tabletop ? Color.white : Theme.Colors.onPrimary)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background {
                if Skin.current == .tabletop {
                    PillShape().fill(Color(hex: 0x0F5229)).offset(y: 4)
                    PillShape().fill(Color(hex: 0x1F7F43))
                } else {
                    // Clear keeps its one bright colour for the button that starts a ride.
                    PillShape().fill(Skin.current == .clear ? Theme.Colors.ink : Theme.Colors.primary)
                }
            }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .dimmedWhenDisabled()
    }
}

extension ButtonStyle where Self == GoButtonStyle {
    static var go: GoButtonStyle { GoButtonStyle() }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static var secondaryWide: SecondaryButtonStyle { SecondaryButtonStyle(expands: true) }
}

extension ButtonStyle where Self == SageButtonStyle {
    static var sage: SageButtonStyle { SageButtonStyle() }
}

extension ButtonStyle where Self == InkPillButtonStyle {
    static var inkPill: InkPillButtonStyle { InkPillButtonStyle() }
    static var surfacePill: InkPillButtonStyle { InkPillButtonStyle(selected: false) }
}

/// Rows, cards and icons. A plain button only answers taps on its drawn glyphs,
/// so a tap in a row's gap (or beside a label) did nothing; here the whole
/// frame answers, and the press shows.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .tapRoom()
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .dimmedWhenDisabled()
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

private struct Calm: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { if reduceMotion { $0.animation = nil } }
    }
}

/// A disabled button has to look it, or a tap that does nothing reads as broken.
private struct DimmedWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.4)
    }
}

/// What is drawn keeps its size and its place; what answers a tap is at least 44 points
/// each way (Apple's least). It reaches into the gap round it, never moving a neighbour.
private struct TapRoom: ViewModifier {
    func body(content: Content) -> some View {
        content.contentShape(Room())
    }

    private struct Room: Shape {
        func path(in rect: CGRect) -> Path {
            Path(rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2)))
        }
    }
}

extension View {
    func tapRoom() -> some View { modifier(TapRoom()) }

    /// Nothing slides or grows for somebody who has asked their phone for less motion.
    func calmWhenAsked() -> some View { modifier(Calm()) }

    func dimmedWhenDisabled() -> some View { modifier(DimmedWhenDisabled()) }
}

// MARK: - Small shared views

/// The small line above a title: a quest's name, what a thing is.
struct Eyebrow: View {
    let text: String
    var color: Color = Theme.Colors.value

    var body: some View {
        Text(text)
            .font(Theme.Typography.eyebrow)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// One big number on its own tile with a small label beneath. A row of them is a `StatStrip`.
struct FactTile: View {
    let value: String
    let label: String
    var valueColor: Color = Theme.Colors.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value)
                .font(Theme.Typography.number)
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Colors.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .panel(radius: Theme.Radius.tile)
    }
}

struct SheetHandle: View {
    var body: some View {
        PillShape().fill(Theme.Colors.line).frame(width: 40, height: 5)
    }
}

/// A class's crest (RoadsAndRunesArt): its icon on a shield in the class colour.
/// The open class ("for anyone") has a plain stone shield with a star.
struct ClassEmblem: View {
    let characterClass: CharacterClass
    var size: CGFloat = 32
    /// Kept for callers on an ink or class-coloured ground; the shield carries its own colour.
    var inverted = false

    var body: some View {
        if Skin.current == .today {
            MarkView(.crest(characterClass.rawValue.lowercased())).frame(width: size, height: size)
        } else {
            SkinCrest(characterClass: characterClass).frame(width: size, height: size)
        }
    }
}

/// Quest waypoints are diamonds: shape carries meaning before colour does.
struct DiamondMarker: View {
    var color: Color = Theme.Colors.sage
    var label: String? = nil
    var size: CGFloat = 22
    var dashed = false
    var done = false

    var body: some View {
        ZStack {
            if dashed {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .strokeBorder(Theme.Colors.mutedLight, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                    .rotationEffect(.degrees(45))
                    .frame(width: size * 0.8, height: size * 0.8)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(color)
                    .rotationEffect(.degrees(45))
                    .frame(width: size * 0.8, height: size * 0.8)
                if done {
                    Image(systemName: "checkmark").font(.system(size: size * 0.45, weight: .heavy)).foregroundStyle(Theme.Colors.cream)
                } else if let label {
                    Text(label).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Theme.Colors.cream)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Ink pill with an optional status dot: "Watch · navigating", "12.6 km² revealed".
struct StatusPill: View {
    let text: String
    var dot: Color? = nil
    var foreground: Color = Theme.Colors.cream
    var background: Color = Theme.Colors.ink

    var body: some View {
        HStack(spacing: 8) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            Text(text).font(Theme.Typography.captionStrong).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(background, in: PillShape())
    }
}

/// Translucent cream pill that sits on a map.
struct MapPill: View {
    let text: String
    var symbol: String? = nil
    /// A game thing's icon, in place of a system symbol.
    var icon: GameIcon? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                MarkView(.icon(icon)).frame(width: 16, height: 16)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold))
            }
            Text(text).font(Theme.Typography.captionStrong).lineLimit(1)
        }
        .foregroundStyle(Theme.Colors.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .floating(in: PillShape())
    }
}

extension View {
    /// Fades a horizontal scroll row out at its edges, so a row that runs past the
    /// screen says there is more to scroll to, even when a chip ends right at the edge.
    func horizontalEdgeFade(leading: CGFloat = Theme.Spacing.md, trailing: CGFloat = Theme.Spacing.xl) -> some View {
        mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: leading)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: trailing)
            }
        }
    }
}

/// A round icon button (back, close, search, locate), over a map or a page.
struct IconCircleButton: View {
    let symbol: String
    var background: Color?
    var foreground: Color?
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) { KnobFace(symbol: symbol, background: background, foreground: foreground, size: size) }
            .buttonStyle(.pressable)
    }
}

/// What an icon button looks like, for a menu's label as well.
struct KnobFace: View {
    let symbol: String
    var background: Color?
    var foreground: Color?
    var size: CGFloat = 44

    var body: some View {
        let glyph = Image(systemName: symbol)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(foreground ?? Theme.Colors.ink)
            .frame(width: size, height: size)
        if let background {
            glyph.background(background, in: KnobShape())
        } else {
            glyph.floating(in: KnobShape())
        }
    }
}

/// How far along: a round bar, a thin lit line, or ten counters.
struct ProgressTrack: View {
    let fraction: Double
    var fill: Color = Theme.Colors.terracotta
    var track: Color = Theme.Colors.track
    var height: CGFloat = 8
    /// What it measures, for VoiceOver: "Health", "Level".
    var label: String? = nil

    private var part: Double { min(1, max(0, fraction)) }

    var body: some View {
        GeometryReader { geo in
            switch Skin.current {
            case .tabletop:
                let gap: CGFloat = 4, count = geo.size.width < 140 ? 5 : 10
                let width = (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                HStack(spacing: gap) {
                    ForEach(0..<count, id: \.self) { index in
                        let filled = min(1, max(0, part * Double(count) - Double(index)))
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(track)
                            .overlay(alignment: .leading) { Rectangle().fill(fill).frame(width: max(0, width) * filled) }
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                }
            case .today, .lanternlight, .clear:
                ZStack(alignment: .leading) {
                    PillShape().fill(track)
                    PillShape().fill(fill).frame(width: max(0, geo.size.width * part))
                }
            }
        }
        .frame(height: Skin.current == .tabletop ? max(height, 10) : Skin.current == .clear ? min(height, 5) : height)
        .accessibilityElement()
        .accessibilityLabel(label ?? "Progress")
        .accessibilityValue("\(Int((part * 100).rounded())) percent")
    }
}

/// Wrapping row of pills.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: maxWidth == .infinity ? widest : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Concentric-ring pattern that decorates class-coloured headers and the current-quest card.
struct RingPattern: View {
    var color: Color = Theme.Colors.cream
    var opacity: Double = 0.12
    var step: CGFloat = 12

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width, y: 0)
            var radius = step
            let limit = max(size.width, size.height) * 1.6
            while radius < limit {
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(opacity)), lineWidth: 1)
                radius += step
            }
        }
        .allowsHitTesting(false)
    }
}

private struct SheetTopKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

private struct ClockShade: ViewModifier {
    @State private var sheetTop: CGFloat = .infinity

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SheetTopKey.self) { sheetTop = $0 }
            .overlay(alignment: .top) {
                GeometryReader { geo in
                    let height = geo.safeAreaInsets.top
                    Group {
                        if sheetTop < height * 0.7 {
                            Theme.Colors.cream.frame(height: height)
                        } else if Skin.current == .tabletop {
                            LinearGradient(colors: [Color(hex: 0x2B63B8), Color(hex: 0x2B63B8, alpha: 0.75), Color(hex: 0x2B63B8, alpha: 0)], startPoint: .top, endPoint: .bottom)
                                .frame(height: height + 16)
                        }
                    }
                    .offset(y: -height)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}
