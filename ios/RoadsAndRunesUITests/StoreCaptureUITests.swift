import CoreLocation
import XCTest

/// The App Store's pictures, taken from the app itself: a new rider on the South Bank, the
/// local API, and a journey that follows its real route. Run it on a simulator whose screen
/// is a size the store takes (iPhone 17 Pro Max: 1320 x 2868). See docs/STORE_PAGE.md.
///
/// The place is a public one, on purpose: these pictures are seen by everyone.
final class StoreCaptureUITests: RiderUITestCase {
    private static let southBank = CLLocation(latitude: 51.5055, longitude: -0.1160)
    /// As a phone bought in the United Kingdom, where the store page is: miles.
    override func setUpWithError() throws {
        try super.setUpWithError()
        app.launchArguments += ["-AppleLocale", "en_GB", "-AppleLanguages", "(en-GB)"]
    }

    private let subject = "store-\(UUID().uuidString.prefix(8).lowercased())"
    private let api = URL(string: "http://localhost:8000/api/v1")!

    func testStorePictures() throws {
        signInAsNewRider(at: Self.southBank, as: subject, bike: "Gravel bike")
        pause(10)
        snap("world")

        tapTab("Quests")
        waitFor(app.buttons.matching(identifier: "questRow").firstMatch, 60)
        pause(2)
        snap("quests")

        // One that goes somewhere, if there is one.
        let place = app.buttons.matching(identifier: "questRow").matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Ride to ", "Stop at ")).firstMatch
        (place.exists ? place : shortestQuest).tap()
        waitFor(app.buttons["quest.start"], 60)
        pause(8)
        snap("quest")

        // The Pathfinder, talked to.
        tapOffCentre(app.buttons["quest.back"], dx: 0.5)
        tapTab("World")
        openPlanner()
        waitFor(app.buttons["planner.find"], 30)
        say("15 mile loop")
        ridesCome()
        say("Make it go through 2 nice cafes")
        ridesCome()
        pause(3)
        snap("pathfinder")
    }

    /// The shortest quest on the board, ridden along its own route at a rider's pace. About 20 minutes.
    @MainActor func testStoreRide() async throws {
        signInAsNewRider(at: Self.southBank, as: subject, bike: "Gravel bike")
        taken = 4
        tapTab("Quests")
        waitFor(app.buttons.matching(identifier: "questRow").firstMatch, 60)
        shortestQuest.tap()
        waitFor(app.buttons["quest.start"], 60).tap()
        allowSystemAlertIfShown()
        waitFor(app.buttons["ride.pause"], 60)
        let route = try await routeBeingRidden()
        let length = zip(route, route.dropFirst()).reduce(0) { $0 + $1.0.distance(from: $1.1) }
        var ridden = 0.0
        var photographed = false
        while ridden < length {
            ridden += 6.5
            #if targetEnvironment(simulator)
            XCUIDevice.shared.location = XCUILocation(location: place(ridden, along: route))
            #endif
            pause(1)
            if !photographed, ridden > min(2600, length * 0.3) { photographed = true; snap("riding") }
            if app.buttons["claimQuestComplete"].exists { break }
        }
        snap("arrived")
        if app.buttons["claimQuestComplete"].exists {
            app.buttons["claimQuestComplete"].tap()
        } else {
            app.buttons["ride.pause"].tap()
            waitFor(app.buttons["ride.end"]).tap()
            pause(1)
            app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", "ride.save", "Save")).firstMatch.tap()
        }
        waitFor(app.buttons["summary.collect"], 90)
        pause(4)
        snap("journey's end")
        pause(3)
        snap("journey's end, later")
        // It scrolls as it tells the ride: back to its beginning.
        for _ in 0..<4 { app.swipeDown() }
        pause(2)
        snap("journey's end, from the top")

        // The map once it has been ridden: what is out there now has something around it.
        app.buttons["summary.collect"].tap()
        pause(3)
        for _ in 0..<4 where app.buttons["Done"].exists { app.buttons["Done"].tap(); pause(2) }
        XCTAssertFalse(app.buttons["quest.start"].exists, "A finished quest is still offered")
        tapTab("World")
        worldPictures()
        tapTab("Journal")
        pause(6)
        snap("journal")
    }

    /// The World again as a rider who has ridden: `TEST_RUNNER_RR_STORE_RIDER` names one.
    func testStoreWorld() throws {
        guard let rider = ProcessInfo.processInfo.environment["RR_STORE_RIDER"] else { throw XCTSkip("No rider named") }
        signIn(as: rider, at: Self.southBank)
        worldPictures()
    }

    /// The board with ridden ground in the middle of it: slid along the ride.
    private func worldPictures() {
        pause(12)
        snap("world explored")
        let map = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { map.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        for (from, to) in [(at(0.75, 0.5), at(0.3, 0.45)), (at(0.6, 0.5), at(0.45, 0.42))] {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
            pause(6)
            snap("world explored, along the ride")
        }
    }

    /// A quest worth a picture that does not take all day: the shortest from 5 km up.
    private var shortestQuest: XCUIElement {
        let rows = app.buttons.matching(identifier: "questRow").allElementsBoundByIndex
        let lengths = rows.map { row -> Double in
            // The last one: "Ride 4.6 km of new roads" comes before how long the quest is.
            row.label.matches(of: /([0-9.]+)\s*(km|mi)/).last.flatMap { match in Double(match.1).map { match.2 == "mi" ? $0 * 1.609 : $0 } } ?? .infinity
        }
        let best = lengths.indices.filter { lengths[$0] >= 5 }.min { lengths[$0] < lengths[$1] } ?? 0
        return rows[best]
    }

    // MARK: - The route

    @MainActor private func routeBeingRidden() async throws -> [CLLocation] {
        struct Tokens: Decodable { let accessToken: String }
        struct Rides: Decodable { struct Ride: Decodable { let routeId: UUID? }; let items: [Ride] }
        struct Route: Decodable { let coordinates: [[Double]] }
        var signIn = URLRequest(url: api.appendingPathComponent("auth/dev"))
        signIn.httpMethod = "POST"
        signIn.setValue("application/json", forHTTPHeaderField: "Content-Type")
        signIn.httpBody = try JSONSerialization.data(withJSONObject: ["subject": subject])
        let token = try JSONDecoder().decode(Tokens.self, from: await URLSession.shared.data(for: signIn).0).accessToken
        func get<T: Decodable>(_ path: String) async throws -> T {
            var request = URLRequest(url: api.appendingPathComponent(path))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try JSONDecoder().decode(T.self, from: await URLSession.shared.data(for: request).0)
        }
        for _ in 0..<20 {
            let rides: Rides = try await get("rides")
            if let id = rides.items.first?.routeId {
                let route: Route = try await get("routes/\(id.uuidString.lowercased())")
                return route.coordinates.map { CLLocation(latitude: $0[1], longitude: $0[0]) }
            }
            pause(1)
        }
        throw XCTSkip("The ride never reached the server")
    }

    /// Where a rider is after so many metres of the route.
    private func place(_ metres: Double, along route: [CLLocation]) -> CLLocation {
        var left = metres
        for (from, to) in zip(route, route.dropFirst()) {
            let step = to.distance(from: from)
            if step > 0, left <= step {
                let share = left / step
                return CLLocation(latitude: from.coordinate.latitude + (to.coordinate.latitude - from.coordinate.latitude) * share,
                                  longitude: from.coordinate.longitude + (to.coordinate.longitude - from.coordinate.longitude) * share)
            }
            left -= step
        }
        return route[route.count - 1]
    }

    // MARK: - Pictures

    private var taken = 0

    private func snap(_ name: String) {
        taken += 1
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = String(format: "%02d %@", taken, name)
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
