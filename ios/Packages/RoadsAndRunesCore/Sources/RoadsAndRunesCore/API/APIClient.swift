import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIError: Error, CustomStringConvertible {
    /// Non-2xx response carrying the API error envelope.
    case server(code: String, message: String, status: Int)
    case network(Error)
    case decoding(Error)
    /// No credentials, or refresh failed.
    case unauthenticated
    /// HTTP 202: the resource is still being processed.
    case processing
    case invalidURL

    public var description: String {
        switch self {
        case .server(let code, let message, let status): return "\(status) \(code): \(message)"
        case .network(let error): return "Network error: \(error)"
        case .decoding(let error): return "Decoding error: \(error)"
        case .unauthenticated: return "Not authenticated"
        case .processing: return "Still processing"
        case .invalidURL: return "Invalid URL"
        }
    }

    public var errorCode: String? {
        if case .server(let code, _, _) = self { return code }
        return nil
    }

    public var isNotFound: Bool { errorCode == APIErrorCode.notFound }

    /// Asking again by itself does no good: the day's share is spent, or it is too much at once.
    public var isLimit: Bool { errorCode == APIErrorCode.dailyLimit || errorCode == APIErrorCode.tooLarge }
}

extension APIError: LocalizedError {
    private static let ourFault = "Something went wrong on our side. Try again in a moment."

    /// What a rider reads under a button that failed. Without this, SwiftUI
    /// showed "The operation couldn't be completed. (RoadsAndRunesCore.APIError error 0.)".
    public var errorDescription: String? {
        switch self {
        case .server(let code, let message, let status):
            // The server's own "not found" is always a sentence; a bare "Not Found" is
            // the web framework saying it has no such path: an app newer than its server.
            if status == 404, message == "Not Found" { return "The server doesn't have this yet. Try again after the next update." }
            // Not in our own words (a proxy's page, an empty answer): nothing a rider can read.
            if code != APIErrorCode.serverFault, status >= 500 || code.hasPrefix("HTTP_") { return Self.ourFault }
            return message.isEmpty ? Self.ourFault : message
        case .network(let error):
            if (error as? URLError)?.code == .timedOut { return "The server took too long to answer. Try again." }
            return "Can't reach Roads & Runes. Check your connection and try again."
        case .decoding:
            return "The app couldn't read the server's answer. It may need an update."
        case .unauthenticated:
            return "Your session has ended. Sign in again."
        case .processing:
            return "Still working on it. This takes a moment."
        case .invalidURL:
            return "The server address is not valid."
        }
    }
}

/// URLSession-backed implementation of `RoadsAndRunesAPI`.
///
/// - Injects `Authorization: Bearer` from the `TokenStore`.
/// - On 401, refreshes once via `POST /auth/refresh` and retries.
/// - Maps error envelopes to `APIError.server`.
public actor APIClient: RoadsAndRunesAPI {
    public nonisolated let baseURL: URL
    public nonisolated let apiRoot: URL
    private let session: URLSession
    private let tokenStore: TokenStore
    private let decoder: JSONDecoder
    private var refreshTask: Task<AuthTokens, Error>?

    /// - Parameter baseURL: server origin, e.g. `https://api.example.com`. `/api/v1` is appended.
    public init(baseURL: URL, tokenStore: TokenStore, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiRoot = baseURL.appendingPathComponent("api/v1")
        self.tokenStore = tokenStore
        self.session = session
        self.decoder = JSONCoding.makeDecoder()
    }

    // MARK: Generic requests

    public func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let (data, response) = try await send(endpoint, allowRefresh: true)
        if response.statusCode == 202 { throw APIError.processing }
        return try decode(T.self, from: data)
    }

    /// Like `request` but returns `nil` on HTTP 202.
    public func requestOptional<T: Decodable>(_ endpoint: Endpoint) async throws -> T? {
        let (data, response) = try await send(endpoint, allowRefresh: true)
        if response.statusCode == 202 { return nil }
        return try decode(T.self, from: data)
    }

    public func requestNoContent(_ endpoint: Endpoint) async throws {
        _ = try await send(endpoint, allowRefresh: true)
    }

    /// Downloads a file with the rider's token (refreshed like any call) and keeps it
    /// as the server named it in `Content-Disposition`, else as `fallbackName`.
    private func download(_ endpoint: Endpoint, fallbackName: String) async throws -> URL {
        let (data, response) = try await send(endpoint, allowRefresh: true)
        if response.statusCode == 202 { throw APIError.processing }
        let name = ExportFile.filename(contentDisposition: response.value(forHTTPHeaderField: "Content-Disposition"), fallback: fallbackName)
        return try ExportFile.write(data, named: name)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }

    // MARK: Transport

    private func send(_ endpoint: Endpoint, allowRefresh: Bool) async throws -> (Data, HTTPURLResponse) {
        var request = try makeRequest(for: endpoint)
        if endpoint.requiresAuth {
            guard let tokens = tokenStore.load() else { throw APIError.unauthenticated }
            request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await perform(request)
        let status = response.statusCode
        if (200...299).contains(status) {
            return (data, response)
        }
        if status == 401 {
            if endpoint.requiresAuth, allowRefresh, tokenStore.load() != nil {
                _ = try await refreshTokens()
                return try await send(endpoint, allowRefresh: false)
            }
            throw APIError.unauthenticated
        }
        throw serverError(data: data, status: status)
    }

    private func serverError(data: Data, status: Int) -> APIError {
        if let envelope = try? decoder.decode(APIErrorEnvelope.self, from: data) {
            return .server(code: envelope.error.code, message: envelope.error.message, status: status)
        }
        let message = String(data: data, encoding: .utf8) ?? ""
        return .server(code: "HTTP_\(status)", message: message, status: status)
    }

    private nonisolated func makeRequest(for endpoint: Endpoint) throws -> URLRequest {
        guard var components = URLComponents(url: apiRoot, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        components.path = path + endpoint.path
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query.map { URLQueryItem(name: $0.name, value: $0.value) }
        }
        guard let url = components.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        if let timeout = endpoint.timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = endpoint.body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = self.session
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error = error {
                    continuation.resume(throwing: APIError.network(error))
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: APIError.network(URLError(.badServerResponse)))
                    return
                }
                continuation.resume(returning: (data ?? Data(), http))
            }
            task.resume()
        }
    }

    // MARK: Token refresh

    /// Refreshes the access token, coalescing concurrent callers onto one request.
    private func refreshTokens() async throws -> AuthTokens {
        if let task = refreshTask {
            return try await task.value
        }
        guard let current = tokenStore.load() else { throw APIError.unauthenticated }
        let task = Task<AuthTokens, Error> { [weak self] in
            guard let self = self else { throw APIError.unauthenticated }
            return try await self.performRefresh(refreshToken: current.refreshToken)
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh(refreshToken: String) async throws -> AuthTokens {
        let endpoint = try Endpoints.refresh(RefreshRequest(refreshToken: refreshToken))
        do {
            let (data, _) = try await send(endpoint, allowRefresh: false)
            let response = try decode(TokenResponse.self, from: data)
            let tokens = AuthTokens(response: response)
            tokenStore.save(tokens)
            return tokens
        } catch let error as APIError {
            // Only the server's own refusal ends the session. No signal, a server being
            // restarted or a café's login page says nothing about the rider's token.
            switch error {
            case .unauthenticated, .server(_, _, 400), .server(_, _, 403), .server(_, _, 422):
                tokenStore.clear()
                throw APIError.unauthenticated
            default:
                throw error
            }
        }
    }

    private func storeTokens(_ response: TokenResponse) {
        tokenStore.save(AuthTokens(response: response))
    }

    // MARK: Auth

    public func signInWithApple(_ request: AppleSignInRequest) async throws -> TokenResponse {
        let response: TokenResponse = try await self.request(try Endpoints.appleSignIn(request))
        storeTokens(response)
        return response
    }

    public func refresh(_ request: RefreshRequest) async throws -> TokenResponse {
        let response: TokenResponse = try await self.request(try Endpoints.refresh(request))
        storeTokens(response)
        return response
    }

    public func devSignIn(_ request: DevSignInRequest) async throws -> TokenResponse {
        let response: TokenResponse = try await self.request(try Endpoints.devSignIn(request))
        storeTokens(response)
        return response
    }

    public func logout() async throws {
        defer { tokenStore.clear() }
        try await requestNoContent(Endpoints.logout())
    }

    // MARK: Users

    public func me() async throws -> User { try await request(Endpoints.me()) }
    public func updateMe(_ update: UserUpdate) async throws -> User { try await request(try Endpoints.updateMe(update)) }
    /// The tokens go only once the account has: a failed try leaves the rider signed in.
    public func deleteAccount() async throws {
        try await requestNoContent(Endpoints.deleteAccount())
        tokenStore.clear()
    }
    public func profile(userId: UUID) async throws -> PublicProfile { try await request(Endpoints.profile(userId: userId)) }

    // MARK: Character

    public func classes() async throws -> [ClassInfo] { try await request(Endpoints.classes()) }
    public func codex() async throws -> Codex { try await request(Endpoints.codex()) }
    public func createCharacter(_ request: CharacterCreate) async throws -> Character { try await self.request(try Endpoints.createCharacter(request)) }
    public func character() async throws -> Character { try await request(Endpoints.character()) }
    public func changeClass(_ request: CharacterClassChange) async throws -> Character { try await self.request(try Endpoints.changeClass(request)) }
    public func resetCharacter() async throws { try await requestNoContent(Endpoints.resetCharacter()) }
    public func wallet() async throws -> Wallet { try await request(Endpoints.wallet()) }
    public func walletTransactions(limit: Int?, cursor: String?) async throws -> Page<WalletTransaction> { try await request(Endpoints.walletTransactions(limit: limit, cursor: cursor)) }
    public func worldObjects(near center: Coordinate, radiusMeters: Double) async throws -> [WorldObject] { try await request(Endpoints.worldObjects(near: center, radiusMeters: radiusMeters)) }
    public func worldAround(near center: Coordinate, rideId: UUID?) async throws -> WorldAround { try await request(Endpoints.worldAround(near: center, rideId: rideId)) }
    public func worldObject(id: UUID) async throws -> WorldObject { try await request(Endpoints.worldObject(id: id)) }
    public func bounty() async throws -> WorldObject? {
        do { return try await request(Endpoints.bounty()) } catch let error as APIError {
            if case .server(let code, _, let status) = error, code == "NO_BOUNTY" || status == 404 { return nil }
            throw error
        }
    }
    public func claimWorldObject(id: UUID, _ request: WorldObjectClaimRequest) async throws -> WorldObjectClaim { try await self.request(try Endpoints.claimWorldObject(id: id, request)) }
    public func lure(at center: Coordinate) async throws -> [WorldObject] { try await request(try Endpoints.lure(LureRequest(latitude: center.latitude, longitude: center.longitude))) }
    public func lampCheck(at center: Coordinate) async throws -> LampCheck { try await request(Endpoints.lampCheck(at: center)) }
    public func abilities() async throws -> [AbilityState] { try await request(Endpoints.abilities()) }
    public func unlockAbility(id: String) async throws -> Character { try await request(Endpoints.unlockAbility(id: id)) }
    public func titles() async throws -> [TitleInfo] { try await request(Endpoints.titles()) }
    public func wearTitle(slug: String?) async throws -> Character { try await request(try Endpoints.wearTitle(TitleChoice(slug: slug))) }
    public func bikes() async throws -> [Bike] { try await request(Endpoints.bikes()) }
    public func createBike(_ bike: BikeIn) async throws -> Bike { try await request(try Endpoints.createBike(bike)) }
    public func updateBike(id: UUID, _ patch: BikeIn) async throws -> Bike { try await request(try Endpoints.updateBike(id: id, patch)) }
    public func deleteBike(id: UUID) async throws { try await requestNoContent(Endpoints.deleteBike(id: id)) }
    public func riderProfile() async throws -> RiderProfile { try await request(Endpoints.riderProfile()) }
    public func updateRiderProfile(_ profile: RiderProfile) async throws -> RiderProfile { try await request(try Endpoints.updateRiderProfile(profile)) }

    // MARK: What you carry

    public func inventory() async throws -> InventoryState { try await request(Endpoints.inventory()) }
    public func wearGear(_ choice: GearChoice) async throws -> InventoryState { try await request(try Endpoints.wearGear(choice)) }
    public func sellItem(id: UUID) async throws -> SellResult { try await request(Endpoints.sellItem(id: id)) }
    public func useConsumable(id: String, _ request: ConsumableUseRequest) async throws -> ConsumableUseResult {
        try await self.request(try Endpoints.useConsumable(id: id, request))
    }
    public func stall() async throws -> Stall { try await request(Endpoints.stall()) }
    public func buyOffer(id: String) async throws -> InventoryState { try await request(Endpoints.buyOffer(id: id)) }
    public func levelRewards() async throws -> [LevelStep] { try await request(Endpoints.levelRewards()) }

    // MARK: Legends, lairs and treasure (0.8.0)

    public func legends() async throws -> LegendsState { try await request(Endpoints.legends()) }
    public func legend(id: UUID) async throws -> Legend { try await request(Endpoints.legend(id: id)) }
    public func moveLegend(id: UUID) async throws -> Legend { try await request(Endpoints.moveLegend(id: id)) }
    public func treasureClues() async throws -> [TreasureClue] {
        let open: TreasureClues = try await request(Endpoints.treasureClues())
        return open.clues
    }

    // MARK: The parish (0.9.0)

    public func districts() async throws -> [District] { try await request(Endpoints.districts()) }
    public func district(id: String) async throws -> District { try await request(Endpoints.district(id: id)) }
    /// Outside every district the server answers null or 404: nil either way.
    public func districtHere(at point: Coordinate) async throws -> District? {
        do {
            let found: District? = try await request(Endpoints.districtHere(at: point))
            return found
        } catch let error as APIError {
            if case .server(_, _, let status) = error, status == 404 { return nil }
            throw error
        }
    }
    public func atlas(year: Int) async throws -> Atlas { try await request(Endpoints.atlas(year: year)) }
    public func setLook(_ choice: LookChoice) async throws -> InventoryState { try await request(try Endpoints.setLook(choice)) }

    // MARK: Between rides (0.7.3)

    public func pledges(today: String) async throws -> PledgeState { try await request(Endpoints.pledges(today: today)) }
    public func pledge(_ request: PledgeRequest) async throws -> Pledge { try await self.request(try Endpoints.pledge(request)) }
    public func cancelPledge(day: String) async throws { try await requestNoContent(Endpoints.cancelPledge(day: day)) }
    public func letters() async throws -> [Letter] {
        let list: LetterList = try await request(Endpoints.letters())
        return list.letters
    }
    public func writeLetter(_ request: LetterCreate) async throws -> Letter { try await self.request(try Endpoints.writeLetter(request)) }
    public func deleteLetter(id: UUID) async throws { try await requestNoContent(Endpoints.deleteLetter(id: id)) }
    public func sealedQuest(_ request: SealedQuestRequest) async throws -> Quest { try await self.request(try Endpoints.sealedQuest(request)) }

    // MARK: World

    public func world(center: Coordinate, radiusMeters: Double) async throws -> WorldSnapshot {
        try await request(Endpoints.world(center: center, radiusMeters: radiusMeters))
    }
    public func exploration(in box: BoundingBox) async throws -> ExplorationResponse { try await request(Endpoints.exploration(in: box)) }
    public func explorationStats() async throws -> ExplorationStats { try await request(Endpoints.explorationStats()) }

    // MARK: Quests

    public func quests(near: Coordinate, status: QuestStatus?, limit: Int?, cursor: String?) async throws -> Page<Quest> {
        try await request(Endpoints.quests(near: near, status: status, limit: limit, cursor: cursor))
    }
    public func generateQuests(_ request: QuestGenerateRequest) async throws -> Page<Quest> { try await self.request(try Endpoints.generateQuests(request)) }
    public func quest(id: UUID) async throws -> Quest { try await request(Endpoints.quest(id: id)) }
    public func acceptQuest(id: UUID) async throws -> Quest { try await request(Endpoints.acceptQuest(id: id)) }
    public func startQuest(id: UUID, rideId: UUID?) async throws -> Quest { try await request(try Endpoints.startQuest(id: id, rideId: rideId)) }
    public func reportQuestProgress(id: UUID, events: [ObjectiveEvent]) async throws -> Quest {
        try await request(try Endpoints.questProgress(id: id, events: events))
    }
    public func completeQuest(id: UUID, rideId: UUID?) async throws -> QuestCompletion { try await request(try Endpoints.completeQuest(id: id, rideId: rideId)) }
    public func abandonQuest(id: UUID) async throws -> Quest { try await request(Endpoints.abandonQuest(id: id)) }

    // MARK: Routes

    public func generateRoutes(_ request: RouteGenerateRequest) async throws -> RouteGenerateResponse { try await self.request(try Endpoints.generateRoutes(request)) }
    public func route(id: UUID) async throws -> RouteOption { try await request(Endpoints.route(id: id)) }
    public func routePackage(id: UUID) async throws -> RoutePackage { try await request(Endpoints.routePackage(id: id)) }
    public func questRoute(id: UUID, from origin: Coordinate?) async throws -> RouteOption { try await request(Endpoints.questRoute(id: id, from: origin)) }
    public func questWays(id: UUID, from origin: Coordinate?) async throws -> QuestWays { try await request(Endpoints.questWays(id: id, from: origin)) }
    public func chooseQuestWay(id: UUID, routeId: UUID) async throws -> Quest { try await request(try Endpoints.chooseQuestWay(id: id, routeId: routeId)) }
    public func reroute(routeId: UUID, _ request: RerouteRequest) async throws -> RouteOption { try await self.request(try Endpoints.reroute(routeId: routeId, request)) }
    public func downloadRouteExport(id: UUID, format: RouteExportFormat) async throws -> URL {
        try await download(Endpoints.routeExport(id: id, format: format), fallbackName: "route.\(format.rawValue)")
    }

    // MARK: Plans

    public func createPlan(_ request: PlanCreateRequest) async throws -> RidePlan { try await self.request(try Endpoints.createPlan(request)) }
    public func plan(id: UUID) async throws -> RidePlan { try await request(Endpoints.plan(id: id)) }
    public func changePlan(id: UUID, _ request: PlanChangeRequest) async throws -> RidePlan { try await self.request(try Endpoints.changePlan(id: id, request)) }
    public func tellPlan(id: UUID, _ request: PlanMessageRequest) async throws -> RidePlan { try await self.request(try Endpoints.tellPlan(id: id, request)) }
    public func answerPlan(id: UUID, _ request: PlanAnswerRequest) async throws -> RidePlan { try await self.request(try Endpoints.answerPlan(id: id, request)) }
    public func undoPlan(id: UUID) async throws -> RidePlan { try await request(Endpoints.undoPlan(id: id)) }
    public func selectPlanRoute(id: UUID, routeId: UUID) async throws -> RidePlan { try await request(try Endpoints.selectPlanRoute(id: id, PlanSelectRequest(routeId: routeId))) }

    // MARK: Rides

    public func createRide(_ request: RideCreate) async throws -> Ride { try await self.request(try Endpoints.createRide(request)) }
    public func rides(limit: Int?, cursor: String?) async throws -> Page<Ride> { try await request(Endpoints.rides(limit: limit, cursor: cursor)) }
    public func ride(id: UUID) async throws -> Ride { try await request(Endpoints.ride(id: id)) }
    public func uploadRidePoints(id: UUID, _ batch: RidePointsBatch) async throws -> Ride { try await request(try Endpoints.ridePoints(id: id, batch)) }
    public func uploadRideExploration(id: UUID, _ batch: RideCellsBatch) async throws -> Ride { try await request(try Endpoints.rideExploration(id: id, batch)) }
    public func completeRide(id: UUID, _ completion: RideComplete) async throws -> RideCompleteResponse {
        try await request(try Endpoints.completeRide(id: id, completion))
    }
    public func rideSummary(id: UUID) async throws -> AdventureSummary? { try await requestOptional(Endpoints.rideSummary(id: id)) }
    public func rideGeometry(id: UUID) async throws -> RideGeometry { try await request(Endpoints.rideGeometry(id: id)) }
    public func updateRide(id: UUID, _ patch: RidePatch) async throws -> Ride { try await request(try Endpoints.updateRide(id: id, patch)) }
    public func deleteRide(id: UUID) async throws { try await requestNoContent(Endpoints.deleteRide(id: id)) }
    public func downloadRideExport(id: UUID, format: RideExportFormat) async throws -> URL {
        try await download(Endpoints.rideExport(id: id, format: format), fallbackName: "journey.\(format.rawValue)")
    }

    // MARK: Journal

    public func adventures(limit: Int?, cursor: String?) async throws -> Page<AdventureEntry> { try await request(Endpoints.adventures(limit: limit, cursor: cursor)) }
    public func journalStats() async throws -> ExplorationStats { try await request(Endpoints.journalStats()) }

    // MARK: Discoveries

    public func discoveries(near: Coordinate, radiusMeters: Double, category: DiscoveryCategory?, limit: Int?, cursor: String?) async throws -> Page<DiscoverySummary> {
        try await request(Endpoints.discoveries(near: near, radiusMeters: radiusMeters, category: category, limit: limit, cursor: cursor))
    }
    public func discovery(id: UUID) async throws -> Discovery { try await request(Endpoints.discovery(id: id)) }
    public func myDiscoveries(limit: Int?, cursor: String?) async throws -> Page<UserDiscovery> { try await request(Endpoints.myDiscoveries(limit: limit, cursor: cursor)) }
    public func updateUserDiscovery(id: UUID, _ update: UserDiscoveryIn) async throws -> UserDiscovery { try await request(try Endpoints.updateUserDiscovery(id: id, update)) }
    public func createDiscovery(_ request: DiscoveryCreate) async throws -> Discovery { try await self.request(try Endpoints.createDiscovery(request)) }

    // MARK: Friends & feed

    public func searchUsers(query: String) async throws -> [FriendSummary] { try await request(Endpoints.searchUsers(query: query)) }
    public func storyArcs() async throws -> [StoryArc] { try await request(Endpoints.storyArcs()) }
    public func weekNotice() async throws -> WeekNotice { try await request(Endpoints.weekNotice()) }
    public func runes() async throws -> RunesState { try await request(Endpoints.runes()) }
    public func raiseRune(id: String) async throws -> RunesState { try await request(Endpoints.raiseRune(id: id)) }
    public func inscribe(runes: [String]) async throws -> RunesState { try await request(try Endpoints.inscribe(InscribeRequest(runes: runes))) }
    public func runeCuts() async throws -> [RuneCutInfo] { try await request(Endpoints.runeCuts()) }
    public func deeds() async throws -> DeedsState { try await request(Endpoints.deeds()) }
    public func runeRide(_ request: RuneRideRequest) async throws -> RuneRideResponse { try await self.request(try Endpoints.runeRide(request)) }
    public func friends() async throws -> [FriendSummary] { try await request(Endpoints.friends()) }
    public func friendRequests() async throws -> FriendRequests { try await request(Endpoints.friendRequests()) }
    public func sendFriendRequest(userId: UUID) async throws -> FriendRequestResult { try await request(try Endpoints.sendFriendRequest(userId: userId)) }
    public func acceptFriendRequest(id: UUID) async throws -> FriendRequests { try await request(Endpoints.acceptFriendRequest(id: id)) }
    public func declineFriendRequest(id: UUID) async throws -> FriendRequests { try await request(Endpoints.declineFriendRequest(id: id)) }
    public func removeFriend(userId: UUID) async throws { try await requestNoContent(Endpoints.removeFriend(userId: userId)) }
    public func blockUser(userId: UUID) async throws { try await requestNoContent(Endpoints.blockUser(userId: userId)) }
    public func unblockUser(userId: UUID) async throws { try await requestNoContent(Endpoints.unblockUser(userId: userId)) }
    public func blockedUsers() async throws -> [FriendSummary] { try await request(Endpoints.blockedUsers()) }
    public func report(userId: UUID, _ report: PlayerReport) async throws { try await requestNoContent(try Endpoints.report(userId: userId, report)) }
    public func feed(limit: Int?, cursor: String?) async throws -> Page<FeedEvent> { try await request(Endpoints.feed(limit: limit, cursor: cursor)) }

    // MARK: Parties

    public func createParty(_ request: PartyCreate) async throws -> Party { try await self.request(try Endpoints.createParty(request)) }
    public func parties() async throws -> [Party] { try await request(Endpoints.parties()) }
    public func party(id: UUID) async throws -> Party { try await request(Endpoints.party(id: id)) }
    public func inviteToParty(id: UUID, userId: UUID) async throws -> Party { try await request(try Endpoints.inviteToParty(id: id, userId: userId)) }
    public func acceptPartyInvite(id: UUID) async throws -> Party { try await request(Endpoints.acceptParty(id: id)) }
    public func leaveParty(id: UUID) async throws -> Party { try await request(Endpoints.leaveParty(id: id)) }
    public func readyParty(id: UUID) async throws -> Party { try await request(Endpoints.readyParty(id: id)) }
    public func startParty(id: UUID) async throws -> Party { try await request(Endpoints.startParty(id: id)) }
    public func cancelParty(id: UUID) async throws -> Party { try await request(Endpoints.cancelParty(id: id)) }

    // MARK: Integrations

    public func stravaStatus() async throws -> StravaStatus { try await request(Endpoints.stravaStatus()) }
    public func stravaAuthorize() async throws -> StravaAuthorizeResponse { try await request(Endpoints.stravaAuthorize()) }
    public func stravaCallback(code: String) async throws -> StravaStatus { try await request(try Endpoints.stravaCallback(code: code)) }
    public func disconnectStrava() async throws { try await requestNoContent(Endpoints.stravaDisconnect()) }
    public func uploadRideToStrava(rideId: UUID) async throws -> ProcessingStatus { try await request(Endpoints.stravaUpload(rideId: rideId)) }

    // MARK: Devices & meta

    public func registerDevice(_ registration: DeviceRegistration) async throws { try await requestNoContent(try Endpoints.registerDevice(registration)) }
    public func unregisterDevice(token: String) async throws { try await requestNoContent(Endpoints.unregisterDevice(token: token)) }
    public func config() async throws -> AppConfig { try await request(Endpoints.config()) }
    public func health() async throws -> HealthStatus { try await request(Endpoints.health()) }
}
