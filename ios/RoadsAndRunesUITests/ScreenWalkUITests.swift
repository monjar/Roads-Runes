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
        // The pin's card, then the search still open behind it.
        tap("Close")
        tap("Close")
        if tap("world.plan") { planner("custom") }

        tapTab("Quests")
        _ = app.buttons.matching(identifier: "questRow").firstMatch.waitForExistence(timeout: 60)
        pages("quests", 7)
        if tap("questRow") {
            _ = app.buttons["quest.start"].waitForExistence(timeout: 40)
            pause(6)
            pages("quest", 4)
            if tap("quest.story") { snap("quest story") }
            tap("quest.back")
        }
        if tap("quests.findMore") { pause(6); pages("quests, more found", 3) }
        if tap("quests.more") { pause(1); pages("quests more", 6); tap("questsMore.back") }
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
        for id in ["character.levels", "character.skills", "character.gear", "character.runes", "character.titles", "character.stall", "character.riding", "character.coins", "character.settings"] {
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

    /// Leaves the route, asks for a new one, and has the app closed under it mid-ride.
    func testDOffRouteAndClosed() throws {
        enter(keeping: true)
        guard tap("world.plan", 30), tap("planner.find", 30), app.buttons["planner.start"].waitForExistence(timeout: 60) else { missed.append("planner"); return }
        pause(2)
        tap("planner.start")
        allowSystemAlertIfShown()
        guard app.buttons["ride.pause"].waitForExistence(timeout: 30) else { missed.append("ride screen"); snap("no ride"); return }
        snap("ride with a route")
        ride(steps: 30, north: 0.00008, east: 0.0001)
        snap("off the route")
        if tap("offRoute.reroute") {
            pause(1)
            snap("asking for a new route")
            pause(8)
            snap("after asking")
        }
        app.terminate()
        app.launch()
        pause(6)
        snap("opened again")
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Resume")).firstMatch
        guard resume.waitForExistence(timeout: 10) else { missed.append("Resume after closing"); return }
        resume.tap()
        pause(4)
        ride(steps: 12, from: 30, north: 0.00008, east: 0.0001)
        snap("riding again")
        endAndSave()
        _ = app.buttons["summary.collect"].waitForExistence(timeout: 60)
        pause(4)
        snap("summary")
    }

    /// Ends a ride with the server not answering, closes the app, and looks for the ride
    /// once it answers again. `TEST_RUNNER_RR_SIGNAL` is a URL whose /off and /on do that.
    func testENoSignal() throws {
        guard let signal = ProcessInfo.processInfo.environment["RR_SIGNAL"] else { throw XCTSkip("needs RR_SIGNAL") }
        func turn(_ state: String) { _ = try? Data(contentsOf: URL(string: "\(signal)/\(state)")!) }
        enter(keeping: true)
        guard tap("world.rideAnywhere"), tap("quickStart.roamStart", 10) else { return }
        allowSystemAlertIfShown()
        guard app.buttons["ride.pause"].waitForExistence(timeout: 30) else { missed.append("ride screen"); return }
        ride(steps: 12, north: 0.0001, east: 0)
        turn("off")
        ride(steps: 12, from: 12, north: 0.0001, east: 0)
        snap("riding with no signal")
        endAndSave()
        pause(3)
        snap("saved with no signal")
        pause(25)
        snap("half a minute later")
        // Opened with no signal: the rider's own World at once, not a sign-in screen.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["world.rideAnywhere"].waitForExistence(timeout: 15), "no ride can be started without signal")
        snap("opened with no signal")
        app.terminate()
        turn("on")
        app.launch()
        waitFor(app.buttons["Search places"], 40)
        pause(8)
        snap("opened with signal")
        if app.buttons["summary.collect"].exists { app.buttons["summary.collect"].tap(); pause(2) }
        tapTab("Journal")
        pause(4)
        snap("journal")
    }

    /// The World as it opens, and with every mark on it.
    func testHEveryMark() throws {
        // The switch is kept on the phone: start with it off, whatever the last run left.
        app.launchArguments += ["-showEverything", "NO"]
        enter()
        snap("quests, chests and creatures")
        guard tap("world.legend") else { return }
        let everything = app.switches["legend.showEverything"].firstMatch
        for _ in 0..<6 where !(everything.exists && everything.isHittable) { app.swipeUp() }
        everything.switches.firstMatch.tap()
        XCTAssertEqual(everything.value as? String, "1", "Show everything did not turn on")
        tap("legend.done")
        pause(3)
        snap("every mark")
    }

    /// Each quest on the board, opened: its page says how it is done.
    func testIQuestPagesSayHow() throws {
        enter()
        tapTab("Quests")
        let rows = app.buttons.matching(identifier: "questRow")
        waitFor(rows.firstMatch, 60)
        for index in 0..<min(3, rows.count) {
            scrollTo(rows.element(boundBy: index))
            tapOffCentre(rows.element(boundBy: index), dx: 0.4)
            waitFor(app.staticTexts["quest.sentence"], 20)
            pause(9)
            snap("quest \(index + 1)")
            app.swipeUp()
            pause(1)
            snap("quest \(index + 1) below")
            app.swipeDown(); app.swipeDown()
            tapOffCentre(app.buttons["quest.back"], dx: 0.5)
            pause(1)
        }
    }

    /// A quest from its page to the ride and back: the card of the quest in hand.
    func testGQuestInHand() throws {
        enter()
        tapTab("Quests")
        guard tap("questRow", 60), tap("quest.start", 40) else { return }
        allowSystemAlertIfShown()
        guard app.buttons["ride.pause"].waitForExistence(timeout: 60) else { missed.append("ride screen"); snap("no ride"); return }
        snap("riding the quest")
        ride(steps: 8, north: 0.0002, east: 0.0001)
        endAndSave()
        _ = app.buttons["summary.collect"].waitForExistence(timeout: 60)
        pages("summary", 3)
        tap("summary.collect")
        pause(4)
        snap("quest in hand")
        tap("quest.back")
        pause(2)
        snap("quests with one in hand")
        tapTab("World")
        pause(2)
        snap("world with a quest")
    }

    /// Location turned off for the app, before the run:
    /// `simctl privacy DEVICE revoke location com.roadsandrunes.app`.
    func testFLocationOff() throws {
        guard ProcessInfo.processInfo.environment["RR_LOCATION_OFF"] != nil else { throw XCTSkip("needs RR_LOCATION_OFF") }
        enter()
        snap("world with location off")
        XCTAssertTrue(app.buttons["location.settings"].exists, "the World says nothing about location being off")
        guard tap("world.rideAnywhere"), tap("quickStart.roamStart", 10) else { return }
        guard app.buttons["ride.pause"].waitForExistence(timeout: 30) else { missed.append("ride screen"); return }
        snap("riding with location off")
        XCTAssertTrue(app.buttons["location.settings"].exists, "the ride says nothing about location being off")
    }

    private func ride(steps: Int, from start: Int = 0, north: Double, east: Double) {
        #if targetEnvironment(simulator)
        for step in (start + 1)...(start + steps) {
            let place = CLLocation(latitude: Self.rotherhithe.coordinate.latitude + Double(step) * north,
                                   longitude: Self.rotherhithe.coordinate.longitude + Double(step) * east)
            XCUIDevice.shared.location = XCUILocation(location: place)
            pause(1)
        }
        #endif
    }

    private func endAndSave() {
        tap("ride.pause")
        guard tap("ride.end") else { return }
        pause(1)
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", "ride.save", "Save")).firstMatch.tap()
    }

    // MARK: - Walking

    /// `keeping`: what the app stores is there when it is opened again, as on a phone.
    private func enter(keeping: Bool = false) {
        guard let subject = ProcessInfo.processInfo.environment["RR_WALK_SUBJECT"] else {
            signInAsNewRider(at: Self.rotherhithe)
            if keeping {
                // Signed in on the first launch, which keeps nothing but the sign-in.
                app.terminate()
                app.launchEnvironment["RR_UI_KEEP"] = "1"
                app.launch()
                #if targetEnvironment(simulator)
                // The place set before is forgotten when the app closes.
                XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
                #endif
                waitFor(app.buttons["Search places"], 40)
            }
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
        if app.buttons["planner.find"].exists { tap("planner.find") }
        _ = app.buttons["planner.start"].waitForExistence(timeout: 60)
        pause(2)
        snap("planner \(name)")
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
