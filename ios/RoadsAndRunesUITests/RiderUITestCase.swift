import CoreLocation
import XCTest

/// What every UI test here needs: a new rider signed in, and taps that land where a
/// thumb does.
class RiderUITestCase: XCTestCase {
    var app: XCUIApplication!

    static let rotherhithe = CLLocation(latitude: 51.4906, longitude: -0.0316)
    static let paris = CLLocation(latitude: 48.8566, longitude: 2.3522)

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["RR_UI_TEST"] = "1"
        // Any test in any skin (docs/SKINS.md): TEST_RUNNER_RR_SKIN and TEST_RUNNER_RR_LANTERN.
        let environment = ProcessInfo.processInfo.environment
        app.launchArguments += ["-skin", environment["RR_SKIN"] ?? "today", "-lanternHours", environment["RR_LANTERN"] ?? "night"]
    }

    // MARK: - Helpers

    /// Welcome → developer sign-in → character → bike → location, as a new rider.
    func signInAsNewRider(at location: CLLocation, as subject: String = "ui-\(UUID().uuidString.prefix(8).lowercased())", bike: String = "UI test gravel") {
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: location)
        #endif
        app.launch()
        replaceText(in: waitFor(app.textFields["Developer subject"]), with: subject)
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)

        replaceText(in: waitFor(app.textFields["Your name"], 30), with: "Wren")
        tapOffCentre(waitFor(app.buttons["onboarding.createCharacter"]), dx: 0.1)

        // How you move: Ride is chosen already; a rider goes on to a bike.
        tapOffCentre(waitFor(app.buttons["onboarding.activity.continue"], 30), dx: 0.1)

        replaceText(in: waitFor(app.textFields["Bike name"], 30), with: bike)
        app.buttons["Gravel"].tap()
        tapOffCentre(app.buttons["onboarding.bike.continue"], dx: 0.1)

        tapOffCentre(waitFor(app.buttons["onboarding.location.continue"], 20), dx: 0.1)
        allowSystemAlertIfShown()
        waitFor(app.buttons["Search places"], 30)
    }

    /// A rider who is there already, with a character and a bike.
    func signIn(as subject: String, at location: CLLocation) {
        #if targetEnvironment(simulator)
        XCUIDevice.shared.location = XCUILocation(location: location)
        #endif
        app.launch()
        replaceText(in: waitFor(app.textFields["Developer subject"]), with: subject)
        tapOffCentre(app.buttons["Developer sign in"], dx: 0.5)
        if app.buttons["onboarding.location.continue"].waitForExistence(timeout: 6) { app.buttons["onboarding.location.continue"].tap() }
        allowSystemAlertIfShown()
        waitFor(app.buttons["Search places"], 30)
    }

    /// Scrolls the screen until the element is there and on screen; bikes sit
    /// far down the character tab, below abilities and the cycling profile.
    func scrollTo(_ element: XCUIElement, swipes: Int = 6, file: StaticString = #filePath, line: UInt = #line) {
        // Hittable is not enough: a row under the tab bar is "hittable" and a tap on it
        // lands on the tab. Clear of the bottom 120 points, it is really on screen.
        let bottom = app.windows.firstMatch.frame.maxY - 120
        for _ in 0..<swipes {
            if element.exists && element.isHittable && element.frame.maxY < bottom { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) never came into view", file: file, line: line)
    }

    /// A tap made while a system dialog is still closing can be swallowed, so it is
    /// made once more if the tab did not open.
    func tapTab(_ title: String) {
        backToTabs(title)
        let tab = waitFor(app.buttons[title])
        tapOffCentre(tab, dx: 0.8)
        if !tab.wait(for: \.isSelected, toEqual: true, timeout: 5) { tapOffCentre(tab, dx: 0.8) }
    }

    /// An inner page covers the tab bar, so it is left by its own Back button first.
    private func backToTabs(_ title: String) {
        for _ in 0..<4 where !app.buttons[title].exists {
            let back = app.buttons["Back"].firstMatch
            guard back.waitForExistence(timeout: 3) else { return }
            // A page read to its end has its Back button above the screen.
            for _ in 0..<8 where !back.isHittable { app.swipeDown(velocity: .fast) }
            back.tap()
            _ = app.buttons[title].waitForExistence(timeout: 3)
        }
    }

    /// Taps inside the element but away from its centre, where a label's text is
    /// not, once it has stopped moving (keyboard and sheet animations).
    func tapOffCentre(_ element: XCUIElement, dx: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(element) never appeared", file: file, line: line)
        // Hittable is not enough: a list that reloads behind a screen being dismissed
        // rebuilds its rows, and a button resolved a moment ago has gone by the tap.
        // Wait until it has existed, been hittable and stayed put for two samples.
        let deadline = Date().addingTimeInterval(20)
        var settled = 0
        var lastFrame: CGRect = .null
        while settled < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            guard element.exists, element.isHittable else {
                settled = 0
                lastFrame = .null
                continue
            }
            let frame = element.frame
            settled = frame == lastFrame ? settled + 1 : 0
            lastFrame = frame
        }
        XCTAssertTrue(element.exists, "\(element) went away before it could be tapped", file: file, line: line)
        element.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
    }

    /// Replaces a field's text and presses return, so the keyboard is gone and
    /// the buttons pinned above it have settled before the next tap.
    func replaceText(in field: XCUIElement, with text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let value = field.value as? String ?? ""
        let existing = value == field.placeholderValue ? "" : value  // an empty field reports its placeholder
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + text + "\n")
    }

    @discardableResult
    func waitFor(_ element: XCUIElement, _ timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Timed out waiting for \(element)", file: file, line: line)
        return element
    }

    // MARK: - Going out

    /// The Ride button, then "Plan a ride": the planner with nothing in it.
    func openPlanner() {
        tapOffCentre(waitFor(app.buttons["tab.ride"], 30), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["ride.plan"], 10), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["ride.go"], 10), dx: 0.3)
    }

    /// The Ride button, then "Anywhere": the ride starts at once.
    func rideAnywhere() {
        tapOffCentre(waitFor(app.buttons["tab.ride"], 30), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["ride.anywhere"], 10), dx: 0.5)
        tapOffCentre(waitFor(app.buttons["ride.go"], 10), dx: 0.3)
    }

    /// The key to the marks, in the map's layers menu.
    @discardableResult
    func openLegend() -> Bool {
        let layers = app.buttons["world.layers"]
        guard layers.waitForExistence(timeout: 20), layers.isHittable else { return false }
        layers.tap()
        let key = app.buttons["What's on the map"]
        guard key.waitForExistence(timeout: 5) else { return false }
        key.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        return true
    }

    // MARK: - The planner

    /// Puts the cursor in the planner's box; a tap while the planner is still sliding in can be lost.
    func writeIn(_ box: XCUIElement) {
        tapOffCentre(waitFor(box, 30), dx: 0.3)
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { tapOffCentre(box, dx: 0.3) }
    }

    /// Tells the Pathfinder something and sends it.
    func say(_ words: String, withReturn: Bool = false) {
        let box = app.descendants(matching: .any).matching(identifier: "planner.text").firstMatch
        writeIn(box)
        box.typeText(withReturn ? words + "\n" : words)
        if !withReturn { tapOffCentre(app.buttons["planner.send"], dx: 0.5) }
        // Who reads what is typed is said once, before the first of it is sent.
        let ok = app.buttons["typing.ok"]
        if ok.waitForExistence(timeout: 2) { tapOffCentre(ok, dx: 0.3) }
    }

    /// Waits until the Pathfinder has finished and there is a ride to start. `find`: the
    /// planner was opened with nothing in it, so it may be waiting to be asked.
    func ridesCome(find: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let ask = app.buttons["planner.find"]
        if find, ask.waitForExistence(timeout: 2), ask.isEnabled { ask.tap() }
        _ = app.descendants(matching: .any).matching(identifier: "planner.step").firstMatch.waitForExistence(timeout: 2)
        let start = app.buttons["planner.start"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 90), .completed, "No ride came back", file: file, line: line)
    }

    /// Location prompts are SpringBoard alerts, outside the app's hierarchy.
    func allowSystemAlertIfShown() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow While Using App", "Change to Always Allow", "Allow"] {
            let button = springboard.alerts.buttons[label]
            if button.waitForExistence(timeout: 3) {
                button.tap()
                return
            }
        }
    }
}
