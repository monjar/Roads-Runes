import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

public struct QueryItem: Hashable, Sendable {
    public var name: String
    public var value: String

    public init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }
}

/// A single API call, relative to the `/api/v1` base path.
public struct Endpoint: Sendable {
    public var method: HTTPMethod
    public var path: String
    public var query: [QueryItem]
    public var body: Data?
    public var requiresAuth: Bool
    /// Seconds before the call is given up on; nil takes the session's default (60).
    /// Planning a route can mean importing a fresh area and three routing calls on a
    /// server that was asleep, which the default cut off with "took too long".
    public var timeout: TimeInterval?

    public init(method: HTTPMethod, path: String, query: [QueryItem] = [], body: Data? = nil, requiresAuth: Bool = true, timeout: TimeInterval? = nil) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.requiresAuth = requiresAuth
        self.timeout = timeout
    }

    /// Convenience for JSON bodies encoded with the shared encoder.
    public static func json<Body: Encodable>(_ method: HTTPMethod, _ path: String, body: Body, query: [QueryItem] = [], requiresAuth: Bool = true, timeout: TimeInterval? = nil) throws -> Endpoint {
        Endpoint(method: method, path: path, query: query, body: try JSONCoding.encode(body), requiresAuth: requiresAuth, timeout: timeout)
    }
}

/// Endpoint builders mirroring docs/API.md. Pure functions; no networking.
public enum Endpoints {
    // MARK: Auth
    public static func appleSignIn(_ request: AppleSignInRequest) throws -> Endpoint {
        try .json(.post, "/auth/apple", body: request, requiresAuth: false)
    }
    public static func refresh(_ request: RefreshRequest) throws -> Endpoint {
        try .json(.post, "/auth/refresh", body: request, requiresAuth: false)
    }
    public static func devSignIn(_ request: DevSignInRequest) throws -> Endpoint {
        try .json(.post, "/auth/dev", body: request, requiresAuth: false)
    }
    public static func logout() -> Endpoint { Endpoint(method: .post, path: "/auth/logout") }

    // MARK: Users
    public static func me() -> Endpoint { Endpoint(method: .get, path: "/users/me") }
    /// The account and everything in it, for good (0.11.1).
    public static func deleteAccount() -> Endpoint { Endpoint(method: .delete, path: "/users/me") }
    public static func updateMe(_ update: UserUpdate) throws -> Endpoint { try .json(.patch, "/users/me", body: update) }
    public static func profile(userId: UUID) -> Endpoint { Endpoint(method: .get, path: "/users/\(userId.uuidString)") }

    // MARK: Character
    public static func classes() -> Endpoint { Endpoint(method: .get, path: "/character/classes") }
    public static func codex() -> Endpoint { Endpoint(method: .get, path: "/codex") }
    public static func createCharacter(_ body: CharacterCreate) throws -> Endpoint { try .json(.post, "/character", body: body) }
    public static func character() -> Endpoint { Endpoint(method: .get, path: "/character") }
    public static func changeClass(_ body: CharacterClassChange) throws -> Endpoint { try .json(.patch, "/character", body: body) }
    public static func resetCharacter() -> Endpoint { Endpoint(method: .delete, path: "/character") }
    public static func wallet() -> Endpoint { Endpoint(method: .get, path: "/wallet") }
    public static func worldObjects(near center: Coordinate, radiusMeters: Double) -> Endpoint {
        Endpoint(method: .get, path: "/world/objects", query: [
            QueryItem("latitude", String(center.latitude)), QueryItem("longitude", String(center.longitude)),
            QueryItem("radiusMeters", String(Int(radiusMeters))),
        ], timeout: 40)  // somewhere new, it waits for the places there
    }
    public static func worldAround(near center: Coordinate, rideId: UUID?) -> Endpoint {
        var query = [QueryItem("latitude", String(center.latitude)), QueryItem("longitude", String(center.longitude))]
        if let rideId { query.append(QueryItem("rideId", rideId.uuidString)) }
        return Endpoint(method: .get, path: "/world/around", query: query)
    }
    public static func worldObject(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/world/objects/\(id.uuidString)") }
    public static func bounty() -> Endpoint { Endpoint(method: .get, path: "/world/objects/bounty") }
    public static func claimWorldObject(id: UUID, _ body: WorldObjectClaimRequest) throws -> Endpoint {
        try .json(.post, "/world/objects/\(id.uuidString)/claim", body: body, timeout: 20)
    }
    public static func lure(_ body: LureRequest) throws -> Endpoint { try .json(.post, "/world/objects/lure", body: body) }
    public static func lampCheck(at center: Coordinate) -> Endpoint {
        Endpoint(method: .get, path: "/world/objects/lure", query: [
            QueryItem("latitude", String(center.latitude)), QueryItem("longitude", String(center.longitude)),
        ])
    }
    public static func walletTransactions(limit: Int?, cursor: String?) -> Endpoint {
        var query: [QueryItem] = []
        if let limit { query.append(QueryItem("limit", String(limit))) }
        if let cursor { query.append(QueryItem("cursor", cursor)) }
        return Endpoint(method: .get, path: "/wallet/transactions", query: query)
    }
    public static func abilities() -> Endpoint { Endpoint(method: .get, path: "/character/abilities") }
    public static func unlockAbility(id: String) -> Endpoint { Endpoint(method: .post, path: "/character/abilities/\(id)/unlock") }
    public static func titles() -> Endpoint { Endpoint(method: .get, path: "/character/titles") }
    public static func wearTitle(_ body: TitleChoice) throws -> Endpoint { try .json(.put, "/character/title", body: body) }
    public static func bikes() -> Endpoint { Endpoint(method: .get, path: "/character/bikes") }
    public static func createBike(_ body: BikeIn) throws -> Endpoint { try .json(.post, "/character/bikes", body: body) }
    public static func updateBike(id: UUID, _ body: BikeIn) throws -> Endpoint { try .json(.patch, "/character/bikes/\(id.uuidString)", body: body) }
    public static func deleteBike(id: UUID) -> Endpoint { Endpoint(method: .delete, path: "/character/bikes/\(id.uuidString)") }
    public static func riderProfile() -> Endpoint { Endpoint(method: .get, path: "/character/rider-profile") }
    public static func updateRiderProfile(_ body: RiderProfile) throws -> Endpoint { try .json(.put, "/character/rider-profile", body: body) }

    // MARK: What you carry (0.7.2)
    public static func inventory() -> Endpoint { Endpoint(method: .get, path: "/inventory") }
    public static func wearGear(_ body: GearChoice) throws -> Endpoint { try .json(.put, "/inventory/gear", body: body) }
    public static func sellItem(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/inventory/items/\(id.uuidString)/sell") }
    public static func useConsumable(id: String, _ body: ConsumableUseRequest) throws -> Endpoint {
        try .json(.post, "/inventory/consumables/\(id)/use", body: body)
    }
    public static func stall() -> Endpoint { Endpoint(method: .get, path: "/inventory/stall") }
    public static func buyOffer(id: String) -> Endpoint { Endpoint(method: .post, path: "/inventory/stall/\(id)/buy") }
    public static func levelRewards() -> Endpoint { Endpoint(method: .get, path: "/inventory/levels") }

    // MARK: Legends, lairs and treasure (0.8.0)
    public static func legends() -> Endpoint { Endpoint(method: .get, path: "/legends") }
    public static func legend(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/legends/\(id.uuidString)") }
    public static func moveLegend(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/legends/\(id.uuidString)/move", timeout: 60) }
    public static func treasureClues() -> Endpoint { Endpoint(method: .get, path: "/inventory/treasure") }

    // MARK: The parish (0.9.0)
    public static func districts() -> Endpoint { Endpoint(method: .get, path: "/districts") }
    public static func district(id: String) -> Endpoint {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return Endpoint(method: .get, path: "/districts/\(escaped)")
    }
    public static func districtHere(at point: Coordinate) -> Endpoint {
        Endpoint(method: .get, path: "/districts/here", query: [QueryItem("lat", String(point.latitude)), QueryItem("lon", String(point.longitude))])
    }
    public static func atlas(year: Int) -> Endpoint {
        Endpoint(method: .get, path: "/journal/atlas", query: [QueryItem("year", String(year))], timeout: 60)
    }
    public static func setLook(_ body: LookChoice) throws -> Endpoint { try .json(.put, "/inventory/look", body: body) }

    // MARK: Between rides (0.7.3)
    /// `today` is the phone's own date ("2026-10-05"): the server's day is UTC's.
    public static func pledges(today: String) -> Endpoint { Endpoint(method: .get, path: "/pledge", query: [QueryItem("today", today)]) }
    public static func pledge(_ body: PledgeRequest) throws -> Endpoint { try .json(.put, "/pledge", body: body) }
    public static func cancelPledge(day: String) -> Endpoint { Endpoint(method: .delete, path: "/pledge/\(day)") }
    public static func letters() -> Endpoint { Endpoint(method: .get, path: "/letters") }
    public static func writeLetter(_ body: LetterCreate) throws -> Endpoint { try .json(.post, "/letters", body: body) }
    public static func deleteLetter(id: UUID) -> Endpoint { Endpoint(method: .delete, path: "/letters/\(id.uuidString)") }
    /// The board picks a destination and draws the route there and back: a plan, so it waits as long as one.
    public static func sealedQuest(_ body: SealedQuestRequest) throws -> Endpoint { try .json(.post, "/quests/sealed", body: body, timeout: 120) }

    // MARK: World
    public static func world(center: Coordinate, radiusMeters: Double) -> Endpoint {
        Endpoint(method: .get, path: "/world", query: [
            QueryItem("latitude", format(center.latitude)),
            QueryItem("longitude", format(center.longitude)),
            QueryItem("radiusMeters", format(radiusMeters)),
        ])
    }
    public static func exploration(in box: BoundingBox) -> Endpoint {
        Endpoint(method: .get, path: "/world/exploration", query: [
            QueryItem("minLat", format(box.minLat)), QueryItem("minLon", format(box.minLon)),
            QueryItem("maxLat", format(box.maxLat)), QueryItem("maxLon", format(box.maxLon)),
        ])
    }
    public static func explorationStats() -> Endpoint { Endpoint(method: .get, path: "/world/exploration/stats") }

    // MARK: Quests
    public static func quests(near: Coordinate, status: QuestStatus?, limit: Int?, cursor: String?) -> Endpoint {
        var query = [QueryItem("latitude", format(near.latitude)), QueryItem("longitude", format(near.longitude))]
        if let status = status { query.append(QueryItem("status", status.rawValue)) }
        query.append(contentsOf: pagination(limit: limit, cursor: cursor))
        return Endpoint(method: .get, path: "/quests", query: query)
    }
    public static func generateQuests(_ body: QuestGenerateRequest) throws -> Endpoint { try .json(.post, "/quests/generate", body: body, timeout: 120) }
    public static func quest(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/quests/\(id.uuidString)") }
    public static func acceptQuest(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/quests/\(id.uuidString)/accept") }
    public static func startQuest(id: UUID, rideId: UUID?) throws -> Endpoint {
        try .json(.post, "/quests/\(id.uuidString)/start", body: QuestStartRequest(rideId: rideId))
    }
    public static func questProgress(id: UUID, events: [ObjectiveEvent]) throws -> Endpoint {
        try .json(.post, "/quests/\(id.uuidString)/progress", body: QuestProgressRequest(events: events))
    }
    public static func completeQuest(id: UUID, rideId: UUID?) throws -> Endpoint {
        try .json(.post, "/quests/\(id.uuidString)/complete", body: QuestCompleteRequest(rideId: rideId))
    }
    public static func abandonQuest(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/quests/\(id.uuidString)/abandon") }

    // MARK: Routes
    public static func generateRoutes(_ body: RouteGenerateRequest) throws -> Endpoint { try .json(.post, "/routes/generate", body: body, timeout: 150) }
    public static func route(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/routes/\(id.uuidString)") }
    public static func routePackage(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/routes/\(id.uuidString)/package") }
    /// The route is drawn from `origin` — where the player is — once they have moved from where it last started.
    public static func questRoute(id: UUID, from origin: Coordinate? = nil) -> Endpoint {
        let query = origin.map { [QueryItem("latitude", format($0.latitude)), QueryItem("longitude", format($0.longitude))] } ?? []
        return Endpoint(method: .get, path: "/quests/\(id.uuidString)/route", query: query, timeout: 90)
    }
    /// The ways to ride a quest (a loop, one way, the long way…) from `origin`. As slow as `questRoute`: every way is drawn.
    public static func questWays(id: UUID, from origin: Coordinate? = nil) -> Endpoint {
        let query = origin.map { [QueryItem("latitude", format($0.latitude)), QueryItem("longitude", format($0.longitude))] } ?? []
        return Endpoint(method: .get, path: "/quests/\(id.uuidString)/ways", query: query, timeout: 90)
    }
    /// Makes one of the quest's ways its route. 404 `NOT_FOUND` for a route that is not one of them.
    public static func chooseQuestWay(id: UUID, routeId: UUID) throws -> Endpoint {
        try .json(.post, "/quests/\(id.uuidString)/way", body: QuestWayChoice(routeId: routeId))
    }
    // Plans (0.10.0). A plan is a search over many rides, and a cold router wakes first.
    private static func planPath(_ id: UUID, _ rest: String = "") -> String { "/plans/\(id.uuidString)\(rest)" }
    public static func createPlan(_ body: PlanCreateRequest) throws -> Endpoint { try .json(.post, "/plans", body: body, timeout: 90) }
    public static func plan(id: UUID) -> Endpoint { Endpoint(method: .get, path: planPath(id)) }
    public static func changePlan(id: UUID, _ body: PlanChangeRequest) throws -> Endpoint { try .json(.patch, planPath(id), body: body, timeout: 90) }
    public static func tellPlan(id: UUID, _ body: PlanMessageRequest) throws -> Endpoint { try .json(.post, planPath(id, "/messages"), body: body, timeout: 90) }
    public static func answerPlan(id: UUID, _ body: PlanAnswerRequest) throws -> Endpoint { try .json(.post, planPath(id, "/answers"), body: body, timeout: 90) }
    public static func undoPlan(id: UUID) -> Endpoint { Endpoint(method: .post, path: planPath(id, "/undo")) }
    public static func selectPlanRoute(id: UUID, _ body: PlanSelectRequest) throws -> Endpoint { try .json(.post, planPath(id, "/select"), body: body) }

    /// The route as a file to hand on: a FIT course for a Garmin, or GPX. 409 `ROUTE_SEALED` for an open sealed quest's route.
    public static func routeExport(id: UUID, format: RouteExportFormat) -> Endpoint {
        Endpoint(method: .get, path: "/routes/\(id.uuidString)/export", query: [QueryItem("format", format.rawValue)])
    }
    /// Asked for mid-ride, so it gives up sooner than a plan does: the rider is told and shown the way back instead.
    public static func reroute(routeId: UUID, _ body: RerouteRequest) throws -> Endpoint {
        try .json(.post, "/routes/\(routeId.uuidString)/reroute", body: body, timeout: 25)
    }

    // MARK: Rides
    public static func createRide(_ body: RideCreate) throws -> Endpoint { try .json(.post, "/rides", body: body) }
    public static func rides(limit: Int?, cursor: String?) -> Endpoint {
        Endpoint(method: .get, path: "/rides", query: pagination(limit: limit, cursor: cursor))
    }
    public static func ride(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/rides/\(id.uuidString)") }
    public static func ridePoints(id: UUID, _ body: RidePointsBatch) throws -> Endpoint { try .json(.post, "/rides/\(id.uuidString)/points", body: body) }
    public static func rideExploration(id: UUID, _ body: RideCellsBatch) throws -> Endpoint { try .json(.post, "/rides/\(id.uuidString)/exploration", body: body) }
    public static func completeRide(id: UUID, _ body: RideComplete) throws -> Endpoint { try .json(.post, "/rides/\(id.uuidString)/complete", body: body) }
    public static func rideSummary(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/rides/\(id.uuidString)/summary") }
    public static func rideGeometry(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/rides/\(id.uuidString)/geometry") }
    public static func updateRide(id: UUID, _ body: RidePatch) throws -> Endpoint { try .json(.patch, "/rides/\(id.uuidString)", body: body) }
    public static func deleteRide(id: UUID) -> Endpoint { Endpoint(method: .delete, path: "/rides/\(id.uuidString)") }
    public static func rideExport(id: UUID, format: RideExportFormat) -> Endpoint {
        Endpoint(method: .get, path: "/rides/\(id.uuidString)/export", query: [QueryItem("format", format.rawValue)])
    }

    // MARK: Journal
    public static func adventures(limit: Int?, cursor: String?) -> Endpoint {
        Endpoint(method: .get, path: "/journal/adventures", query: pagination(limit: limit, cursor: cursor))
    }
    public static func journalStats() -> Endpoint { Endpoint(method: .get, path: "/journal/stats") }

    // MARK: Discoveries
    public static func discoveries(near: Coordinate, radiusMeters: Double, category: DiscoveryCategory?, limit: Int?, cursor: String?) -> Endpoint {
        var query = [
            QueryItem("latitude", format(near.latitude)), QueryItem("longitude", format(near.longitude)),
            QueryItem("radiusMeters", format(radiusMeters)),
        ]
        if let category = category { query.append(QueryItem("category", category.rawValue)) }
        query.append(contentsOf: pagination(limit: limit, cursor: cursor))
        return Endpoint(method: .get, path: "/discoveries", query: query)
    }
    public static func discovery(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/discoveries/\(id.uuidString)") }
    public static func myDiscoveries(limit: Int?, cursor: String?) -> Endpoint {
        Endpoint(method: .get, path: "/discoveries/mine", query: pagination(limit: limit, cursor: cursor))
    }
    public static func updateUserDiscovery(id: UUID, _ body: UserDiscoveryIn) throws -> Endpoint {
        try .json(.put, "/discoveries/\(id.uuidString)/user", body: body)
    }
    public static func createDiscovery(_ body: DiscoveryCreate) throws -> Endpoint { try .json(.post, "/discoveries", body: body) }

    // MARK: Social
    public static func searchUsers(query: String, limit: Int = 10) -> Endpoint {
        Endpoint(method: .get, path: "/users/search", query: [QueryItem("q", query), QueryItem("limit", String(limit))])
    }
    public static func storyArcs() -> Endpoint { Endpoint(method: .get, path: "/quests/story") }
    public static func weekNotice() -> Endpoint { Endpoint(method: .get, path: "/quests/week") }
    public static func runes() -> Endpoint { Endpoint(method: .get, path: "/runes") }
    public static func raiseRune(id: String) -> Endpoint { Endpoint(method: .post, path: "/runes/\(id)/rank") }
    public static func inscribe(_ body: InscribeRequest) throws -> Endpoint { try .json(.put, "/runes/inscribed", body: body) }
    public static func runeCuts() -> Endpoint { Endpoint(method: .get, path: "/runes/cuts") }
    public static func deeds() -> Endpoint { Endpoint(method: .get, path: "/character/deeds") }
    public static func runeRide(_ body: RuneRideRequest) throws -> Endpoint { try .json(.post, "/routes/rune", body: body, timeout: 60) }
    public static func friends() -> Endpoint { Endpoint(method: .get, path: "/friends") }
    public static func friendRequests() -> Endpoint { Endpoint(method: .get, path: "/friends/requests") }
    public static func sendFriendRequest(userId: UUID) throws -> Endpoint {
        try .json(.post, "/friends/requests", body: FriendRequestCreate(userId: userId))
    }
    public static func acceptFriendRequest(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/friends/requests/\(id.uuidString)/accept") }
    public static func declineFriendRequest(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/friends/requests/\(id.uuidString)/decline") }
    public static func removeFriend(userId: UUID) -> Endpoint { Endpoint(method: .delete, path: "/friends/\(userId.uuidString)") }
    public static func blockUser(userId: UUID) -> Endpoint { Endpoint(method: .post, path: "/friends/\(userId.uuidString)/block") }
    public static func unblockUser(userId: UUID) -> Endpoint { Endpoint(method: .delete, path: "/friends/\(userId.uuidString)/block") }
    public static func blockedUsers() -> Endpoint { Endpoint(method: .get, path: "/friends/blocked") }
    public static func report(userId: UUID, _ body: PlayerReport) throws -> Endpoint { try .json(.post, "/users/\(userId.uuidString)/report", body: body) }
    public static func feed(limit: Int?, cursor: String?) -> Endpoint {
        Endpoint(method: .get, path: "/feed", query: pagination(limit: limit, cursor: cursor))
    }

    // MARK: Parties
    public static func createParty(_ body: PartyCreate) throws -> Endpoint { try .json(.post, "/parties", body: body) }
    public static func parties() -> Endpoint { Endpoint(method: .get, path: "/parties") }
    public static func party(id: UUID) -> Endpoint { Endpoint(method: .get, path: "/parties/\(id.uuidString)") }
    public static func inviteToParty(id: UUID, userId: UUID) throws -> Endpoint {
        try .json(.post, "/parties/\(id.uuidString)/invite", body: PartyInvite(userId: userId))
    }
    public static func acceptParty(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/parties/\(id.uuidString)/accept") }
    public static func leaveParty(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/parties/\(id.uuidString)/leave") }
    public static func readyParty(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/parties/\(id.uuidString)/ready") }
    public static func startParty(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/parties/\(id.uuidString)/start") }
    public static func cancelParty(id: UUID) -> Endpoint { Endpoint(method: .post, path: "/parties/\(id.uuidString)/cancel") }

    // MARK: Integrations
    public static func stravaStatus() -> Endpoint { Endpoint(method: .get, path: "/integrations/strava") }
    public static func stravaAuthorize() -> Endpoint { Endpoint(method: .get, path: "/integrations/strava/authorize") }
    public static func stravaCallback(code: String) throws -> Endpoint {
        try .json(.post, "/integrations/strava/callback", body: StravaCallbackRequest(code: code))
    }
    public static func stravaDisconnect() -> Endpoint { Endpoint(method: .delete, path: "/integrations/strava") }
    public static func stravaUpload(rideId: UUID) -> Endpoint { Endpoint(method: .post, path: "/integrations/strava/upload/\(rideId.uuidString)") }

    // MARK: Devices & meta
    public static func registerDevice(_ body: DeviceRegistration) throws -> Endpoint { try .json(.put, "/devices", body: body) }
    public static func unregisterDevice(token: String) -> Endpoint {
        let escaped = token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token
        return Endpoint(method: .delete, path: "/devices/\(escaped)")
    }
    public static func config() -> Endpoint { Endpoint(method: .get, path: "/config") }
    public static func health() -> Endpoint { Endpoint(method: .get, path: "/health", requiresAuth: false) }

    // MARK: Helpers

    static func pagination(limit: Int?, cursor: String?) -> [QueryItem] {
        var items: [QueryItem] = []
        if let limit = limit { items.append(QueryItem("limit", String(limit))) }
        if let cursor = cursor { items.append(QueryItem("cursor", cursor)) }
        return items
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(value)
    }
}
