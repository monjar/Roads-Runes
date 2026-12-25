import XCTest

/// The planner (0.10.0) as a rider uses it: say it, set it, or point at the map, in any
/// mixture, then talk about the rides that came back. Runs against the local API with
/// Claude's key set; every step is photographed.
final class PlannerUITests: RiderUITestCase {
    private var taken = 0

    // MARK: - Talking

    func testNothingAskedStillFindsRides() throws {
        openEmptyPlanner()
        photo("empty")
        tapOffCentre(waitFor(app.buttons["planner.find"]), dx: 0.2)
        photo("finding")
        ridesCome()
        XCTAssertTrue((1...4).contains(options.count), "\(options.count) rides on offer")
        photo("rides")

        let second = options.element(boundBy: 1)
        if second.exists {
            second.tap()
            XCTAssertTrue(second.waitForSelected(), "Tapping a ride did not choose it")
            photo("second ride")
        }
        tapOffCentre(app.buttons["planner.details"], dx: 0.2)
        pause(2)
        photo("details")
    }

    func testTalkingAboutARide() throws {
        openEmptyPlanner()
        say("20 km loop")
        ridesCome()
        photo("20 km loop")

        say("Make it go through 2 nice cafes")
        photo("asked for cafes")
        ridesCome()
        XCTAssertTrue(reply.contains("2 cafés"), "Asked for two cafés, was told '\(reply)'")
        XCTAssertTrue(app.buttons["Remove 2 cafés"].exists, "The cafés are not among what was asked")
        photo("2 cafes")

        say("a bit shorter")
        ridesCome()
        XCTAssertTrue(reply.contains("shorter"), "Asked for shorter, was told '\(reply)'")
        photo("shorter")

        // Undo goes back to the ride before, and the conversation is there to be read.
        tapOffCentre(app.buttons["planner.undo"], dx: 0.5)
        ridesCome()
        XCTAssertTrue(reply.contains("Back"), "Undo said '\(reply)'")
        app.descendants(matching: .any).matching(identifier: "planner.reply").firstMatch.tap()
        pause(1)
        photo("whole conversation")

        // Closed and opened again, the plan is as it was left.
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
        openPlanner()
        ridesCome()
        XCTAssertTrue(app.buttons["Remove 2 cafés"].waitForExistence(timeout: 10), "The plan was forgotten")
    }

    /// "Richmond bike ride" used to plan a ride wherever the rider stood.
    func testAskingForARideInAPlacePlansItThere() throws {
        openEmptyPlanner()
        say("ride to Richmond Park")
        ridesCome()
        XCTAssertTrue(app.buttons["planner.chip.to"].label.contains("Richmond"), "Going to '\(app.buttons["planner.chip.to"].label)'")
        photo("to Richmond Park")
    }

    /// Words typed and never sent used to be ignored by the main button.
    func testTypedWordsAreNeverIgnored() throws {
        openEmptyPlanner()
        type("A ride from here to Richmond park a nice 20-30 k around the park and end at the Richmond station")
        photo("typed, not sent")
        tapOffCentre(waitFor(app.buttons["planner.find"]), dx: 0.2)
        ridesCome()
        XCTAssertTrue(app.buttons["planner.chip.to"].label.contains("Richmond"), "Going to '\(app.buttons["planner.chip.to"].label)'")
        photo("round the park, then the station")

        type("make it go past 2 nice cafes")
        XCTAssertFalse(app.buttons["planner.start"].exists, "A ride can be started while a wish is still in the box")
        photo("a wish not sent")
        tapOffCentre(waitFor(app.buttons["planner.ask"]), dx: 0.2)
        ridesCome()
        XCTAssertTrue(app.buttons["Remove 2 cafés"].waitForExistence(timeout: 10), "The wish was dropped: '\(reply)'")
        photo("the wish heard")
    }

    /// A creature that falls to new tiles shows them, and the ride planned to it goes there.
    func testACreaturesTilesAreOnTheMapAndTheRideTakesThem() throws {
        // The card for a creature comes after the first ride: a rider who has some XP.
        guard let subject = ProcessInfo.processInfo.environment["RR_WALK_SUBJECT"] else { throw XCTSkip("needs RR_WALK_SUBJECT, a rider with XP") }
        signIn(as: subject, at: Self.rotherhithe)
        waitFor(app.buttons["nextUp.look"], 60)
        pause(4)
        photo("the bounty")
        tapOffCentre(app.buttons["nextUp.look"], dx: 0.5)
        waitFor(app.buttons["encounter.plan"], 30)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "tileKey").firstMatch.waitForExistence(timeout: 20), "Nothing says what a tile is")
        pause(4)
        photo("its tiles")
        tapOffCentre(app.buttons["encounter.plan"], dx: 0.2)
        ridesCome()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "planner.tiles").firstMatch.waitForExistence(timeout: 10), "The ride shows no tiles")
        pause(3)
        photo("a ride that defeats it")
    }

    func testTilesCanBeShownOnTheWorld() throws {
        app.launchArguments += ["-showTiles", "NO"]
        signInAsNewRider(at: Self.rotherhithe)
        XCTAssertTrue(openLegend(), "No key to the marks")
        let tiles = app.switches["legend.showTiles"].firstMatch
        for _ in 0..<6 where !(tiles.exists && tiles.isHittable) { app.swipeUp() }
        photo("what a tile is")
        tiles.switches.firstMatch.tap()
        app.buttons["legend.done"].tap()
        pause(4)
        photo("tiles on the World")
    }

    /// The stop goes where it was asked for, and the plan says so.
    func testAPubAfterTheParkIsAfterThePark() throws {
        openEmptyPlanner()
        say("Ride a loop in Richmond Park and then stop at a pub after the park")
        ridesCome()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'pub after'")).firstMatch.exists
            || app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'pub after'")).firstMatch.exists, "The plan does not say where the pub goes")
        photo("pub after the park")
        app.buttons["planner.details"].firstMatch.tap()
        pause(2)
        photo("details")
    }

    /// More than the roads can give: rides all the same, with the reason on them.
    func testTooMuchToAskStillGivesRidesAndSaysWhy() throws {
        openEmptyPlanner()
        say("Hampton Court and back in 10 km with a pub on the way")
        ridesCome()
        photo("too much to ask")
        app.buttons["planner.details"].firstMatch.tap()
        pause(2)
        photo("too much, details")
    }

    /// A name that is no place is asked about, with rides without it meanwhile.
    func testAPlaceNobodyKnowsIsAskedAbout() throws {
        openEmptyPlanner()
        say("A 15 km loop past Zzyzxqua Towers")
        let skip = waitFor(app.buttons["planner.answerSkip"], 60)
        ridesCome()
        photo("which place")
        app.buttons["planner.answerOnMap"].tap()
        pause(1)
        photo("picking on the map")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35)).tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 120), "It still asks after being shown the place")
        ridesCome()
        photo("picked")
    }

    // MARK: - Setting

    func testEverythingSetByHand() throws {
        openEmptyPlanner()
        tapOffCentre(app.buttons["planner.chip.distance"], dx: 0.5)
        pause(1)
        photo("distance sheet")
        app.sliders["planner.distance.slider"].adjust(toNormalizedSliderPosition: 0.2)
        tapOffCentre(app.buttons["planner.sheet.done"], dx: 0.5)

        tapOffCentre(app.buttons["planner.chip.shape"], dx: 0.5)
        waitFor(app.buttons["Loop"]).tap()

        reveal("planner.chip.surface")
        tapOffCentre(app.buttons["planner.chip.surface"], dx: 0.5)
        pause(1)
        photo("surface sheet")
        app.descendants(matching: .any).matching(identifier: "planner.surface.gravel").firstMatch.buttons["Some"].tap()
        tapOffCentre(app.buttons["planner.sheet.done"], dx: 0.5)
        ridesCome(find: true)
        photo("set by hand")

        tapOffCentre(app.buttons["planner.startOver"], dx: 0.5)
        XCTAssertTrue(app.buttons["planner.find"].waitForExistence(timeout: 20), "Start over kept the rides")
        photo("started over")
    }

    func testPlacesHeldOnTheMap() throws {
        openEmptyPlanner()
        hold(0.72, 0.30)
        photo("held a spot")
        app.buttons["Go through here"].tap()
        ridesCome(find: true)
        photo("one checkpoint")

        hold(0.35, 0.34)
        app.buttons["End here"].tap()
        ridesCome()
        XCTAssertFalse(app.buttons["planner.chip.to"].label.hasSuffix("Any"), "The end was not set")
        photo("a checkpoint and an end")
    }

    func testTheStartCanBeSomewhereElse() throws {
        openEmptyPlanner()
        tapOffCentre(app.buttons["planner.chip.start"], dx: 0.5)
        let search = waitFor(app.textFields["planner.place.search"])
        search.tap()
        search.typeText("London Bridge Station")
        let found = app.buttons.matching(identifier: "planner.place.found").firstMatch
        waitFor(found, 30)
        photo("searching for a start")
        tapOffCentre(found, dx: 0.4)
        ridesCome(find: true)
        XCTAssertTrue(app.buttons["planner.chip.start"].label.contains("London Bridge"), app.buttons["planner.chip.start"].label)
        photo("starts at London Bridge")
    }

    // MARK: - Helpers

    private var options: XCUIElementQuery { app.buttons.matching(identifier: "planner.option") }
    private var map: XCUIElement { app.descendants(matching: .any).matching(identifier: "planner.map").firstMatch }
    private var reply: String { app.descendants(matching: .any).matching(identifier: "planner.reply").firstMatch.label }

    private func openEmptyPlanner() {
        signInAsNewRider(at: Self.rotherhithe)
        openPlanner()
        waitFor(app.buttons["planner.find"], 30)
        pause(2)
    }

    private func type(_ words: String) {
        let box = app.descendants(matching: .any).matching(identifier: "planner.text").firstMatch
        tapOffCentre(waitFor(box, 30), dx: 0.3)
        // A tap while the planner is still sliding in can be lost.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { tapOffCentre(box, dx: 0.3) }
        box.typeText(words)
    }

    private func hold(_ dx: CGFloat, _ dy: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).press(forDuration: 1.2)
        waitFor(app.buttons["Go through here"], 10)
        pause(1)
    }

    /// The chips scroll sideways; brings one in from the right.
    private func reveal(_ id: String) {
        let row = app.buttons["planner.chip.distance"]
        for _ in 0..<4 where !(app.buttons[id].exists && app.buttons[id].isHittable && app.buttons[id].frame.maxX < app.frame.maxX) {
            row.swipeLeft()
        }
    }

    private func photo(_ name: String) {
        taken += 1
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = String(format: "%02d %@", taken, name)
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}

private extension XCUIElement {
    func waitForSelected(timeout: TimeInterval = 5) -> Bool {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: self)
        return XCTWaiter.wait(for: [wait], timeout: timeout) == .completed
    }
}
