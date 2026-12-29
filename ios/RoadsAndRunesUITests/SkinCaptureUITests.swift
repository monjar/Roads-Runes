import CoreLocation
import XCTest

/// Every main screen in one skin (docs/SKINS.md), photographed to be read by a person
/// beside the designs. `TEST_RUNNER_RR_SKIN` is today, lanternlight, tabletop or clear (today if
/// unset); `TEST_RUNNER_RR_LANTERN` is night or day; `TEST_RUNNER_RR_WALK_SUBJECT` signs in
/// as a rider made earlier, who has journeys to show.
final class SkinCaptureUITests: RiderUITestCase {
    private var taken = 0
    private var missed: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
    }

    override func tearDown() {
        let list = XCTAttachment(string: missed.joined(separator: "\n"))
        list.name = "not reached"
        list.lifetime = .keepAlways
        add(list)
        super.tearDown()
    }

    func testAWorldAndRide() throws {
        enter()
        snap("world")
        let map = app.windows.firstMatch
        map.rotate(0.9, withVelocity: 1)
        pause(2)
        snap("world turned")
        map.pinch(withScale: 0.35, velocity: -1)
        pause(3)
        snap("world from further out")
        tap("Show my location")
        if tap("nextUp.look") { pause(2); snap("creature"); app.swipeUp(); pause(1); snap("creature 2"); tap("encounter.close") }
        if tap("Search places") { pause(1); snap("search"); tap("Back to map") }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.35)).press(forDuration: 1.2)
        pause(3)
        snap("place")
        tap("Close")
        if openLegend() { snap("map key"); app.swipeDown(velocity: .fast); pause(1) }
        if tap("tab.ride") {
            pause(3)
            snap("where to")
            if tap("ride.plan"), tap("ride.go") {
                pause(2)
                snap("planner, empty")
                if app.buttons["planner.find"].exists { tap("planner.find") }
                _ = app.buttons["planner.start"].waitForExistence(timeout: 60)
                pause(3)
                snap("planner")
                tap("planner.close")
            }
        }
    }

    func testBQuests() throws {
        enter()
        tapTab("Quests")
        _ = app.buttons.matching(identifier: "questRow").firstMatch.waitForExistence(timeout: 60)
        pause(1)
        snap("quests")
        app.swipeUp()
        pause(1)
        snap("quests 2")
        if tap("quests.more") { pause(1); snap("quests more"); app.swipeUp(); pause(1); snap("quests more 2"); tap("questsMore.back") }
        app.swipeDown(velocity: .fast)
        if tap("questRow") {
            _ = app.buttons["quest.start"].waitForExistence(timeout: 40)
            pause(6)
            snap("quest")
            if tap("quest.story") { snap("quest story") }
            tap("quest.back")
        }
    }

    func testCJournal() throws {
        enter()
        tapTab("Journal")
        pause(2)
        snap("journal")
        if tap("adventureRow") { pause(4); snap("journey"); app.swipeUp(); pause(1); snap("journey 2"); tap("Back") }
        for part in ["Codex", "Atlas", "Districts", "Stats"] where tap(part) {
            pause(3)
            snap(part.lowercased())
            if part == "Districts", tap("districtRow", 3) { pause(3); snap("district"); tap("Back") }
            if part == "Codex" {
                if tap("codex.creature") { pause(1); snap("codex creature"); tap("Back") }
                if tap("codex.chapter.runes") { pause(1); snap("runes"); tap("Back") }
                if tap("codex.chapter.classes") { pause(1); snap("classes"); tap("Back") }
                app.swipeDown(velocity: .fast)
                app.swipeDown(velocity: .fast)
            }
        }
        tap("Journeys")
        if tap("journal.letters") { pause(1); snap("letters") }
    }

    func testDCharacter() throws {
        enter()
        tapTab("Character")
        pause(2)
        snap("character")
        for id in ["levels", "coins", "skills", "runes", "gear", "stall", "titles", "friends", "riding", "settings"] {
            tapTab("World")
            tapTab("Character")
            pause(1)
            guard tap("character.\(id)") else { continue }
            pause(2)
            snap(id)
            app.swipeUp()
            pause(1)
            snap("\(id) 2")
            for (inside, name) in Self.behind[id] ?? [] where tap(inside, 3) { pause(1); snap(name); tap("Back") }
            tap("Back")
        }
    }

    /// What one more tap opens from each of the character's pages.
    private static let behind: [String: [(String, String)]] = [
        "coins": [("coins.goals", "savings")],
        "runes": [("rune.raido", "rune")],
        "gear": [("gear.bagItem", "item"), ("gear.look", "look")],
        "stall": [("stall.offer.0", "offer")],
        "riding": [("riding.change", "riding editor")],
        "settings": [("settings.integrations", "connections")],
    ]

    /// The switch itself, in Settings: each skin is worn at once and remembered.
    func testEChangingSkin() throws {
        app.launchArguments = []
        enter()
        tapTab("Character")
        tap("character.settings")
        for skin in ["lanternlight", "tabletop", "clear", "today"] {
            guard tap("settings.skin.\(skin)") else { return XCTFail("No \(skin) to choose") }
            XCTAssertTrue(app.buttons["settings.skin.\(skin)"].isSelected, "\(skin) was tapped and is not worn")
            pause(1)
            snap("changed to \(skin)")
        }
    }

    /// The way in, as somebody new sees it.
    func testFWayIn() throws {
        app.launchEnvironment["RR_SHOW_PROLOGUE"] = "1"
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        app.launch()
        let subject = waitFor(app.textFields["Developer subject"])
        snap("welcome")
        replaceText(in: subject, with: "ui-\(UUID().uuidString.prefix(8).lowercased())")
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)
        _ = app.buttons["prologue.next"].waitForExistence(timeout: 30)
        for page in 0..<6 where app.buttons["prologue.next"].exists && !app.textFields["Your name"].exists {
            if page == 2 { pause(1); snap("prologue") }
            tapOffCentre(app.buttons["prologue.next"], dx: 0.3)
        }
        let name = waitFor(app.textFields["Your name"], 30)
        pause(1)
        snap("class")
        replaceText(in: name, with: "Wren")
        tapOffCentre(waitFor(app.buttons["onboarding.createCharacter"]), dx: 0.1)
        waitFor(app.buttons["onboarding.activity.continue"], 30)
        pause(1)
        snap("activity")
        tapOffCentre(app.buttons["onboarding.activity.continue"], dx: 0.1)
        waitFor(app.textFields["Bike name"], 30)
        pause(1)
        snap("bike")
        tapOffCentre(app.buttons["onboarding.bike.continue"], dx: 0.1)
        waitFor(app.buttons["onboarding.location.continue"], 20)
        pause(1)
        snap("location")
    }

    // MARK: -

    private func enter() {
        if let subject = ProcessInfo.processInfo.environment["RR_WALK_SUBJECT"] {
            signIn(as: subject, at: Self.rotherhithe)
        } else {
            signInAsNewRider(at: Self.rotherhithe)
        }
        pause(6)
        if app.buttons["Done"].exists { app.buttons["Done"].tap(); pause(1) }
    }

    @discardableResult
    private func tap(_ id: String, _ timeout: TimeInterval = 6) -> Bool {
        let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", id, id)).firstMatch
        _ = button.waitForExistence(timeout: timeout)
        let bottom = app.windows.firstMatch.frame.maxY - 90
        for _ in 0..<5 where button.exists && !button.isHittable && button.frame.minY < 60 { app.swipeDown(velocity: .fast) }
        for _ in 0..<5 where !(button.exists && button.isHittable && (button.frame.maxY < bottom || id == "tab.ride" || id.hasPrefix("ride.") || id.hasPrefix("quest."))) { app.swipeUp() }
        guard button.exists, button.isHittable else { missed.append(id); return false }
        button.tap()
        pause(1)
        return true
    }

    private func snap(_ name: String) {
        taken += 1
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = String(format: "%02d %@", taken, name)
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
