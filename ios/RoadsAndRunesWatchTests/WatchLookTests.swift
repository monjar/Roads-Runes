import RoadsAndRunesArt
import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunesWatch

/// The phone's look on the wrist (docs/SKINS.md): it comes with the context, is kept,
/// never disturbs the ride, and every word in it can be read.
@MainActor
final class WatchLookTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "watch-look-tests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheWatchWearsWhatThePhoneSaysAndKeepsIt() throws {
        let store = RideStore(), looks = WatchLookStore(defaults: defaults)
        let phone = PhoneSessionService(store: store, looks: looks)
        XCTAssertEqual(looks.look, .today)

        let context = try WatchMessages.context(ride: nil, idle: WatchIdleInfo(streakDays: 4))
        phone.apply(PhoneSessionService.read(WatchMessages.look("tabletop", in: context)))
        XCTAssertEqual(looks.look, .tabletop)
        XCTAssertEqual(store.idle?.streakDays, 4, "Next up still comes beside it")
        XCTAssertEqual(WatchLookStore(defaults: defaults).look, .tabletop)

        // An older phone says nothing of looks.
        phone.apply(PhoneSessionService.read(context))
        XCTAssertEqual(looks.look, .tabletop)

        // A newer phone's look this Watch has not got.
        phone.apply(PhoneSessionService.read(WatchMessages.look("velvet")))
        XCTAssertEqual(looks.look, .today)
    }

    /// Changed in the middle of a ride: the word comes alone, and nothing else moves.
    func testALookByItselfLeavesTheRideAlone() {
        let store = RideStore(), looks = WatchLookStore(defaults: defaults)
        store.apply(summary: WatchRouteSummary(questTitle: "The Old Mill", instructions: [], objectives: [], totalDistanceMeters: 5000), sentAt: Date())
        PhoneSessionService(store: store, looks: looks).apply(PhoneSessionService.read(WatchMessages.look("clear")))
        XCTAssertEqual(looks.look, .clear)
        XCTAssertEqual(store.summary?.questTitle, "The Old Mill")
    }

    func testEveryLookCanBeRead() {
        let black = InkColor(hex: 0x000000)
        for look in WatchLook.allCases {
            let p = WatchPalette.of(look)
            for (name, words) in [("accent", p.accent), ("heading", p.heading), ("secondary", p.secondary), ("tertiary", p.tertiary), ("words", p.words), ("heart", p.heart)] {
                XCTAssertGreaterThanOrEqual(contrast(words, black), 4.5, "\(look) \(name) on black")
            }
            XCTAssertGreaterThanOrEqual(contrast(p.onEnd, p.end), 4.5, "\(look) Save")
            XCTAssertGreaterThanOrEqual(contrast(p.words, p.surface), 4.5, "\(look) quiet button")
            XCTAssertGreaterThanOrEqual(contrast(p.accent, p.surface), 4.5, "\(look) End")
            // Today's white on sage is as designed: heavy words, 3 to 1.
            let least = look == .today ? 3 : 4.5
            XCTAssertGreaterThanOrEqual(contrast(p.onMain, p.main), least, "\(look) main button")
            XCTAssertGreaterThanOrEqual(contrast(InkColor(hex: 0xFFFFFF), p.done), least, "\(look) something done")
            XCTAssertGreaterThanOrEqual(contrast(p.marks.ink, black), 4.5, "\(look) a mark on black")
        }
    }

    private func contrast(_ a: InkColor, _ b: InkColor) -> CGFloat {
        func light(_ c: InkColor) -> CGFloat {
            func part(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(c.red) + 0.7152 * part(c.green) + 0.0722 * part(c.blue)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
