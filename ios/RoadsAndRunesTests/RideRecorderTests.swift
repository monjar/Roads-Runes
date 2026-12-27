import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// Exercises the ride engine against MockAPI with an in-memory store.
/// Location/HealthKit/Watch are real services but produce no events in tests.
@MainActor
final class RideRecorderTests: XCTestCase {
    private func makeContainer() -> AppContainer {
        AppContainer(api: MockAPI(), inMemory: true)
    }

    private func fix(_ coordinate: Coordinate, at seconds: TimeInterval, speed: Double = 5) -> LocationFix {
        LocationFix(coordinate: coordinate, timestamp: SampleData.referenceDate.addingTimeInterval(seconds), altitude: 10, horizontalAccuracy: 5, speed: speed)
    }

    func testStartRideFixesAndFinishProducesCompletion() async throws {
        let container = makeContainer()
        await container.session.bootstrap()
        let api = container.api
        let package = try await api.routePackage(id: SampleData.routeId)
        let quest = package.quest ?? SampleData.sampleQuest
        let recorder = container.rideRecorder

        await recorder.start(package: package, quest: quest, bikeId: SampleData.bikeId)
        await recorder.opening?.value
        XCTAssertTrue(recorder.isActive)
        XCTAssertEqual(recorder.state, .active)
        XCTAssertNotNil(recorder.ride)

        // Ride along the route: distance accumulates, progress advances.
        let path = package.route.path
        for (index, coordinate) in path.prefix(40).enumerated() {
            recorder.handle(fix: fix(coordinate, at: Double(index) * 10))
        }
        XCTAssertGreaterThan(recorder.stats.distanceMeters, 100)
        XCTAssertNotNil(recorder.progress)
        XCTAssertFalse(recorder.progress?.isOffRoute ?? true)

        // Visiting a location objective twice completes it client-side (provisional).
        // Split out with an explicit type: the one-line `||` of implicit members timed out the type checker.
        let locationObjective = quest.objectives.first { (objective: Objective) -> Bool in
            switch objective.objectiveType {
            case .visitLocation, .visitPOI: return true
            default: return false
            }
        }
        if let objective = locationObjective, let target = objective.coordinate {
            recorder.handle(fix: fix(target, at: 1000))
            recorder.handle(fix: fix(target, at: 1010))
            XCTAssertTrue(recorder.completedObjectiveIDs.contains(objective.id))
        }

        await recorder.finish()
        XCTAssertFalse(recorder.isActive)
        XCTAssertEqual(recorder.state, .completed)
        XCTAssertNil(try container.activeRideStore.load())
    }

    func testPauseResumeTransitions() async throws {
        let container = makeContainer()
        await container.session.bootstrap()
        let package = try await container.api.routePackage(id: SampleData.routeId)
        let recorder = container.rideRecorder
        await recorder.start(package: package, quest: package.quest, bikeId: nil)
        await recorder.opening?.value
        recorder.pause()
        XCTAssertEqual(recorder.state, .paused)
        recorder.handle(fix: fix(package.route.path[0], at: 5))
        XCTAssertEqual(recorder.stats.distanceMeters, 0, "fixes are ignored while paused")
        recorder.resume()
        XCTAssertEqual(recorder.state, .active)
        recorder.discard()
        XCTAssertEqual(recorder.state, .cancelled)
        XCTAssertFalse(recorder.isActive)
    }

    func testRecoveryStateRoundTrip() async throws {
        let container = makeContainer()
        await container.session.bootstrap()
        let package = try await container.api.routePackage(id: SampleData.routeId)
        let recorder = container.rideRecorder
        await recorder.start(package: package, quest: package.quest, bikeId: nil)
        await recorder.opening?.value
        for (index, coordinate) in package.route.path.prefix(10).enumerated() {
            recorder.handle(fix: fix(coordinate, at: Double(index) * 10))
        }
        // Simulate a crash: the persisted state exists and needs recovery.
        var saved = try XCTUnwrap(container.activeRideStore.load())
        XCTAssertTrue(saved.needsRecovery)
        XCTAssertEqual(saved.clientRideId, recorder.clientRideId)
        // One thing done before the crash: it stays done, and is not asked for again.
        let done = try XCTUnwrap(package.quest?.sortedObjectives.first?.id)
        saved.completedObjectiveIDs = [done]

        let fresh = AppContainer(api: MockAPI(), inMemory: true)
        await fresh.session.bootstrap()
        try fresh.activeRideStore.save(saved)
        try fresh.routePackages.save(package)
        fresh.rideRecorder.recoverIfNeeded()
        XCTAssertEqual(fresh.rideRecorder.recoverableRide?.clientRideId, saved.clientRideId)
        await fresh.rideRecorder.resumeRecovered()
        XCTAssertTrue(fresh.rideRecorder.isActive)
        XCTAssertEqual(fresh.rideRecorder.state, .active)
        XCTAssertEqual(fresh.rideRecorder.clientRideId, saved.clientRideId)
        XCTAssertNotNil(fresh.rideRecorder.currentObjective)
        XCTAssertNotEqual(fresh.rideRecorder.currentObjective?.id, done)
        fresh.rideRecorder.discard()
    }

    /// The Watch draws the route the phone sends it, and a WatchConnectivity payload
    /// is not the place for four thousand points.
    func testTheRouteSentToTheWatchIsThinnedButStillEndsWhereTheRideDoes() {
        let dense: [[Double]] = (0..<4000).map { index in
            let step = Double(index) * 0.0001
            return [-0.03 + step, 51.49 + step]
        }
        let thinned = RideRecorder.thinned(dense)
        XCTAssertLessThanOrEqual(thinned.count, 170)
        XCTAssertGreaterThan(thinned.count, 100)
        XCTAssertEqual(thinned.first, dense.first)
        XCTAssertEqual(thinned.last, dense.last, "the line has to end where the route does")

        // A short route is sent as it is.
        let short = Array(dense.prefix(80))
        XCTAssertEqual(RideRecorder.thinned(short), short)
    }

    /// A stop the rider asked for announces itself; the ones the route merely passes
    /// do not, because nobody asked about them.
    func testOnlyTheStopsTheRiderAskedForAnnounceThemselves() async throws {
        let container = AppContainer(api: MockAPI(), inMemory: true)
        let recorder = container.rideRecorder
        let original: RoutePackage = try await container.api.routePackage(id: SampleData.routeId)
        let here: Coordinate = try XCTUnwrap(original.route.path.first)
        let stops: [RoutePOI] = [
            poi(named: "The Watch House", at: here, requested: true),
            poi(named: "A bench", at: here, requested: false),
        ]
        let package = RoutePackage(
            route: original.route,
            quest: nil,
            pois: stops,
            mapRegion: original.mapRegion,
            generatedAt: Date()
        )
        await recorder.start(package: package, quest: nil, bikeId: nil)
        await recorder.opening?.value
        recorder.handle(fix: fix(here, at: 0))
        XCTAssertEqual(recorder.nearbyStop?.name, "The Watch House")

        // A kilometre on, it is behind them and the card is gone.
        let away = Coordinate(latitude: here.latitude + 0.02, longitude: here.longitude)
        recorder.handle(fix: fix(away, at: 60))
        XCTAssertNil(recorder.nearbyStop)
        recorder.discard()
    }

    private func poi(named name: String, at coordinate: Coordinate, requested: Bool) -> RoutePOI {
        RoutePOI(
            discoveryId: UUID(), name: name, category: .cafe,
            latitude: coordinate.latitude, longitude: coordinate.longitude,
            routePositionMeters: 0, detourMeters: 10, detourSeconds: 30, estimatedArrivalSeconds: 60,
            relevance: 1, requested: requested
        )
    }

    // MARK: Paused, and the screen locked (0.9.3)

    /// The card says "resumes when you move". Nothing did: a rider who forgot Resume
    /// after a café lost the rest of the ride.
    func testAPausedRideResumesOnceTheRiderIsRidingAgain() async throws {
        let container = AppContainer(api: MockAPI(), inMemory: true)
        await container.session.bootstrap()
        let recorder = container.rideRecorder
        await recorder.startRoam(activity: .ride, bikeId: nil)
        await recorder.opening?.value
        func ride(_ metres: Double, _ second: Double, accuracy: Double = 5) {
            let at = Coordinate(latitude: 51.49 + metres / 111_195, longitude: -0.04)
            recorder.handle(fix: LocationFix(coordinate: at, timestamp: SampleData.referenceDate.addingTimeInterval(second), altitude: 10, horizontalAccuracy: accuracy, speed: 5))
        }
        for step in 0...10 { ride(Double(step) * 20, Double(step) * 4) }
        recorder.pause()
        let before = recorder.stats.distanceMeters

        // Pottering about at the table, and one wild fix: still paused.
        for step in 0..<20 { ride(200 + Double(step % 3) * 10, 60 + Double(step) * 4) }
        ride(900, 141, accuracy: 120)
        ride(205, 145)
        XCTAssertEqual(recorder.state, .paused)
        XCTAssertEqual(recorder.stats.distanceMeters, before)

        // Riding off.
        for step in 0...10 { ride(210 + Double(step) * 20, 200 + Double(step) * 4) }
        XCTAssertEqual(recorder.state, .active)
        XCTAssertGreaterThan(recorder.stats.distanceMeters, before + 100)
    }

    /// The clock on the ride screen stopped whenever the rider did.
    func testTheClockRunsWhileStandingAndStopsWhenPaused() async throws {
        let container = AppContainer(api: MockAPI(), inMemory: true)
        await container.session.bootstrap()
        let recorder = container.rideRecorder
        await recorder.startRoam(activity: .ride, bikeId: nil)
        await recorder.opening?.value
        XCTAssertEqual(recorder.elapsedSeconds(at: Date().addingTimeInterval(60)), 0, "nothing to time before the first fix")
        for step in 0...5 {
            recorder.handle(fix: fix(Coordinate(latitude: 51.49 + Double(step) * 0.0002, longitude: -0.04), at: Double(step) * 5))
        }
        XCTAssertEqual(recorder.elapsedSeconds(at: Date().addingTimeInterval(60)), 85, accuracy: 2)
        recorder.pause()
        XCTAssertEqual(recorder.elapsedSeconds(at: Date().addingTimeInterval(60)), 25, accuracy: 0.1)
        recorder.discard()
    }

    /// "Keep Only While Using" is the answer most people give, and it is enough: iOS
    /// keeps a ride recording under the lock screen if the app asks it to.
    func testARideRecordsUnderTheLockScreenWithEitherPermission() {
        XCTAssertTrue(LocationService.recordsInBackground(.always))
        XCTAssertTrue(LocationService.recordsInBackground(.whenInUse))
        XCTAssertFalse(LocationService.recordsInBackground(.denied))
        XCTAssertFalse(LocationService.recordsInBackground(.notDetermined))
    }
}
