import Observation
import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The look worn on the wrist: the phone's (docs/SKINS.md), kept until it says another.
/// `WatchTheme` reads it, so whatever is on screen is redrawn when it changes.
@Observable
final class WatchLookStore {
    static let shared = WatchLookStore()

    static let key = "watch.look"
    @ObservationIgnored private let defaults: UserDefaults
    private(set) var look: WatchLook

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        look = defaults.string(forKey: Self.key).map(WatchLook.init(named:)) ?? .today
    }

    func wear(_ new: WatchLook) {
        guard new != look else { return }
        look = new
        defaults.set(new.rawValue, forKey: Self.key)
    }
}

/// The Watch's colours (design 7a), on black in every look: system type, numbers heavy.
enum WatchTheme {
    private static var worn: WatchPalette { .of(WatchLookStore.shared.look) }

    /// The instruction.
    static var accent: Color { Color(worn.accent) }
    static var route: Color { Color(worn.route) }
    static var rider: Color { Color(worn.rider) }
    static var riderEdge: Color { Color(worn.riderEdge) }
    /// The one main button.
    static var main: Color { Color(worn.main) }
    static var onMain: Color { Color(worn.onMain) }
    /// Save and end.
    static var end: Color { Color(worn.end) }
    static var onEnd: Color { Color(worn.onEnd) }
    /// A small heading, and good news.
    static var heading: Color { Color(worn.heading) }
    static var secondary: Color { Color(worn.secondary) }
    static var tertiary: Color { Color(worn.tertiary) }
    /// A quiet button.
    static var surface: Color { Color(worn.surface) }
    static var words: Color { Color(worn.words) }
    static var heart: Color { Color(worn.heart) }
    /// The whole screen when something is done.
    static var done: Color { Color(worn.done) }
    /// What the marks are drawn in.
    static var marks: InkPalette { worn.marks }
}

struct WatchPalette {
    var accent, route, rider, riderEdge: InkColor
    var main, onMain, end, onEnd: InkColor
    var heading, secondary, tertiary, surface, words, heart, done: InkColor
    var marks: InkPalette

    static func of(_ look: WatchLook) -> WatchPalette {
        switch look {
        case .today: return today
        case .lanternlight: return lanternlight
        case .tabletop: return tabletop
        case .clear: return clear
        }
    }

    /// Terracotta is the instruction and the route, sage is you and success.
    static let today = WatchPalette(
        accent: .init(hex: 0xF6A06B), route: .init(hex: 0xF6A06B), rider: .init(hex: 0x7A8A5E), riderEdge: .init(hex: 0xF5EAD8),
        main: .init(hex: 0x7A8A5E), onMain: .init(hex: 0xFFFFFF), end: .init(hex: 0xF6A06B), onEnd: .init(hex: 0x201E1D),
        heading: .init(hex: 0xAEBF92), secondary: .init(hex: 0xC0B6A5), tertiary: .init(hex: 0x82796A), surface: .init(hex: 0x2A2A2A),
        words: .init(hex: 0xF5EAD8), heart: .init(hex: 0xFF8F8F), done: .init(hex: 0x7A8A5E),
        marks: .watch
    )

    /// Amber lamps. Always its night, whatever the phone's hours: the Watch's ground is black.
    static let lanternlight = WatchPalette(
        accent: .init(hex: 0xFFB454), route: .init(hex: 0xFF9C45), rider: .init(hex: 0xFFB454), riderEdge: .init(hex: 0xFFF6E4),
        main: .init(hex: 0xFFB454), onMain: .init(hex: 0x17112E), end: .init(hex: 0xFFB454), onEnd: .init(hex: 0x17112E),
        heading: .init(hex: 0x9CC79A), secondary: .init(hex: 0xC9BEDB), tertiary: .init(hex: 0x9A8DC4), surface: .init(hex: 0x2A2145),
        words: .init(hex: 0xFFF6E4), heart: .init(hex: 0xFF8F8F), done: .init(hex: 0x3B3260),
        marks: .lanternNight
    )

    /// The box's blue, a gold button, and a red line with a red piece on it.
    static let tabletop = WatchPalette(
        accent: .init(hex: 0xFFC93C), route: .init(hex: 0xFF6A55), rider: .init(hex: 0xF0523D), riderEdge: .init(hex: 0xFFFFFF),
        main: .init(hex: 0xFFC93C), onMain: .init(hex: 0x4A2A00), end: .init(hex: 0xFFC93C), onEnd: .init(hex: 0x4A2A00),
        heading: .init(hex: 0xBFE07A), secondary: .init(hex: 0xC9DBF7), tertiary: .init(hex: 0x8AA6D3), surface: .init(hex: 0x1D4A90),
        words: .init(hex: 0xFFFFFF), heart: .init(hex: 0xFF8A78), done: .init(hex: 0x2B63B8),
        marks: .tabletopWatch
    )

    /// White on black, and one bright colour, lighter for a line or a word than for a button.
    static let clear = WatchPalette(
        accent: .init(hex: 0xFF5C8F), route: .init(hex: 0xFF5C8F), rider: .init(hex: 0xD81E5B), riderEdge: .init(hex: 0xFFFFFF),
        main: .init(hex: 0xD81E5B), onMain: .init(hex: 0xFFFFFF), end: .init(hex: 0xD81E5B), onEnd: .init(hex: 0xFFFFFF),
        heading: .init(hex: 0xB4BCBF), secondary: .init(hex: 0xB4BCBF), tertiary: .init(hex: 0x8B9498), surface: .init(hex: 0x2A2E30),
        words: .init(hex: 0xFFFFFF), heart: .init(hex: 0xFF8FB1), done: .init(hex: 0xD81E5B),
        marks: .clearWatch
    )
}

private extension Color {
    init(_ ink: InkColor) { self.init(cgColor: ink.cgColor) }
}

/// The system's letters at the size they were drawn, growing with the text size set on the
/// Watch. For the pages that scroll: the ride's own are one glance, with no room to grow.
private struct WristFont: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: size * min(scale, 1.6), weight: weight))
    }
}

extension View {
    func wristFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(WristFont(size: size, weight: weight))
    }
}
