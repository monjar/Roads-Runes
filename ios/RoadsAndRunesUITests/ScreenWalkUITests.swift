import CoreLocation
import XCTest

/// Walks every screen the way someone looking around does, and keeps a picture of each.
/// It asserts little: the pictures are read by a person (docs/BUGS.md). Screens that
/// could not be reached are listed in the "not reached" attachment.
///
/// `TEST_RUNNER_RR_WALK_SUBJECT` signs in as a rider made earlier, instead of a new one.
final class ScreenWalkUITests: RiderUITestCase {
    private var missed: [String] = []
    private var taken = 0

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

    func testAWorldAndQuests() throws {
        enter()
        snap("world")
        visit("What's on the map", "legend")
        if tap("Search places") {
            snap("search")
            app.typeText("cafe\n")
            _ = app.buttons.matching(identifier: "placeRow").firstMatch.waitForExistence(timeout: 20)
            snap("search results")
            if tap("placeRow") {
                snap("place card")
                if tap("Ride here") { planner("to a place") }
            }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.4)).press(forDuration: 1.2)
        pause(2)
        snap("dropped pin")

        tapTab("Quests")
        _ = app.buttons.matching(identifier: "questRow").firstMatch.waitForExistence(timeout: 60)
        pages("quests", 7)
        if tap("questRow") {
            _ = app.buttons["quest.begin"].waitForExistence(timeout: 40)
            pause(6)
            pages("quest", 4)
            tap("quest.back")
        }
        if tap("customAdventure") { planner("custom") }
    }

    func testBJournalAndCharacter() throws {
        enter()
        tapTab("Journal")
        pause(3)
        pages("journal", 3)
        for part in ["Codex", "Atlas", "Districts", "Stats"] where tap(part) {
            pause(3)
            pages(part.lowercased(), 3)
        }
        tap("Journeys")
        visit("journal.letters", "letters")
        // The newest journey, by where it is: its row has no name of its own.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        pause(4)
        pages("journey", 4)
        tap("Back")
        for id in ["character.levels", "character.gear", "character.runes", "character.titles", "character.look", "character.stall", "character.coins", "character.settings"] {
            // From the top each time: a screen left half way hides what comes before it.
            tapTab("World")
            tapTab("Character")
            pause(1)
            if id == "character.levels" { pages("character", 6) }
            visit(id, String(id.dropFirst(10)), pages: 3)
        }
    }

    /// A journey with no route, driven along the river at a rider's pace.
    func testCRide() throws {
        enter()
        guard tap("world.rideAnywhere") else { return }
        allowSystemAlertIfShown()
        pause(3)
        snap("before riding anywhere")
        if tap("quickStart.roamStart", 10) { allowSystemAlertIfShown() }
        guard app.buttons["ride.pause"].waitForExistence(timeout: 30) else { missed.append("ride screen"); snap("no ride"); return }
        snap("ride started")
        #if targetEnvironment(simulator)
        for step in 1...25 {
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 51.4906 + Double(step) * 0.0002, longitude: -0.0316 + Double(step) * 0.0001))
            pause(1)
        }
        #endif
        snap("riding")
        app.swipeLeft()
        pause(1)
        snap("riding after dragging the map")
        tap("ride.pause")
        pause(1)
        snap("paused")
        if tap("ride.end") {
            pause(1)
            snap("end dialog")
            app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "ride.save", "Save ride")).firstMatch.tap()
            pause(1)
            snap("holding")
            _ = app.buttons["summary.collect"].waitForExistence(timeout: 60)
            pages("summary", 4)
            tap("summary.collect")
            pause(2)
            snap("after the ride")
        }
    }

    // MARK: - Walking

    private func enter() {
        guard let subject = ProcessInfo.processInfo.environment["RR_WALK_SUBJECT"] else {
            signInAsNewRider(at: Self.rotherhithe)
            pause(6)
            return
        }
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        app.launch()
        replaceText(in: waitFor(app.textFields["Developer subject"]), with: subject)
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)
        if app.buttons["Allow location"].waitForExistence(timeout: 6) { app.buttons["Allow location"].tap() }
        allowSystemAlertIfShown()
        waitFor(app.buttons["Search places"], 30)
        pause(8)
        if app.buttons["Done"].exists { snap("level rewards"); app.buttons["Done"].tap(); pause(1) }
    }

    private func planner(_ name: String) {
        pause(1)
        snap("planner \(name), planning")
        _ = app.buttons["planner.start"].waitForExistence(timeout: 60)
        pause(2)
        pages("planner \(name)", 4)
        tap("planner.close")
    }

    /// Opens a screen, photographs it, and comes back however it lets one.
    private func visit(_ id: String, _ name: String, pages count: Int = 1) {
        guard tap(id) else { return }
        pause(2)
        pages(name, count)
        for way in ["Close", "Back", "Done", "Back to map"] {
            let button = app.buttons[way].firstMatch
            if button.exists, button.isHittable { button.tap(); pause(1); return }
        }
        app.swipeDown(velocity: .fast)
        pause(1)
    }

    private func pages(_ name: String, _ count: Int) {
        var before = snap(count == 1 ? name : "\(name) 1")
        guard count > 1 else { return }
        for page in 2...count {
            app.swipeUp()
            pause(1)
            let after = app.screenshot().pngRepresentation
            if after == before { return }
            before = snap("\(name) \(page)")
        }
    }

    @discardableResult
    private func tap(_ id: String, _ timeout: TimeInterval = 5) -> Bool {
        let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", id, id)).firstMatch
        _ = button.waitForExistence(timeout: timeout)
        let bottom = app.windows.firstMatch.frame.maxY - 110
        // From the top: what was scrolled past is not below.
        for _ in 0..<6 where button.exists && !button.isHittable && button.frame.minY < 60 { app.swipeDown(velocity: .fast) }
        for _ in 0..<7 where !(button.exists && button.isHittable && button.frame.maxY < bottom) { app.swipeUp() }
        guard button.exists, button.isHittable else { missed.append(id); return false }
        button.tap()
        pause(1)
        return true
    }

    @discardableResult
    private func snap(_ name: String) -> Data {
        taken += 1
        let shot = app.screenshot()
        let picture = XCTAttachment(screenshot: shot)
        picture.name = String(format: "%02d %@", taken, name)
        picture.lifetime = .keepAlways
        add(picture)
        return shot.pngRepresentation
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
