import CoreLocation
import XCTest

/// The main flows against the local API (`make api`), tapped the way a rider
/// taps: on the edge of a pill or in the gap of a row. A tap that only counts
/// on a label's glyphs is exactly what used to fail, so every tap here lands
/// away from the centre.
///
/// Each test signs in as a new developer subject and starts from Welcome.
/// On the simulator the position is set per test: Rotherhithe routes through
/// the London GraphHopper graph, Paris through Valhalla with places from OSM.
final class MainFlowsUITests: RiderUITestCase {
    // MARK: - Quests

    /// One Start button (0.11.0): it takes the quest up and rides the route on the page.
    func testStartQuestRidesTheRouteOnThePage() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Quests")
        tapOffCentre(waitFor(app.buttons.matching(identifier: "questRow").firstMatch, 90), dx: 0.05)

        let start = waitFor(app.buttons["quest.start"], 30)
        XCTAssertFalse(app.staticTexts["quest.storyText"].exists, "The story is read behind a tap")
        let story = app.buttons["quest.story"]
        scrollTo(story)
        tapOffCentre(story, dx: 0.2)
        XCTAssertTrue(app.staticTexts["quest.storyText"].waitForExistence(timeout: 5), "Read story did not open it")
        tapOffCentre(start, dx: 0.9)
        rideAndSave()

        // Back where the ride began: the quest, now in hand.
        XCTAssertTrue(waitFor(app.buttons["quest.start"], 30).isEnabled)
        scrollTo(app.buttons["quest.abandon"])
        XCTAssertTrue(app.buttons["quest.abandon"].exists, "The ride did not take the quest up")
        app.swipeDown(velocity: .fast)
        tapOffCentre(waitFor(app.buttons["quest.back"]), dx: 0.5)

        // It is the current quest; the card opens it, and its button rides it again.
        tapOffCentre(waitFor(app.buttons["currentQuest.open"], 20), dx: 0.15)
        tapOffCentre(waitFor(app.buttons["quest.back"], 20), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["currentQuest.start"], 20), dx: 0.08)
        rideAndSave()
    }

    /// "Change route" opens the Pathfinder on the quest's own route.
    func testChangeRouteOpensTheQuestsRoute() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Quests")
        tapOffCentre(waitFor(app.buttons.matching(identifier: "questRow").firstMatch, 90), dx: 0.9)
        tapOffCentre(waitFor(app.buttons["quest.change"], 30), dx: 0.2)
        waitFor(app.buttons["planner.start"], 90)
        let reply = app.descendants(matching: .any).matching(identifier: "planner.reply").firstMatch
        XCTAssertTrue(reply.label.hasPrefix("This is your quest's route"), "The planner should open on the quest's own route, not '\(reply.label)'")
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
    }

    /// The tab is short: three new quests at most until more are asked for, the rest under More.
    func testTheQuestsTabShowsAFewAndTheRestIsUnderMore() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Quests")
        waitFor(app.buttons.matching(identifier: "questRow").firstMatch, 90)
        XCTAssertLessThanOrEqual(app.buttons.matching(identifier: "questRow").count, 3)
        let more = app.buttons["quests.more"]
        scrollTo(more)
        tapOffCentre(more, dx: 0.7)
        XCTAssertTrue(app.buttons["sealed.20"].waitForExistence(timeout: 10), "Sealed quests are not under More")
        XCTAssertFalse(app.staticTexts["Party"].exists, "An empty Party section is shown")
        tapOffCentre(app.buttons["questsMore.back"], dx: 0.5)
        waitFor(app.buttons["quests.findMore"])
    }

    private func rideAndSave() {
        allowSystemAlertIfShown()  // background location for the ride
        tapOffCentre(waitFor(app.buttons["ride.pause"], 60), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["ride.end"]), dx: 0.15)
        // A confirmation dialog's buttons may not carry their identifiers on every iOS:
        // the label is the fallback.
        waitFor(app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "ride.save", "Save ride")).firstMatch).tap()
        let collect = app.buttons["summary.collect"]
        XCTAssertTrue(collect.waitForExistence(timeout: 90), "No Journey's end after the ride")
        tapOffCentre(collect, dx: 0.1)
    }

    // MARK: - World

    func testSearchAPlaceAndPlanARideThere() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapOffCentre(app.buttons["Search places"], dx: 0.6)
        let field = waitFor(app.textFields["Search places"])
        field.typeText("cafe\n")
        tapOffCentre(waitFor(app.buttons.matching(identifier: "placeRow").firstMatch, 30), dx: 0.62)
        tapOffCentre(waitFor(app.buttons["Ride here"]), dx: 0.1)
        XCTAssertTrue(app.buttons["planner.start"].waitForExistence(timeout: 90), "No route to the place")
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
    }

    /// The planner has to keep listening once a route is on screen. A destination used
    /// to cancel the stops outright, so "through 3 cafes" was parsed and thrown away
    /// and the same route came back unchanged.
    func testAskingForStopsOnTheWayToAPlace() throws {
        signInAsNewRider(at: Self.rotherhithe)
        // A dropped pin a kilometre or so up the map, rather than a search: the place
        // search is covered above, and MapKit's results are not ours to depend on.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 1.2)
        tapOffCentre(waitFor(app.buttons["Ride here"], 30), dx: 0.1)
        ridesCome()

        say("through 3 cafes", withReturn: true)
        ridesCome()
        let reply = app.descendants(matching: .any).matching(identifier: "planner.reply").firstMatch
        XCTAssertTrue(reply.label.contains("3 cafés"), "Asked for three cafés, was told '\(reply.label)'")

        // The cafés are on the map, and tapping one says which it is. A map annotation
        // reports its frame inside the map, so XCUI calls it unhittable: tap the map there.
        let marker = app.buttons.matching(NSPredicate(format: "value BEGINSWITH %@", "Stop on the way")).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "The stops are not on the map")
        let name = marker.label
        let map = app.descendants(matching: .any).matching(identifier: "planner.map").firstMatch
        map.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: marker.frame.midX, dy: marker.frame.midY)).tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "stopCallout").staticTexts[name].waitForExistence(timeout: 10),
            "Tapping \(name) on the map did not open it"
        )
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
    }

    // MARK: - On foot

    /// A runner has no bike to set up; onboarding goes from how you move to location.
    func testOnboardingAsARunnerSkipsTheBike() throws {
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        app.launch()
        replaceText(in: waitFor(app.textFields["Developer subject"]), with: "ui-\(UUID().uuidString.prefix(8).lowercased())")
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)
        replaceText(in: waitFor(app.textFields["Your name"], 30), with: "Wren")
        tapOffCentre(waitFor(app.buttons["onboarding.createCharacter"]), dx: 0.1)

        tapOffCentre(waitFor(app.buttons["onboarding.activity.run"], 30), dx: 0.2)
        tapOffCentre(app.buttons["onboarding.activity.continue"], dx: 0.1)
        XCTAssertTrue(app.buttons["onboarding.location.continue"].waitForExistence(timeout: 20), "A runner was asked for a bike")
        XCTAssertFalse(app.textFields["Bike name"].exists)
        tapOffCentre(app.buttons["onboarding.location.continue"], dx: 0.1)
        allowSystemAlertIfShown()
        waitFor(app.buttons["Search places"], 30)

        // The world offers what this player does.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Run here"].waitForExistence(timeout: 30), "The place card still says Ride here")
        tapOffCentre(app.buttons["Run here"], dx: 0.1)
        XCTAssertTrue(app.buttons["planner.start"].waitForExistence(timeout: 120), "No run to the place")
        XCTAssertTrue(app.buttons["planner.start"].label.contains("run"), "A runner was offered to '\(app.buttons["planner.start"].label)'")
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
    }

    // MARK: - Outside London

    func testQuestsAndRoutesOutsideTheLondonGraph() throws {
        signInAsNewRider(at: Self.paris)
        tapTab("Quests")
        XCTAssertTrue(app.buttons.matching(identifier: "questRow").firstMatch.waitForExistence(timeout: 120), "No quests in Paris")
        tapTab("World")
        openPlanner()
        waitFor(app.buttons["planner.find"], 30)
        ridesCome(find: true)
        tapOffCentre(app.buttons["planner.close"], dx: 0.5)
    }

    // MARK: - Journal and character

    func testOnboardingBikeShowsUpOnTheCharacterTab() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Journal")
        XCTAssertTrue(app.staticTexts["Journal"].waitForExistence(timeout: 20))
        tapTab("Character")
        let riding = app.buttons["character.riding"]
        scrollTo(riding)
        tapOffCentre(riding, dx: 0.6)
        let bike = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "UI test gravel")).firstMatch
        scrollTo(bike)
        tapOffCentre(bike, dx: 0.6)
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "The bike row did not open its editor")
    }

    // MARK: - The world (0.6.0 to 0.6.2)

    func testThePrologueComesBeforeTheClass() throws {
        app.launchEnvironment["RR_SHOW_PROLOGUE"] = "1"
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        app.launch()
        replaceText(in: waitFor(app.textFields["Developer subject"]), with: "ui-\(UUID().uuidString.prefix(8).lowercased())")
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)
        XCTAssertTrue(app.buttons["prologue.next"].waitForExistence(timeout: 30), "A new player went straight to choosing a class")
        for _ in 0..<6 where app.buttons["prologue.next"].exists && !app.textFields["Your name"].exists {
            tapOffCentre(app.buttons["prologue.next"], dx: 0.3)
        }
        XCTAssertTrue(app.textFields["Your name"].waitForExistence(timeout: 20), "The prologue did not lead to the class")
    }

    func testTheSheetHasTitlesAndACodex() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Character")
        let titles = app.buttons["character.titles"]
        scrollTo(titles)
        tapOffCentre(titles, dx: 0.7)
        XCTAssertTrue(app.buttons["title.level-1"].waitForExistence(timeout: 20), "A new character is not a Passer-by")
        XCTAssertTrue(app.staticTexts["Reach level 5."].exists, "A title still to earn does not say how")
        let deeds = app.descendants(matching: .any)["character.deeds"]
        for _ in 0..<8 where !deeds.exists { app.swipeUp() }
        XCTAssertTrue(deeds.waitForExistence(timeout: 10), "The deeds are not with the titles")
        // The codex lives in the Journal; the sheet's door leads to the same pages.
        tapTab("Journal")
        tapOffCentre(waitFor(app.buttons["Codex"]), dx: 0.3)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "codex.")).firstMatch
                .waitForExistence(timeout: 20),
            "The codex did not open"
        )
    }

    /// The "?" on each tab and on a page behind one opens a bubble, and a tap closes it.
    func testEveryPageSaysWhatItIs() throws {
        signIn(as: "rider-1", at: Self.rotherhithe)
        for tab in ["World", "Quests", "Journal", "Character"] {
            tapTab(tab)
            try readHint(on: tab)
        }
        let runes = app.buttons["character.runes"]
        XCTAssertTrue(runes.waitForExistence(timeout: 15))
        runes.tap()
        try readHint(on: "Runes")
    }

    private func readHint(on page: String) throws {
        let hint = app.buttons.matching(identifier: "page.hint").allElementsBoundByIndex.first(where: \.isHittable)
            ?? app.buttons["page.hint"].firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "\(page) has no hint")
        hint.tap()
        let words = app.staticTexts["page.hint.text"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), "\(page)'s hint did not open")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "hint \(page)"
        picture.lifetime = .keepAlways
        add(picture)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 5), "\(page)'s hint did not close")
    }

    func testTheSheetHasRunesAndDeeds() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Character")
        let runes = app.buttons["character.runes"]
        scrollTo(runes)
        tapOffCentre(runes, dx: 0.7)
        XCTAssertTrue(app.descendants(matching: .any)["runes.slots"].waitForExistence(timeout: 20), "The runes screen has no slots")
        XCTAssertTrue(app.descendants(matching: .any)["runes.empty"].exists, "A new character holds a rune already")
    }

    /// The App Store asks for this one: from Settings, asked once, and then nobody is signed in.
    func testDeletingTheAccountSignsOut() throws {
        signInAsNewRider(at: Self.rotherhithe)
        tapTab("Character")
        // Under the tab bar on a small phone until the page is scrolled.
        scrollTo(app.buttons["character.settings"])
        app.buttons["character.settings"].tap()
        let delete = app.buttons["settings.deleteAccount"]
        for _ in 0..<8 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        XCTAssertTrue(app.descendants(matching: .any)["settings.privacyPolicy"].exists, "No way to the privacy policy")
        delete.tap()
        // The page's own button carries the same words, so the dialog's is the one without its name.
        waitFor(app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Delete my account", "settings.deleteAccount")).firstMatch).tap()
        XCTAssertTrue(app.buttons["Developer sign in"].waitForExistence(timeout: 20), "Still signed in after deleting the account")
    }
}
