@testable import RoadsAndRunes
import Foundation
import RoadsAndRunesCore
import XCTest

/// What App Review and the first riders meet (0.16.0).
final class StoreBuildTests: XCTestCase {
    func testOnlyNoTakesTheTestersToolsAway() {
        XCTAssertFalse(Config.testerTools(in: ["RR_TESTER_TOOLS": "NO"]))
        XCTAssertFalse(Config.testerTools(in: ["RR_TESTER_TOOLS": "no"]))
        XCTAssertTrue(Config.testerTools(in: ["RR_TESTER_TOOLS": "YES"]))
        XCTAssertTrue(Config.testerTools(in: [:]))
    }

    @MainActor
    func testABuildWithoutThemWearsTabletopWhateverWasPicked() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "store-\(UUID().uuidString)"))
        SkinStore(defaults: defaults, arguments: [], offered: true).skin = .lanternlight
        XCTAssertEqual(SkinStore(defaults: defaults, arguments: ["-skin", "clear"], offered: false).skin, .tabletop)
        XCTAssertEqual(WatchLook.house.rawValue, Skin.house.rawValue, "The Watch starts in the phone's look")
    }

    func testTypingIsAskedAboutOnceAndForgottenWithTheRider() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "typing-\(UUID().uuidString)"))
        XCTAssertEqual(TypingConsent.read(defaults), .unasked)
        TypingConsent.declined.keep(in: defaults)
        XCTAssertEqual(TypingConsent.read(defaults), .declined)
        TypingConsent.allowed.keep(in: defaults)
        XCTAssertEqual(TypingConsent.read(defaults), .allowed)
        TypingConsent.forget(defaults)
        XCTAssertEqual(TypingConsent.read(defaults), .unasked)
    }

    func testTheNoticeNamesWhoReadsAndWhatIsNotSent() {
        for word in ["Claude", "Anthropic", "places", "name", "heart rate", "routes"] {
            XCTAssertTrue(TypingNotice.words.contains(word), word)
        }
    }

    func testAUsualRideIsOfferedInTheRidersOwnUnits() {
        XCTAssertEqual(UsualDistance.allCases.map(\.comfortableKm), [8, 18, 35])
        XCTAssertEqual(UsualDistance.short.range(.metric), "5 to 10 km")
        XCTAssertEqual(UsualDistance.short.range(.imperial), "3 to 6 miles")
        for choice in UsualDistance.allCases { XCTAssertFalse(choice.range(.imperial).contains("km")) }
    }

    func testStravaIsNotNamedWhileItIsOff() {
        XCTAssertEqual(IntegrationsView.title(strava: false), "Apple Health")
        XCTAssertEqual(IntegrationsView.title(strava: true), "Health & Strava")
    }
}
