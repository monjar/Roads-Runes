import XCTest
@testable import RoadsAndRunesCore

final class RidePlanTests: XCTestCase {
    private let here = Coordinate(latitude: 51.5, longitude: -0.05)

    func testOnlyWhatChangedIsSentAndWhatWasClearedIsNull() throws {
        let before = PlanState(here: here, distanceKm: 30, loop: true, surface: PlanSurface(gravel: 0.5))
        var after = before
        after.distanceKm = nil
        after.surface.gravel = 0.7
        after.destination = PlanPin(id: "a", coordinate: here, name: "Home")
        let changes = try after.changes(from: before)
        XCTAssertEqual(Set(changes.keys), ["distanceKm", "surface", "destination"])
        XCTAssertEqual(changes["distanceKm"], .null)
        XCTAssertEqual(changes["surface"]?["gravel"], .number(0.7))
        XCTAssertEqual(changes["destination"]?["name"], "Home")
        XCTAssertTrue(try after.changes(from: after).isEmpty)
    }

    /// "20-30 km around the park" and the creature a ride is for survive the trip through
    /// the app: a change to anything else must not send them back as cleared.
    func testDistanceInsideAPlaceAndTheCreatureAreKept() throws {
        let creature = UUID()
        let json = """
        {"here":{"latitude":51.5,"longitude":-0.05},"checkpoints":[{"id":"p","latitude":51.44,"longitude":-0.27,"name":"Richmond Park",
          "quest":false,"osm":"R123","around":{"km":20,"kmMax":30,"laps":null,"outline":null}}],"surface":{},"stops":[],"refusedStops":[],
          "avoid":[],"quarryId":"\(creature.uuidString)"}
        """
        let state = try JSONDecoder().decode(PlanState.self, from: Data(json.utf8))
        XCTAssertEqual(state.checkpoints[0].around, PlanAround(km: 20, kmMax: 30))
        XCTAssertEqual(state.checkpoints[0].osm, "R123")
        XCTAssertEqual(state.quarryId, creature)
        var after = state
        after.loop = false
        XCTAssertEqual(Set(try after.changes(from: state).keys), ["loop"])
    }

    func testAPlanComesHomeUnlessItGoesSomewhere() {
        var state = PlanState(here: here)
        XCTAssertTrue(state.isLoop)
        state.destination = PlanPin(coordinate: here)
        XCTAssertFalse(state.isLoop)
        state.loop = true
        XCTAssertTrue(state.isLoop)
    }

    func testAPlanAsTheServerSendsIt() throws {
        let json = """
        {"id":"5E0B3B5E-1111-4222-8333-444455556666","questId":null,
         "state":{"here":{"latitude":51.5,"longitude":-0.05},"activity":null,"bikeId":null,"start":null,
           "destination":{"id":"d1","latitude":51.6,"longitude":-0.1,"name":"Epping","quest":false,"radiusMeters":null},
           "checkpoints":[],"distanceKm":null,"loop":null,
           "surface":{"road":null,"bikeLanes":null,"gravel":0.4,"offroad":null},
           "stops":[{"kind":"CAFE","count":2,"nice":true}],"refusedStops":[],"quiet":null,"hills":null,"scenic":null,
           "avoid":[{"name":"A2","points":[],"around":null,"radiusMeters":null}]},
         "questions":[{"id":"q1","slot":"start","said":"the station","text":"Which station?","options":[],"position":null}],
         "messages":[{"role":"rider","text":"hello"}],"options":[],"selectedRouteId":null,"canUndo":false,
         "updatedAt":"2026-12-24T10:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let plan = try decoder.decode(RidePlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.state.destination?.name, "Epping")
        XCTAssertEqual(plan.state.surface.gravel, 0.4)
        XCTAssertEqual(plan.state.stops, [PlanStopWish(kind: "CAFE", count: 2, nice: true)])
        XCTAssertEqual(plan.questions.first?.slot, "start")
        XCTAssertTrue(plan.messages[0].isRider)
    }

    func testTalkingAndUndoingWithTheMock() async throws {
        let api = MockAPI()
        var plan = try await api.createPlan(PlanCreateRequest(state: PlanState(here: here, distanceKm: 20)))
        XCTAssertEqual(plan.options.count, 3)
        XCTAssertEqual(plan.options[0].route.distanceMeters, 20_000)
        plan = try await api.tellPlan(id: plan.id, PlanMessageRequest(text: "go through 2 nice cafes"))
        XCTAssertEqual(plan.state.stops, [PlanStopWish(kind: "CAFE", count: 2, nice: true)])
        XCTAssertTrue(plan.canUndo)
        plan = try await api.undoPlan(id: plan.id)
        XCTAssertTrue(plan.state.stops.isEmpty)
        var wanted = plan.state
        wanted.distanceKm = nil
        plan = try await api.changePlan(id: plan.id, PlanChangeRequest(changes: wanted.changes(from: plan.state)))
        XCTAssertNil(plan.state.distanceKm)
    }
}
