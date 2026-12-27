import Foundation
import Observation
import RoadsAndRunesCore

/// Dependency container. Built once at launch and injected through the
/// SwiftUI environment; previews use `AppContainer.preview` (MockAPI).
@MainActor
@Observable
final class AppContainer {
    let api: any RoadsAndRunesAPI
    let session: SessionStore
    let location: LocationService
    let health: HealthKitService
    let analytics: AnalyticsSink
    let persistence: PersistenceService
    let cellIndexing: H3CellIndexing
    let routePackages: FileRoutePackageStore
    /// The last world loaded, kept beside the route packages for a ride started offline (0.7.2).
    let worldCache: FileWorldCacheStore
    let activeRideStore: FileActiveRideStore
    let watch: WatchSessionService
    let sync: SyncService
    let rideRecorder: RideRecorder
    let mapPreferences: MapPreferencesStore
    let rideAudio: RideAudio
    let nudges: NudgeScheduler
    /// Today's and tomorrow's pledge (0.7.3).
    let pledges: PledgeStore
    /// The legend awake and the treasure maps' clues (0.8.0).
    let legends: LegendStore
    /// The districts passed through and the one here (0.9.0).
    let districts: DistrictStore

    /// Pending Strava OAuth code delivered through the URL scheme.
    var pendingStravaCode: String?

    init(api: (any RoadsAndRunesAPI)? = nil, inMemory: Bool = false) {
        let analytics = OSLogAnalytics()
        let useMock = api == nil && (ProcessInfo.processInfo.environment["RR_MOCK_API"] == "1" || Self.isPreview)
        // UI tests (RR_UI_TEST=1) start every launch signed out, with nothing cached and no Health sheet.
        // One that closes the app and opens it again (RR_UI_KEEP=1) finds things as a phone would.
        let uiTesting = Self.isUITesting && ProcessInfo.processInfo.environment["RR_UI_KEEP"] != "1"
        let tokenStore = KeychainTokenStore()
        if uiTesting { tokenStore.clear() }
        let resolvedAPI: any RoadsAndRunesAPI = api ?? (useMock ? MockAPI() : APIClient(baseURL: Config.apiBaseURL, tokenStore: tokenStore))
        let directory = Self.storageDirectory()
        let persistence = PersistenceService(inMemory: inMemory || uiTesting)
        let location = LocationService(analytics: analytics, live: !inMemory && !Self.isPreview)
        let health = HealthKitService(enabled: !inMemory && !Self.isUITesting)
        let watch = WatchSessionService()
        let sessionMemory = SessionMemory(url: inMemory || Self.isPreview || useMock ? nil : directory.appendingPathComponent("session.json"))
        if uiTesting { sessionMemory.clear() }
        let session = SessionStore(api: resolvedAPI, memory: sessionMemory)
        let routes = directory.appendingPathComponent("routes", isDirectory: true)
        let routePackages = FileRoutePackageStore(directory: routes)
        // In tests the last world is kept apart, so one test's world is not another's.
        let worldCache = FileWorldCacheStore(directory: inMemory
            ? FileManager.default.temporaryDirectory.appendingPathComponent("rr-world-\(UUID().uuidString)", isDirectory: true)
            : routes)
        let activeRideStore = FileActiveRideStore(directory: directory)
        if uiTesting {
            try? activeRideStore.clear()
            try? worldCache.clear()
        }
        let pendingURL = inMemory || uiTesting ? nil : directory.appendingPathComponent("pending-reckoning.json")
        let sync = SyncService(api: resolvedAPI, persistence: persistence, session: session, analytics: analytics, pendingURL: pendingURL)
        let preferences = MapPreferencesStore()
        // Tests, previews and UI runs make no sound and never touch the audio session
        // (a UI run can ask for it, to exercise the engine: RR_RIDE_AUDIO=1).
        let wantsAudio = !uiTesting || ProcessInfo.processInfo.environment["RR_RIDE_AUDIO"] == "1"
        let audio = RideAudio(enabled: !inMemory && !Self.isPreview && wantsAudio) { preferences.rideSound }
        let recorder = RideRecorder(
            api: resolvedAPI, location: location, health: health, watch: watch, sync: sync, persistence: persistence,
            cellIndexing: H3CellIndexing(), activeRideStore: activeRideStore, routePackages: routePackages, worldCache: worldCache,
            analytics: analytics, session: session, audio: audio
        )
        self.api = resolvedAPI
        self.analytics = analytics
        self.persistence = persistence
        self.location = location
        self.health = health
        self.watch = watch
        self.session = session
        self.cellIndexing = H3CellIndexing()
        self.routePackages = routePackages
        self.worldCache = worldCache
        self.activeRideStore = activeRideStore
        self.sync = sync
        self.rideRecorder = recorder
        self.mapPreferences = preferences
        self.rideAudio = audio
        let nudges = NudgeScheduler(active: !inMemory && !uiTesting && !Self.isPreview)
        self.nudges = nudges
        self.pledges = PledgeStore(api: resolvedAPI, session: session, nudges: nudges)
        self.legends = LegendStore(api: resolvedAPI, worldCache: worldCache)
        self.districts = DistrictStore(api: resolvedAPI)
        // Signature haptics (0.8.0) at rest only, and never from tests or previews.
        SignatureHapticsPlayer.shared.isRiding = { [weak recorder] in recorder?.isActive ?? false }
        SignatureHapticsPlayer.shared.enabled = !inMemory && !uiTesting && !Self.isPreview
        watch.onCommand = { [weak recorder] command, journey in
            Task { @MainActor in
                guard let recorder else { return }
                // Queued on the wrist for a journey that is over: not for this one.
                if command != .end, let journey, journey != recorder.clientRideId { return }
                switch command {
                case .pause: recorder.pause()
                case .resume: recorder.resume()
                case .end: await recorder.end(journey: journey)
                case .keepGoing: recorder.keepGoing()
                }
            }
        }
        // Journey's end on the wrist, whenever the counted summary arrives. One for a
        // journey that ended over an hour ago would only puzzle the rider.
        sync.onSummary = { [weak watch] summary in
            if let ended = summary.ride.endedAt, Date().timeIntervalSince(ended) > 3600 { return }
            watch?.send(journeyEnd: WatchJourneyEnd(summary: summary, placeIcon: WatchArt.icon(for:)))
        }
        watch.onHeartRate = { [weak recorder] bpm in
            Task { @MainActor in recorder?.record(heartRate: bpm) }
        }
        // A journey asked for on the wrist (0.7.3) is planned and started without a tap.
        watch.onStartRequest = { start in
            await QuickStartCoordinator.shared.handle(start, autoStart: true).value == .started
        }
        health.onHeartRate = { [weak recorder] bpm in
            Task { @MainActor in recorder?.record(heartRate: bpm) }
        }
        // Rides that waited for this rider, and one cut short on this phone.
        session.onSignedIn = { [weak recorder, weak sync] in
            recorder?.recoverIfNeeded()
            Task { await sync?.resumePendingUploads() }
        }
    }

    func bootstrap() async {
        // Quick starts (0.7.3) plan from this container; one asked for before it was up is planned now.
        QuickStartCoordinator.shared.attach(self)
        watch.activate()
        // A ride cut short, and the rider's own world, do not wait for the server.
        session.openRemembered()
        if session.isRemembered { rideRecorder.recoverIfNeeded() }
        await session.bootstrap()
        rideRecorder.recoverIfNeeded()
        await sync.resumePendingUploads()
        // A ride that ended before the app was last closed may still be owed its summary.
        Task { await sync.resumeReckoning() }
    }

    /// The app is in the hand again: whatever is waiting is tried now.
    func becameActive() async {
        await session.refreshIfRemembered()
        await sync.resumePendingUploads()
    }

    /// The account, on the server and on this phone: nothing of it waits here to be sent
    /// under whoever signs in next.
    func deleteAccount() async -> Bool {
        let rider = session.user?.id
        guard !rideRecorder.isActive, await session.deleteAccount() else { return false }
        rideRecorder.recoverableRide = nil
        sync.forgetAll(of: rider)
        try? activeRideStore.clear()
        try? FileManager.default.removeItem(at: Self.ridePhotosDirectory())
        forgetRider()
        return true
    }

    /// How long signing out waits for rides still to be sent.
    static let signOutWaits: TimeInterval = 8

    /// Signs out. A ride not sent yet stays on this phone with its rider's name on it, and
    /// is sent when they sign in again; everything else kept here for speed is let go, so
    /// the next rider does not open on somebody else's world.
    func signOut() async {
        guard !rideRecorder.isActive else { return }
        if let rider = session.user?.id { persistence.claimUnnamedUploads(for: rider) }
        rideRecorder.setAsideUnfinished()
        if sync.unsentRides > 0 {
            var finished = false
            let sending = Task { await sync.resumePendingUploads(); finished = true }
            let gaveUp = Date().addingTimeInterval(Self.signOutWaits)
            while !finished, Date() < gaveUp { try? await Task.sleep(for: .milliseconds(100)) }
            sending.cancel()
        }
        await session.signOut()
        sync.signedOut()
        persistence.removeCachedQuests()
        forgetRider()
    }

    private func forgetRider() {
        try? worldCache.clear()
        for id in (try? routePackages.storedRouteIDs()) ?? [] { try? routePackages.delete(routeId: id) }
        PlanMemory.forgetAll()
        TypingConsent.forget()
        LetterDraft.shared.text = ""
        nudges.cancelPledgeReminder()
        watch.idleQuests = []
        watch.idleQuestsFetchedAt = nil
        pledges.forget()
        legends.forget()
        districts.forget()
        WidgetSnapshotWriter.shared.forget()
    }

    func handle(url: URL) {
        guard url.scheme == "roadsandrunes", url.host == "strava" else { return }
        let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        pendingStravaCode = code
    }

    static var isPreview: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    /// One UI test launches with the prologue (RR_SHOW_PROLOGUE=1); the rest skip it.
    static var showsPrologueInUITest: Bool {
        ProcessInfo.processInfo.environment["RR_SHOW_PROLOGUE"] == "1"
    }

    static var isUITesting: Bool {
        ProcessInfo.processInfo.environment["RR_UI_TEST"] == "1"
    }

    /// Photographs taken for a quest. They stay on this phone.
    static func ridePhotosDirectory() -> URL {
        storageDirectory().appendingPathComponent("RidePhotos", isDirectory: true)
    }

    static func storageDirectory() -> URL {
        let fm = FileManager.default
        if let group = fm.containerURL(forSecurityApplicationGroupIdentifier: Config.appGroup) {
            return group.appendingPathComponent("RoadsAndRunes", isDirectory: true)
        }
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return documents.appendingPathComponent("RoadsAndRunes", isDirectory: true)
    }

    @MainActor static let preview: AppContainer = AppContainer(api: MockAPI(), inMemory: true)
}

/// Client-side map/battery preferences persisted in UserDefaults; the server
/// copy in `UserSettings` is the source of truth when signed in.
@MainActor
@Observable
final class MapPreferencesStore {
    private let defaults = UserDefaults.standard

    var mapStyle: MapStyle {
        didSet { defaults.set(mapStyle.rawValue, forKey: "mapStyle") }
    }

    var batteryMode: BatteryMode {
        didSet { defaults.set(batteryMode.rawValue, forKey: "batteryMode") }
    }

    /// Every mark on the World map (0.11.0). Off, it shows quests, chests and creatures;
    /// on, also rune stones, lairs, hidden places, rune shapes ridden and district names.
    var showEverything: Bool {
        didSet { defaults.set(showEverything, forKey: "showEverything") }
    }

    /// The hexagons on the World map: which ones have been explored and which have not.
    var showTiles: Bool {
        didSet { defaults.set(showTiles, forKey: "showTiles") }
    }

    /// Ground not explored yet, covered on the World map. A switch for test builds where the server does not
    /// draw it (`ink_fog`) already (docs/SKINS.md).
    var showFog: Bool {
        didSet { defaults.set(showFog, forKey: "showFog") }
    }

    /// How much of a ride is heard: nothing, chimes, or chimes and a voice. Chimes
    /// to begin with; the voice is something to ask for.
    var rideSound: RideSound {
        didSet { defaults.set(rideSound.rawValue, forKey: "rideSound") }
    }

    init() {
        rideSound = RideSound(rawValue: defaults.string(forKey: "rideSound") ?? "") ?? .chimes
        showEverything = defaults.bool(forKey: "showEverything")
        showTiles = defaults.bool(forKey: "showTiles")
        showFog = defaults.object(forKey: "showFog") as? Bool ?? true
        mapStyle = MapStyle(rawValue: defaults.string(forKey: "mapStyle") ?? "") ?? .adventure
        batteryMode = BatteryMode(rawValue: defaults.string(forKey: "batteryMode") ?? "") ?? .balanced
    }

    func apply(settings: UserSettings) {
        if settings.mapStyle != .unknown { mapStyle = settings.mapStyle }
        if settings.batteryMode != .unknown { batteryMode = settings.batteryMode }
    }
}
