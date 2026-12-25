import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// The planner's side of the conversation (0.10.0): what is sent, when, and what is kept.
@MainActor
final class PathfinderModelTests: XCTestCase {
    private let here = Coordinate(latitude: 51.5, longitude: -0.05)
    private var api: MockAPI!
    private var container: AppContainer!

    override func setUp() async throws {
        api = MockAPI()
        container = AppContainer(api: api, inMemory: true)
        PlanMemory.forget("open")
    }

    override func tearDown() async throws { PlanMemory.forget("open") }

    private func model(_ subject: PathfinderSubject = .open) async -> PathfinderModel {
        let model = PathfinderModel(subject: subject, container: container)
        model.locate = { [here] in here }
        model.pause = .milliseconds(20)
        await model.open()
        return model
    }

    private func settle(_ model: PathfinderModel) async {
        for _ in 0..<200 where model.isBehind || model.isWorking { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testNothingIsAskedOfTheServerUntilTheRiderAsks() async {
        let model = await model()
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.draft, PlanState(here: here))
        model.edit { $0.distanceKm = 30 }
        model.edit { $0.loop = true }
        XCTAssertNil(model.plan)
        await model.find()
        XCTAssertEqual(model.plan?.state.distanceKm, 30)
        XCTAssertEqual(model.plan?.state.loop, true)
        XCTAssertNil(model.plan?.state.surface.gravel, "Nobody asked for gravel")
        XCTAssertEqual(model.options.count, 3)
        XCTAssertNotNil(model.camera)
    }

    func testThreeChangesInARowAreOneAnswer() async {
        let model = await model()
        await model.find()
        model.edit { $0.distanceKm = 12 }
        model.edit { $0.loop = false }
        model.edit { $0.surface.gravel = 0.75 }
        XCTAssertTrue(model.isBehind)
        await settle(model)
        XCTAssertEqual(api.planChanges.count, 1)
        XCTAssertEqual(Set(api.planChanges[0].changes.keys), ["distanceKm", "loop", "surface"])
        XCTAssertFalse(model.isBehind)
    }

    func testAChangeMadeWhileOneIsOnItsWayIsNotLost() async {
        let model = await model()
        await model.find()
        api.latency = 0.15
        model.edit { $0.distanceKm = 12 }
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.isWorking)
        model.edit { $0.loop = true }
        await settle(model)
        XCTAssertEqual(model.plan?.state.distanceKm, 12)
        XCTAssertEqual(model.plan?.state.loop, true)
        XCTAssertEqual(model.draft, model.plan?.state)
    }

    func testClosingKeepsThePlanAndStartingOverForgetsIt() async {
        let first = await model()
        first.edit { $0.distanceKm = 25 }
        await first.find()
        let second = await model()
        XCTAssertEqual(second.plan?.id, first.plan?.id)
        XCTAssertEqual(second.draft?.distanceKm, 25)
        await second.startOver()
        XCTAssertNil(second.plan)
        let third = await model()
        XCTAssertNil(third.plan)
        XCTAssertNil(third.draft?.distanceKm)
    }

    func testTalkingChangesThePlanAndUndoTakesItBack() async {
        let model = await model()
        await model.say("30 km")
        await model.say("Make it go through 2 nice cafes")
        XCTAssertEqual(model.plan?.state.stops, [PlanStopWish(kind: "CAFE", count: 2, nice: true)])
        XCTAssertEqual(model.messages.last?.isRider, false)
        await model.undo()
        XCTAssertEqual(model.plan?.state.stops, [])
        XCTAssertEqual(model.draft, model.plan?.state)
    }

    func testAPlaceThatCouldBeSeveralIsAskedAbout() async throws {
        let model = await model()
        await model.say("take me to the Red Lion")
        let question = try XCTUnwrap(model.question)
        XCTAssertTrue(model.options.isEmpty)
        await model.answer(question.id, option: question.options[1].id)
        XCTAssertNil(model.question)
        XCTAssertEqual(model.draft?.destination?.name, "Red Lion")
        XCTAssertFalse(model.options.isEmpty)
    }

    /// It opened before the phone had a fix, and never looked again: every try said the same.
    func testAFixThatComesLateIsUsed() async {
        let model = PathfinderModel(subject: .open, container: container)
        var asked = 0
        model.locate = { [here] in
            asked += 1
            return asked > 2 ? here : nil
        }
        await model.say("20 km")
        XCTAssertNil(model.error)
        XCTAssertFalse(model.options.isEmpty)
    }

    func testAPlaceNobodyKnowsStillGivesRidesAndTheReason() async throws {
        let model = await model()
        await model.say("take me to Nowhere")
        XCTAssertNotNil(model.question)
        XCTAssertNotNil(model.selected, "a ride can be started before the question is answered")
        XCTAssertEqual(model.options.first?.shortfallsFirst.first?.why, "I can't find it on the map")
    }

    func testTheDistanceChipSaysWhatWasAskedFor() {
        var state = PlanState(here: Coordinate(latitude: 51.5, longitude: 0))
        func said() -> String { PlanWords.length(state, units: .metric) }
        XCTAssertEqual(said(), PlanWords.any)
        (state.distanceKm, state.distanceMinKm, state.distanceMaxKm) = (25, 20, 30)
        XCTAssertEqual(said(), "20 to 30 km")
        state.distanceMinKm = nil
        XCTAssertEqual(said(), "Up to 30 km")
        (state.distanceMinKm, state.distanceMaxKm) = (40, nil)
        XCTAssertEqual(said(), "40 km or more")
        state.minutes = 90
        XCTAssertEqual(said(), "1 h 30 min")
        state.setDistance(12)
        XCTAssertEqual(said(), "12 km")
        XCTAssertEqual(PlanWords.stop(PlanStopWish(kind: "PUB", says: "after Richmond Park")), "A pub after Richmond Park")
        XCTAssertEqual(PlanWords.stop(PlanStopWish(kind: "ICE_CREAM")), "An ice cream")
    }

    func testAPlaceOpensWithTheWayThere() async {
        let place = Place(id: "p", name: "Kew Gardens", category: nil, address: nil, mark: .place("PARK"),
                          coordinate: Coordinate(latitude: 51.48, longitude: -0.29), source: .search)
        let model = await model(.place(place))
        XCTAssertEqual(model.plan?.state.destination?.name, "Kew Gardens")
        XCTAssertEqual(model.journeyTitle, "Ride to Kew Gardens")
    }

    /// A ride planned to a creature is one that defeats it, also after starting over.
    func testAPlaceThatIsACreatureIsPlannedToBeDefeated() async {
        let creature = SampleData.sampleMonster
        let model = await model(.place(WorldViewModel.place(for: creature)))
        XCTAssertEqual(model.plan?.state.quarryId, creature.id)
        await model.startOver()
        XCTAssertEqual(model.draft?.quarryId, creature.id)
        XCTAssertTrue(model.tiles.isEmpty, "No tiles are drawn for a ride that is not about them")
    }

    func testAQuestKeepsItsPlaces() async throws {
        let model = await model(.quest(SampleData.sampleQuest))
        let pins = try XCTUnwrap(model.draft?.checkpoints.filter(\.quest))
        XCTAssertFalse(pins.isEmpty)
        model.remove(pin: pins[0].id)
        XCTAssertEqual(model.draft?.checkpoints.filter(\.quest).count, pins.count)
        XCTAssertNil(model.journeyTitle, "A quest names its own journey")
        PlanMemory.forget("quest-\(SampleData.sampleQuest.id.uuidString)")
    }

    func testNoSignalSaysSoAndKeepsWhatWasSet() async {
        let model = await model()
        model.edit { $0.distanceKm = 18 }
        api.offline = true
        await model.find()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.draft?.distanceKm, 18)
        api.offline = false
        await model.find()
        XCTAssertEqual(model.plan?.state.distanceKm, 18)
        XCTAssertNil(model.error)
    }

    func testChipsReadAnyUntilSet() {
        XCTAssertEqual(PlanWords.surface(PlanSurface()), "Any")
        XCTAssertEqual(PlanWords.surface(PlanSurface(gravel: 0.6, offroad: 0)), "Mostly gravel, no off-road")
        XCTAssertEqual(PlanWords.distance(nil, units: .metric), "Any")
        XCTAssertEqual(PlanWords.distance(30, units: .metric), "30 km")
        XCTAssertEqual(PlanWords.shape(nil), "Any")
        XCTAssertEqual(PlanWords.stop(PlanStopWish(kind: "CAFE", count: 2)), "2 cafés")
    }
}
