import Foundation

/// How far to ride inside a place rather than through it ("20-30 km around the park").
public struct PlanAround: Codable, Hashable, Sendable {
    public var km: Double?
    /// The far end of a range; nil when one distance was named.
    public var kmMax: Double?
    public var laps: Int?
    public var outline: [Coordinate]?

    public init(km: Double? = nil, kmMax: Double? = nil, laps: Int? = nil, outline: [Coordinate]? = nil) {
        self.km = km
        self.kmMax = kmMax
        self.laps = laps
        self.outline = outline
    }
}

/// A place on a plan's map: tapped, found by name, or an objective of a quest.
public struct PlanPin: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var latitude: Double
    public var longitude: Double
    public var name: String?
    /// A quest's objective. It stays whatever the rider says, or the quest cannot be done.
    public var quest: Bool
    public var radiusMeters: Double?
    /// Set when the place is to be ridden round.
    public var around: PlanAround?
    /// Set when it is a path or a river to ride along. Kept for the server, never read here.
    public var follow: JSONValue?
    /// What it is on OpenStreetMap, which is how the server finds its edge.
    public var osm: String?

    public init(id: String = String(UUID().uuidString.prefix(8)).lowercased(), coordinate: Coordinate, name: String? = nil, quest: Bool = false, radiusMeters: Double? = nil) {
        self.id = id
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.name = name
        self.quest = quest
        self.radiusMeters = radiusMeters
    }

    public var coordinate: Coordinate {
        get { Coordinate(latitude: latitude, longitude: longitude) }
        set { latitude = newValue.latitude; longitude = newValue.longitude }
    }
}

/// Some places of a kind, whichever suit the ride ("2 nice cafés").
public struct PlanStopWish: Codable, Hashable, Sendable {
    public var kind: String
    public var count: Int
    public var nice: Bool
    /// What it should have, as the rider put it ("pizza").
    public var like: String?
    /// Where on the ride it goes. The server's own, sent back as it came so that changing
    /// something else does not lose it.
    public var at: JSONValue?
    /// `at` in words: "after Richmond Park".
    public var says: String?

    public init(kind: String, count: Int = 1, nice: Bool = false, like: String? = nil, at: JSONValue? = nil, says: String? = nil) {
        self.kind = kind
        self.count = count
        self.nice = nice
        self.like = like
        self.at = at
        self.says = says
    }
}

/// How much of the ride should be each kind of way, as a share of it. Nil is "any".
public struct PlanSurface: Codable, Hashable, Sendable {
    public var road: Double?
    public var bikeLanes: Double?
    public var gravel: Double?
    public var offroad: Double?

    public init(road: Double? = nil, bikeLanes: Double? = nil, gravel: Double? = nil, offroad: Double? = nil) {
        self.road = road
        self.bikeLanes = bikeLanes
        self.gravel = gravel
        self.offroad = offroad
    }

    public var isAny: Bool { self == PlanSurface() }
}

/// A road or place to stay off.
public struct PlanAvoided: Codable, Hashable, Sendable {
    public var name: String
    public var points: [Coordinate]
    public var around: PlanPin?
    public var radiusMeters: Double?

    public init(name: String, points: [Coordinate] = [], around: PlanPin? = nil, radiusMeters: Double? = nil) {
        self.name = name
        self.points = points
        self.around = around
        self.radiusMeters = radiusMeters
    }
}

/// All a rider wants from a ride. Everything but `here` is optional, and unset stays
/// unset: the rider's profile and the roads decide it, and the options say what came out.
public struct PlanState: Codable, Hashable, Sendable {
    /// Where the rider is. The ride starts here when `start` says nothing else.
    public var here: Coordinate
    public var activity: Activity?
    public var bikeId: UUID?
    public var start: PlanPin?
    public var destination: PlanPin?
    public var checkpoints: [PlanPin]
    public var distanceKm: Double?
    /// The ends of "20 to 30 km", "at most 40", "at least 25"; `distanceKm` is what is aimed for.
    public var distanceMinKm: Double?
    public var distanceMaxKm: Double?
    /// Set when the length was asked for as a time.
    public var minutes: Double?
    public var loop: Bool?
    public var surface: PlanSurface
    public var stops: [PlanStopWish]
    public var refusedStops: [String]
    public var quiet: Double?
    public var hills: Double?
    public var scenic: Double?
    public var avoid: [PlanAvoided]
    /// The creature the ride is for: it has to be defeated, not only reached.
    public var quarryId: UUID?

    public init(
        here: Coordinate, activity: Activity? = nil, bikeId: UUID? = nil, start: PlanPin? = nil, destination: PlanPin? = nil,
        checkpoints: [PlanPin] = [], distanceKm: Double? = nil, loop: Bool? = nil, surface: PlanSurface = PlanSurface(),
        stops: [PlanStopWish] = [], refusedStops: [String] = [], quiet: Double? = nil, hills: Double? = nil, scenic: Double? = nil,
        avoid: [PlanAvoided] = [], quarryId: UUID? = nil
    ) {
        self.here = here
        self.activity = activity
        self.bikeId = bikeId
        self.start = start
        self.destination = destination
        self.checkpoints = checkpoints
        self.distanceKm = distanceKm
        self.loop = loop
        self.surface = surface
        self.stops = stops
        self.refusedStops = refusedStops
        self.quiet = quiet
        self.hills = hills
        self.scenic = scenic
        self.avoid = avoid
        self.quarryId = quarryId
    }

    /// Said, or else a ride with somewhere to go goes there and any other comes home.
    public var isLoop: Bool { loop ?? (destination == nil) }

    /// One distance, or any: whatever range, limit or time was asked for before is gone.
    public mutating func setDistance(_ km: Double?) {
        (distanceKm, distanceMinKm, distanceMaxKm, minutes) = (km, nil, nil, nil)
    }

    public var begins: Coordinate { start?.coordinate ?? here }

    /// The fields that differ from `other`, as `PATCH /plans/{id}` takes them: what is
    /// now unset is sent as null, which clears it.
    public func changes(from other: PlanState) throws -> [String: JSONValue] {
        let (mine, theirs) = (try Self.fields(self), try Self.fields(other))
        var changes: [String: JSONValue] = [:]
        for key in Set(mine.keys).union(theirs.keys) where mine[key] != theirs[key] { changes[key] = mine[key] ?? .null }
        return changes
    }

    /// This plan with `changes` made to it; null clears a field.
    public func applying(_ changes: [String: JSONValue]) throws -> PlanState {
        var fields = try Self.fields(self)
        for (key, value) in changes { fields[key] = value.isNull ? nil : value }
        return try JSONDecoder().decode(PlanState.self, from: JSONEncoder().encode(fields))
    }

    private static func fields(_ state: PlanState) throws -> [String: JSONValue] {
        try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(state))
    }
}

/// A place the rider named that could be several, or none that can be found.
public struct PlanQuestion: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// `start`, `destination` or `checkpoint`.
    public var slot: String
    public var said: String
    public var text: String
    public var options: [PlanPin]
    public var position: Int?

    public init(id: String, slot: String, said: String, text: String, options: [PlanPin] = [], position: Int? = nil) {
        self.id = id
        self.slot = slot
        self.said = said
        self.text = text
        self.options = options
        self.position = position
    }
}

/// How an option did on one thing that was asked: "31 km of 30".
public struct PlanCheck: Codable, Hashable, Sendable {
    public var kind: String
    public var met: Bool
    public var text: String
    /// Why it is not as asked, when that is known.
    public var why: String?

    public init(kind: String, met: Bool, text: String, why: String? = nil) {
        self.kind = kind
        self.met = met
        self.text = text
        self.why = why
    }
}

public struct PlanOption: Codable, Hashable, Identifiable, Sendable {
    public var route: RouteOption
    public var name: String
    public var checks: [PlanCheck]
    /// What it rides on, as shares of the way: `road`, `bikeLanes`, `gravel`, `offroad`.
    public var shares: [String: Double]
    /// The new tiles it goes through; with a creature or a quest that wants tiles, those that count.
    public var newTiles: [String]?

    public var id: UUID { route.id }

    /// The checks with whatever fell short first: that is what a rider has to know.
    public var shortfallsFirst: [PlanCheck] { checks.filter { !$0.met } + checks.filter(\.met) }

    /// Whether tiles are part of what this ride is for.
    public var isForTiles: Bool { newTiles?.isEmpty == false && checks.contains { $0.kind == "task" } }

    public init(route: RouteOption, name: String, checks: [PlanCheck] = [], shares: [String: Double] = [:], newTiles: [String]? = nil) {
        self.route = route
        self.name = name
        self.checks = checks
        self.shares = shares
        self.newTiles = newTiles
    }
}

public struct PlanMessage: Codable, Hashable, Sendable {
    /// `rider` or `pathfinder`.
    public var role: String
    public var text: String

    public init(role: String, text: String) {
        self.role = role
        self.text = text
    }

    public var isRider: Bool { role == "rider" }
}

/// A ride being planned with the Pathfinder (`/plans`).
public struct RidePlan: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var questId: UUID?
    public var state: PlanState
    public var questions: [PlanQuestion]
    public var messages: [PlanMessage]
    public var options: [PlanOption]
    public var selectedRouteId: UUID?
    public var canUndo: Bool
    public var updatedAt: Date

    public init(
        id: UUID, questId: UUID? = nil, state: PlanState, questions: [PlanQuestion] = [], messages: [PlanMessage] = [],
        options: [PlanOption] = [], selectedRouteId: UUID? = nil, canUndo: Bool = false, updatedAt: Date = Date()
    ) {
        self.id = id
        self.questId = questId
        self.state = state
        self.questions = questions
        self.messages = messages
        self.options = options
        self.selectedRouteId = selectedRouteId
        self.canUndo = canUndo
        self.updatedAt = updatedAt
    }

    public var selected: PlanOption? { options.first { $0.id == selectedRouteId } ?? options.first }
}

/// `POST /plans`: any of a sentence, places, a distance, a surface, a quest, or nothing.
public struct PlanCreateRequest: Codable, Hashable, Sendable {
    public var state: PlanState
    public var text: String?
    public var questId: UUID?

    public init(state: PlanState, text: String? = nil, questId: UUID? = nil) {
        self.state = state
        self.text = text
        self.questId = questId
    }
}

public struct PlanChangeRequest: Codable, Hashable, Sendable {
    public var changes: [String: JSONValue]
    public var selectedRouteId: UUID?

    public init(changes: [String: JSONValue], selectedRouteId: UUID? = nil) {
        self.changes = changes
        self.selectedRouteId = selectedRouteId
    }
}

public struct PlanMessageRequest: Codable, Hashable, Sendable {
    public var text: String
    /// The ride on screen: what "it" is in "make it shorter".
    public var selectedRouteId: UUID?
    public var here: Coordinate?

    public init(text: String, selectedRouteId: UUID? = nil, here: Coordinate? = nil) {
        self.text = text
        self.selectedRouteId = selectedRouteId
        self.here = here
    }
}

/// One of a question's options, or a place tapped on the map; neither leaves the place out.
public struct PlanAnswerRequest: Codable, Hashable, Sendable {
    public var questionId: String
    public var optionId: String?
    public var place: Coordinate?

    public init(questionId: String, optionId: String? = nil, place: Coordinate? = nil) {
        self.questionId = questionId
        self.optionId = optionId
        self.place = place
    }
}

public struct PlanSelectRequest: Codable, Hashable, Sendable {
    public var routeId: UUID

    public init(routeId: UUID) { self.routeId = routeId }
}
