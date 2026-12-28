import CoreText
import RoadsAndRunesCore
import UIKit
import XCTest
@testable import RoadsAndRunes

/// The four skins (docs/SKINS.md): the switch remembers, a build with no switch never
/// wears one, and every skin's words can be read, have their fonts and have their map.
@MainActor
final class SkinTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "skin-tests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testTheHouseLookIsWornUntilAnotherIsPickedAndThenItIsRemembered() {
        let store = SkinStore(defaults: defaults, arguments: [], offered: true)
        XCTAssertEqual(store.skin, .house)
        store.skin = .clear
        store.lanternHours = .day
        let next = SkinStore(defaults: defaults, arguments: [], offered: true)
        XCTAssertEqual(next.skin, .clear)
        XCTAssertEqual(next.lanternHours, .day)
    }

    /// Picked in a test build, then updated from the App Store: there is no switch to undo it.
    func testABuildWithoutTheSwitchWearsTheHouseLook() {
        SkinStore(defaults: defaults, arguments: [], offered: true).skin = .lanternlight
        XCTAssertEqual(SkinStore(defaults: defaults, arguments: ["-skin", "today"], offered: false).skin, .house)
    }

    func testAnArgumentWinsOverWhatWasSavedAndNonsenseIsLeft() {
        SkinStore(defaults: defaults, arguments: [], offered: true).skin = .lanternlight
        XCTAssertEqual(SkinStore(defaults: defaults, arguments: ["-skin", "tabletop"], offered: true).skin, .tabletop)
        XCTAssertEqual(SkinStore(defaults: defaults, arguments: ["-skin", "velvet"], offered: true).skin, .lanternlight)
        XCTAssertEqual(SkinStore(defaults: defaults, arguments: ["-skin"], offered: true).skin, .lanternlight)
    }

    func testLanternlightFollowsItsHours() {
        let store = SkinStore(defaults: defaults, arguments: [], offered: true)
        store.skin = .lanternlight
        XCTAssertFalse(store.isLanternDay)
        XCTAssertEqual(store.colorScheme, .dark)
        store.lanternHours = .phone
        store.phoneIsDark = false
        XCTAssertTrue(store.isLanternDay)
        XCTAssertEqual(store.colorScheme, .light)
        store.phoneIsDark = true
        XCTAssertFalse(store.isLanternDay)
        store.lanternHours = .day
        store.skin = .today
        XCTAssertFalse(store.isLanternDay, "only Lanternlight has a day")
    }

    /// Words on the page and on a card, at the 4.5 to 1 small text needs.
    func testEveryWordCanBeRead() {
        let palettes: [(String, SkinPalette)] = [("today", .today), ("night", .lanternNight), ("day", .lanternDay), ("tabletop", .tabletop), ("clear", .clear)]
        for (name, p) in palettes {
            let words: [(String, SkinPalette.Tone)] = [
                ("ink", p.ink), ("inkSoft", p.inkSoft), ("muted", p.muted), ("value", p.value), ("accentDeep", p.accentDeep), ("sageDeep", p.sageDeep),
            ]
            for (word, tone) in words {
                read(tone.page, on: p.ground.page, "\(name): \(word) on the page")
                read(tone.card, on: p.surface.card, "\(name): \(word) on a card")
            }
            read(p.onPrimary.page, on: p.primary.page, "\(name): the main button")
            read(p.onAccent.page, on: p.accent.page, "\(name): on the accent, on the page")
            read(p.onAccent.card, on: p.accent.card, "\(name): on the accent, on a card")
            read(p.accentText.card, on: p.accentTint.card, "\(name): an accent chip")
            read(p.sageText.card, on: p.sageTint.card, "\(name): a green chip")
        }
    }

    private func read(_ word: UInt32, on ground: UInt32, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let a = light(word), b = light(ground)
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(what) is \(String(format: "%.2f", ratio)) to 1", file: file, line: line)
    }

    private func light(_ hex: UInt32) -> Double {
        let parts = [16, 8, 0].map { shift -> Double in
            let value = Double((hex >> UInt32(shift)) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    /// Every font file the app lists is in it and opens; a missing one falls back to the system's without a word.
    func testEveryFontIsThere() throws {
        let files = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UIAppFonts") as? [String])
        XCTAssertEqual(files.count, 15)
        for file in files {
            let url = try XCTUnwrap(Bundle.main.url(forResource: file, withExtension: nil), "\(file) is not in the app")
            let made = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
            let name = try XCTUnwrap(made?.first.flatMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }, file)
            XCTAssertNotNil(UIFont(name: name, size: 12), "\(name) does not open")
        }
    }

    /// Each skin's map is in the app, is a style, and says where its data comes from.
    func testEverySkinHasItsMap() throws {
        for map in [SkinMap.today, .night, .day, .tabletop, .clear] {
            let url = try XCTUnwrap(map.styleURL, "\(map.name) has no map")
            let style = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            XCTAssertEqual(style["version"] as? Int, 8, map.name)
            XCTAssertFalse((style["layers"] as? [Any] ?? []).isEmpty, map.name)
            let sources = try XCTUnwrap(style["sources"] as? [String: [String: Any]])
            XCTAssertFalse(sources.isEmpty, map.name)
            XCTAssertGreaterThan(map.coverImage().size.width, 0)
        }
    }

    /// The Watch is told the look by name: every one here has to be one it knows.
    func testTheWatchKnowsEveryLook() {
        XCTAssertEqual(Skin.allCases.map(\.rawValue), WatchLook.allCases.map(\.rawValue))
    }
}
