import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// A RoadsAndRunesAPI that fails uploads until told otherwise, to exercise the retry queue.
final class FlakyAPI: RoadsAndRunesAPI, @unchecked Sendable {
    private let inner = MockAPI()
    var failUploads = true
    var uploadedBatches = 0
    /// No signal at all: a ride can be neither made nor ended (0.9.3).
    var offline = false
    /// What the server refuses the end of a ride with, and whether its rider deleted it there (0.16.0).
    var refusal: APIError?
    var isDeletedThere = false
    var created: [RideCreate] = []
    var completions: [RideComplete] = []
    var uploadedPoints: [RidePoint] = []
    /// Called, and waited for, before a ride is made: a server slow to answer.
    var whileMaking: (@MainActor () async -> Void)?
    /// What happens on the phone while the server is taking the end of a ride.
    var whileEnding: (@MainActor () async -> Void)?

    /// Times the World was asked for, and how many of the first looks find nothing out there yet.
    var worldAsks = 0
    var tileAsks = 0
    var bareLooks = 0
    var looks = 0

    private func reach() throws {
        if offline { throw APIError.network(URLError(.notConnectedToInternet)) }
    }

    func signInWithApple(_ request: AppleSignInRequest) async throws -> TokenResponse { try await inner.signInWithApple(request) }
    func refresh(_ request: RefreshRequest) async throws -> TokenResponse { try await inner.refresh(request) }
    func devSignIn(_ request: DevSignInRequest) async throws -> TokenResponse { try await inner.devSignIn(request) }
    func logout() async throws { try await inner.logout() }
    func me() async throws -> User { try reach(); return try await inner.me() }
    func deleteAccount() async throws { try reach(); try await inner.deleteAccount() }
    func updateMe(_ update: UserUpdate) async throws -> User { try await inner.updateMe(update) }
    func profile(userId: UUID) async throws -> PublicProfile { try await inner.profile(userId: userId) }
    func classes() async throws -> [ClassInfo] { try await inner.classes() }
    func createCharacter(_ request: CharacterCreate) async throws -> Character { try await inner.createCharacter(request) }
    func character() async throws -> Character { try reach(); return try await inner.character() }
    func searchUsers(query: String) async throws -> [FriendSummary] { try await inner.searchUsers(query: query) }
    func storyArcs() async throws -> [StoryArc] { try await inner.storyArcs() }
    func changeClass(_ request: CharacterClassChange) async throws -> Character { try await inner.changeClass(request) }
    func resetCharacter() async throws { try await inner.resetCharacter() }
    func wallet() async throws -> Wallet { try await inner.wallet() }
    func walletTransactions(limit: Int?, cursor: String?) async throws -> Page<WalletTransaction> { try await inner.walletTransactions(limit: limit, cursor: cursor) }
    func worldObjects(near center: Coordinate, radiusMeters: Double) async throws -> [WorldObject] {
        try reach()
        looks += 1
        return looks <= bareLooks ? [] : try await inner.worldObjects(near: center, radiusMeters: radiusMeters)
    }
    func worldAround(near center: Coordinate, rideId: UUID?) async throws -> WorldAround { try await inner.worldAround(near: center, rideId: rideId) }
    func worldObject(id: UUID) async throws -> WorldObject { try await inner.worldObject(id: id) }
    func bounty() async throws -> WorldObject? { try await inner.bounty() }
    func lure(at center: Coordinate) async throws -> [WorldObject] { try await inner.lure(at: center) }
    func lampCheck(at center: Coordinate) async throws -> LampCheck { try await inner.lampCheck(at: center) }
    func codex() async throws -> Codex { try await inner.codex() }
    func titles() async throws -> [TitleInfo] { try await inner.titles() }
    func wearTitle(slug: String?) async throws -> Character { try await inner.wearTitle(slug: slug) }
    func weekNotice() async throws -> WeekNotice { try await inner.weekNotice() }
    func runes() async throws -> RunesState { try await inner.runes() }
    func raiseRune(id: String) async throws -> RunesState { try await inner.raiseRune(id: id) }
    func inscribe(runes: [String]) async throws -> RunesState { try await inner.inscribe(runes: runes) }
    func runeCuts() async throws -> [RuneCutInfo] { try await inner.runeCuts() }
    func deeds() async throws -> DeedsState { try await inner.deeds() }
    func runeRide(_ request: RuneRideRequest) async throws -> RuneRideResponse { try await inner.runeRide(request) }
    func claimWorldObject(id: UUID, _ request: WorldObjectClaimRequest) async throws -> WorldObjectClaim { try await inner.claimWorldObject(id: id, request) }
    func abilities() async throws -> [AbilityState] { try await inner.abilities() }
    func unlockAbility(id: String) async throws -> Character { try await inner.unlockAbility(id: id) }
    func bikes() async throws -> [Bike] { try await inner.bikes() }
    func createBike(_ bike: BikeIn) async throws -> Bike { try await inner.createBike(bike) }
    func updateBike(id: UUID, _ patch: BikeIn) async throws -> Bike { try await inner.updateBike(id: id, patch) }
    func deleteBike(id: UUID) async throws { try await inner.deleteBike(id: id) }
    func riderProfile() async throws -> RiderProfile { try await inner.riderProfile() }
    func inventory() async throws -> InventoryState { try await inner.inventory() }
    func wearGear(_ choice: GearChoice) async throws -> InventoryState { try await inner.wearGear(choice) }
    func sellItem(id: UUID) async throws -> SellResult { try await inner.sellItem(id: id) }
    func useConsumable(id: String, _ request: ConsumableUseRequest) async throws -> ConsumableUseResult { try await inner.useConsumable(id: id, request) }
    func stall() async throws -> Stall { try await inner.stall() }
    func buyOffer(id: String) async throws -> InventoryState { try await inner.buyOffer(id: id) }
    func levelRewards() async throws -> [LevelStep] { try await inner.levelRewards() }
    func pledges(today: String) async throws -> PledgeState { try await inner.pledges(today: today) }
    func pledge(_ request: PledgeRequest) async throws -> Pledge { try await inner.pledge(request) }
    func cancelPledge(day: String) async throws { try await inner.cancelPledge(day: day) }
    func letters() async throws -> [Letter] { try await inner.letters() }
    func writeLetter(_ request: LetterCreate) async throws -> Letter { try await inner.writeLetter(request) }
    func deleteLetter(id: UUID) async throws { try await inner.deleteLetter(id: id) }
    func sealedQuest(_ request: SealedQuestRequest) async throws -> Quest { try await inner.sealedQuest(request) }
    func legends() async throws -> LegendsState { try await inner.legends() }
    func legend(id: UUID) async throws -> Legend { try await inner.legend(id: id) }
    func moveLegend(id: UUID) async throws -> Legend { try await inner.moveLegend(id: id) }
    func treasureClues() async throws -> [TreasureClue] { try await inner.treasureClues() }
    func districts() async throws -> [District] { try await inner.districts() }
    func district(id: String) async throws -> District { try await inner.district(id: id) }
    func districtHere(at point: Coordinate) async throws -> District? { try await inner.districtHere(at: point) }
    func atlas(year: Int) async throws -> Atlas { try await inner.atlas(year: year) }
    func setLook(_ choice: LookChoice) async throws -> InventoryState { try await inner.setLook(choice) }
    func updateRiderProfile(_ profile: RiderProfile) async throws -> RiderProfile { try await inner.updateRiderProfile(profile) }
    func world(center: Coordinate, radiusMeters: Double) async throws -> WorldSnapshot { worldAsks += 1; await whileEnding?(); try reach(); return try await inner.world(center: center, radiusMeters: radiusMeters) }
    func exploration(in box: BoundingBox) async throws -> ExplorationResponse { tileAsks += 1; return try await inner.exploration(in: box) }
    func explorationStats() async throws -> ExplorationStats { try await inner.explorationStats() }
    func quests(near: Coordinate, status: QuestStatus?, limit: Int?, cursor: String?) async throws -> Page<Quest> { try await inner.quests(near: near, status: status, limit: limit, cursor: cursor) }
    func generateQuests(_ request: QuestGenerateRequest) async throws -> Page<Quest> { try await inner.generateQuests(request) }
    func quest(id: UUID) async throws -> Quest { try await inner.quest(id: id) }
    func acceptQuest(id: UUID) async throws -> Quest { try await inner.acceptQuest(id: id) }
    func startQuest(id: UUID, rideId: UUID?) async throws -> Quest { try await inner.startQuest(id: id, rideId: rideId) }
    func reportQuestProgress(id: UUID, events: [ObjectiveEvent]) async throws -> Quest { try await inner.reportQuestProgress(id: id, events: events) }
    func completeQuest(id: UUID, rideId: UUID?) async throws -> QuestCompletion { try await inner.completeQuest(id: id, rideId: rideId) }
    func abandonQuest(id: UUID) async throws -> Quest { try await inner.abandonQuest(id: id) }
    func generateRoutes(_ request: RouteGenerateRequest) async throws -> RouteGenerateResponse { try await inner.generateRoutes(request) }
    func createPlan(_ request: PlanCreateRequest) async throws -> RidePlan { try await inner.createPlan(request) }
    func plan(id: UUID) async throws -> RidePlan { try await inner.plan(id: id) }
    func changePlan(id: UUID, _ request: PlanChangeRequest) async throws -> RidePlan { try await inner.changePlan(id: id, request) }
    func tellPlan(id: UUID, _ request: PlanMessageRequest) async throws -> RidePlan { try await inner.tellPlan(id: id, request) }
    func answerPlan(id: UUID, _ request: PlanAnswerRequest) async throws -> RidePlan { try await inner.answerPlan(id: id, request) }
    func undoPlan(id: UUID) async throws -> RidePlan { try await inner.undoPlan(id: id) }
    func selectPlanRoute(id: UUID, routeId: UUID) async throws -> RidePlan { try await inner.selectPlanRoute(id: id, routeId: routeId) }
    func route(id: UUID) async throws -> RouteOption { try await inner.route(id: id) }
    func routePackage(id: UUID) async throws -> RoutePackage { try await inner.routePackage(id: id) }
    func questRoute(id: UUID, from origin: Coordinate?) async throws -> RouteOption { try await inner.questRoute(id: id, from: origin) }
    func questWays(id: UUID, from origin: Coordinate?) async throws -> QuestWays { try await inner.questWays(id: id, from: origin) }
    func chooseQuestWay(id: UUID, routeId: UUID) async throws -> Quest { try await inner.chooseQuestWay(id: id, routeId: routeId) }
    func reroute(routeId: UUID, _ request: RerouteRequest) async throws -> RouteOption { try await inner.reroute(routeId: routeId, request) }
    func downloadRouteExport(id: UUID, format: RouteExportFormat) async throws -> URL { try await inner.downloadRouteExport(id: id, format: format) }
    func downloadRideExport(id: UUID, format: RideExportFormat) async throws -> URL { try await inner.downloadRideExport(id: id, format: format) }
    func createRide(_ request: RideCreate) async throws -> Ride {
        await whileMaking?()
        try reach()
        created.append(request)
        var ride = try await inner.createRide(request)
        if isDeletedThere { ride.status = .discarded }
        return ride
    }
    func rides(limit: Int?, cursor: String?) async throws -> Page<Ride> { try await inner.rides(limit: limit, cursor: cursor) }
    func ride(id: UUID) async throws -> Ride { try await inner.ride(id: id) }
    func uploadRidePoints(id: UUID, _ batch: RidePointsBatch) async throws -> Ride {
        if failUploads { throw APIError.network(URLError(.notConnectedToInternet)) }
        uploadedBatches += 1
        uploadedPoints += batch.points
        return try await inner.uploadRidePoints(id: id, batch)
    }
    func uploadRideExploration(id: UUID, _ batch: RideCellsBatch) async throws -> Ride { try await inner.uploadRideExploration(id: id, batch) }
    func completeRide(id: UUID, _ completion: RideComplete) async throws -> RideCompleteResponse {
        try reach()
        completions.append(completion)
        if let refusal { throw refusal }
        if isDeletedThere { throw APIError.server(code: APIErrorCode.notFound, message: "No such ride.", status: 404) }
        await whileEnding?()
        return try await inner.completeRide(id: id, completion)
    }
    func rideSummary(id: UUID) async throws -> AdventureSummary? { try await inner.rideSummary(id: id) }
    func rideGeometry(id: UUID) async throws -> RideGeometry { try await inner.rideGeometry(id: id) }
    func updateRide(id: UUID, _ patch: RidePatch) async throws -> Ride { try await inner.updateRide(id: id, patch) }
    func deleteRide(id: UUID) async throws { try await inner.deleteRide(id: id) }
    func adventures(limit: Int?, cursor: String?) async throws -> Page<AdventureEntry> { try reach(); return try await inner.adventures(limit: limit, cursor: cursor) }
    func journalStats() async throws -> ExplorationStats { try await inner.journalStats() }
    func discoveries(near: Coordinate, radiusMeters: Double, category: DiscoveryCategory?, limit: Int?, cursor: String?) async throws -> Page<DiscoverySummary> { try await inner.discoveries(near: near, radiusMeters: radiusMeters, category: category, limit: limit, cursor: cursor) }
    func discovery(id: UUID) async throws -> Discovery { try await inner.discovery(id: id) }
    func myDiscoveries(limit: Int?, cursor: String?) async throws -> Page<UserDiscovery> { try await inner.myDiscoveries(limit: limit, cursor: cursor) }
    func updateUserDiscovery(id: UUID, _ update: UserDiscoveryIn) async throws -> UserDiscovery { try await inner.updateUserDiscovery(id: id, update) }
    func createDiscovery(_ request: DiscoveryCreate) async throws -> Discovery { try await inner.createDiscovery(request) }
    func friends() async throws -> [FriendSummary] { try await inner.friends() }
    func friendRequests() async throws -> FriendRequests { try await inner.friendRequests() }
    func sendFriendRequest(userId: UUID) async throws -> FriendRequestResult { try await inner.sendFriendRequest(userId: userId) }
    func acceptFriendRequest(id: UUID) async throws -> FriendRequests { try await inner.acceptFriendRequest(id: id) }
    func declineFriendRequest(id: UUID) async throws -> FriendRequests { try await inner.declineFriendRequest(id: id) }
    func removeFriend(userId: UUID) async throws { try await inner.removeFriend(userId: userId) }
    func blockUser(userId: UUID) async throws { try await inner.blockUser(userId: userId) }
    func unblockUser(userId: UUID) async throws { try await inner.unblockUser(userId: userId) }
    func blockedUsers() async throws -> [FriendSummary] { try await inner.blockedUsers() }
    func report(userId: UUID, _ report: PlayerReport) async throws { try await inner.report(userId: userId, report) }
    func feed(limit: Int?, cursor: String?) async throws -> Page<FeedEvent> { try await inner.feed(limit: limit, cursor: cursor) }
    func createParty(_ request: PartyCreate) async throws -> Party { try await inner.createParty(request) }
    func parties() async throws -> [Party] { try await inner.parties() }
    func party(id: UUID) async throws -> Party { try await inner.party(id: id) }
    func inviteToParty(id: UUID, userId: UUID) async throws -> Party { try await inner.inviteToParty(id: id, userId: userId) }
    func acceptPartyInvite(id: UUID) async throws -> Party { try await inner.acceptPartyInvite(id: id) }
    func leaveParty(id: UUID) async throws -> Party { try await inner.leaveParty(id: id) }
    func readyParty(id: UUID) async throws -> Party { try await inner.readyParty(id: id) }
    func startParty(id: UUID) async throws -> Party { try await inner.startParty(id: id) }
    func cancelParty(id: UUID) async throws -> Party { try await inner.cancelParty(id: id) }
    func stravaStatus() async throws -> StravaStatus { try await inner.stravaStatus() }
    func stravaAuthorize() async throws -> StravaAuthorizeResponse { try await inner.stravaAuthorize() }
    func stravaCallback(code: String) async throws -> StravaStatus { try await inner.stravaCallback(code: code) }
    func disconnectStrava() async throws { try await inner.disconnectStrava() }
    func uploadRideToStrava(rideId: UUID) async throws -> ProcessingStatus { try await inner.uploadRideToStrava(rideId: rideId) }
    func registerDevice(_ registration: DeviceRegistration) async throws { try await inner.registerDevice(registration) }
    func unregisterDevice(token: String) async throws { try await inner.unregisterDevice(token: token) }
    func config() async throws -> AppConfig { try await inner.config() }
    func health() async throws -> HealthStatus { try await inner.health() }
}

@MainActor
final class SyncServiceTests: XCTestCase {
    func testFailedUploadIsQueuedAndReplayed() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        let sync = container.sync
        let point = RidePoint(latitude: 51.49, longitude: -0.04, timestamp: SampleData.referenceDate)
        await sync.uploadPoints(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, points: [point])
        XCTAssertEqual(container.persistence.pendingUploads().count, 1)
        XCTAssertEqual(api.uploadedBatches, 0)

        api.failUploads = false
        await sync.resumePendingUploads()
        XCTAssertEqual(container.persistence.pendingUploads().count, 0)
        XCTAssertEqual(api.uploadedBatches, 1)
    }

    private func points(_ count: Int, from start: Date = SampleData.referenceDate) -> [RidePoint] {
        (0..<count).map { RidePoint(latitude: 51.49 + Double($0) * 0.00001, longitude: -0.04, timestamp: start.addingTimeInterval(Double($0))) }
    }

    /// Begun and ended with no signal: queued with no server id, every replay failed,
    /// and after fifty it was deleted from the phone.
    func testARideTheServerNeverHeardOfIsKeptUntilItCanBeSent() async throws {
        let api = FlakyAPI()
        api.offline = true
        let container = AppContainer(api: api, inMemory: true)
        let clientId = UUID()
        let create = RideCreate(clientRideId: clientId, startedAt: SampleData.referenceDate, activity: .walk)
        let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(60))
        await container.sync.completeRide(rideId: nil, rideClientId: clientId, completion: end, create: create)
        for _ in 0..<60 { await container.sync.resumePendingUploads() }
        XCTAssertEqual(container.persistence.pendingUploads().count, 1, "a ride is never given up on for failing often")

        api.offline = false
        await container.sync.resumePendingUploads()
        XCTAssertEqual(container.persistence.pendingUploads().count, 0)
        XCTAssertEqual(api.created.last, create)
        XCTAssertEqual(api.completions.last?.points.count, 60)
    }

    /// Deleted from the Journal on another phone while this one still held the end of it.
    func testARideItsRiderDeletedIsLetGoOf() async throws {
        for known in [SampleData.rideId, nil] {
            let api = FlakyAPI()
            api.offline = true
            let container = AppContainer(api: api, inMemory: true)
            let clientId = UUID()
            let create = RideCreate(clientRideId: clientId, startedAt: SampleData.referenceDate)
            let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(10))
            container.sync.beginReckoning(PendingReckoning(rideId: known, clientRideId: clientId, title: "Free ride", endedAt: end.endedAt, distanceMeters: 300, elapsedSeconds: 60, newTerritoryMeters: 0, claimed: [], objectivesDone: 0))
            await container.sync.completeRide(rideId: known, rideClientId: clientId, completion: end, create: create)
            await container.sync.uploadCells(rideId: known, rideClientId: clientId, cells: ["8a194ad3209ffff"])
            XCTAssertFalse(container.persistence.pendingUploads().isEmpty)
            api.offline = false
            api.isDeletedThere = true
            await container.sync.resumePendingUploads()
            XCTAssertTrue(container.persistence.pendingUploads().isEmpty)
            XCTAssertNil(container.sync.pending, "nobody waits for its summary")
        }
    }

    /// A server that lost the ride has not been told to: it is made again.
    func testARideTheServerLostIsMadeAgain() async throws {
        let api = FlakyAPI()
        api.refusal = .server(code: APIErrorCode.notFound, message: "No such ride.", status: 404)
        let container = AppContainer(api: api, inMemory: true)
        let clientId = UUID()
        let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(10))
        await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: clientId, completion: end)
        XCTAssertEqual(api.created.map(\.clientRideId), [clientId])
        XCTAssertEqual(container.persistence.pendingUploads().count, 1, "still kept")
    }

    func testARefusedRideIsKeptAndALimitIsNotAskedAgainByItself() async throws {
        for (code, status, tries) in [("NAME_REFUSED", 400, 4), ("INTERNAL", 500, 4), ("DAILY_LIMIT", 429, 1), ("TOO_LARGE", 413, 1)] {
            let api = FlakyAPI()
            api.refusal = .server(code: code, message: "No.", status: status)
            let container = AppContainer(api: api, inMemory: true)
            await container.session.bootstrap()
            let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(10))
            await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: UUID(), completion: end)
            for _ in 0..<3 { await container.sync.resumePendingUploads() }
            XCTAssertEqual(api.completions.count, tries, code)
            XCTAssertEqual(container.sync.isRetrying, tries > 1, code)
            XCTAssertEqual(container.sync.unsentRides, 1, code)
        }
    }

    /// The rides already stranded on a phone by the build before this one.
    func testARideQueuedByAnOlderBuildIsMadeFromItsEnd() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        let clientId = UUID()
        let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(10))
        container.persistence.enqueue(kind: "rideComplete", rideClientId: clientId, payload: try JSONCoding.encode(["completion": end]))
        await container.sync.resumePendingUploads()
        XCTAssertEqual(api.created.first?.clientRideId, clientId)
        XCTAssertEqual(api.created.first?.startedAt, SampleData.referenceDate)
        XCTAssertEqual(api.completions.count, 1)
        XCTAssertEqual(container.persistence.pendingUploads().count, 0)
    }

    func testABatchStillQueuedGoesWithTheEndOfTheRide() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        let all = points(20)
        await container.sync.uploadPoints(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, points: Array(all.prefix(10)))
        XCTAssertEqual(container.persistence.pendingUploads().count, 1)
        let end = RideComplete(endedAt: all[15].timestamp, distanceMeters: 100, durationSeconds: 15, points: Array(all[8...15]))
        await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, completion: end)
        XCTAssertEqual(api.completions.last?.points.map(\.timestamp), all.prefix(16).map(\.timestamp))
        XCTAssertEqual(container.persistence.pendingUploads().count, 0)
    }

    /// The server can take seconds to wake, and the ride screen's own copy is gone by then:
    /// an app closed in those seconds lost the ride.
    func testARideIsKeptOnThePhoneWhileItIsBeingSent() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        var kept: [String] = []
        api.whileEnding = {
            kept = container.persistence.pendingUploads().map(\.kind)
            await container.sync.resumePendingUploads()  // signal comes and goes meanwhile
        }
        let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(60), distanceMeters: 300, durationSeconds: 60, points: points(60))
        await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, completion: end)
        XCTAssertEqual(kept, ["rideComplete"])
        XCTAssertEqual(api.completions.count, 1, "not sent twice at once")
        XCTAssertEqual(container.persistence.pendingUploads().count, 0)
        XCTAssertEqual(container.sync.pendingCount, 0)
    }

    func testAVeryLongRideIsSentInPieces() async throws {
        let api = FlakyAPI()
        api.failUploads = false
        let container = AppContainer(api: api, inMemory: true)
        let end = RideComplete(endedAt: SampleData.referenceDate.addingTimeInterval(9000), distanceMeters: 40_000, durationSeconds: 9000, points: points(9000))
        await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, completion: end)
        XCTAssertEqual(api.uploadedPoints.count + (api.completions.last?.points.count ?? 0), 9000)
        XCTAssertLessThanOrEqual(api.completions.last?.points.count ?? .max, 5000)
    }

    /// The whole way through the recorder: no signal from start to finish.
    func testAWholeRideWithNoSignalReachesTheServerWhole() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let package = try await api.routePackage(id: SampleData.routeId)
        api.offline = true
        let quarry = UUID()
        let recorder = container.rideRecorder
        await recorder.start(package: package, quest: nil, bikeId: nil, activity: .run, quarryId: quarry)
        await recorder.opening?.value
        for index in 0..<150 {
            let at = Coordinate(latitude: 51.49 + Double(index) * 0.0001, longitude: -0.04)
            recorder.handle(fix: LocationFix(coordinate: at, timestamp: SampleData.referenceDate.addingTimeInterval(Double(index) * 4), altitude: 10, horizontalAccuracy: 5, speed: 3))
        }
        let kept = container.persistence.points(rideClientId: recorder.clientRideId).count
        XCTAssertGreaterThan(kept, 100)
        await recorder.finish()
        XCTAssertTrue(api.completions.isEmpty)

        api.offline = false
        await container.sync.resumePendingUploads()
        XCTAssertEqual(api.completions.last?.points.count, kept)
        XCTAssertEqual(api.created.last?.quarryId, quarry)
        XCTAssertEqual(api.created.last?.activity, .run)
    }

    /// Start waited for the server's ride and the world on the way: on a poor signal the
    /// ride began long after the rider did, and what they rode meanwhile was not kept.
    func testARideStartsBeforeTheServerAnswers() async throws {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let package = try await api.routePackage(id: SampleData.routeId)
        let recorder = container.rideRecorder
        var ridingWhileAsked: Bool?
        var keptWhileAsked = 0
        api.whileMaking = {
            guard ridingWhileAsked == nil else { return }
            ridingWhileAsked = recorder.isActive
            for index in 0..<20 {
                let at = Coordinate(latitude: 51.49 + Double(index) * 0.0001, longitude: -0.04)
                recorder.handle(fix: LocationFix(coordinate: at, timestamp: Date().addingTimeInterval(Double(index) * 4), altitude: 10, horizontalAccuracy: 5, speed: 3))
            }
            keptWhileAsked = container.persistence.points(rideClientId: recorder.clientRideId).count
        }
        await recorder.start(package: package, quest: nil, bikeId: nil)
        XCTAssertTrue(recorder.isActive)
        await recorder.opening?.value
        XCTAssertEqual(ridingWhileAsked, true)
        XCTAssertGreaterThan(keptWhileAsked, 10)
        XCTAssertNotNil(recorder.ride)
    }

    func testRideCompletionPollsSummary() async throws {
        let api = MockAPI()
        api.summaryPollsBeforeReady = 0  // ready on the first poll; the default imitates server processing
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let completion = RideComplete(endedAt: SampleData.referenceDate, distanceMeters: 1000, durationSeconds: 300)
        await container.sync.completeRide(rideId: SampleData.rideId, rideClientId: SampleData.clientRideId, completion: completion)
        // Polling runs in a task; the first poll returns the summary.
        for _ in 0..<50 where container.sync.latestSummary == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(container.sync.latestSummary)
    }

    /// The summary lived in memory: close the app while the server was still counting
    /// and it was never seen. The ride is remembered now, and asked about again.
    func testARideStillWaitingForItsSummaryIsAskedAboutAgainAfterARelaunch() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let api = MockAPI()
        api.summaryPollsBeforeReady = 0
        let first = AppContainer(api: api, inMemory: true)
        await first.session.bootstrap()
        let ended = SyncService(api: api, persistence: first.persistence, session: first.session, analytics: first.analytics, pendingURL: file)
        ended.beginReckoning(PendingReckoning(
            rideId: SampleData.rideId, clientRideId: SampleData.clientRideId, title: "Beyond the Water", endedAt: Date(),
            distanceMeters: 8200, elapsedSeconds: 1900, newTerritoryMeters: 2400, claimed: ["Opened: Old chest"], objectivesDone: 1
        ))
        XCTAssertNotNil(ended.pending)
        XCTAssertFalse(ended.holdingHidden, "the ride has just ended: say so")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // The app is closed here, and opened again.
        let relaunched = SyncService(api: api, persistence: first.persistence, session: first.session, analytics: first.analytics, pendingURL: file)
        XCTAssertEqual(relaunched.pending?.title, "Beyond the Water")
        XCTAssertTrue(relaunched.holdingHidden, "not thrown at them on launch")
        await relaunched.resumeReckoning()
        XCTAssertNotNil(relaunched.latestSummary)
        XCTAssertNil(relaunched.pending)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // Collected: nothing is owed.
        relaunched.dismissReckoning()
        XCTAssertNil(relaunched.latestSummary)
    }

    func testAnOldPendingRideIsNotWaitedForForEver() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let stale = PendingReckoning(
            rideId: SampleData.rideId, clientRideId: SampleData.clientRideId, title: "Long ago", endedAt: Date().addingTimeInterval(-10 * 86_400),
            distanceMeters: 1000, elapsedSeconds: 300, newTerritoryMeters: 0, claimed: [], objectivesDone: 0
        )
        try JSONCoding.encode(stale).write(to: file)
        let container = AppContainer(api: MockAPI(), inMemory: true)
        let sync = SyncService(api: container.api, persistence: container.persistence, session: container.session, analytics: container.analytics, pendingURL: file)
        XCTAssertNil(sync.pending)
    }

    func testEndingARideShowsWhatThePhoneKnowsAtOnce() async throws {
        let api = MockAPI()
        api.summaryPollsBeforeReady = 0
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        let package = try await api.routePackage(id: SampleData.routeId)
        let recorder = container.rideRecorder
        await recorder.start(package: package, quest: package.quest, bikeId: nil)
        await recorder.opening?.value
        for (index, point) in package.route.path.prefix(6).enumerated() {
            recorder.handle(fix: LocationFix(coordinate: point, timestamp: SampleData.referenceDate.addingTimeInterval(Double(index) * 20), altitude: 10, horizontalAccuracy: 5, speed: 5))
        }
        api.latency = 0.3  // the server takes its time over the upload
        let finishing = Task { await recorder.finish() }
        for _ in 0..<40 where container.sync.pending == nil { try await Task.sleep(for: .milliseconds(10)) }
        // The ride screen has gone and the holding screen has its numbers, before the server has answered.
        XCTAssertFalse(recorder.isActive)
        XCTAssertNil(container.sync.latestSummary)
        let pending = try XCTUnwrap(container.sync.pending)
        XCTAssertEqual(pending.title, package.quest?.title)
        XCTAssertGreaterThan(pending.distanceMeters, 400)
        await finishing.value
        api.latency = 0
        for _ in 0..<100 where container.sync.latestSummary == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotNil(container.sync.latestSummary)
        XCTAssertNil(container.sync.pending, "the summary takes the holding screen's place")
    }
}
