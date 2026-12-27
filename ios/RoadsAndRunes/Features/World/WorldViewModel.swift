import Foundation
import MapKit
import Observation
import RoadsAndRunesArt
import RoadsAndRunesCore
import UIKit

/// The World as a maps-app home: fog of war and discoveries from the server,
/// plus place search, tapped base-map POIs and dropped pins. Quests live on
/// the Quests tab.
@MainActor
@Observable
final class WorldViewModel {
    private(set) var snapshot: WorldSnapshot?
    private(set) var cells: [CellRender] = []
    var center: Coordinate?
    var camera: MapCamera?
    private(set) var visibleBox: BoundingBox?

    var selectedPlace: Place?
    /// A chest, piece or monster the rider tapped; the card says what it wants.
    var selectedObject: WorldObject? {
        didSet { if selectedObject?.id != oldValue?.id { readGround(round: selectedObject) } }
    }
    /// How much of the ground round the selected creature is new to the player, for its card.
    private(set) var groundRound: GroundRound?

    struct GroundRound: Equatable {
        let objectId: UUID
        let unread: Int
        let of: Int
        var tiles: [MapTile] = []
    }
    private(set) var results: [Place] = []
    private(set) var resultsTitle: String?
    private(set) var activeShortcut: PlaceShortcut?
    private(set) var isSearching = false
    var error: String?
    /// The chest or piece being opened right now, while the server is asked.
    private(set) var claiming: UUID?
    /// Why it would not open, said on its card.
    var claimError: String?
    /// What was just opened or picked up, for a few seconds.
    private(set) var recentClaim: WorldObject?
    /// The quest that opening it finished, if it finished one.
    private(set) var recentQuestTitle: String?
    /// A second line for the claim: where the piece's set stands, or that it is whole.
    private(set) var recentClaimDetail: String?
    /// The quest whose marker was tapped, to be opened where quests live.
    var openedQuestMarker: UUID?
    /// The legend whose mark was tapped (0.8.0): its page opens.
    var openedLegend: Legend?
    private var claimToast: Task<Void, Never>?
    /// What has already been pointed out for being within reach, so its card opens once.
    private var announced: Set<UUID> = []

    let search = PlaceSearch()

    private let container: AppContainer
    private var lastLoadedCenter: Coordinate?
    private let fogGrid: FogGrid

    init(container: AppContainer) {
        self.container = container
        self.fogGrid = FogGrid(indexing: container.cellIndexing)
    }

    var units: Units { container.session.units }
    var position: Coordinate? { container.location.lastFix?.coordinate }

    // MARK: Server world (fog + discoveries)

    /// The world could not be fetched, and nothing has come since.
    private(set) var worldFailed = false
    @ObservationIgnored private var isLoadingWorld = false
    /// Asked for while another answer was on its way: fetched after it, and only the last one.
    @ObservationIgnored private var waiting: (coordinate: Coordinate, force: Bool)?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var askAgainAt = Date.distantPast
    @ObservationIgnored var now: () -> Date = Date.init

    /// Seconds to leave a server that is not answering alone: every drag of the map used to ask again.
    static func pause(after failures: Int) -> TimeInterval { min(120, 5 * pow(2, Double(max(0, failures - 1)))) }

    func load(around coordinate: Coordinate, force: Bool = false) async {
        // The map behind a ride is not looked at; it is read again when the ride ends.
        if !force, container.rideRecorder.isActive || now() < askAgainAt { return }
        // Side by side: somewhere new, what is out there can take the server ten seconds.
        async let objects: Void = loadObjects(force: force)
        await loadWorld(around: coordinate, force: force)
        await objects
    }

    private func loadWorld(around coordinate: Coordinate, force: Bool) async {
        guard needsWorld(around: coordinate, force: force) else { return }
        guard !isLoadingWorld else {
            waiting = (coordinate, force || waiting?.force == true)
            return
        }
        isLoadingWorld = true
        await fetchWorld(around: coordinate)
        while let next = waiting {
            waiting = nil
            if needsWorld(around: next.coordinate, force: next.force) { await fetchWorld(around: next.coordinate) }
        }
        isLoadingWorld = false
    }

    /// "Try again" on the map.
    func retry() async {
        guard let here = center ?? position else { return }
        await load(around: here, force: true)
    }

    private func needsWorld(around coordinate: Coordinate, force: Bool) -> Bool {
        if force { return true }
        if let last = lastLoadedCenter, GeoMath.distance(last, coordinate) < 1000 { return false }
        return now() >= askAgainAt
    }

    private func fetchWorld(around coordinate: Coordinate) async {
        do {
            let world = try await container.api.world(center: coordinate, radiusMeters: 6000)
            snapshot = world
            lastLoadedCenter = coordinate
            rebuildCells()
            container.rideRecorder.setKnownCells(Set(world.cells.filter { $0.state == .visited || $0.state == .explored }.map(\.h3)))
            error = nil
            failures = 0
            askAgainAt = .distantPast
            worldFailed = false
        } catch {
            self.error = error.localizedDescription
            failures += 1
            askAgainAt = now().addingTimeInterval(Self.pause(after: failures))
            worldFailed = true
        }
    }

    /// Merges the server's cells with what the current ride has uncovered so the fog clears live.
    /// With the fog switched off on the server, a ride must not paint hexes either:
    /// they were a readout nobody could act on, so the map is plain until they are a game.
    func rebuildCells() {
        guard !container.rideRecorder.isActive else { return }
        readTiles()
        // The fog as ink (0.7.0, `ink_fog`): the hexagons give way to one wash.
        if drawsInk {
            cells = []
            Task { await loadInk() }
            return
        }
        inkWash = []
        board = nil
        guard let snapshot, snapshot.isEnabled(FeatureFlag.fogOfWar) else {
            cells = []
            return
        }
        cells = fogGrid.render(serverCells: snapshot.cells, localStates: container.rideRecorder.localCellStates)
    }

    // MARK: The fog as ink (0.7.0)

    private(set) var inkWash: [[Coordinate]] = []
    /// Where the nearest unread ground is, for the frontier chevron.
    private(set) var frontier: Coordinate?
    private(set) var cuts: [RuneCutInfo] = []
    private var inkCentre: Coordinate?

    /// What the server has said is explored round `inkCentre`, and what of it is drawn.
    private var inkRead: Set<String> = []
    private var inkDrawn: Set<String>?
    private var inkSkin: Skin?
    /// Tabletop draws the explored cells as raised tiles; the others only need their outline.
    private(set) var board: Set<String>?
    private var readingInk = false

    private var drawsInk: Bool {
        container.session.isEnabled("ink_fog") || (SkinStore.isOffered && container.mapPreferences.showFog)
    }

    private func loadInk() async {
        guard let here = center ?? position else { return }
        if inkCentre.map({ GeoMath.distance($0, here) > 8000 }) ?? true {
            let dLat = 25_000 / 111_195.0, dLon = 25_000 / (111_195.0 * max(0.2, cos(here.latitude * .pi / 180)))
            let box = BoundingBox(minLat: here.latitude - dLat, minLon: here.longitude - dLon,
                                  maxLat: here.latitude + dLat, maxLon: here.longitude + dLon)
            guard !readingInk else { return }
            readingInk = true
            defer { readingInk = false }
            guard let read = try? await container.api.exploration(in: box) else { return }
            inkCentre = here
            inkRead = Set(read.cells.map(\.h3))
        }
        // Switched off while the server was answering.
        guard drawsInk, let inkCentre else { return }
        let cellsRead = inkRead.union(container.rideRecorder.localCellStates.keys)
        let skin = Skin.current
        guard cellsRead != inkDrawn || skin != inkSkin || inkWash.isEmpty else { return }
        inkDrawn = cellsRead
        inkSkin = skin
        board = skin == .tabletop ? cellsRead : nil
        // Far wider than any map shows, so its edge is never seen however far out one zooms.
        let sheet = BoundingBox(minLat: max(-84, inkCentre.latitude - 8), minLon: inkCentre.longitude - 12,
                                maxLat: min(84, inkCentre.latitude + 8), maxLon: inkCentre.longitude + 12)
        inkWash = InkFog.wash(bounds: sheet, outlines: container.cellIndexing.outlines(of: Array(cellsRead)),
                              passes: skin == .tabletop ? 0 : 2)
        if let position {
            frontier = InkFog.nearestUnread(from: position, read: cellsRead, indexing: container.cellIndexing)
        }
        if cuts.isEmpty { cuts = (try? await container.api.runeCuts()) ?? [] }
    }

    /// Where rune rides were made: "Raido rune ride, by the pond".
    /// What to do next, for the card under the map (NextUp).
    var nextUp: NextUp {
        NextUp.choose(character: container.session.character, objects: worldObjects, position: position, legend: legend,
                      inReach: isWithinReach)
    }

    // MARK: Legends and lairs (0.8.0)

    /// The legend awake, from `/legends`.
    var legend: Legend? { container.legends.awake }

    /// The lairs on the map, with every mark on: a kind of their own, never among the things to pass or fight.
    var lairs: [WorldObject] {
        guard showsEverything else { return [] }
        let known = Dictionary((placedObjects + (snapshot?.worldObjects ?? [])).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return known.values.filter { $0.isLair && $0.status == .spawned }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Each lair's seven tiles, outlined, the visited ones filled.
    var lairTiles: [LairTile] {
        let resolution = container.session.config?.h3Resolution ?? ExplorationDefaults.h3Resolution
        return lairs.flatMap { $0.lair?.tiles(indexing: container.cellIndexing, resolution: resolution) ?? [] }
    }

    /// The legend as somewhere to go: the planner plans to it, and the journey is for it.
    static func place(for legend: Legend) -> Place {
        Place(id: "legend-\(legend.id.uuidString)", name: legend.name, category: legend.anchorName, address: nil, mark: .of(legend),
              coordinate: legend.coordinate, source: .quarry(legend.id))
    }

    /// A rune shape the player rode, said when its mark is tapped; it clears itself.
    private(set) var cutNote: String?

    func showCut(_ title: String) {
        cutNote = title
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if cutNote == title { cutNote = nil }
        }
    }

    /// The rune shapes ridden, drawn smaller than a rune stone to pick up so the
    /// two are not mistaken for each other.
    var cutMarkers: [MapMarker] {
        guard showsEverything else { return [] }
        return cuts.map { cut in
            MapMarker(id: "cut-\(cut.id)", coordinate: cut.coordinate, kind: .poi,
                      title: cut.placeName.map { "\(cut.name) rune ride, by \($0)" } ?? "\(cut.name) rune ride",
                      mark: .rune(cut.runeId))
        }
    }

    /// Takes the map to the nearest unread ground.
    func goToFrontier() {
        guard let frontier else { return }
        camera = MapCamera(center: frontier, zoom: 15)
    }

    /// The bearing from here to the nearest unread ground, in degrees, for the chevron.
    var frontierBearing: Double? {
        guard showsEverything, let frontier, let position else { return nil }
        return GeoMath.bearing(from: position, to: frontier)
    }

    func regionChanged(_ box: BoundingBox) {
        visibleBox = box
        search.focus(on: box)
    }

    // MARK: Markers

    /// Quests, chests and creatures are the map; the rest is asked for (0.11.0).
    private var showsEverything: Bool { container.mapPreferences.showEverything }

    /// What is drawn of what is out there: a rune stone only once it can be picked up,
    /// unless every mark is on or a quest in hand asks for some.
    private var shownObjects: [WorldObject] {
        let all = worldObjects
        let gathering = (snapshot?.questMarkers ?? []).contains { $0.questType == "COLLECT" && ($0.status == .accepted || $0.status == .active) }
        return showsEverything || gathering ? all : all.filter { $0.kind != .collectable || isWithinReach($0) }
    }

    var markers: [MapMarker] {
        // A chest sits on the place it is anchored to. Two markers on one spot meant the
        // tap went to whichever the map picked, and the "?" often won.
        let objects = shownObjects
        var out: [MapMarker] = mysteries
            .filter { place in !objects.contains { GeoMath.distance($0.coordinate, place.coordinate) < 5 } }
            .map { MapMarker(id: "discovery-\($0.id.uuidString)", coordinate: $0.coordinate, kind: .discovery, title: $0.name) }
        out += results.filter { $0.id != selectedPlace?.id }.map {
            MapMarker(id: "result-\($0.id)", coordinate: $0.coordinate, kind: .result, title: $0.name)
        }
        if let selectedPlace {
            out.append(MapMarker(id: "place-\(selectedPlace.id)", coordinate: selectedPlace.coordinate, kind: .place, title: selectedPlace.name))
        }
        // Where the quests in hand go: sent by the server all along, and never drawn.
        out += (snapshot?.questMarkers ?? []).map { marker in
            MapMarker(
                id: "quest-\(marker.questId.uuidString)", coordinate: marker.coordinate,
                kind: marker.status == .active || marker.status == .accepted ? .questActive : .quest, title: marker.title
            )
        }
        out += objects.map { object in
            MapMarker(
                id: "object-\(object.id.uuidString)", coordinate: object.coordinate, kind: Self.markerKind(for: object),
                title: object.shownName, inReach: isWithinReach(object), mark: .of(object)
            )
        }
        // A lair's middle, and the legend awake, larger than anything else (0.8.0).
        out += lairs.map { lair in
            MapMarker(id: "object-\(lair.id.uuidString)", coordinate: lair.coordinate, kind: .lair, title: lair.shownName, mark: .lair)
        }
        if let legend {
            out.append(MapMarker(id: "legend-\(legend.id.uuidString)", coordinate: legend.coordinate, kind: .legend, title: legend.name,
                                 mark: .of(legend)))
        }
        return out
    }

    // MARK: Reaching for it

    /// Close enough to open it or pick it up from where the player is standing.
    func isWithinReach(_ object: WorldObject) -> Bool {
        guard let here = position else { return false }
        return object.isWithinReach(of: here)
    }

    /// The ring drawn round the player: how far they can reach, shown once there is
    /// something near enough to walk up to.
    static let reachRingWithinMeters = 300.0
    var reach: MapReach? {
        guard let here = position else { return nil }
        let near = shownObjects.filter { $0.reachMeters != nil && GeoMath.distance(here, $0.coordinate) <= Self.reachRingWithinMeters }
        guard let meters = near.compactMap(\.reachMeters).max() else { return nil }
        return MapReach(center: here, meters: meters)
    }

    /// Walking up to a chest should not need the player to find its marker with a
    /// thumb: the first time one comes within reach, its card opens.
    /// Returns whether it opened one.
    @discardableResult
    func noticeReach() -> Bool {
        guard let here = position else { return false }
        let within = worldObjects.filter { $0.isWithinReach(of: here) }
        announced.formIntersection(within.map(\.id))
        guard selectedObject == nil, selectedPlace == nil, resultsTitle == nil, claiming == nil else { return false }
        guard let nearest = within.filter({ !announced.contains($0.id) }).min(by: { GeoMath.distance(here, $0.coordinate) < GeoMath.distance(here, $1.coordinate) }) else { return false }
        announced.insert(nearest.id)
        claimError = nil
        selectedObject = nearest
        return true
    }

    /// Open the chest, or pick the piece up. The server has the last word on whether
    /// the player is close enough; what it says when they are not goes on the card.
    func claim(_ object: WorldObject) async {
        guard claiming == nil else { return }
        guard let fix = container.location.lastFix else {
            claimError = "Can't find your location yet. Try again in a moment."
            return
        }
        claiming = object.id
        claimError = nil
        defer { claiming = nil }
        do {
            let result = try await container.api.claimWorldObject(
                id: object.id,
                WorldObjectClaimRequest(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude, horizontalAccuracyMeters: fix.horizontalAccuracy)
            )
            take(result.object)
            selectedObject = nil
            var detail = result.setCompleted.map { "\($0.name) complete · \(LoreCopy.earned($0.bonusAC))" } ?? result.object.setStanding?.line
            // What the chest held besides coins (0.7.2).
            if let found = result.itemFound { detail = [detail, Self.findLine(found)].compactMap { $0 }.joined(separator: " · ") }
            show(claimed: result.object, quest: result.questCompleted?.title, detail: detail, find: result.itemFound)
            // Opened mid-journey: the wrist shows the find in its overlay too.
            if container.rideRecorder.isActive, let found = result.itemFound {
                container.watch.send(objectiveCompleted: .found(name: found.name, icon: found.icon, rarity: found.rarity,
                                                                       detail: found.soldOnTheSpot ? "Sold: your bag was full" : nil))
            }
            container.analytics.track(.worldObjectClaimed, properties: ["kind": object.kind.rawValue, "name": object.name, "method": "TAP"])
            await container.session.refreshCharacter()
            if result.itemFound != nil { await container.session.refreshInventory() }
        } catch let error as APIError where error.errorCode == APIErrorCode.objectGone {
            // Already opened, on a ride or another phone: it should not still be on the map.
            var gone = object
            gone.status = .claimed
            take(gone)
            claimError = error.localizedDescription
        } catch {
            claimError = error.localizedDescription
        }
    }

    /// A lamp (docs/COMBAT.md): a creature comes to the nearest named place within
    /// 250 m of the spot, and the coins go only if one comes.
    static let lampCost = 50
    private(set) var leavingLamp = false
    var lampError: String?
    /// What the server says a lamp would do at the open place, asked before any
    /// coins are spent; nil while asking, or on a server without the check.
    private(set) var lampCheck: LampCheck?

    /// Ask, for free, whether a lamp at this place would bring a creature and where.
    func checkLamp(at place: Place) async {
        lampCheck = nil
        lampCheck = try? await container.api.lampCheck(at: place.coordinate)
    }

    func leaveLamp(at place: Place) async {
        guard !leavingLamp else { return }
        leavingLamp = true
        lampError = nil
        defer { leavingLamp = false }
        do {
            let came = try await container.api.lure(at: place.coordinate)
            for object in came { take(object) }
            guard let first = came.first else {
                // An older server could take nothing and place nothing; say so.
                lampError = "No creature came this time, so no coins were spent."
                return
            }
            selectedPlace = nil
            open(first)
            container.analytics.track(.worldObjectClaimed, properties: ["kind": "LAMP", "name": place.name, "method": "LAMP"])
            await container.session.refreshCharacter()
            // A lamp from the bag may have gone instead of coins.
            if lampCheck?.usesLampFromBag == true { await container.session.refreshInventory() }
        } catch {
            lampError = error.localizedDescription
        }
    }

    /// "Found: Candle Stub", or the line for a find a full bag could not hold.
    static func findLine(_ found: ItemFound) -> String {
        found.soldOnTheSpot
            ? "\(found.name) sold on the spot: your bag was full. \(LoreCopy.earned(found.soldFor ?? 0))"
            : "Found: \(found.name)"
    }

    /// The object as the server now has it replaces whatever the map was holding.
    private func take(_ object: WorldObject) {
        placedObjects.removeAll { $0.id == object.id }
        placedObjects.append(object)
    }

    private func show(claimed object: WorldObject, quest: String?, detail: String?, find: ItemFound? = nil) {
        recentClaim = object
        recentQuestTitle = quest
        recentClaimDetail = detail
        // Signature haptics at rest (0.8.0): a chest knocks and rattles; a Rare find shimmers after it.
        if object.kind == .chest {
            SignatureHapticsPlayer.shared.play(.chest)
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        if SignatureHaptic.forFind(rarity: find?.rarity) != nil {
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                SignatureHapticsPlayer.shared.play(find: find?.rarity)
            }
        }
        claimToast?.cancel()
        claimToast = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.recentClaim = nil
            self?.recentQuestTitle = nil
            self?.recentClaimDetail = nil
        }
    }

    /// Chests, pieces and monsters around the *player*. The map can be dragged
    /// anywhere; what is out there is placed around where the rider actually is, so
    /// it is asked for by position and not by whatever the map is showing.
    private(set) var placedObjects: [WorldObject] = []
    /// The server is being asked what is out there, and there is nothing to show yet.
    private(set) var isLooking = false
    private var objectsLoadedAt: Coordinate?
    @ObservationIgnored private var objectsAgainAt = Date.distantPast

    func loadObjects(force: Bool = false) async {
        guard let here = position else { return }
        // Not on the move behind a journey, which keeps its own world (0.9.2).
        if !force, container.rideRecorder.isActive { return }
        if !force, now() < objectsAgainAt { return }
        if !force, let last = objectsLoadedAt, GeoMath.distance(last, here) < 500 { return }
        objectsLoadedAt = here
        isLooking = worldObjects.isEmpty
        if let objects = try? await container.api.worldObjects(near: here, radiusMeters: 6000) {
            placedObjects = objects
            isLooking = lookAgain(ifNone: objects)
            container.nudges.note(objects: objects, around: here)
            // The last world loaded, for a ride started where there is no signal (0.7.2).
            let combat = container.session.config?.combat
            let sheet = container.session.character?.sheet
            try? container.worldCache.update { world in
                world.center = here
                world.radiusMeters = 6000
                world.objects = objects
                if let combat { world.combat = combat }
                if let sheet { world.sheet = sheet }
            }
            // Next up on the Watch (0.7.3).
            let known = worldObjects
            Task { await container.publishWatchIdle(objects: known, around: here) }
            // The bounty and how far, for the widgets (0.7.3).
            WidgetSnapshotWriter.shared.worldLoaded()
        } else {
            isLooking = false
            objectsLoadedAt = nil
            objectsAgainAt = now().addingTimeInterval(15)
        }
    }

    /// Somewhere nobody has played, the server is still putting things out when it first
    /// answers: it is asked again a few times, so that a new player's map is not left bare.
    @ObservationIgnored var lookAgainAfter: [Duration] = [.seconds(3), .seconds(6), .seconds(12)]
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private(set) var lookingAgain: Task<Void, Never>?

    private func lookAgain(ifNone objects: [WorldObject]) -> Bool {
        guard objects.isEmpty else { looks = 0; return false }
        guard looks < lookAgainAfter.count, !container.rideRecorder.isActive else { return false }
        let wait = lookAgainAfter[looks]
        looks += 1
        lookingAgain?.cancel()
        lookingAgain = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            guard !self.container.rideRecorder.isActive else { self.isLooking = false; return }
            await self.loadObjects(force: true)
        }
        return true
    }

    var worldObjects: [WorldObject] {
        let known = Dictionary((placedObjects + (snapshot?.worldObjects ?? [])).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return known.values.filter { $0.status == .spawned && !$0.isLair }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The "?" rings: only with every mark on, and never more than the nearest
    /// thirty, because a hundred of them is wallpaper, not mystery.
    static let mysteryLimit = 30
    var mysteries: [DiscoverySummary] {
        guard showsEverything, let all = snapshot?.discoveries else { return [] }
        guard all.count > Self.mysteryLimit, let here = center ?? position else { return all }
        return Array(all.sorted { GeoMath.distance(here, $0.coordinate) < GeoMath.distance(here, $1.coordinate) }.prefix(Self.mysteryLimit))
    }

    /// The nearest thing worth going out for, for the today strip.
    var nearestObject: (object: WorldObject, meters: Double)? {
        guard let here = position else { return nil }
        return worldObjects.map { ($0, GeoMath.distance(here, $0.coordinate)) }.min { $0.1 < $1.1 }.map { (object: $0.0, meters: $0.1) }
    }

    func open(_ object: WorldObject) {
        selectedPlace = nil
        claimError = nil
        selectedObject = object
        camera = MapCamera(center: object.coordinate)
    }

    static func markerKind(for object: WorldObject) -> MapMarker.Kind {
        if object.isBounty { return .bounty }
        switch object.kind {
        case .chest: return .chest
        case .collectable: return .collectable
        default: return .monster
        }
    }

    func tapMarker(_ marker: MapMarker) {
        if let legend, marker.id == "legend-\(legend.id.uuidString)" {
            selectedPlace = nil
            openedLegend = legend
        } else if let object = (worldObjects + lairs).first(where: { "object-\($0.id.uuidString)" == marker.id }) {
            selectedPlace = nil
            claimError = nil
            selectedObject = object
            camera = MapCamera(center: object.coordinate)
        } else if marker.id.hasPrefix("quest-"), let questId = UUID(uuidString: String(marker.id.dropFirst(6))) {
            openedQuestMarker = questId
        } else if marker.id.hasPrefix("cut-") {
            showCut("You rode \(marker.title).")
        } else if let place = results.first(where: { "result-\($0.id)" == marker.id }) {
            select(place, moveCamera: false)
        } else if let discovery = snapshot?.discoveries.first(where: { "discovery-\($0.id.uuidString)" == marker.id }) {
            select(Self.place(from: discovery), moveCamera: false)
        }
    }

    // MARK: Places

    func select(_ place: Place, moveCamera: Bool = true) {
        selectedObject = nil
        selectedPlace = place
        lampError = nil
        lampCheck = nil
        if moveCamera { camera = MapCamera(center: place.coordinate) }
        if place.address == nil { Task { await fillAddress(for: place) } }
    }

    /// A tap on a labelled place opens it; a tap on empty map closes the card.
    func tapMap(at coordinate: Coordinate, feature: MapFeature?) {
        if let feature {
            select(PlaceSearch.place(from: feature), moveCamera: false)
        } else {
            selectedPlace = nil
            selectedObject = nil
        }
    }

    func dropPin(at coordinate: Coordinate) {
        let pin = Place(
            id: String(format: "pin-%.5f,%.5f", coordinate.latitude, coordinate.longitude),
            name: "Dropped pin", category: nil, address: nil, mark: .pin,
            coordinate: coordinate, source: .pin
        )
        select(pin, moveCamera: false)
    }

    func closePlace() { selectedPlace = nil }
    func closeObject() {
        selectedObject = nil
        claimError = nil
    }

    /// A world object as somewhere to go: the planner takes a place.
    static func place(for object: WorldObject) -> Place {
        Place(
            id: "object-\(object.id.uuidString)", name: object.name, category: object.anchorName, address: nil,
            mark: Mark.of(object),
            coordinate: object.coordinate, source: object.kind == .monster ? .quarry(object.id) : .pin
        )
    }

    /// The part of the map the search bar and a creature's card leave free.
    private static var aboveTheCard: UIEdgeInsets {
        UIEdgeInsets(top: 150, left: 16, bottom: UIScreen.main.bounds.height * 0.52, right: 16)
    }

    /// The tiles to draw: those round the creature on its card, or with "Show tiles" all
    /// of them near the middle of the map. Tabletop's board shows them already.
    var tiles: [MapTile] {
        guard board == nil else { return [] }
        if let object = selectedObject { return groundRound?.objectId == object.id ? groundRound?.tiles ?? [] : [] }
        guard container.mapPreferences.showTiles else { return [] }
        return tilesNearby
    }

    private(set) var tilesNearby: [MapTile] = []

    func readTiles() {
        // Every new tile ridden through used to fetch four kilometres of them, for a map nobody sees.
        guard !container.rideRecorder.isActive else { return }
        guard container.mapPreferences.showTiles, let middle = lastLoadedCenter ?? center ?? position else {
            tilesNearby = []
            return
        }
        Task { [weak self] in
            guard let self, let tiles = await self.tiles(round: middle, within: 4000), self.container.mapPreferences.showTiles else { return }
            self.tilesNearby = tiles
        }
    }

    /// Every tile within reach of a point, new or explored. Asked of the server, since the
    /// World carries no tiles while the fog is off.
    private func tiles(round centre: Coordinate, within reach: Double) async -> [MapTile]? {
        let resolution = container.session.config?.h3Resolution ?? ExplorationDefaults.h3Resolution
        let dLat = reach / 111_195, dLon = reach / (111_195 * max(0.2, cos(centre.latitude * .pi / 180)))
        let box = BoundingBox(minLat: centre.latitude - dLat, minLon: centre.longitude - dLon,
                              maxLat: centre.latitude + dLat, maxLon: centre.longitude + dLon)
        guard let read = try? await container.api.exploration(in: box), read.h3Resolution == resolution else { return nil }
        let known = Set(read.cells.filter { $0.state == .visited || $0.state == .explored }.map(\.h3))
        return MapTiles.round(centre, within: reach, known: known.union(container.rideRecorder.localCellStates.keys),
                              resolution: resolution, indexing: container.cellIndexing)
    }

    /// New ground counts against a creature inside its ground: the card says how
    /// much of the ground round it is still unread. Asked of the server each time,
    /// whether or not the fog is drawn.
    private func readGround(round object: WorldObject?) {
        groundRound = nil
        guard let object, let monster = object.monster else { return }
        // A creature that falls to new tiles shows which they are: nobody can ride into
        // a tile they cannot see.
        let explore = monster.killMethods.first { $0.method == .explore }
        guard monster.foughtByEffort || explore != nil else { return }
        let reach = monster.foughtByEffort ? container.session.config?.combat?.groundMeters ?? 1000 : explore?.double("withinMeters") ?? 1500
        Task { [weak self] in
            guard let self, let tiles = await self.tiles(round: object.coordinate, within: reach),
                  !tiles.isEmpty, self.selectedObject?.id == object.id else { return }
            self.groundRound = GroundRound(objectId: object.id, unread: tiles.count { $0.standing == .new }, of: tiles.count, tiles: tiles)
            self.camera = MapCamera(fit: tiles.flatMap(\.outline), padding: Self.aboveTheCard)
        }
    }

    func locateMe() {
        guard let position else { return }
        camera = MapCamera(center: position, zoom: 15)
    }

    private func fillAddress(for place: Place) async {
        guard let address = await PlaceSearch.address(of: place.coordinate), selectedPlace?.id == place.id else { return }
        selectedPlace?.address = address
    }

    // MARK: Search

    func runShortcut(_ shortcut: PlaceShortcut) async {
        guard activeShortcut != shortcut else { return clearResults() }
        activeShortcut = shortcut
        await runSearch(shortcut.query, title: shortcut.title)
    }

    func submit(_ text: String) async {
        activeShortcut = nil
        await runSearch(text, title: "“\(text)”")
    }

    func pick(_ completion: MKLocalSearchCompletion) async {
        guard let place = try? await search.resolve(completion) else { return }
        clearResults()
        select(place)
    }

    func clearResults() {
        results = []
        resultsTitle = nil
        activeShortcut = nil
    }

    private func runSearch(_ text: String, title: String) async {
        selectedPlace = nil
        resultsTitle = title
        results = []
        isSearching = true
        defer { isSearching = false }
        let around = position ?? center
        let box = visibleBox ?? around.map {
            BoundingBox(minLat: $0.latitude - 0.02, minLon: $0.longitude - 0.035, maxLat: $0.latitude + 0.02, maxLon: $0.longitude + 0.035)
        }
        // MapKit can list the same place twice; list and marker ids must stay unique.
        var seen = Set<String>()
        let found = ((try? await search.search(text, in: box)) ?? []).filter { seen.insert($0.id).inserted }
        guard resultsTitle == title else { return }  // a newer search replaced this one
        if let origin = around {
            results = found.sorted { GeoMath.distance(origin, $0.coordinate) < GeoMath.distance(origin, $1.coordinate) }
        } else {
            results = found
        }
        if results.count >= 2 {
            camera = MapCamera(fit: results.prefix(12).map(\.coordinate), padding: UIEdgeInsets(top: 190, left: 50, bottom: 400, right: 50))
        } else if let first = results.first {
            camera = MapCamera(center: first.coordinate)
        }
    }

    static func place(from discovery: DiscoverySummary) -> Place {
        let kind = discovery.category == .unknown ? "Place" : discovery.category.rawValue.capitalized
        return Place(
            id: "discovery-\(discovery.id.uuidString)",
            name: discovery.name,
            category: "\(kind) · \(discovery.discoveredByUser ? "found" : "hidden place")",
            address: nil,
            mark: .place(discovery.category.rawValue),
            coordinate: discovery.coordinate,
            source: .discovery(discovery.id)
        )
    }
}
