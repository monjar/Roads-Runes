import CoreLocation
import XCTest

/// What a stranger meets first (0.16.0): the way in, the AI's notice, reporting and
/// unblocking somebody, and the questions asked before anything is lost. Needs the local API.
///
/// `TEST_RUNNER_RR_TEXT` sets the text size for the pictures, "AccessibilityXL" for one.
final class NewRiderUITests: RiderUITestCase {
    private var taken = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        if let size = ProcessInfo.processInfo.environment["RR_TEXT"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
        }
    }

    func testAWayIn() throws {
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        app.launch()
        let subject = waitFor(app.textFields["Developer subject"])
        snap("welcome")
        replaceText(in: subject, with: "ui-\(UUID().uuidString.prefix(8).lowercased())")
        app.buttons["Developer sign in"].tap()
        let name = waitFor(app.textFields["Your name"], 30)
        pause(1)
        snap("class")
        XCTAssertTrue(app.staticTexts["onboarding.needsName"].exists, "A grey button and no word why")
        XCTAssertFalse(app.buttons["onboarding.createCharacter"].isEnabled)
        replaceText(in: name, with: "Wren")
        tapOffCentre(waitFor(app.buttons["onboarding.createCharacter"]), dx: 0.1)
        waitFor(app.buttons["onboarding.activity.continue"], 30)
        pause(1)
        snap("activity")
        tapOffCentre(app.buttons["onboarding.activity.continue"], dx: 0.1)
        waitFor(app.textFields["Bike name"], 30)
        pause(1)
        snap("bike")
        let medium = app.buttons["onboarding.distance.medium"]
        // A row behind the button below counts as hittable: go to the end of the page.
        app.swipeUp()
        app.swipeUp()
        pause(1)
        medium.tap()
        XCTAssertTrue(medium.isSelected)
        snap("usual distance")
        tapOffCentre(app.buttons["onboarding.bike.continue"], dx: 0.1)
        waitFor(app.buttons["onboarding.location.continue"], 20)
        pause(1)
        snap("location")
        XCTAssertFalse(app.buttons["Not now"].exists)
        app.buttons["onboarding.location.continue"].tap()
        allowSystemAlertIfShown()
        waitFor(app.buttons["Search places"], 30)
        pause(5)
        snap("world")
        tapOffCentre(waitFor(app.buttons["tab.ride"], 30), dx: 0.5)
        pause(1)
        snap("where to")
    }

    func testBTypingIsAskedAboutFirst() throws {
        // As on a phone where nobody has answered yet.
        app.launchArguments += ["-pathfinder.typing", "unasked"]
        signIn(as: "rider-1", at: Self.rotherhithe)
        openPlanner()
        let box = app.descendants(matching: .any).matching(identifier: "planner.text").firstMatch
        writeIn(box)
        box.typeText("Quiet roads")
        snap("planner, typing")
        tapOffCentre(app.buttons["planner.send"], dx: 0.5)
        waitFor(app.buttons["typing.ok"], 10)
        pause(1)
        snap("AI notice")
        app.buttons["typing.no"].tap()
        waitFor(app.buttons["planner.typing.on"], 10)
        snap("typing off")
        XCTAssertTrue(app.buttons["planner.find"].isEnabled, "The buttons went with the typing")
        app.buttons["planner.typing.on"].tap()
        tapOffCentre(waitFor(app.buttons["typing.ok"], 10), dx: 0.3)
        waitFor(box, 10)
    }

    /// `rider-2` is somebody else on the local API, called Moss.
    func testCReportBlockAndUnblock() throws {
        signIn(as: "rider-1", at: Self.rotherhithe)
        tapTab("Character")
        let friends = app.buttons["character.friends"]
        scrollTo(friends)
        friends.tap()
        let friend = app.buttons["friends.friend"].firstMatch
        waitFor(friend, 20).tap()
        waitFor(app.buttons["profile.report"], 20)
        snap("profile")
        app.buttons["profile.report"].tap()
        let reason = waitFor(app.buttons["report.name"], 10)
        XCTAssertFalse(app.buttons["report.send"].isEnabled)
        reason.tap()
        snap("report")
        app.buttons["report.send"].tap()
        waitFor(app.buttons["report.done"], 20)
        snap("report sent")
        app.buttons["report.done"].tap()
        waitFor(app.buttons["profile.block"], 10).tap()
        app.buttons["Block"].firstMatch.tap()
        let blocked = app.buttons["friends.blocked"]
        waitFor(blocked, 20)
        scrollTo(blocked)
        blocked.tap()
        waitFor(app.buttons["blocked.unblock"], 20)
        snap("blocked people")
        app.buttons["blocked.unblock"].tap()
        XCTAssertTrue(app.staticTexts["Nobody is blocked."].waitForExistence(timeout: 10))
    }

    func testDNothingIsLostToOneTap() throws {
        signIn(as: "rider-1", at: Self.rotherhithe)
        rideAnywhere()
        allowSystemAlertIfShown()
        waitFor(app.buttons["ride.pause"], 30)
        pause(8)
        snap("riding")
        app.buttons["ride.pause"].tap()
        tapOffCentre(waitFor(app.buttons["ride.end"], 10), dx: 0.4)
        snap("ending")
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "ride.discard", "Discard ride")).firstMatch.tap()
        let keep = app.buttons["Keep ride"]
        waitFor(keep, 10)
        snap("discard")
        keep.tap()
        XCTAssertTrue(app.buttons["ride.resume"].waitForExistence(timeout: 5), "Keep ride did not keep it")
        tapOffCentre(app.buttons["ride.end"], dx: 0.4)
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "ride.discard", "Discard ride")).firstMatch.tap()
        waitFor(app.alerts.buttons["Discard ride"].firstMatch, 10).tap()
        waitFor(app.buttons["Search places"], 20)
    }

    func testETabsAndSettings() throws {
        signIn(as: "rider-1", at: Self.rotherhithe)
        pause(4)
        if openLegend() {
            snap("legend")
            XCTAssertFalse(app.switches["legend.showFog"].exists, "A switch for a fog that is always there")
            app.swipeDown(velocity: .fast)
            pause(1)
        }
        for tab in ["Journal", "Quests", "Character"] {
            tapTab(tab)
            pause(3)
            snap(tab.lowercased())
        }
        tapTab("Journal")
        if app.buttons["journal.segment.atlas"].waitForExistence(timeout: 5) {
            app.buttons["journal.segment.atlas"].tap()
            pause(4)
            snap("atlas")
        }
        tapTab("Character")
        let settings = app.buttons["character.settings"]
        scrollTo(settings)
        settings.tap()
        pause(1)
        snap("settings")
        let health = app.buttons["settings.integrations"]
        scrollTo(health)
        XCTAssertFalse(health.label.contains("Strava"), "Strava is named while it is off")
        health.tap()
        pause(1)
        snap("health")
    }

    /// The app closed in the middle of a ride, and opened again.
    func testFARideFoundAgain() throws {
        signIn(as: "rider-1", at: Self.rotherhithe)
        // Signed in on the first launch, which keeps nothing but the sign-in.
        app.terminate()
        app.launchEnvironment["RR_UI_KEEP"] = "1"
        app.launch()
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: Self.rotherhithe)
        #endif
        waitFor(app.buttons["Search places"], 40)
        rideAnywhere()
        allowSystemAlertIfShown()
        waitFor(app.buttons["ride.pause"], 30)
        pause(6)
        app.terminate()
        app.launch()
        let discard = waitFor(app.buttons["recovery.discard"], 40)
        pause(1)
        snap("ride found")
        XCTAssertTrue(discard.isHittable, "Discard is off the screen")
        discard.tap()
        let sure = app.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Discard'")).firstMatch
        waitFor(sure, 10)
        snap("discard asked")
        sure.tap()
        waitFor(app.buttons["Search places"], 20)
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
