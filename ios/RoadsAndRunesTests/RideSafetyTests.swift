import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// A ride is never lost, never ended twice and never sent as somebody else's (0.16.0).
@MainActor
final class RideSafetyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func container(_ api: any RoadsAndRunesAPI) async -> AppContainer {
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        try? container.activeRideStore.clear()
        return container
    }

    private func fix(_ index: Int) -> LocationFix {
        LocationFix(coordinate: Coordinate(latitude: 51.49 + Double(index) * 0.0001, longitude: -0.04), timestamp: t0.addingTimeInterval(Double(index) * 4), altitude: 10, horizontalAccuracy: 5, speed: 3)
    }

    /// A ride cut short: ridden, saved, and the app gone.
    private func cutShort(in container: AppContainer, rider: UUID?, rideId: UUID? = nil, points: Int = 30) throws -> ActiveRideState {
        let id = UUID()
        for index in 0..<points { container.persistence.append(fix: fix(index), rideClientId: id, sequence: index) }
        container.persistence.save()
        var stats = RideStatistics()
        for index in 0..<points { _ = stats.add(fix: fix(index)) }
        let saved = ActiveRideState(rideId: rideId, clientRideId: id, navigationState: .active, startedAt: t0, updatedAt: t0.addingTimeInterval(120), stats: stats.snapshot,
                                    pendingCells: ["8a2a1072b59ffff"], activity: "WALK", roam: true, userId: rider)
        try container.activeRideStore.save(saved)
        return saved
    }

    // MARK: Resume

    func testAResumedRideRecordsBeforeTheServerAnswers() async throws {
        let api = FlakyAPI()
        api.offline = true
        let container = AppContainer(api: api, inMemory: true)
        api.offline = false
        await container.session.bootstrap()
        api.offline = true
        let saved = try cutShort(in: container, rider: container.session.user?.id, rideId: SampleData.rideId)
        let recorder = container.rideRecorder
        recorder.recoverIfNeeded()
        XCTAssertEqual(recorder.recoverableRide?.clientRideId, saved.clientRideId)
        var recordingWhileAsked: Bool?
        api.whileMaking = { recordingWhileAsked = recorder.isActive }
        await recorder.resumeRecovered()
        XCTAssertTrue(recorder.isActive, "no signal, and it records")
        XCTAssertEqual(recorder.state, .active)
        recorder.handle(fix: fix(40))
        XCTAssertGreaterThan(container.persistence.pointCount(rideClientId: saved.clientRideId), 30)
        await recorder.opening?.value
        if let recordingWhileAsked { XCTAssertTrue(recordingWhileAsked) }
        await recorder.finish()
        XCTAssertEqual(container.sync.unsentRides, 1)
    }

    func testSavingARecoveredRideDoesNotWaitForTheServerAndKeepsItsId() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        _ = try cutShort(in: container, rider: container.session.user?.id, rideId: SampleData.rideId)
        api.offline = true
        container.rideRecorder.recoverIfNeeded()
        await container.rideRecorder.finishRecovered()
        XCTAssertEqual(container.sync.unsentRides, 1)
        XCTAssertNil(try container.activeRideStore.load())
        api.offline = false
        api.failUploads = false
        await container.sync.resumePendingUploads()
        XCTAssertEqual(api.completions.count, 1)
        XCTAssertTrue(api.created.isEmpty, "the server had this ride already")
        XCTAssertEqual(api.completions.first?.points.count, 30)
    }

    // MARK: Ending once

    func testEndingTwiceAtOnceSavesOneRide() async throws {
        let api = MockAPI()
        let container = await container(api)
        let recorder = container.rideRecorder
        await recorder.startRoam(activity: .walk, bikeId: nil)
        for index in 0..<10 { recorder.handle(fix: fix(index)) }
        async let one: Void = recorder.finish()
        async let two: Void = recorder.finish()
        async let three: Void = recorder.end(journey: recorder.clientRideId)
        _ = await (one, two, three)
        XCTAssertEqual(api.rideCompletions.count, 1)
        XCTAssertFalse(recorder.isActive)
    }

    func testAnEndPressedForAnotherJourneyDoesNotEndThisOne() async throws {
        let container = await container(MockAPI())
        let recorder = container.rideRecorder
        await recorder.startRoam(activity: .walk, bikeId: nil)
        container.watch.onCommand?(.end, UUID())
        container.watch.onCommand?(.pause, UUID())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(recorder.isActive)
        XCTAssertEqual(recorder.state, .active)
        await recorder.end(journey: recorder.clientRideId)
        XCTAssertFalse(recorder.isActive)
        await recorder.startRoam(activity: .walk, bikeId: nil)
        await recorder.end(journey: nil)
        XCTAssertFalse(recorder.isActive, "an older Watch does not say which")
    }

    // MARK: Whose ride it is

    func testARideWaitsForItsOwnRiderAfterSigningOut() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        let rider = try XCTUnwrap(container.session.user?.id)
        api.offline = true
        await container.rideRecorder.startRoam(activity: .walk, bikeId: nil)
        for index in 0..<10 { container.rideRecorder.handle(fix: fix(index)) }
        await container.rideRecorder.finish()
        XCTAssertEqual(container.sync.unsentRides, 1)
        XCTAssertEqual(SettingsView.signOutMessage(unsent: 1), "One journey hasn't been sent yet. It stays on this phone until you sign in here again.")

        await container.signOut()
        XCTAssertEqual(container.session.state, .signedOut)
        XCTAssertEqual(container.persistence.pendingUploads().count, 1, "kept on the phone")
        XCTAssertEqual(container.persistence.pendingUploads(for: UUID()).count, 0, "and not for anybody else")
        api.offline = false
        await container.sync.resumePendingUploads()
        XCTAssertTrue(api.completions.isEmpty, "nobody is signed in to send it as")

        await container.session.devSignIn(subject: "rider-1", displayName: "Rider")
        XCTAssertEqual(container.session.user?.id, rider)
        for _ in 0..<50 where api.completions.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(api.completions.count, 1, "sent as soon as its rider is back")
        XCTAssertTrue(container.persistence.pendingUploads().isEmpty)
    }

    func testAnUnfinishedRideIsKeptForItsRiderWhenTheySignOut() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        let rider = container.session.user?.id
        _ = try cutShort(in: container, rider: rider)
        api.offline = true
        container.rideRecorder.recoverIfNeeded()
        await container.signOut()
        XCTAssertNil(container.rideRecorder.recoverableRide)
        XCTAssertNil(try container.activeRideStore.load())
        let kept = try XCTUnwrap(container.persistence.pendingUploads(for: rider).first)
        XCTAssertEqual(kept.userId, rider)
    }

    func testSomebodyElsesUnfinishedRideIsNeverOffered() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        let other = UUID()
        _ = try cutShort(in: container, rider: other)
        container.rideRecorder.recoverIfNeeded()
        XCTAssertNil(container.rideRecorder.recoverableRide)
        XCTAssertEqual(container.persistence.pendingUploads(for: other).count, 1)
        await container.sync.resumePendingUploads()
        XCTAssertTrue(api.completions.isEmpty)
        XCTAssertNil(try container.activeRideStore.load())
    }

    func testStartingAnotherRideKeepsTheUnfinishedOne() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        api.offline = true
        let saved = try cutShort(in: container, rider: container.session.user?.id)
        await container.rideRecorder.startRoam(activity: .run, bikeId: nil)
        XCTAssertEqual(container.persistence.pendingUploads().map(\.rideClientId), [saved.clientRideId])
        XCTAssertEqual(try container.activeRideStore.load()?.clientRideId, container.rideRecorder.clientRideId)
        XCTAssertEqual(try container.activeRideStore.load()?.userId, container.session.user?.id)
    }

    func testDeletingAnAccountLeavesAnotherRidersRideAlone() async throws {
        let container = await container(FlakyAPI())
        container.persistence.enqueue(kind: "rideComplete", rideClientId: UUID(), payload: Data(), userId: UUID())
        container.persistence.enqueue(kind: "rideComplete", rideClientId: UUID(), payload: Data(), userId: container.session.user?.id)
        let gone = await container.deleteAccount()
        XCTAssertTrue(gone)
        XCTAssertEqual(container.persistence.pendingUploads().count, 1)
    }

    func testSigningOutLetsGoOfTheLastRidersWorld() async throws {
        let container = await container(MockAPI())
        try container.worldCache.update { $0.objects = SampleData.sampleObjects }
        container.persistence.cache(quests: [SampleData.sampleQuest])
        await container.legends.refresh()
        await container.signOut()
        XCTAssertTrue(container.worldCache.load()?.objects.isEmpty ?? true)
        XCTAssertTrue(container.persistence.cachedQuests().isEmpty)
        XCTAssertNil(container.legends.state)
    }

    // MARK: Trying again

    func testTriesAgainFurtherApartEachTime() async throws {
        XCTAssertEqual([0, 1, 2, 3].map(SyncService.retryDelay(after:)), [15, 30, 60, 120])
        XCTAssertEqual(SyncService.retryDelay(after: 40), 900)
        let api = FlakyAPI()
        let container = await container(api)
        api.offline = true
        let end = RideComplete(endedAt: t0, distanceMeters: 10, durationSeconds: 10)
        await container.sync.completeRide(rideId: nil, rideClientId: UUID(), completion: end, create: RideCreate(clientRideId: UUID(), startedAt: t0))
        XCTAssertTrue(container.sync.isRetrying)
        api.offline = false
        await container.becameActive()
        XCTAssertEqual(api.completions.count, 1)
        XCTAssertFalse(container.sync.isRetrying)
    }

    // MARK: No room left

    func testWithNoRoomLeftTheRideIsNotThrownAwayAndTheRiderIsTold() async throws {
        let api = FlakyAPI()
        let container = await container(api)
        let recorder = container.rideRecorder
        await recorder.startRoam(activity: .walk, bikeId: nil)
        await recorder.opening?.value
        for index in 0..<5 { recorder.handle(fix: fix(index)) }
        container.persistence.failsToSave = true
        recorder.pause()
        XCTAssertTrue(recorder.storageFull)
        recorder.resume()
        api.offline = true
        let id = recorder.clientRideId
        await recorder.finish()
        XCTAssertFalse(recorder.isActive)
        XCTAssertEqual(try container.activeRideStore.load()?.clientRideId, id, "still on the phone to be saved later")
        XCTAssertEqual(container.session.lastError, RideRecorder.storageFullMessage)

        container.persistence.failsToSave = false
        api.offline = false
        api.failUploads = false
        await container.becameActive()
        XCTAssertEqual(api.completions.count, 1)
        recorder.recoverIfNeeded()
        XCTAssertNil(recorder.recoverableRide, "sent: not offered again")
        XCTAssertNil(try container.activeRideStore.load())
    }

    // MARK: Sound and place

    func testTheSoundRestsAFewSecondsAfterTheLast() {
        XCTAssertNil(RideAudio.restDelay(chimeEndsAt: t0, isSpeaking: true, now: t0))
        XCTAssertEqual(RideAudio.restDelay(chimeEndsAt: t0.addingTimeInterval(1), isSpeaking: false, now: t0), 1 + RideAudio.restsAfterSeconds)
        XCTAssertEqual(RideAudio.restDelay(chimeEndsAt: .distantPast, isSpeaking: false, now: t0), RideAudio.restsAfterSeconds)
    }

    func testTurnsAreHeardOnTheRoute() async throws {
        let api = MockAPI()
        let container = await container(api)
        let package = try await api.routePackage(id: SampleData.routeId)
        let recorder = container.rideRecorder
        await recorder.start(package: package, quest: nil, bikeId: nil)
        await recorder.opening?.value
        for (index, point) in package.route.path.enumerated() {
            recorder.handle(fix: LocationFix(coordinate: point, timestamp: t0.addingTimeInterval(Double(index) * 20), altitude: 10, horizontalAccuracy: 5, speed: 5))
        }
        let turns = recorder.eventLog.filter { if case .turn = $0 { return true } else { return false } }
        XCTAssertFalse(turns.isEmpty)
        XCTAssertLessThanOrEqual(turns.count, 2 * package.route.instructions.count)
    }

    // MARK: New riders

    func testUnitsFollowTheRegionForANewRiderOnly() {
        XCTAssertEqual(SessionStore.units(for: .uk), .imperial)
        XCTAssertEqual(SessionStore.units(for: .us), .imperial)
        XCTAssertEqual(SessionStore.units(for: .metric), .metric)
        var user = SampleData.sampleUser
        user.createdAt = Date().addingTimeInterval(-60)
        XCTAssertTrue(SessionStore.isNewRider(user, startedOver: false))
        XCTAssertFalse(SessionStore.isNewRider(user, startedOver: true))
        user.createdAt = Date().addingTimeInterval(-3 * 86_400)
        XCTAssertFalse(SessionStore.isNewRider(user, startedOver: false))
    }

    func testAFailedAppleSignInNeverTalksAboutBuilds() {
        XCTAssertNil(SessionStore.appleSignInMessage(for: ASAuthorizationErrorStandIn.cancelled))
        let line = SessionStore.appleSignInMessage(for: ASAuthorizationErrorStandIn.failed) ?? ""
        XCTAssertTrue(line.contains("Settings"))
        XCTAssertFalse(line.lowercased().contains("build"))
        XCTAssertFalse(line.lowercased().contains("developer"))
    }
}

import AuthenticationServices

private enum ASAuthorizationErrorStandIn {
    static let cancelled = ASAuthorizationError(.canceled)
    static let failed = ASAuthorizationError(.unknown)
}
