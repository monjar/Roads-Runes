import Foundation
import Observation
import RoadsAndRunesCore
import UIKit

/// Local-first ride engine (spec §34–36, §71–72). The phone is the source of
/// truth during the ride; nothing here waits on the network.
@MainActor
@Observable
final class RideRecorder {
    // Published state
    var isActive = false
    private(set) var state: NavigationState = .ready
    private(set) var package: RoutePackage?
    private(set) var quest: Quest?
    private(set) var ride: Ride?
    private(set) var clientRideId = UUID()
    private(set) var stats = RideSnapshot()
    private(set) var progress: ProgressUpdate?
    /// Custom adventure name (spec §31); quest rides are named by the quest.
    private(set) var title: String?
    private(set) var currentObjective: Objective?
    /// How this outing is being done; sets the workout, the ride record and the words on screen.
    private(set) var activity: Activity = .ride
    private(set) var completedObjectiveIDs: Set<UUID> = []
    private(set) var recentObjectiveCompletion: Objective?
    private(set) var offRouteSince: Date?
    private(set) var isRerouting = false
    /// The way back to the route while off it: worked out here, so it is there
    /// whether or not a new route can be fetched.
    private(set) var rejoin: RejoinGuide?
    /// Why the last attempt at a new route came to nothing, for the card to say.
    private(set) var rerouteError: String?
    /// A new route was just taken; true for a few seconds, for the card to say so.
    private(set) var recentReroute = false
    private(set) var lastFix: LocationFix?
    /// Which way the rider is heading, for the Watch map's dot.
    @ObservationIgnored private var course = CourseTracker()
    /// A stop the rider asked for that they are near right now, so the ride can say
    /// "your café is 90 m away" rather than leaving them to spot it going past.
    private(set) var nearbyStop: RoutePOI?
    private var arrivedStops: Set<UUID> = []
    /// The nearest chest, piece or monster and how the fight is going; claims are
    /// provisional until the summary says.
    private(set) var encounter: EncounterStatus?
    private(set) var recentClaim: WorldObject?
    /// The creature this outing was planned for, if any: it is the one that speaks,
    /// and the reckoning leads with it.
    private(set) var quarryId: UUID?
    /// Still enough to read (Core `Stillness`): words and the note button show only then.
    private(set) var isStill = false
    private(set) var newTerritoryMeters: Double = 0
    /// A line for the screen about something that otherwise shows nothing there
    /// (what is on the way, a new place, halfway), for a few seconds.
    private(set) var notice: String?
    /// The chests, pieces and monsters still to be had, for the ride map.
    private(set) var objectsOnMap: [WorldObject] = []
    /// The legend as this journey fights it (0.8.0, `Legend.foe`): drawn on the ride
    /// map apart from the world's things; nil once its phase is broken.
    private(set) var legendOnMap: WorldObject?
    /// What has happened on this ride, in order: what the chimes and the voice were given.
    private(set) var eventLog: [RideEvent] = []
    private(set) var localCellStates: [String: CellState] = [:]
    /// Tiles ridden through for the first time ever, on this journey.
    private(set) var newCellCount = 0
    var recoverableRide: ActiveRideState?
    /// A journey with no route (0.9.2, Ride anywhere): the world round the rider loads
    /// with the first fix and is refreshed as they go.
    private(set) var isRoaming = false
    /// The lock screen's journey; a test hands in one with a fake sink.
    @ObservationIgnored var liveActivity: RideActivityController = .shared
    /// "Still out? End ride or keep going." after a long stop (0.9.2, Core `IdleWatch`).
    private(set) var stillOutPrompt = false
    /// The phone has no room left: what is being ridden may not be kept (0.16.0).
    private(set) var storageFull = false
    /// The journey just ended is neither sent nor kept for good: said on the main screen.
    var lastRideUnsafe = false

    // Dependencies
    private let api: any RoadsAndRunesAPI
    private let location: LocationService
    private let health: HealthKitService
    private let watch: WatchSessionService
    private let sync: SyncService
    private let persistence: PersistenceService
    private let cellIndexing: H3CellIndexing
    private let activeRideStore: FileActiveRideStore
    private let routePackages: FileRoutePackageStore
    /// The last world loaded, beside the route packages: a ride that starts with no
    /// signal takes its creatures, chests and ground from here (0.7.2).
    private let worldCache: FileWorldCacheStore
    private let analytics: AnalyticsSink
    private let session: SessionStore

    // Engine internals
    @ObservationIgnored private var machine = NavigationStateMachine()
    @ObservationIgnored private var statistics = RideStatistics()
    @ObservationIgnored private var progressTracker: RouteProgressTracker?
    @ObservationIgnored private var objectiveTracker: ObjectiveTracker?
    @ObservationIgnored private var encounterTracker: EncounterTracker?
    @ObservationIgnored private var exploration: ExplorationRecorder?
    @ObservationIgnored private var rerouteAdvisor = RerouteAdvisor()
    @ObservationIgnored private var rerouteTask: Task<Void, Never>?
    @ObservationIgnored private var rerouteTicker: Task<Void, Never>?
    @ObservationIgnored private var rerouteToastTask: Task<Void, Never>?
    /// Answers that arrived for a place the rider had already left, in a row.
    @ObservationIgnored private var staleReroutes = 0
    /// When the last fix arrived by the wall clock, to tell the fixes' time while none are arriving.
    @ObservationIgnored private var lastFixReceivedAt = Date()
    @ObservationIgnored private var pendingPoints: [RidePoint] = []
    @ObservationIgnored private var pendingObjectiveEvents: [ObjectiveEvent] = []
    @ObservationIgnored private var sequence = 0
    @ObservationIgnored private var lastPersist: Date = .distantPast
    @ObservationIgnored private var lastHeartRate: Int?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var bikeId: UUID?
    /// Whose ride it is, as it began: it is theirs even if they have signed out by the end.
    @ObservationIgnored private var riderId: UUID?
    /// The server's id for a ride picked up again, before the server has been asked about it.
    @ObservationIgnored private var knownRideId: UUID?
    /// The ride is on its way to being ended: a second End, from the Watch or a tap, does nothing.
    @ObservationIgnored private var isFinishing = false
    @ObservationIgnored private var turns = TurnAnnouncer()
    @ObservationIgnored private var knownCells: Set<String> = []
    @ObservationIgnored private var stillness = Stillness()
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var announcer = RideAnnouncer()
    @ObservationIgnored private var milestones: RideMilestones?
    @ObservationIgnored private var newGround = NewGroundRun()
    @ObservationIgnored private var sighted: Set<UUID> = []
    @ObservationIgnored private var metMonsters: Set<UUID> = []
    /// Pieces picked up on this ride that the player did not already hold, by set.
    @ObservationIgnored private var piecesTaken: [String: Set<String>] = [:]
    /// Places near the route the rider has not found yet, and the ones already called out.
    @ObservationIgnored private var unfoundPlaces: [DiscoverySummary] = []
    @ObservationIgnored private var announcedPlaces: Set<UUID> = []
    /// What the fights were armed with, saved with the ride so recovery can fold them again.
    @ObservationIgnored private var fightSetup: FightSetupState?
    /// A roam's world: being fetched round the first fix, and loaded (0.9.2).
    @ObservationIgnored private var roamWorldLoading = false
    @ObservationIgnored private(set) var roamWorldLoaded = false
    /// When a roam asks for the world round it again (Core `RoamRefresher`).
    @ObservationIgnored private(set) var roamRefresher = RoamRefresher()
    /// A journey left standing (0.9.2): asked about at 20 and 60 minutes, a roam ended at two hours.
    @ObservationIgnored private(set) var idleWatch: IdleWatch?
    @ObservationIgnored private var idleTicker: Task<Void, Never>?
    private let audio: RideAudio

    init(api: any RoadsAndRunesAPI, location: LocationService, health: HealthKitService, watch: WatchSessionService, sync: SyncService,
         persistence: PersistenceService, cellIndexing: H3CellIndexing, activeRideStore: FileActiveRideStore, routePackages: FileRoutePackageStore,
         worldCache: FileWorldCacheStore, analytics: AnalyticsSink, session: SessionStore, audio: RideAudio) {
        self.audio = audio
        self.worldCache = worldCache
        self.api = api
        self.location = location
        self.health = health
        self.watch = watch
        self.sync = sync
        self.persistence = persistence
        self.cellIndexing = cellIndexing
        self.activeRideStore = activeRideStore
        self.routePackages = routePackages
        self.analytics = analytics
        self.session = session
        location.onFix = { [weak self] fix in
            Task { @MainActor in self?.handle(fix: fix) }
        }
        sync.onRideSent = { [weak self] id in self?.forgetFiles(of: id) }
        audio.onFinishedSpeaking = { [weak self] in
            guard let self else { return }
            self.announcer.finishedSpeaking(at: self.fixClockNow)
            self.sayNext()
        }
    }

    var units: Units { session.units }
    var batteryMode: BatteryMode { session.settings.batteryMode == .unknown ? .balanced : session.settings.batteryMode }

    /// Cells the world view last reported as known; used so new territory is counted correctly.
    func setKnownCells(_ cells: Set<String>) {
        knownCells = cells
    }

    // MARK: - Lifecycle

    func start(package: RoutePackage, quest: Quest?, bikeId: UUID?, title: String? = nil, activity: Activity = .ride, quarryId: UUID? = nil) async {
        await begin(package: package, quest: quest, bikeId: bikeId, title: title, activity: activity, quarryId: quarryId)
    }

    /// Ride anywhere (0.9.2): a journey with no route and no quest. Every tile, place,
    /// chest and creature on the way counts, and the server finishes a quest it
    /// happens to fit. The world round the rider loads with the first fix.
    func startRoam(activity: Activity, bikeId: UUID?) async {
        await begin(package: nil, quest: nil, bikeId: bikeId, title: nil, activity: activity, quarryId: nil)
    }

    /// A fix this recent is where the journey starts; an older one is somewhere they were.
    static let freshStartSeconds: TimeInterval = 120

    private func begin(package: RoutePackage?, quest: Quest?, bikeId: UUID?, title: String?, activity: Activity, quarryId: UUID?) async {
        guard !isActive, !isFinishing else { return }
        // A ride left unfinished is kept as it stood, not written over by this one.
        setAsideUnfinished()
        self.quarryId = quarryId
        self.activity = activity == .unknown ? .ride : activity
        if let package { try? routePackages.save(package) }
        self.package = package
        isRoaming = package == nil
        self.quest = quest ?? package?.quest
        self.bikeId = bikeId
        self.title = self.quest == nil ? title : nil
        clientRideId = UUID()
        // The last journey's is not this one's: its points would go to the wrong ride.
        ride = nil
        knownRideId = nil
        riderId = session.user?.id
        turns = TurnAnnouncer(activity: self.activity)
        startedAt = Date()
        course.reset()
        sequence = 0
        pendingPoints = []
        pendingObjectiveEvents = []
        completedObjectiveIDs = []
        newTerritoryMeters = 0
        localCellStates = [:]
        newCellCount = 0
        statistics = RideStatistics()
        stats = statistics.snapshot
        machine = NavigationStateMachine()
        rerouteAdvisor = RerouteAdvisor()
        resetEvents()
        roamWorldLoading = false
        roamWorldLoaded = false
        milestones = package.map { RideMilestones(route: $0.route) }
        transition(to: .ready)
        let here = location.lastFix.flatMap { abs($0.timestamp.timeIntervalSinceNow) <= Self.freshStartSeconds ? $0.coordinate : nil }
        configureTrackers(for: package, start: location.lastFix?.coordinate ?? package?.route.path.first ?? package?.route.instructions.first?.coordinate)
        audio.start()
        if location.authorization != .always { location.requestAlways() }
        if !location.isPrecise { location.requestPreciseForRide() }
        location.startTracking(mode: batteryMode)
        watch.configure(batteryMode: batteryMode)
        persistence.upsertActiveRide(clientRideId: clientRideId, serverRideId: nil, questId: self.quest?.id, routeId: package?.route.id, bikeId: bikeId, startedAt: startedAt, state: .active)

        transition(to: .active)
        isActive = true
        startIdleWatch(from: location.lastFix.flatMap { abs($0.timestamp.timeIntervalSinceNow) <= Self.freshStartSeconds ? $0 : nil })
        analytics.track(.rideStarted, properties: ["questId": self.quest?.id.uuidString ?? "none", "roam": isRoaming ? "true" : "false"])
        if let package { analytics.track(.navigationStarted, properties: ["routeId": package.route.id.uuidString]) }
        sendWatchSummary()
        // Which journey this is, so an End from the wrist ends the right one.
        sendWatchUpdate(force: true)
        if watch.hasWatchApp { health.openWatchApp(for: activity) }
        persist(force: true)
        if package != nil { checkStartIsOnRoute() }
        opening = Task { [weak self] in await self?.open(package, around: here) }
    }

    /// What a journey asks for once it is under way (0.9.3): Health, the server's ride,
    /// and the world on the way. Start used to wait for all of it, so on a poor signal
    /// the ride began a minute after the rider did.
    @ObservationIgnored private(set) var opening: Task<Void, Never>?

    private func open(_ package: RoutePackage?, around here: Coordinate?) async {
        let journey = clientRideId
        // On its own: the first time, Health asks a question, and the phone may be in a
        // pocket before it is answered. Nothing else waits for that.
        Task { [weak self] in
            guard let self else { return }
            await health.requestAuthorization()
            guard journey == clientRideId, isActive else { return }
            health.beginWorkout(startDate: startedAt, activity: activity)
        }
        await ensureServerRide()
        guard journey == clientRideId, isActive else { return }
        guard let package else {
            // Ride anywhere with a fix in hand: the world round it now. Without one it
            // comes with the first fix (`handle(fix:)`).
            if let here, !roamWorldLoading, !roamWorldLoaded { await loadRoamWorld(around: here) }
            return
        }
        await loadWorld(for: package, around: here ?? location.lastFix?.coordinate ?? package.route.path.first)
        guard journey == clientRideId, isActive else { return }
        sendWatchSummary()
        persist(force: true)
        // What the route has on it, said once before the first turn, not in the middle of it.
        if stats.distanceMeters < Self.briefingWithinMeters {
            emit(.briefing(for: objectsOnMap, along: package.route.path), at: startedAt)
        }
    }

    /// Further along than this, what the route has on it is no longer news.
    private static let briefingWithinMeters = 300.0

    /// The chests, creatures, fights and unfound places of a planned route. Put in place
    /// in one go, so a fix arriving meanwhile is never lost to a tracker about to be replaced.
    /// Effort is damage: the phone follows a fight only when it has all it needs to be
    /// fair to it (the constants, the sheet the ride was started with, and the ground
    /// already read round the route). Missing any, the server's verdict tells it.
    private func loadWorld(for package: RoutePackage, around start: Coordinate?) async {
        let journey = clientRideId
        guard let start else { return }
        let loaded = await fetchEncounters(around: start)
        let all = loaded.objects + [loaded.legend].compactMap { $0 }
        let setup = await fightSetup(for: all, box: Self.box(of: package, with: start))
        let places = await unfoundPlaces(for: package)
        guard journey == clientRideId, isActive else { return }
        // A bell worn (`SIGHT_M`) or Kenaz inscribed sights things further out.
        encounterTracker = EncounterTracker(objects: all, activity: activity, fights: setup,
                                            sightMeters: setup?.sheet.sightMeters ?? loaded.sheet?.sightMeters)
        fightSetup = setup.map(FightSetupState.init)
        objectsOnMap = loaded.objects.filter { $0.status == .spawned }
        legendOnMap = loaded.legend
        unfoundPlaces = places
    }

    /// Where a paused ride stands, and how many fixes in a row have been away from it.
    @ObservationIgnored private var pausedAt: Coordinate?
    @ObservationIgnored private var fixesClearOfPause = 0

    func pause() {
        // A new route being fetched is given up: it would be for where they stopped.
        if state == .rerouting {
            cancelReroute()
            _ = transition(to: .offRoute)
        }
        guard transition(to: .paused) else { return }
        stopRerouteTicker()
        pausedAt = nil  // the first good fix from here on
        fixesClearOfPause = 0
        // A stop by hand is the rider's own: standing counts again from the resume.
        idleWatch?.restart(at: fixClockNow)
        stillOutPrompt = false
        location.apply(mode: .endurance)
        sendWatchUpdate(force: true)
        persist(force: true)
    }

    /// Whether a paused rider has set off: two good fixes in a row, well clear of where
    /// they stopped. One wild fix, or a walk to the counter, is not setting off.
    private func ridingAgain(_ fix: LocationFix) -> Bool {
        guard (fix.horizontalAccuracy ?? 0) <= 30 else { return false }
        guard let stopped = pausedAt else {
            pausedAt = fix.coordinate
            return false
        }
        fixesClearOfPause = GeoMath.distance(stopped, fix.coordinate) >= 50 ? fixesClearOfPause + 1 : 0
        return fixesClearOfPause >= 2
    }

    func resume() {
        guard transition(to: .active) else { return }
        idleWatch?.restart(at: fixClockNow, at: lastFix?.coordinate)
        location.startTracking(mode: batteryMode)
        sendWatchUpdate(force: true)
        persist(force: true)
    }

    /// Ends the journey now, or (`trimmedTo`, a roam left standing two hours) as it
    /// stood when it last moved: the fixes since are left off and the time stops there.
    func finish(trimmedTo lastMoved: Date? = nil) async {
        guard isActive || state == .recovery, !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }
        cancelReroute()
        stopRerouteTicker()
        if state == .rerouting { _ = transition(to: .offRoute) }
        _ = transition(to: .finishing)
        location.stop()
        let endedAt = lastMoved.map { max(startedAt, $0) } ?? Date()
        let workoutId = await health.endWorkout(endDate: endedAt)
        stats = statistics.snapshot
        var elapsed = stats.elapsedSeconds
        // Every fix the server has not confirmed, from the phone's own store: a batch still
        // on its way (or given up on in a tunnel) is not in `pendingPoints` any more.
        pendingPoints = unconfirmedPoints()
        if lastMoved != nil {
            pendingPoints.removeAll { $0.timestamp > endedAt }
            elapsed = min(elapsed, endedAt.timeIntervalSince(startedAt))
        }
        var cells = exploration?.takePendingBatch(now: endedAt, force: true) ?? []
        cells.append(contentsOf: pendingCellsFromStore())
        let completion = RideComplete(
            endedAt: endedAt, distanceMeters: stats.distanceMeters, durationSeconds: Int(elapsed), movingSeconds: Int(min(stats.movingSeconds, elapsed)),
            elevationGainMeters: stats.elevationGainMeters, activeCalories: nil, points: pendingPoints, cellsVisited: Array(Set(cells)),
            objectiveEvents: pendingObjectiveEvents, healthKitWorkoutId: workoutId,
            encounterEvents: encounterTracker?.pendingEvents ?? []
        )
        pendingPoints = []
        pendingObjectiveEvents = []
        // A ride the server never heard of is made by the upload itself, now or when
        // there is signal: waiting for it here kept the ride screen up.
        let create = serverRide()
        // The ride screen goes now, to a screen of what the phone itself knows, and
        // the upload follows: it used to sit frozen until the server had answered.
        let rideId = ride?.id ?? knownRideId
        let endedClientId = clientRideId
        // On the phone's storage before anything else is let go of (0.16.0).
        let kept = sync.keep(rideId: rideId, rideClientId: endedClientId, completion: completion, create: create, userId: riderId)
        sync.beginReckoning(PendingReckoning(
            rideId: rideId, clientRideId: endedClientId, title: quest?.title ?? title ?? LoreCopy.free(activity), endedAt: endedAt,
            distanceMeters: stats.distanceMeters, elapsedSeconds: elapsed, newTerritoryMeters: newTerritoryMeters,
            claimed: eventLog.compactMap { event in
                if case .phaseBroken(let name) = event { return "\(LegendCopy.phaseBroken) \(name)" }
                guard case .claimed(let name, let kind, _, _) = event else { return nil }
                return "\(kind == .monster ? "Defeated" : (kind == .chest ? "Opened" : "Found")): \(name)"
            },
            objectivesDone: completedObjectiveIDs.count,
            activity: activity
        ))
        analytics.track(.navigationEnded, properties: ["distance": String(Int(stats.distanceMeters))])
        _ = transition(to: .completed)
        sendWatchUpdate(force: true)
        cleanup(keepingFiles: !kept.isSafe)
        // Journey's end reaches the Watch when the summary does (`SyncService.onSummary`).
        let sent = await sync.send(kept)
        guard !kept.isSafe else { return }
        if !sent { lastRideUnsafe = true }
    }

    static let storageFullMessage = "Your phone's storage is full, so this journey isn't saved yet. Make some room, then open the app again."

    /// The ride cut short on this phone, if there is one, put in the queue as it stood:
    /// another is starting, or its rider is signing out, or somebody else has signed in.
    /// It is sent as its own rider's, now or when they are back.
    func setAsideUnfinished() {
        guard !isActive, !isFinishing, let saved = recoverableRide ?? (try? activeRideStore.load()), saved.needsRecovery else { return }
        liveActivity.end()
        guard !alreadyKept(saved) else { return }
        var package: RoutePackage?
        if let routeId = saved.routeId { package = try? routePackages.load(routeId: routeId) }
        let activity = saved.activity.flatMap(Activity.init(rawValue:)) ?? .ride
        let tracker = saved.game.map { EncounterTracker(restoring: $0, activity: activity, indexing: cellIndexing, replaying: savedFixes(saved)) }
        let stats = saved.stats
        let owner = saved.userId ?? session.user?.id
        let completion = RideComplete(
            endedAt: max(saved.startedAt, saved.updatedAt), distanceMeters: stats.distanceMeters, durationSeconds: Int(stats.elapsedSeconds),
            movingSeconds: Int(min(stats.movingSeconds, stats.elapsedSeconds)), elevationGainMeters: stats.elevationGainMeters, activeCalories: nil,
            points: unconfirmedPoints(of: saved.clientRideId), cellsVisited: Array(Set(saved.pendingCells)), objectiveEvents: saved.pendingObjectiveEvents,
            healthKitWorkoutId: nil, encounterEvents: tracker?.pendingEvents ?? []
        )
        let create = RideCreate(
            clientRideId: saved.clientRideId, startedAt: saved.startedAt, questId: saved.questId ?? package?.quest?.id, bikeId: saved.bikeId, routeId: saved.routeId,
            title: saved.title, activity: activity, quarryId: saved.game?.quarryId, localDate: PledgeWindow.dayString(saved.startedAt)
        )
        let kept = sync.keep(rideId: saved.rideId, rideClientId: saved.clientRideId, completion: completion, create: create, userId: owner)
        recoverableRide = nil
        if kept.isSafe { forgetFiles(of: saved.clientRideId) }
        AppLog.navigation.info("ride_set_aside")
    }

    /// Ended while the phone had no room for it, and queued since: the queue has it whole.
    private func alreadyKept(_ saved: ActiveRideState) -> Bool {
        guard sync.holds(rideClientId: saved.clientRideId) else { return false }
        if persistence.save() { forgetFiles(of: saved.clientRideId) }
        return true
    }

    private func forgetFiles(of clientRideId: UUID) {
        // Another ride may have begun since: only this one's snapshot goes.
        if let saved = try? activeRideStore.load(), saved.clientRideId != clientRideId {} else { try? activeRideStore.clear() }
        persistence.deleteActiveRide(clientRideId: clientRideId)
    }

    func discard() {
        guard !isFinishing else { return }
        cancelReroute()
        stopRerouteTicker()
        location.stop()
        health.discard()
        _ = transition(to: .cancelled)
        sendWatchUpdate(force: true)
        cleanup()
    }

    private func cleanup(keepingFiles: Bool = false) {
        if !keepingFiles { forgetFiles(of: clientRideId) }
        storageFull = false
        knownRideId = nil
        isActive = false
        package = nil
        nearbyStop = nil
        arrivedStops = []
        quest = nil
        progress = nil
        currentObjective = nil
        progressTracker = nil
        objectiveTracker = nil
        encounterTracker = nil
        fightSetup = nil
        encounter = nil
        recentClaim = nil
        quarryId = nil
        isStill = false
        stillness = Stillness()
        exploration = nil
        audio.stop()
        notice = nil
        objectsOnMap = []
        legendOnMap = nil
        milestones = nil
        unfoundPlaces = []
        offRouteSince = nil
        rejoin = nil
        rerouteError = nil
        recentReroute = false
        isRerouting = false
        recoverableRide = nil
        isRoaming = false
        roamWorldLoading = false
        roamWorldLoaded = false
        roamRefresher = RoamRefresher()
        idleTicker?.cancel()
        idleTicker = nil
        idleWatch = nil
        stillOutPrompt = false
    }

    // MARK: - Fix handling (spec §35, §36)

    func handle(fix: LocationFix) {
        if isActive, state == .paused, ridingAgain(fix) {
            resume()
            show(notice: "You're moving: recording again.")
        }
        guard isActive, state == .active || state == .offRoute || state == .rerouting else { return }
        var enriched = fix
        enriched.heartRate = lastHeartRate
        lastFix = enriched
        course.update(enriched.coordinate)
        lastFixReceivedAt = Date()
        let still = stillness.update(speedMps: enriched.speed, at: enriched.timestamp)
        if still != isStill { isStill = still }
        updateNearbyStop(from: enriched.coordinate)
        if var idle = idleWatch {
            let woke = idle.moved(to: enriched.coordinate, at: enriched.timestamp)
            idleWatch = idle
            if let woke { perform(idle: woke) }
        }
        let accepted = statistics.add(fix: enriched)
        stats = statistics.snapshot
        if accepted {
            persistence.append(fix: enriched, rideClientId: clientRideId, sequence: sequence)
            sequence += 1
            pendingPoints.append(enriched.ridePoint)
            health.record(fix: enriched)
            health.update(distanceMeters: stats.distanceMeters, activeCalories: nil, at: enriched.timestamp)
        }
        if let recorder = exploration {
            let entered = recorder.record(fix: enriched)
            if !entered.isEmpty {
                for cell in entered { localCellStates[cell] = recorder.localState(for: cell) }
                newTerritoryMeters = recorder.newTerritoryMeters
                newCellCount = recorder.newCellCount
                // New ground sings: each cell never ridden is the next note up.
                for cell in entered where !recorder.knownCells.contains(cell) {
                    emit(.newGround(run: newGround.entered(at: enriched.timestamp)), at: enriched.timestamp)
                }
            }
            if let batch = recorder.takePendingBatch(now: enriched.timestamp) {
                Task { await self.uploadCells(batch, recorder: recorder) }
            }
        }
        if var tracker = progressTracker {
            let update = tracker.update(position: enriched.coordinate)
            progressTracker = tracker
            progress = update
            handleOffRoute(update, from: enriched.coordinate, at: enriched.timestamp)
            // A turn is heard before it is needed, and only while the route is being followed.
            if state == .active, let turn = turns.update(progress: update) { emit(turn, at: enriched.timestamp) }
            for event in milestones?.update(progress: update) ?? [] { emit(event, at: enriched.timestamp) }
        }
        if var tracker = objectiveTracker {
            let events = tracker.update(
                position: enriched.coordinate,
                distanceMeters: stats.distanceMeters,
                elevationGainMeters: stats.elevationGainMeters,
                newTerritoryMeters: newTerritoryMeters,
                elapsedSeconds: stats.elapsedSeconds,
                timestamp: enriched.timestamp
            )
            objectiveTracker = tracker
            if !events.isEmpty { handle(objectiveEvents: events) }
            currentObjective = tracker.pendingObjectives.first
        }
        if var tracker = encounterTracker {
            let result = tracker.update(
                position: enriched.coordinate, timestamp: enriched.timestamp, altitude: enriched.altitude,
                elevationGainMeters: stats.elevationGainMeters, accuracy: enriched.horizontalAccuracy
            )
            encounterTracker = tracker
            if result.status != encounter { encounter = result.status }
            for object in result.claimed { handle(claimed: object, at: enriched.coordinate) }
            handle(fightNews: result.news, from: enriched.coordinate, at: enriched.timestamp)
            noteSightings(result.status, tracker: tracker, from: enriched.coordinate, at: enriched.timestamp)
        }
        notePlaces(from: enriched.coordinate, at: enriched.timestamp)
        if isRoaming, !roamWorldLoaded, !roamWorldLoading {
            // Ride anywhere started with no fix: the world round the first one.
            let here = enriched.coordinate
            roamWorldLoading = true
            Task { await self.loadRoamWorld(around: here) }
        } else if isRoaming, roamWorldLoaded, roamRefresher.shouldRefresh(from: enriched.coordinate, at: enriched.timestamp, paused: state == .paused) {
            // On new ground: what has been placed round here since.
            let here = enriched.coordinate
            roamRefresher.began(from: here, at: enriched.timestamp)
            Task { await self.refreshRoam(from: here) }
        }
        sayNext()
        if pendingPoints.count >= Config.pointsUploadBatchSize {
            let batch = pendingPoints
            pendingPoints = []
            Task { await self.uploadPoints(batch) }
        }
        sendWatchUpdate()
        persist()
    }

    /// How far the chests, pieces and monsters round the start are looked for.
    static let encounterRadiusMeters = 8000.0

    /// The world's things round a point and the legend awake, without touching the ride.
    private struct LoadedWorld {
        var objects: [WorldObject]
        var legend: WorldObject?
        var sheet: CharacterSheet?
    }

    /// The chests, pieces and monsters around the start, for live feedback on the way.
    /// With no signal they come from the last world loaded (0.7.2), minus anything
    /// that has gone since; with signal they are kept there for next time.
    private func fetchEncounters(around coordinate: Coordinate) async -> LoadedWorld {
        let cached = worldCache.load()
        let sheet = ride?.loadout ?? session.character?.sheet ?? cached?.sheet
        let objects: [WorldObject]
        if let fresh = try? await api.worldObjects(near: coordinate, radiusMeters: Self.encounterRadiusMeters) {
            objects = fresh
            let combat = session.config?.combat
            let current = session.character?.sheet
            try? worldCache.update { world in
                world.center = coordinate
                world.radiusMeters = Self.encounterRadiusMeters
                world.objects = fresh
                if let combat { world.combat = combat }
                if let current { world.sheet = current }
            }
        } else {
            objects = cached?.objects(near: coordinate, radiusMeters: Self.encounterRadiusMeters) ?? []
            if cached != nil { AppLog.navigation.info("encounters_from_cache \(objects.count, privacy: .public)") }
        }
        // A lair is visited tile by tile and counted by the server (0.8.0): nothing to pass or fight here.
        let world = objects.filter { !$0.isLair }
        // The legend awake (0.8.0) is fought as its current phase, beside the world's things.
        let legend = await awakeLegend(cached: cached)?.foe
        return LoadedWorld(objects: world, legend: legend, sheet: sheet)
    }

    /// How far round the start a roam's fights read the ground already explored, and
    /// how far round it the places not yet found are looked for (0.9.2).
    static let roamGroundMeters = 6000.0
    static let roamPlacesMeters = 3000.0

    /// The world round a journey with no route (0.9.2), once there is a fix: the
    /// chests, pieces and creatures within 8 km, the fights armed over the ground
    /// round the start, and the places not yet found. Built in one go at the end,
    /// so a fix arriving meanwhile is never lost to a tracker about to be replaced.
    private func loadRoamWorld(around start: Coordinate) async {
        roamWorldLoading = true
        let journey = clientRideId
        let loaded = await fetchEncounters(around: start)
        let all = loaded.objects + [loaded.legend].compactMap { $0 }
        let setup = await fightSetup(for: all, box: BoundingBox(around: start, meters: Self.roamGroundMeters))
        let places = await unfoundPlaces(around: start, radiusMeters: Self.roamPlacesMeters, asked: [])
        guard isRoaming, journey == clientRideId, state != .completed, state != .cancelled else { return }
        roamWorldLoading = false
        roamWorldLoaded = true
        roamRefresher = RoamRefresher()
        roamRefresher.loaded(from: start, at: lastFix?.timestamp ?? location.lastFix?.timestamp ?? Date())
        encounterTracker = EncounterTracker(objects: all, activity: activity, fights: setup, sightMeters: loaded.sheet?.sightMeters)
        fightSetup = setup.map(FightSetupState.init)
        objectsOnMap = loaded.objects.filter { $0.status == .spawned }
        legendOnMap = loaded.legend
        unfoundPlaces = places
        guard isActive else { return }
        sendWatchSummary()
        persist(force: true)
    }

    /// How far round the rider a refresh keeps the world in the cache for a ride with no signal.
    static let roamCacheMeters = 12_000.0

    /// The world round a roam, asked again (0.9.2, `GET /world/around`): what the
    /// server placed since joins the ride from this fix on, what is far behind is let
    /// go, new places can be found, and the Watch's marks follow. With no answer, the
    /// last world kept round here stands in, and the refresher backs off.
    private func refreshRoam(from position: Coordinate) async {
        let journey = clientRideId
        do {
            let around = try await api.worldAround(near: position, rideId: ride?.id)
            guard isRoaming, journey == clientRideId, isActive else { return }
            roamRefresher.succeeded(importing: around.importing ?? false)
            mergeRoam(objects: around.objects, places: around.places, at: position)
            let fresh = around.objects.filter { !$0.isLair }
            try? worldCache.update { world in
                let ids = Set(fresh.map(\.id))
                world.objects = world.objects.filter { !ids.contains($0.id) && GeoMath.distance(position, $0.coordinate) <= Self.roamCacheMeters } + fresh
            }
        } catch {
            guard isRoaming, journey == clientRideId, isActive else { return }
            roamRefresher.failed()
            AppLog.navigation.info("roam_refresh_failed \(error.localizedDescription, privacy: .public)")
            let kept = worldCache.load()?.objects(near: position, radiusMeters: EncounterTracker.pruneBeyondMeters) ?? []
            mergeRoam(objects: kept.filter { !$0.isLair }, places: [], at: position)
        }
    }

    private func mergeRoam(objects fresh: [WorldObject], places: [DiscoverySummary], at position: Coordinate) {
        guard var tracker = encounterTracker else { return }
        let change = tracker.merge(fresh, at: position, now: lastFix?.timestamp ?? Date(), keeping: Set([quarryId].compactMap { $0 }))
        encounterTracker = tracker
        let known = Set(unfoundPlaces.map(\.id))
        unfoundPlaces = unfoundPlaces.filter { GeoMath.distance(position, $0.coordinate) <= EncounterTracker.pruneBeyondMeters }
            + places.filter { !$0.discoveredByUser && !known.contains($0.id) && !announcedPlaces.contains($0.id) }
        guard !change.isEmpty else { return }
        AppLog.navigation.info("roam_merged added=\(change.added.count, privacy: .public) removed=\(change.removed.count, privacy: .public)")
        objectsOnMap = tracker.objects.filter { !tracker.claimedIDs.contains($0.id) && !$0.isLegend }
        sendWatchSummary()
        persist(force: true)
    }

    /// The legend awake now, from `/legends`, or with no signal the one the last
    /// world loaded had; nil on a server from before 0.8.0.
    private func awakeLegend(cached: CachedWorld?) async -> Legend? {
        guard let fresh = try? await api.legends() else { return cached?.legend }
        try? worldCache.update { world in world.legend = fresh.awake }
        return fresh.awake
    }

    /// The ground a planned route's fights are over: the route's, and the way to it.
    private static func box(of package: RoutePackage, with start: Coordinate) -> BoundingBox {
        var box = package.mapRegion
        box.minLat = min(box.minLat, start.latitude); box.maxLat = max(box.maxLat, start.latitude)
        box.minLon = min(box.minLon, start.longitude); box.maxLon = max(box.maxLon, start.longitude)
        return box
    }

    /// What the fights need over `box`: the constants, the sheet and the ground already
    /// read there; nil when anything is missing or nothing in `objects` is fought by effort.
    private func fightSetup(for objects: [WorldObject], box: BoundingBox) async -> FightTracker.Setup? {
        // Offline, the constants, the sheet and the ground already read come from the last world loaded.
        let cached = worldCache.load()
        guard objects.contains(where: { $0.monster?.foughtByEffort == true }),
              let constants = session.config?.combat ?? cached?.combat,
              let sheet = ride?.loadout ?? session.character?.sheet ?? cached?.sheet else { return nil }
        let resolution = session.config?.h3Resolution ?? cached?.h3Resolution ?? ExplorationDefaults.h3Resolution
        // Its ground reaches a kilometre round anything on the way; a little more is read.
        let pad = constants.breakOffMeters
        let dLat = pad / 111_195
        let dLon = pad / (111_195 * max(0.2, cos(((box.minLat + box.maxLat) / 2) * .pi / 180)))
        let fetched = BoundingBox(minLat: box.minLat - dLat, minLon: box.minLon - dLon, maxLat: box.maxLat + dLat, maxLon: box.maxLon + dLon)
        let known: Set<String>
        let bounds: BoundingBox
        if let read = try? await api.exploration(in: fetched), read.h3Resolution == resolution {
            known = Set(read.cells.filter { $0.state == .visited || $0.state == .explored }.map(\.h3))
            // Cells are fetched by their centres: stay a cell's width inside the box.
            let inset = 400.0 / 111_195
            bounds = BoundingBox(minLat: fetched.minLat + inset, minLon: fetched.minLon + inset * 1.6,
                                 maxLat: fetched.maxLat - inset, maxLon: fetched.maxLon - inset * 1.6)
            try? worldCache.update { world in
                world.exploredCells = known.sorted()
                world.h3Resolution = resolution
                world.cellsBounds = bounds
                world.combat = constants
                world.sheet = sheet
            }
        } else if let offline = cached?.cells(resolution: resolution, covering: fetched) {
            // No signal: the ground read last time, trusted only where it was read.
            known = offline.cells
            bounds = offline.bounds
        } else {
            return nil
        }
        return FightTracker.Setup(
            constants: constants, sheet: sheet, activity: activity, knownCells: known, groundResolution: resolution,
            indexing: cellIndexing, readBounds: bounds, quarryId: quarryId
        )
    }

    /// What a fight said. Only the quarry speaks, or else the nearest thing being
    /// fought; never inside a turn's window, never while off the route, and a fight
    /// sound is dropped rather than queued behind anything already playing.
    private func handle(fightNews news: [FightNews], from position: Coordinate, at now: Date) {
        guard !news.isEmpty, let tracker = encounterTracker else { return }
        let speaker = fightSpeaker(tracker, from: position)
        for item in news where item.object.id == speaker {
            let event: RideEvent
            let beat: FightBeat?
            switch item {
            case .engaged(let object):
                event = .engaged(name: object.name, wants: object.monster?.wants ?? [])
                beat = .engaged
            case .landed(let object, let kind):
                event = .landed(name: object.name, kind: kind)
                beat = nil
            case .loosened(let object):
                event = .loosened(name: object.name)
                beat = .loosened
            case .seenOff:
                continue // said as a claim, with what it paid
            }
            guard fightMayBeHeard else { continue }
            emit(event, at: now)
            if let beat { watch.send(encounterBeat: WatchEncounterBeat(beat: beat, name: item.object.name)) }
        }
    }

    private func fightSpeaker(_ tracker: EncounterTracker, from position: Coordinate) -> UUID? {
        guard let fights = tracker.fights else { return nil }
        if let quarryId, fights.fights(quarryId), !tracker.claimedIDs.contains(quarryId) { return quarryId }
        return tracker.objects
            .filter { fights.fights($0.id) && !tracker.claimedIDs.contains($0.id) }
            .min { GeoMath.distance(position, $0.coordinate) < GeoMath.distance(position, $1.coordinate) }?.id
    }

    private var fightMayBeHeard: Bool {
        guard state == .active, !audio.isBusy else { return false }
        return TurnWindow.isClear(distanceToInstructionMeters: progress?.distanceToNextInstruction)
    }

    /// Places near the route that the rider has not found, so passing one can be
    /// said at the time and not only read on the summary afterwards.
    private func unfoundPlaces(for package: RoutePackage) async -> [DiscoverySummary] {
        let box = package.mapRegion
        let centre = Coordinate(latitude: (box.minLat + box.maxLat) / 2, longitude: (box.minLon + box.maxLon) / 2)
        let reach = GeoMath.distance(centre, Coordinate(latitude: box.maxLat, longitude: box.maxLon)) + 300
        let asked = Set(package.pois.filter { $0.requested == true }.map(\.discoveryId))
        // The stops the rider asked for have their own card when they come up.
        return await unfoundPlaces(around: centre, radiusMeters: min(20_000, reach), asked: asked)
    }

    private func unfoundPlaces(around centre: Coordinate, radiusMeters: Double, asked: Set<UUID>) async -> [DiscoverySummary] {
        let nearby = (try? await api.discoveries(near: centre, radiusMeters: radiusMeters, category: nil, limit: 100, cursor: nil))?.items ?? []
        return nearby.filter { !$0.discoveredByUser && !asked.contains($0.id) }
    }

    // MARK: - Events: what the ride says

    /// The same reach the server uses to decide a place was found on a ride.
    private static let placeFoundMeters = 60.0

    private func resetEvents() {
        eventLog = []
        announcer = RideAnnouncer()
        newGround = NewGroundRun()
        sighted = []
        metMonsters = []
        piecesTaken = [:]
        announcedPlaces = []
        unfoundPlaces = []
        notice = nil
    }

    /// One thing happened: it is chimed, queued to be said, noted on screen if the
    /// screen would otherwise show nothing, and kept in the log.
    private func emit(_ event: RideEvent, at now: Date) {
        if case .briefing(let chests, let pieces, let monsters) = event, chests + pieces + monsters.count == 0 { return }
        eventLog.append(event)
        if eventLog.count > 400 { eventLog.removeFirst(eventLog.count - 400) }
        if let chime = event.chime { audio.play(chime, step: event.chimeStep) }
        if audio.mode == .voice {
            announcer.offer(event, units: units, at: now)
            sayNext()
        } else if UIAccessibility.isVoiceOverRunning, let line = event.pill(units: units) ?? event.spoken(units: units) {
            // Read out to somebody who cannot see the screen say it.
            UIAccessibility.post(notification: .announcement, argument: line)
        }
        if let line = event.pill(units: units) { show(notice: line) }
    }

    private func sayNext() {
        guard audio.mode == .voice, let line = announcer.nextLine(now: fixClockNow, isSpeaking: audio.isSpeaking) else { return }
        audio.speak(line)
    }

    private func show(notice line: String) {
        notice = line
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// Something coming into sight is said once; a monster met and then left behind
    /// unbeaten is said too, where it used to vanish from the screen without a word.
    private func noteSightings(_ nearest: EncounterStatus?, tracker: EncounterTracker, from position: Coordinate, at now: Date) {
        if let nearest, !nearest.claimed, !sighted.contains(nearest.object.id) {
            sighted.insert(nearest.object.id)
            emit(.sighted(name: Self.shortName(nearest.object), kind: nearest.object.kind, meters: nearest.distanceMeters, method: nearest.method ?? nearest.object.monster?.killMethods.first?.method), at: now)
        }
        // A thing being fought by effort says it got away itself, when the outing leaves its ground.
        for object in tracker.objects where object.kind == .monster && !tracker.claimedIDs.contains(object.id) && tracker.fights?.fights(object.id) != true {
            let distance = GeoMath.distance(position, object.coordinate)
            if distance <= EncounterTracker.monsterNearMeters {
                metMonsters.insert(object.id)
            } else if distance > tracker.sightMeters, metMonsters.remove(object.id) != nil {
                emit(.lost(name: object.name), at: now)
            }
        }
        metMonsters.subtract(tracker.claimedIDs)
    }

    private func notePlaces(from position: Coordinate, at now: Date) {
        for place in unfoundPlaces where !announcedPlaces.contains(place.id) && GeoMath.distance(position, place.coordinate) <= Self.placeFoundMeters {
            announcedPlaces.insert(place.id)
            emit(.newPlace(name: place.name), at: now)
        }
    }

    /// "Raido", not "Raido (Old Runes)": the set is said separately.
    private static func shortName(_ object: WorldObject) -> String {
        object.kind == .collectable ? (object.piece ?? object.name) : object.name
    }

    /// A chest passed or a monster beaten, as far as the phone can tell: the quest
    /// objective that points at it completes provisionally, the Watch buzzes, and
    /// the summary has the last word.
    private func handle(claimed object: WorldObject, at position: Coordinate) {
        recentClaim = object
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.recentClaim?.id == object.id { self?.recentClaim = nil }
        }
        // A legend's phase broken (0.8.0) is no creature defeated: no quest step counts it here.
        if var tracker = objectiveTracker, let quest, !object.isLegend {
            for objective in quest.objectives where !completedObjectiveIDs.contains(objective.id) {
                let pointsAtIt = objective.extra?["objectId"]?.stringValue == object.id.uuidString
                let kindMatches = objective.extra?["kind"]?.stringValue == object.kind.rawValue
                let wants: Bool = {
                    switch objective.objectiveType {
                    case .slayMonster: return object.kind == .monster && (pointsAtIt || objective.extra?["objectId"] == nil)
                    case .openChest: return object.kind == .chest && (pointsAtIt || kindMatches)
                    case .collect: return object.kind == .collectable
                    default: return false
                    }
                }()
                guard wants, let event = tracker.markCompleted(objective.id, at: position, timestamp: Date()) else { continue }
                objectiveTracker = tracker
                handle(objectiveEvents: [event])
            }
        }
        // Wire words, which older Watches know: the Watch shows GONE as DEFEATED.
        let outcome = object.kind == .monster ? "GONE" : (object.kind == .chest ? "OPENED" : "FOUND")
        objectsOnMap.removeAll { $0.id == object.id }
        if object.isLegend { legendOnMap = nil }
        // A second piece of a set found on the same ride counts on from the first, and
        // a second of the very same piece counts for nothing.
        var standing = object.setStanding
        if let setId = object.setId, let piece = object.piece, let before = standing {
            if object.pieceOwned != true { piecesTaken[setId, default: []].insert(piece) }
            standing = SetStanding(name: before.name, owned: min(before.of, before.owned + (piecesTaken[setId]?.count ?? 0)), of: before.of)
        }
        let said: RideEvent = object.isLegend
            ? .phaseBroken(name: object.name)
            : .claimed(name: Self.shortName(object), kind: object.kind, coins: object.rewardAC, set: standing)
        emit(said, at: lastFix?.timestamp ?? Date())
        // A legend seen off has broken a phase (0.8.0): "Phase broken!" on the wrist, one tap.
        watch.send(objectiveCompleted: WatchObjectiveCompleted.phaseBroken(object, icon: WatchArt.icon(for: object))
            ?? WatchObjectiveCompleted(title: object.name, coins: object.rewardAC, detail: standing?.line, outcome: outcome,
                                       icon: WatchArt.claimIcon(for: object)))
        analytics.track(.worldObjectClaimed, properties: ["kind": object.kind.rawValue, "name": object.name])
    }

    /// A note near a creature. The old way, it is the Scribe's way past it; fought
    /// by effort, it is a note, and strikes whatever is near.
    func complete(encounter object: WorldObject, note: String?, photoTaken: Bool) {
        guard var tracker = encounterTracker else { return }
        let here = location.lastFix?.coordinate ?? object.coordinate
        guard let result = tracker.markLore(object.id, at: location.lastFix?.coordinate, timestamp: Date(), note: note, photoTaken: photoTaken) else { return }
        encounterTracker = tracker
        guard tracker.fights?.fights(object.id) == true else {
            handle(claimed: object, at: here)
            encounter = nil
            return
        }
        for case .seenOff(let gone) in result.news { handle(claimed: gone, at: here) }
        // Written at a standstill, so the screen says it, not the voice.
        if result.news.contains(where: { if case .landed = $0 { return true }; return false }) { show(notice: "Note strike.") }
        persist(force: true)
    }

    /// The Watch's line: a name and how far; its health is not put into numbers.
    private var encounterLine: String? {
        guard let encounter else { return nil }
        let distance = UnitFormatter(units: units).distance(meters: encounter.distanceMeters)
        if encounter.hold == nil, let progress = encounter.progress, let method = encounter.method {
            return "\(encounter.object.name) · \(distance) · \(LoreCopy.effort(method)) \(Int(progress * 100))%"
        }
        return "\(encounter.object.name) · \(distance)"
    }

    func record(heartRate bpm: Int) {
        lastHeartRate = bpm
    }

    /// Scribe objectives the GPS cannot judge: the rider photographs or writes.
    /// The photograph stays on the device (there is no photo storage yet); the
    /// note goes to the discovery the objective belongs to.
    func complete(objective: Objective, note: String? = nil, photo: Data? = nil) async {
        guard var tracker = objectiveTracker else { return }
        // The note goes with the event: an Ansuz rune is judged by it.
        let event = tracker.markCompleted(objective.id, at: location.lastFix?.coordinate, timestamp: Date(), note: note)
        objectiveTracker = tracker
        guard let event else { return }
        handle(objectiveEvents: [event])
        currentObjective = tracker.pendingObjectives.first
        if let photo { store(photo: photo, for: objective) }
        if let note, !note.isEmpty, let discoveryId = objective.discoveryId {
            _ = try? await api.updateUserDiscovery(id: discoveryId, UserDiscoveryIn(note: note))
        }
        persist(force: true)
    }

    private func store(photo: Data, for objective: Objective) {
        let directory = AppContainer.ridePhotosDirectory()
            .appendingPathComponent(clientRideId.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? photo.write(to: directory.appendingPathComponent("\(objective.id.uuidString).jpg"))
    }

    private func handle(objectiveEvents events: [ObjectiveEvent]) {
        guard let quest else { return }
        pendingObjectiveEvents.append(contentsOf: events)
        for event in events {
            completedObjectiveIDs.insert(event.objectiveId)
            if let objective = quest.objectives.first(where: { $0.id == event.objectiveId }) {
                showObjectiveToast(objective)
                watch.send(objectiveCompleted: WatchObjectiveCompleted(title: objective.title, xp: nil, outcome: "DONE"))
                let left = quest.requiredObjectives.filter { !completedObjectiveIDs.contains($0.id) && $0.status != .completed }.count
                emit(.objectiveCompleted(title: objective.title, remaining: left), at: event.occurredAt)
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let batch = events
        Task { await self.sync.reportQuestProgress(questId: quest.id, rideClientId: self.clientRideId, events: batch) }
    }

    private func showObjectiveToast(_ objective: Objective) {
        recentObjectiveCompletion = objective
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.recentObjectiveCompletion = nil
        }
    }

    // MARK: - Off route and rerouting

    /// Past this far from the first stretch of a new route, the route is for somewhere
    /// the rider has already left.
    private static let staleRerouteMeters = 60.0
    private static let maxStaleReroutes = 2

    private func handleOffRoute(_ update: ProgressUpdate, from position: Coordinate, at now: Date) {
        rerouteAdvisor.observe(isOffRoute: update.isOffRoute, at: now)
        if update.isOffRoute {
            if state == .active {
                _ = transition(to: .offRoute)
                AppLog.navigation.info("off_route \(Int(update.crossTrackDistance), privacy: .public) m")
                emit(.offRoute, at: now)
                startRerouteTicker()
            }
            offRouteSince = rerouteAdvisor.offRouteSince
            rejoin = RejoinGuide(from: position, to: update.snappedPosition)
            considerReroute(now: now)
        } else if state == .offRoute || state == .rerouting {
            // Back on it under their own steam: a new route still on its way is not wanted.
            cancelReroute()
            stopRerouteTicker()
            offRouteSince = nil
            rejoin = nil
            rerouteError = nil
            _ = transition(to: .active)
            AppLog.navigation.info("back_on_route")
        }
    }

    /// The rider started somewhere the route is not. Nothing would say so until
    /// they had moved three fixes' worth, and a rider waiting to be shown the way
    /// does not move.
    private func checkStartIsOnRoute() {
        guard let here = location.lastFix, abs(here.timestamp.timeIntervalSinceNow) < 30, var tracker = progressTracker else { return }
        var update = tracker.update(position: here.coordinate)
        guard update.crossTrackDistance >= RerouteAdvisor.farMeters else { return }
        for _ in 1..<RouteProgressTracker.offRouteConsecutiveUpdates { update = tracker.update(position: here.coordinate) }
        progressTracker = tracker
        progress = update
        lastFix = here
        lastFixReceivedAt = Date()
        handleOffRoute(update, from: here.coordinate, at: here.timestamp)
    }

    /// The time out, for the clock on the screen: the totals only move when a fix comes,
    /// and none come while the rider waits at a light.
    func elapsedSeconds(at now: Date) -> Double {
        guard lastFix != nil, stats.acceptedFixCount > 0, state != .paused, state != .completed else { return stats.elapsedSeconds }
        return stats.elapsedSeconds + max(0, now.timeIntervalSince(lastFixReceivedAt))
    }

    /// "Now", on the fixes' own clock: the time of the last one plus however long ago it came.
    private var fixClockNow: Date {
        guard let lastFix else { return Date() }
        return lastFix.timestamp.addingTimeInterval(Date().timeIntervalSince(lastFixReceivedAt))
    }

    private func considerReroute(now: Date) {
        guard isActive, state == .offRoute, rerouteTask == nil, let position = lastFix?.coordinate else { return }
        guard rerouteAdvisor.shouldReroute(now: now, crossTrackMeters: progress?.crossTrackDistance ?? 0) else { return }
        startReroute(from: position, at: now)
    }

    /// The rider asked for a new route themselves: no waiting on the clock.
    func rerouteNow() {
        guard isActive, state == .offRoute, rerouteTask == nil, let position = lastFix?.coordinate else { return }
        rerouteAdvisor.clearThrottle()
        startReroute(from: position, at: fixClockNow)
    }

    private func startReroute(from position: Coordinate, at now: Date) {
        guard let package, transition(to: .rerouting) else { return }
        isRerouting = true
        rerouteError = nil
        rerouteAdvisor.markRerouted(at: now)
        analytics.track(.routeReroute, properties: ["routeId": package.route.id.uuidString])
        let request = RerouteRequest(
            origin: position,
            progressMeters: progress?.distanceAlongRoute ?? 0,
            completedObjectiveIds: Array(completedObjectiveIDs),
            visitedStopIds: Array(arrivedStops)
        )
        let routeId = package.route.id
        let api = self.api
        rerouteTask = Task { [weak self] in
            let result: Result<RouteOption, Error>
            do {
                result = .success(try await api.reroute(routeId: routeId, request))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finishReroute(result, askedFrom: position)
        }
    }

    private func finishReroute(_ result: Result<RouteOption, Error>, askedFrom origin: Coordinate) {
        rerouteTask = nil
        isRerouting = false
        // Paused, finished or back on the route while it was on its way.
        guard isActive, state == .rerouting else { return }
        switch result {
        case .failure(let error):
            rerouteFailed(error.localizedDescription)
        case .success(let route):
            guard route.path.count >= 2 else { return rerouteFailed("The route that came back was empty") }
            // Only if they have moved: a rider standing in a park is as near to this
            // route's first road as any other answer would put them.
            if let here = lastFix?.coordinate, staleReroutes < Self.maxStaleReroutes,
               GeoMath.distance(here, origin) > Self.staleRerouteMeters {
                var probe = RouteProgressTracker(route: route)
                if probe.update(position: here).crossTrackDistance > Self.staleRerouteMeters {
                    // They kept moving while it was drawn: this is the way from where they
                    // were. Ask again from where they are, at once.
                    staleReroutes += 1
                    AppLog.navigation.info("reroute_stale")
                    _ = transition(to: .offRoute)
                    rerouteAdvisor.clearThrottle()
                    startReroute(from: here, at: fixClockNow)
                    return
                }
            }
            adopt(route)
        }
    }

    private func rerouteFailed(_ reason: String) {
        AppLog.navigation.warning("reroute_failed \(reason, privacy: .public)")
        rerouteAdvisor.markFailed()
        rerouteError = "Couldn't get a new route"
        _ = transition(to: .offRoute)
    }

    private func adopt(_ route: RouteOption) {
        guard let package else { return }
        let newPackage = RoutePackage(route: route, quest: package.quest, pois: route.pois, mapRegion: route.boundingBox ?? package.mapRegion, generatedAt: Date())
        try? routePackages.save(newPackage)
        self.package = newPackage
        var tracker = RouteProgressTracker(route: route)
        if let here = lastFix?.coordinate { progress = tracker.update(position: here) }
        progressTracker = tracker
        rerouteAdvisor.markSucceeded()
        staleReroutes = 0
        offRouteSince = nil
        rejoin = nil
        rerouteError = nil
        stopRerouteTicker()
        _ = transition(to: .active)
        AppLog.navigation.info("rerouted \(Int(route.distanceMeters), privacy: .public) m")
        milestones?.retarget(route: route)
        turns.reset()
        emit(.rerouted, at: lastFix?.timestamp ?? Date())
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        recentReroute = true
        rerouteToastTask?.cancel()
        rerouteToastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.recentReroute = false
        }
        sendWatchSummary()
        sendWatchUpdate(force: true)
        persist(force: true)
    }

    private func cancelReroute() {
        rerouteTask?.cancel()
        rerouteTask = nil
        isRerouting = false
        staleReroutes = 0
    }

    /// Fixes are filtered by distance, so a rider who stops to look at the map sends
    /// none, and the decision to reroute was only ever made when one arrived. This
    /// makes it on a clock as well, for as long as they are off the route.
    private func startRerouteTicker() {
        guard rerouteTicker == nil else { return }
        rerouteTicker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                guard self.isActive, self.state == .offRoute || self.state == .rerouting else {
                    self.rerouteTicker = nil
                    return
                }
                self.considerReroute(now: self.fixClockNow)
            }
        }
    }

    private func stopRerouteTicker() {
        rerouteTicker?.cancel()
        rerouteTicker = nil
    }

    // MARK: - Uploads

    /// This journey as the server is told of it, the same whenever it is told.
    private func serverRide() -> RideCreate {
        RideCreate(
            clientRideId: clientRideId, startedAt: startedAt, questId: quest?.id, bikeId: bikeId, routeId: package?.route.id, title: title,
            activity: activity, quarryId: quarryId,
            // The rider's own day, whose pledge this journey keeps (0.7.3).
            localDate: PledgeWindow.dayString(startedAt)
        )
    }

    private func unconfirmedPoints() -> [RidePoint] { unconfirmedPoints(of: clientRideId) }

    private func unconfirmedPoints(of rideClientId: UUID) -> [RidePoint] {
        persistence.points(rideClientId: rideClientId, onlyPending: true).map {
            RidePoint(latitude: $0.latitude, longitude: $0.longitude, timestamp: $0.timestamp, altitudeMeters: $0.altitude, horizontalAccuracyMeters: $0.horizontalAccuracy, speedMps: $0.speed.flatMap { $0 >= 0 ? $0 : nil }, heartRateBpm: $0.heartRate)
        }
    }

    private func ensureServerRide() async {
        guard ride == nil else { return }
        let journey = clientRideId
        let created = try? await api.createRide(serverRide())
        // The journey may have ended meanwhile, and another begun.
        guard journey == clientRideId, isActive, ride == nil else { return }
        // Deleted by its rider on the server: nothing to send batches to.
        ride = created?.status == .discarded ? nil : created
        if let ride { persistence.upsertActiveRide(clientRideId: clientRideId, serverRideId: ride.id, questId: quest?.id, routeId: package?.route.id, bikeId: bikeId, startedAt: startedAt, state: state) }
    }

    private func uploadPoints(_ batch: [RidePoint]) async {
        // The journey this batch is from: it may have ended by the time there is an answer.
        let clientId = clientRideId
        await ensureServerRide()
        guard clientId == clientRideId, isActive else { return }  // it went with the end of the ride
        guard let rideId = ride?.id else {
            pendingPoints.insert(contentsOf: batch, at: 0)
            return
        }
        if await sync.uploadPoints(rideId: rideId, rideClientId: clientId, points: batch) {
            persistence.markUploaded(batch, rideClientId: clientId)
        }
    }

    private func uploadCells(_ batch: [String], recorder: ExplorationRecorder) async {
        await ensureServerRide()
        guard let rideId = ride?.id else {
            recorder.requeue(batch)
            return
        }
        await sync.uploadCells(rideId: rideId, rideClientId: clientRideId, cells: batch)
        recorder.markUploaded(batch)
    }

    private func pendingCellsFromStore() -> [String] {
        (try? activeRideStore.load())?.pendingCells ?? []
    }

    // MARK: - Watch

    private func sendWatchSummary() {
        // The journey on the lock screen too (0.7.3); a new route keeps the one showing.
        // A journey with no route has one as well (0.9.2).
        liveActivity.begin(activity: activity, questTitle: quest?.title ?? title, units: units)
        // The legend (0.8.0) is on the map as the journey fights it, beside the world's objects.
        let legends = encounterTracker?.objects.filter(\.isLegend) ?? []
        guard let package else {
            // Ride anywhere (0.9.2): no route, only the world round the rider. The summary
            // is still the Watch's sign that the journey started.
            let here = lastFix?.coordinate ?? location.lastFix?.coordinate
            let marks = WatchWorldMarks.select(objects: objectsOnMap + legends, route: [], start: here, quarryId: quarryId, icon: WatchArt.icon(for:))
            watch.send(summary: .roaming(activity: activity, worldMarks: marks), units: units)
            return
        }
        let objectives = (quest?.sortedObjectives ?? []).map { WatchObjective(objective: $0) }
        let stops = package.pois.prefix(12).map {
            WatchStop(id: $0.discoveryId, name: $0.name, latitude: $0.latitude, longitude: $0.longitude, requested: $0.requested == true,
                      category: $0.category.rawValue)
        }
        // The game near the route, and each objective still to do where it is.
        let pending = (quest?.sortedObjectives ?? []).filter { !completedObjectiveIDs.contains($0.id) && $0.status != .completed }
        let worldMarks = WatchWorldMarks.select(
            objects: objectsOnMap + legends, route: package.route.path, start: lastFix?.coordinate ?? package.route.path.first,
            objectives: pending, quarryId: quarryId, icon: WatchArt.icon(for:)
        )
        watch.send(
            summary: WatchRouteSummary(
                questTitle: quest?.title,
                instructions: package.route.instructions,
                objectives: objectives,
                totalDistanceMeters: package.route.distanceMeters,
                routeCoordinates: Self.thinned(package.route.coordinates),
                stops: Array(stops),
                activity: activity.rawValue,
                worldMarks: worldMarks
            ),
            units: units
        )
    }

    /// Journey's end on the wrist, once the server has counted the journey: the
    /// summary arrives on `sync` some seconds after the upload, or not at all while
    /// offline (then the Watch simply stays idle).
    /// A route can be thousands of points; a watch screen is 200 across and the
    /// message has to fit in a WatchConnectivity payload. Keep every nth point, and
    /// always the last one so the line ends where the ride does.
    static func thinned(_ coordinates: [[Double]], limit: Int = 160) -> [[Double]] {
        guard coordinates.count > limit else { return coordinates }
        let stride = Int((Double(coordinates.count) / Double(limit)).rounded(.up))
        var thinned = coordinates.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        if let last = coordinates.last, thinned.last != last { thinned.append(last) }
        return thinned
    }

    private func sendWatchUpdate(force: Bool = false) {
        let nextText: String? = {
            guard let package, let current = progress?.nextInstruction else { return nil }
            return package.route.instructions.first { $0.index > current.index }?.text
        }()
        var objectiveDistance: Double?
        if let objective = currentObjective, let target = objective.coordinate, let position = lastFix?.coordinate {
            objectiveDistance = GeoMath.distance(position, target)
        }
        // Before the ride's first fix, where the phone was a moment ago: the Watch map opens there.
        let here = lastFix?.coordinate ?? location.lastFix.flatMap { abs($0.timestamp.timeIntervalSinceNow) <= Self.freshStartSeconds ? $0.coordinate : nil }
        let update = WatchNavigationUpdate(
            state: state, instruction: progress?.nextInstruction, distanceToInstructionMeters: progress?.distanceToNextInstruction,
            nextInstructionText: nextText, objectiveTitle: currentObjective?.title, objectiveDistanceMeters: objectiveDistance,
            distanceMeters: stats.distanceMeters, elapsedSeconds: stats.elapsedSeconds, elevationGainMeters: stats.elevationGainMeters,
            heartRate: stats.lastHeartRateBpm, speedMps: stats.currentSpeedMps,
            latitude: here?.latitude, longitude: here?.longitude,
            encounterLine: encounterLine, newTerritoryMeters: newTerritoryMeters,
            remainingMeters: state == .active ? progress?.distanceRemaining : nil,
            courseDegrees: course.course,
            fight: encounterTracker?.watchFight(quarryId: quarryId, from: lastFix?.coordinate, icon: WatchArt.icon(for:)),
            goneMarkIds: watchGoneMarkIds,
            districtName: watchDistrictName(),
            stillOut: stillOutPrompt ? true : nil,
            phoneSavesWorkout: health.savesWorkout ? true : nil,
            journeyId: clientRideId
        )
        watch.send(update: update, force: force)
        // The lock screen, throttled by the controller; the last update (completed or cancelled) ends it.
        liveActivity.update(update)
    }

    /// What has been opened, defeated or done on this ride, for the Watch map to take off.
    private var watchGoneMarkIds: [UUID]? {
        WatchWorldMarks.gone(claimed: encounterTracker?.claimedIDs ?? [], done: completedObjectiveIDs, objects: encounterTracker?.objects ?? [])
    }

    /// The rider's district with its title, for this journey only (Core `DistrictLookout`).
    @ObservationIgnored private var districtLookout: (ride: UUID, lookout: DistrictLookout)?

    /// The district the rider is in ("Rotherhithe, the Riverlands"), for the Watch
    /// to name at a standstill (0.9.0): `GET /districts/here` at most once a minute
    /// and once 300 m on, never holding up the ride (the last answer stands
    /// meanwhile), and only while a Watch with the app is there to name it.
    private func watchDistrictName() -> String? {
        if districtLookout?.ride != clientRideId { districtLookout = (clientRideId, DistrictLookout()) }
        guard isActive, let here = lastFix?.coordinate, watch.hasWatchApp,
              districtLookout?.lookout.shouldAsk(from: here, at: Date()) == true else { return districtLookout?.lookout.name }
        let ride = clientRideId
        let api = self.api
        Task { @MainActor [weak self] in
            let answer: String?
            do {
                answer = try await api.districtHere(at: here)?.fullName
            } catch {
                guard let self, self.districtLookout?.ride == ride else { return }
                self.districtLookout?.lookout.failed()
                return
            }
            guard let self, self.districtLookout?.ride == ride else { return }
            self.districtLookout?.lookout.answered(answer)
        }
        return districtLookout?.lookout.name
    }

    // MARK: - Persistence & recovery (spec §72)

    private func persist(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastPersist) >= Config.ridePersistInterval else { return }
        lastPersist = now
        let snapshot = ActiveRideState(
            rideId: ride?.id, clientRideId: clientRideId, questId: quest?.id, routeId: package?.route.id, bikeId: bikeId,
            navigationState: state, startedAt: startedAt, updatedAt: now, stats: stats,
            pendingCells: exploration?.pendingUpload ?? [], visitedCells: Array(exploration?.visitedCells ?? []),
            completedObjectiveIDs: Array(completedObjectiveIDs), pendingObjectiveEvents: pendingObjectiveEvents,
            lastFix: lastFix, lastSegmentIndex: progress?.nearestSegmentIndex ?? 0, title: title, activity: activity.rawValue,
            game: encounterTracker?.gameState(quarryId: quarryId, fights: fightSetup),
            roam: isRoaming ? true : nil,
            newTerritoryMeters: newTerritoryMeters,
            userId: riderId
        )
        let written = (try? activeRideStore.save(snapshot)) != nil
        let full = !persistence.save() || !written
        if full != storageFull { storageFull = full }
    }

    /// An End from the Watch, for the journey it was pressed on. One pressed while the
    /// phone was away can arrive when another journey is under way: that one goes on.
    func end(journey: UUID?) async {
        guard journey == nil || journey == clientRideId else {
            AppLog.watch.notice("watch_end_for_another_journey")
            sendWatchUpdate(force: true)
            return
        }
        await finish()
    }

    func recoverIfNeeded() {
        guard !isActive, !isFinishing, let rider = session.user?.id, let saved = try? activeRideStore.load(), saved.needsRecovery else { return }
        guard !alreadyKept(saved) else { return }
        // Somebody else's, who has signed out since: it waits for them in the queue.
        if let owner = saved.userId, owner != rider { return setAsideUnfinished() }
        guard recoverableRide == nil else { return }
        recoverableRide = saved
        analytics.track(.navigationCrashed, properties: ["clientRideId": saved.clientRideId.uuidString])
    }

    func resumeRecovered() async {
        guard let saved = recoverableRide, !isActive, !isFinishing else { return }
        take(saved)
        completedObjectiveIDs = Set(saved.completedObjectiveIDs)
        turns = TurnAnnouncer(activity: activity)
        statistics = RideStatistics(resuming: saved.stats)
        stats = statistics.snapshot
        newTerritoryMeters = saved.newTerritoryMeters ?? 0
        pendingObjectiveEvents = saved.pendingObjectiveEvents
        sequence = persistence.pointCount(rideClientId: clientRideId)
        machine = NavigationStateMachine(state: .recovery)
        state = .recovery
        if let routeId = saved.routeId, let package = try? routePackages.load(routeId: routeId) {
            self.package = package
            quest = package.quest
            // Home is where the ride began, not where the app closed.
            let began = persistence.points(rideClientId: clientRideId).first.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            configureTrackers(for: package, start: began ?? package.route.path.first ?? saved.lastFix?.coordinate)
            exploration?.restore(visitedCells: saved.visitedCells, pendingUpload: saved.pendingCells, newTerritoryMeters: saved.newTerritoryMeters ?? 0)
            progressTracker?.reset(toSegment: saved.lastSegmentIndex)
        } else if saved.isRoam {
            // Ride anywhere (0.9.2): no route to put back, but the tiles and the world round the rider.
            isRoaming = true
            configureTrackers(for: nil, start: saved.lastFix?.coordinate)
            exploration?.restore(visitedCells: saved.visitedCells, pendingUpload: saved.pendingCells, newTerritoryMeters: saved.newTerritoryMeters ?? 0)
        }
        newCellCount = exploration?.newCellCount ?? 0
        restoreGameLayer(saved)
        // A roam whose world was loaded before the crash carries on refreshing it from
        // the next fix; one that had not loaded it yet loads it with the next fix.
        if isRoaming {
            roamWorldLoaded = saved.game != nil
            roamRefresher = RoamRefresher()
        }
        // Recording first, the server after (0.16.0): with no signal the ride used to wait
        // here for an answer while its rider rode on.
        if !location.isPrecise { location.requestPreciseForRide() }
        location.startTracking(mode: batteryMode)
        transition(to: .active)
        isActive = true
        // Standing still counts from the next fix after a crash (0.9.2).
        startIdleWatch(from: nil)
        health.beginWorkout(startDate: saved.startedAt, activity: activity, missing: saved.updatedAt < Date() ? DateInterval(start: max(saved.startedAt, saved.updatedAt), end: Date()) : nil)
        for fix in savedFixes(saved) { health.record(fix: fix) }
        sendWatchSummary()
        sendWatchUpdate(force: true)
        if watch.hasWatchApp { health.openWatchApp(for: activity) }
        persist(force: true)
        let journey = clientRideId
        opening = Task { [weak self] in
            guard let self else { return }
            if let rideId = saved.rideId, let known = try? await api.ride(id: rideId), journey == clientRideId, isActive, ride == nil { ride = known }
            guard journey == clientRideId, isActive else { return }
            await ensureServerRide()
        }
    }

    /// What a ride cut short said of itself, whichever way it goes on.
    private func take(_ saved: ActiveRideState) {
        recoverableRide = nil
        clientRideId = saved.clientRideId
        startedAt = saved.startedAt
        bikeId = saved.bikeId
        title = saved.title
        activity = saved.activity.flatMap(Activity.init(rawValue:)) ?? .ride
        riderId = saved.userId ?? session.user?.id
        ride = nil
        knownRideId = saved.rideId
    }

    private func savedFixes(_ saved: ActiveRideState) -> [LocationFix] {
        persistence.points(rideClientId: saved.clientRideId).map {
            LocationFix(coordinate: Coordinate(latitude: $0.latitude, longitude: $0.longitude), timestamp: $0.timestamp, altitude: $0.altitude,
                        horizontalAccuracy: $0.horizontalAccuracy, speed: $0.speed, heartRate: $0.heartRate)
        }
    }

    func finishRecovered() async {
        guard let saved = recoverableRide, !isActive, !isFinishing else { return }
        take(saved)
        completedObjectiveIDs = Set(saved.completedObjectiveIDs)
        statistics = RideStatistics(resuming: saved.stats)
        stats = statistics.snapshot
        newTerritoryMeters = saved.newTerritoryMeters ?? 0
        pendingObjectiveEvents = saved.pendingObjectiveEvents
        quest = nil
        if let routeId = saved.routeId, let package = try? routePackages.load(routeId: routeId) {
            self.package = package
            quest = package.quest
        }
        isRoaming = saved.isRoam && package == nil
        // What the phone claimed before the crash goes with the ride.
        newCellCount = exploration?.newCellCount ?? 0
        restoreGameLayer(saved)
        machine = NavigationStateMachine(state: .recovery)
        state = .recovery
        await finish()
    }

    /// The game layer back after a crash (0.7.2): the same things in play, what was
    /// claimed kept, and the fights folded again over the fixes saved so far. A
    /// snapshot from before 0.7.2 has none, and the ride goes on without it.
    private func restoreGameLayer(_ saved: ActiveRideState) {
        guard let game = saved.game else { return }
        let tracker = EncounterTracker(restoring: game, activity: activity, indexing: cellIndexing, replaying: savedFixes(saved))
        encounterTracker = tracker
        fightSetup = game.fights
        quarryId = game.quarryId
        objectsOnMap = tracker.objects.filter { !tracker.claimedIDs.contains($0.id) && !$0.isLegend }
        legendOnMap = tracker.objects.first { $0.isLegend && !tracker.claimedIDs.contains($0.id) }
    }

    func discardRecovered() {
        liveActivity.end()
        if let saved = recoverableRide { persistence.deleteActiveRide(clientRideId: saved.clientRideId) }
        recoverableRide = nil
        try? activeRideStore.clear()
    }

    // MARK: - A journey left standing (0.9.2)

    /// Asked about every journey once the server's `ride_anywhere` is on; a roam always.
    private var asksWhenIdle: Bool { isRoaming || session.isEnabled(FeatureFlag.rideAnywhere) }

    private func startIdleWatch(from fix: LocationFix?) {
        idleTicker?.cancel()
        idleTicker = nil
        guard asksWhenIdle else {
            idleWatch = nil
            return
        }
        idleWatch = IdleWatch(endsItself: isRoaming, startedAt: fix?.timestamp, at: fix?.coordinate)
        // Fixes stop when the rider does: the clock is what notices.
        idleTicker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self, self.isActive else { return }
                self.checkIdle(at: self.fixClockNow)
            }
        }
    }

    /// What standing still this long calls for at `now` (the fixes' clock).
    func checkIdle(at now: Date) {
        guard isActive, var idle = idleWatch else { return }
        let actions = idle.tick(at: now, paused: state == .paused)
        idleWatch = idle
        for action in actions { perform(idle: action) }
    }

    private func perform(idle action: IdleWatch.Action) {
        switch action {
        case .saveBattery:
            location.apply(mode: .endurance)
            watch.configure(batteryMode: .endurance)
            AppLog.navigation.info("idle_endurance")
        case .ask(let minutes):
            stillOutPrompt = true
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            AppLog.navigation.info("idle_asked \(minutes, privacy: .public)")
            sendWatchUpdate(force: true)
        case .end(let lastMoved):
            AppLog.navigation.info("idle_roam_ended")
            Task { await self.finish(trimmedTo: lastMoved) }
        case .moving:
            stillOutPrompt = false
            location.apply(mode: batteryMode)
            watch.configure(batteryMode: batteryMode)
            sendWatchUpdate(force: true)
        }
    }

    /// "Keep going": the question goes. The GPS stays low until the rider moves.
    func keepGoing() {
        idleWatch?.keepGoing()
        stillOutPrompt = false
        sendWatchUpdate(force: true)
    }

    // MARK: - Helpers

    @discardableResult
    private func transition(to target: NavigationState) -> Bool {
        do {
            try machine.transition(to: target)
            state = machine.state
            return true
        } catch {
            AppLog.navigation.debug("illegal_transition \(self.state.rawValue, privacy: .public) -> \(target.rawValue, privacy: .public)")
            return false
        }
    }

    /// Within this far, a stop is "here"; beyond it the card goes away again.
    private static let stopInSight: Double = 250
    private static let stopArrived: Double = 60

    /// The nearest stop the rider asked for that is within sight and not yet visited.
    /// Incidental places found along the route are not announced: they did not ask.
    private func updateNearbyStop(from coordinate: Coordinate) {
        let asked = (package?.pois ?? []).filter { $0.requested == true }
        guard !asked.isEmpty else { return }
        let closest = asked
            .map { ($0, GeoMath.distance(coordinate, $0.coordinate)) }
            .filter { $0.1 <= Self.stopInSight && !arrivedStops.contains($0.0.discoveryId) }
            .min { $0.1 < $1.1 }
        if let (poi, distance) = closest {
            if nearbyStop?.discoveryId != poi.discoveryId {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                analytics.track(.discoveryFound, properties: ["discoveryId": poi.discoveryId.uuidString, "requested": "true"])
            }
            nearbyStop = poi
            if distance <= Self.stopArrived { arrivedStops.insert(poi.discoveryId) }
        } else {
            nearbyStop = nil
        }
    }

    /// With no package (Ride anywhere, 0.9.2) there is nothing to follow and no quest,
    /// but the tiles are counted all the same.
    private func configureTrackers(for package: RoutePackage?, start: Coordinate?) {
        progressTracker = package.map { RouteProgressTracker(route: $0.route) }
        objectiveTracker = nil
        currentObjective = nil
        let origin = start ?? package?.route.path.first ?? Coordinate(latitude: 0, longitude: 0)
        if let quest = quest ?? package?.quest {
            objectiveTracker = ObjectiveTracker(objectives: quest.objectives, start: origin, completed: completedObjectiveIDs)
            currentObjective = objectiveTracker?.pendingObjectives.first
        }
        exploration = ExplorationRecorder(indexing: cellIndexing, resolution: session.config?.h3Resolution ?? ExplorationDefaults.h3Resolution, knownCells: knownCells,
                                          batchSize: Config.explorationFlushCells, flushInterval: Config.explorationFlushInterval)
    }
}
