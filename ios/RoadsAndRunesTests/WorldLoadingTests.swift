import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// The World and the Journal when the server is slow, silent or not ready (0.16.0).
@MainActor
final class WorldLoadingTests: XCTestCase {
    private let here = SampleData.origin
    private func away(_ step: Double) -> Coordinate { Coordinate(latitude: here.latitude + step * 0.05, longitude: here.longitude) }

    private func world(_ api: FlakyAPI) async -> (AppContainer, WorldViewModel) {
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let model = WorldViewModel(container: container)
        model.center = here
        return (container, model)
    }

    func testDraggingTheMapAsksOnceAtATimeAndEndsWhereItStopped() async {
        let api = FlakyAPI()
        let (_, model) = await world(api)
        var inFlight = 0, most = 0
        api.whileEnding = {
            inFlight += 1
            most = max(most, inFlight)
            try? await Task.sleep(for: .milliseconds(60))
            inFlight -= 1
        }
        let first = Task { await model.load(around: self.here) }
        try? await Task.sleep(for: .milliseconds(20))
        for step in 1...6 { await model.load(around: away(Double(step))) }
        await first.value
        XCTAssertEqual(most, 1)
        XCTAssertEqual(api.worldAsks, 2, "where it began and where it stopped")
        XCTAssertEqual(model.snapshot?.center, away(6))
    }

    func testAServerThatIsAwayIsLeftAloneForLongerEachTimeAndSaidSo() async {
        XCTAssertEqual([1, 2, 3, 4].map(WorldViewModel.pause(after:)), [5, 10, 20, 40])
        XCTAssertEqual(WorldViewModel.pause(after: 30), 120)
        let api = FlakyAPI()
        let (_, model) = await world(api)
        var clock = Date(timeIntervalSince1970: 1_790_000_000)
        model.now = { clock }
        api.offline = true
        for step in 0..<5 { await model.load(around: away(Double(step))) }
        XCTAssertEqual(api.worldAsks, 1)
        XCTAssertTrue(model.worldFailed)
        clock += 6
        await model.load(around: here)
        XCTAssertEqual(api.worldAsks, 2)
        api.offline = false
        await model.retry()
        XCTAssertFalse(model.worldFailed, "Try again does not wait")
        XCTAssertEqual(api.worldAsks, 3)
    }

    func testABareMapIsLookedAtAgainAFewTimes() async throws {
        let api = FlakyAPI()
        api.bareLooks = 2
        let (container, model) = await world(api)
        model.lookAgainAfter = [.milliseconds(5), .milliseconds(5), .milliseconds(5)]
        container.location.deliver(LocationFix(coordinate: here, timestamp: Date(), altitude: nil, horizontalAccuracy: 5, speed: nil))
        await model.loadObjects()
        XCTAssertTrue(model.placedObjects.isEmpty)
        XCTAssertTrue(model.isLooking, "the map says why it is bare")
        try await waitUntil { !model.placedObjects.isEmpty }
        XCTAssertEqual(api.looks, 3)
        XCTAssertFalse(model.isLooking)

        let quiet = FlakyAPI()
        quiet.bareLooks = 100
        let (second, bare) = await world(quiet)
        bare.lookAgainAfter = [.milliseconds(5), .milliseconds(5)]
        second.location.deliver(LocationFix(coordinate: here, timestamp: Date(), altitude: nil, horizontalAccuracy: 5, speed: nil))
        await bare.loadObjects()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(quiet.looks, 3, "then it is let be")
        XCTAssertFalse(bare.isLooking)
    }

    func testTheMapBehindARideFetchesNothing() async {
        let api = FlakyAPI()
        let (container, model) = await world(api)
        container.mapPreferences.showTiles = true
        defer { container.mapPreferences.showTiles = false }
        await container.rideRecorder.startRoam(activity: .walk, bikeId: nil)
        await container.rideRecorder.opening?.value
        let tiles = api.tileAsks
        await model.load(around: here)
        model.rebuildCells()
        model.readTiles()
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(api.worldAsks, 0)
        XCTAssertEqual(api.tileAsks, tiles)
        container.rideRecorder.discard()
    }

    func testAJournalThatDidNotComeIsNotAnEmptyOne() async {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let journal = JournalViewModel(container: container)
        XCTAssertFalse(journal.loaded)
        api.offline = true
        await journal.load()
        XCTAssertTrue(journal.failed)
        XCTAssertFalse(journal.loaded)
        api.offline = false
        await journal.load()
        XCTAssertTrue(journal.loaded)
        XCTAssertFalse(journal.failed)
        api.offline = true
        await journal.load()
        XCTAssertFalse(journal.failed, "what came before is still shown")
        XCTAssertNotNil(journal.error)
    }

    // MARK: The ride screen

    func testOneCardOnTheMoveAndTwoAtAStandstill() {
        let all = Set(RideCard.allCases)
        XCTAssertEqual(RideCard.shown(all, isStill: false), [.stillOut])
        XCTAssertEqual(RideCard.shown([.encounter, .stop], isStill: false), [.stop])
        XCTAssertEqual(RideCard.shown([.encounter, .stop, .claim], isStill: true), [.claim, .stop])
        XCTAssertEqual(RideCard.shown([.encounter, .notRecording], isStill: false), [.notRecording], "a warning is never behind a creature")
        XCTAssertEqual(RideCard.shown([], isStill: true), [])
    }

    func testTheTurnIsReadAsASentence() {
        let turn = Instruction(index: 1, text: "Turn left", streetName: "Salter Road", sign: .left, distanceMeters: 80, durationSeconds: 20, coordinateIndex: 3, latitude: 51.5, longitude: -0.04)
        let progress = ProgressUpdate(distanceAlongRoute: 0, distanceRemaining: 900, nearestSegmentIndex: 0, crossTrackDistance: 0, snappedPosition: here,
                                      nextInstruction: turn, distanceToNextInstruction: 150, isOffRoute: false, fractionComplete: 0)
        let card = TurnCard(progress: progress, route: nil, state: .active, formatter: UnitFormatter(units: .metric))
        XCTAssertEqual(card.spoken, "In 150 m, turn left. Salter Road.")
        XCTAssertEqual(TurnCard(progress: nil, route: nil, state: .active, formatter: UnitFormatter(units: .metric), activity: .walk).spoken, "Free walk. Every new road counts.")
    }

    func testNoMarkerIsReadOutByItsInternalName() {
        XCTAssertEqual(MapMarker.Kind.questActive.spoken, "Quest under way")
        XCTAssertEqual(MapMarker.Kind.poi.spoken, "Place")
        XCTAssertEqual(MapMarker.Kind.planVia.spoken, "Checkpoint")
    }

    private func waitUntil(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }
}
