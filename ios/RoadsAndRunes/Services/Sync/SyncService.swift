import Foundation
import Network
import Observation
import RoadsAndRunesCore
import SwiftData
import UIKit

/// A ride that has ended and whose summary has not arrived yet: what the phone
/// itself knows about it, to show while the server counts, and enough to ask for
/// the summary again after the app has been closed.
struct PendingReckoning: Codable, Hashable {
    var rideId: UUID?
    var clientRideId: UUID
    var title: String
    var endedAt: Date
    var distanceMeters: Double
    var elapsedSeconds: Double
    var newTerritoryMeters: Double
    /// "Opened: Old chest": what the phone saw taken, which the server may yet overrule.
    var claimed: [String]
    var objectivesDone: Int
    /// Ride, run or walk, so the holding screen says which; nil from a build before it was kept.
    var activity: Activity?
}

/// Uploads ride data when the network allows and replays anything that
/// failed. The ride itself never depends on this succeeding (spec §71).
@MainActor
@Observable
final class SyncService {
    enum Kind: String { case points, cells, questProgress, rideComplete }

    fileprivate struct Envelope: Codable {
        var rideId: UUID?
        var questId: UUID?
        var points: [RidePoint]?
        var cells: [String]?
        var events: [ObjectiveEvent]?
        var completion: RideComplete?
        /// What the server needs to know the ride at all, for one that never reached it
        /// while it was ridden (0.9.3). Absent from a build before it was kept.
        var create: RideCreate?
    }

    /// The server takes 20,000 fixes with the end of a ride and 5,000 in a batch: a long
    /// ride with no signal has more, and the rest go ahead of it.
    private static let pointsWithCompletion = 4000

    /// The end of a ride on its way now: stored already, so the replay leaves it alone.
    private var sending: UUID?
    /// Tries again on its own while something waits, less often each time it fails.
    private var retryTask: Task<Void, Never>?
    private var retries = 0
    /// Refused for being too much, or too many in a day: kept, and not sent again by itself
    /// until the app is next opened.
    private var heldBack: Set<UUID> = []

    var latestSummary: AdventureSummary?
    /// Called once for each summary that arrives, however late (the app reopened
    /// offline, the phone was locked): the Watch's Journey's end hangs off it.
    @ObservationIgnored var onSummary: ((AdventureSummary) -> Void)?
    /// Called with a ride's own id once the server has all of it: nothing kept of it is needed.
    @ObservationIgnored var onRideSent: ((UUID) -> Void)?
    /// The ride just ended, until its summary comes. Kept on disk: ending a ride
    /// used to drop the rider on the tabs with nothing, and a summary that arrived
    /// after the app was closed was never seen at all.
    private(set) var pending: PendingReckoning?
    /// The rider chose to carry on while the server counts; the summary still finds them.
    var holdingHidden = false
    /// Asked for two minutes and still not there: it will be in the Journal.
    private(set) var pollTimedOut = false
    private(set) var isOnline = true
    private(set) var pendingCount = 0
    private(set) var isPolling = false

    private let api: any RoadsAndRunesAPI
    private let persistence: PersistenceService
    private let session: SessionStore
    private let analytics: AnalyticsSink
    private let monitor = NWPathMonitor()
    private var replaying = false
    /// Where the pending ride is kept between launches; nil in tests and previews.
    private let pendingURL: URL?
    /// Older than this, a pending ride is not waited for any more: it is in the Journal.
    private static let pendingMaxAge: TimeInterval = 3 * 86_400

    init(api: any RoadsAndRunesAPI, persistence: PersistenceService, session: SessionStore, analytics: AnalyticsSink, pendingURL: URL? = nil) {
        self.api = api
        self.persistence = persistence
        self.session = session
        self.analytics = analytics
        self.pendingURL = pendingURL
        if let pendingURL, let data = try? Data(contentsOf: pendingURL), let saved = try? JSONCoding.decode(PendingReckoning.self, from: data),
           Date().timeIntervalSince(saved.endedAt) < Self.pendingMaxAge {
            pending = saved
            // Not thrown at them on launch: it arrives as the summary when it is ready.
            holdingHidden = true
        }
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let online = path.status == .satisfied
                let cameOnline = online && !self.isOnline
                self.isOnline = online
                if cameOnline {
                    await self.session.refreshIfRemembered()
                    await self.resumePendingUploads()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.roadsandrunes.sync.network"))
    }

    /// The server knows this ride, and that its rider deleted it.
    private struct RideWasDeleted: Error {}

    // MARK: Enqueue

    /// Whether the server has them now; if not they are queued, and the caller's own copy
    /// goes with the end of the ride as well.
    @discardableResult
    func uploadPoints(rideId: UUID?, rideClientId: UUID, points: [RidePoint]) async -> Bool {
        guard !points.isEmpty else { return true }
        return await perform(kind: .points, rideClientId: rideClientId, envelope: Envelope(rideId: rideId, points: points))
    }

    func uploadCells(rideId: UUID?, rideClientId: UUID, cells: [String]) async {
        guard !cells.isEmpty else { return }
        await perform(kind: .cells, rideClientId: rideClientId, envelope: Envelope(rideId: rideId, cells: cells))
    }

    func reportQuestProgress(questId: UUID, rideClientId: UUID, events: [ObjectiveEvent]) async {
        guard !events.isEmpty else { return }
        await perform(kind: .questProgress, rideClientId: rideClientId, envelope: Envelope(questId: questId, events: events))
    }

    /// Ends the ride on the server. Whatever of it is still queued goes with it, so the
    /// journey is counted whole; `create` makes the ride first if the server never had it.
    func completeRide(rideId: UUID?, rideClientId: UUID, completion: RideComplete, create: RideCreate? = nil) async {
        await send(keep(rideId: rideId, rideClientId: rideClientId, completion: completion, create: create, userId: session.user?.id))
    }

    /// The end of a ride on this phone, and whether it is on the phone's storage or only in memory.
    struct KeptRide {
        fileprivate var upload: PendingUpload
        fileprivate var envelope: Envelope
        var isSafe: Bool
    }

    /// Queues the end of a ride before anything else is let go of (0.16.0). Nothing here
    /// waits: the caller may clear its own copy once this says the ride `isSafe`.
    func keep(rideId: UUID?, rideClientId: UUID, completion: RideComplete, create: RideCreate? = nil, userId: UUID?) -> KeptRide {
        var whole = completion
        let queued = persistence.pendingUploads(for: userId).filter { $0.rideClientId == rideClientId }
        var folded: [PendingUpload] = []
        for upload in queued {
            guard let envelope = try? JSONCoding.decode(Envelope.self, from: upload.payload) else { continue }
            switch Kind(rawValue: upload.kind) {
            case .points: whole.points.append(contentsOf: envelope.points ?? [])
            case .cells: whole.cellsVisited.append(contentsOf: envelope.cells ?? [])
            default: continue
            }
            folded.append(upload)
        }
        if !folded.isEmpty {
            var seen = Set<Date>()
            // A ride trimmed to where it last moved leaves the fixes after that out.
            whole.points = whole.points.filter { $0.timestamp <= completion.endedAt && seen.insert($0.timestamp).inserted }.sorted { $0.timestamp < $1.timestamp }
            whole.cellsVisited = Array(Set(whole.cellsVisited))
        }
        // Kept before it is sent: the server can take seconds to wake, and the app may be
        // closed in those seconds.
        let envelope = Envelope(rideId: rideId, completion: whole, create: create)
        // Every field of it is plain numbers, dates and text: there is nothing in it that cannot be written.
        let payload = (try? JSONCoding.encode(envelope)) ?? Data()
        let kept = persistence.enqueue(kind: Kind.rideComplete.rawValue, rideClientId: rideClientId, payload: payload, userId: userId)
        let safe = !payload.isEmpty && persistence.save()
        if safe { folded.forEach(persistence.remove) }
        recount()
        return KeptRide(upload: kept, envelope: envelope, isSafe: safe)
    }

    /// Sends a kept ride now, going on for as long as iOS allows if the phone is locked.
    /// True when the server has it; otherwise it stays queued.
    @discardableResult
    func send(_ kept: KeptRide) async -> Bool {
        // It is somebody else's who has signed out: it waits for them.
        if let owner = kept.upload.userId, owner != session.user?.id { return false }
        sending = kept.upload.id
        let sent = await BackgroundWork.run("ride-upload") {
            do {
                try await self.send(kind: .rideComplete, envelope: kept.envelope, rideClientId: kept.upload.rideClientId)
                self.persistence.remove(kept.upload)
                return true
            } catch is RideWasDeleted {
                self.letGo(of: kept.upload.rideClientId)
                return true
            } catch {
                self.note(error, on: kept.upload)
                AppLog.sync.warning("upload_deferred kind=rideComplete error=\(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        sending = nil
        recount()
        if !sent { scheduleRetry() }
        return sent
    }

    private func recount() {
        pendingCount = persistence.pendingUploads(for: session.user?.id).count
    }

    /// The end of this ride is queued here already.
    func holds(rideClientId: UUID) -> Bool {
        persistence.pendingUploads().contains { $0.kind == Kind.rideComplete.rawValue && $0.rideClientId == rideClientId }
    }

    /// Whole rides this rider has ended that the server does not have yet.
    var unsentRides: Int {
        persistence.pendingUploads(for: session.user?.id).filter { $0.kind == Kind.rideComplete.rawValue }.count
    }

    @discardableResult
    private func perform(kind: Kind, rideClientId: UUID, envelope: Envelope) async -> Bool {
        // Whoever rode it, even if they have signed out by the time it fails.
        let owner = session.user?.id
        do {
            try await send(kind: kind, envelope: envelope, rideClientId: rideClientId)
            return true
        } catch {
            AppLog.sync.warning("upload_deferred kind=\(kind.rawValue, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
            if let data = try? JSONCoding.encode(envelope) {
                note(error, on: persistence.enqueue(kind: kind.rawValue, rideClientId: rideClientId, payload: data, userId: owner))
                recount()
            }
            scheduleRetry()
            return false
        }
    }

    private func send(kind: Kind, envelope: Envelope, rideClientId: UUID?) async throws {
        switch kind {
        case .points:
            guard let rideId = envelope.rideId, let points = envelope.points else { throw APIError.invalidURL }
            _ = try await api.uploadRidePoints(id: rideId, RidePointsBatch(points: points))
        case .cells:
            guard let rideId = envelope.rideId, let cells = envelope.cells else { throw APIError.invalidURL }
            _ = try await api.uploadRideExploration(id: rideId, RideCellsBatch(cellsVisited: cells))
        case .questProgress:
            guard let questId = envelope.questId, let events = envelope.events else { throw APIError.invalidURL }
            _ = try await api.reportQuestProgress(id: questId, events: events)
        case .rideComplete:
            guard let completion = envelope.completion else { throw APIError.invalidURL }
            var rideId = try await serverRideId(for: envelope, completion: completion, rideClientId: rideClientId)
            if envelope.rideId != nil {
                do { try await end(rideId, with: completion) } catch let error as APIError where error.isNotFound {
                    // Deleted by its rider, or lost by the server: asking by the phone's own id tells which.
                    rideId = try await madeRideId(for: envelope, completion: completion, rideClientId: rideClientId)
                    try await end(rideId, with: completion)
                }
            } else {
                try await end(rideId, with: completion)
            }
            if let rideClientId { onRideSent?(rideClientId) }
            analytics.track(.rideCompleted, properties: ["rideId": rideId.uuidString])
            if pending != nil, pending?.rideId == nil {
                pending?.rideId = rideId
                savePending()
            }
            Task { await self.pollSummary(rideId: rideId) }
        }
    }

    private func end(_ rideId: UUID, with whole: RideComplete) async throws {
        var completion = whole
        while completion.points.count > Self.pointsWithCompletion {
            let batch = Array(completion.points.prefix(Self.pointsWithCompletion))
            _ = try await api.uploadRidePoints(id: rideId, RidePointsBatch(points: batch))
            completion.points.removeFirst(batch.count)
        }
        _ = try await api.completeRide(id: rideId, completion)
    }

    /// The server's id for a ride it may never have heard of. A ride begun with no signal
    /// used to be queued with no id: every replay failed, and after fifty it was deleted.
    /// Creating is idempotent on the phone's own id, so asking twice makes one ride.
    private func serverRideId(for envelope: Envelope, completion: RideComplete, rideClientId: UUID?) async throws -> UUID {
        if let rideId = envelope.rideId { return rideId }
        return try await madeRideId(for: envelope, completion: completion, rideClientId: rideClientId)
    }

    private func madeRideId(for envelope: Envelope, completion: RideComplete, rideClientId: UUID?) async throws -> UUID {
        if let create = envelope.create { return try await made(create) }
        // Queued by a build before 0.9.3: what the end of the ride says about its start.
        guard let rideClientId else { throw APIError.invalidURL }
        let startedAt = completion.points.first?.timestamp ?? completion.endedAt.addingTimeInterval(-Double(completion.durationSeconds))
        return try await made(RideCreate(clientRideId: rideClientId, startedAt: startedAt))
    }

    private func made(_ create: RideCreate) async throws -> UUID {
        let ride = try await api.createRide(create)
        if ride.status == .discarded { throw RideWasDeleted() }
        return ride.id
    }

    /// The rider deleted this ride: nothing of it is sent, and nobody waits for its summary.
    private func letGo(of rideClientId: UUID?) {
        guard let rideClientId else { return }
        for upload in persistence.pendingUploads() where upload.rideClientId == rideClientId { persistence.remove(upload) }
        if pending?.clientRideId == rideClientId { clearPending() }
        onRideSent?(rideClientId)
    }

    private func note(_ error: Error, on upload: PendingUpload) {
        if (error as? APIError)?.isLimit == true { heldBack.insert(upload.id) }
    }

    // MARK: Replay

    /// A queued upload is given up on only when it can do no good: a ride is never
    /// dropped for failing often, only when the server says it has no such ride.
    private func isHopeless(_ upload: PendingUpload, kind: Kind, error: Error) -> Bool {
        guard upload.attempts > 50 else { return false }
        return kind != .rideComplete || (error as? APIError)?.isNotFound == true
    }

    /// Sends whatever waits for the rider signed in, and only theirs.
    func resumePendingUploads() async {
        guard !replaying else { return }
        replaying = true
        defer { replaying = false }
        retryTask?.cancel()
        retryTask = nil
        let rider = session.user?.id
        if let rider { persistence.claimUnnamedUploads(for: rider) }
        await BackgroundWork.run("ride-uploads") { await self.replay(for: rider) }
        recount()
        if persistence.pendingUploads(for: rider).isEmpty { retries = 0 } else { scheduleRetry() }
    }

    private func replay(for rider: UUID?) async {
        var deleted = Set<UUID>()
        // Their journeys are read first: an upload already removed must not be touched.
        for (journey, upload) in persistence.pendingUploads(for: rider).map({ ($0.rideClientId, $0) }) {
            if let journey, deleted.contains(journey) { continue }
            guard upload.id != sending, !heldBack.contains(upload.id) else { continue }
            // Signed out, or somebody else signed in, while the last one was on its way.
            guard session.user?.id == rider else { return }
            guard let kind = Kind(rawValue: upload.kind), let envelope = try? JSONCoding.decode(Envelope.self, from: upload.payload) else {
                persistence.remove(upload)
                continue
            }
            do {
                try await send(kind: kind, envelope: envelope, rideClientId: upload.rideClientId)
                persistence.remove(upload)
                retries = 0
            } catch is RideWasDeleted {
                if let journey { deleted.insert(journey) }
                letGo(of: journey)
            } catch {
                note(error, on: upload)
                // Not signed in any more: nothing is wrong with the ride.
                if let apiError = error as? APIError, case .unauthenticated = apiError { return }
                upload.attempts += 1
                upload.lastError = error.localizedDescription
                persistence.save()
                if isHopeless(upload, kind: kind, error: error) {
                    AppLog.sync.error("upload_dropped kind=\(kind.rawValue, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
                    persistence.remove(upload)
                }
                if let apiError = error as? APIError, case .network = apiError { return }  // still offline; try later
            }
        }
    }

    /// Fifteen seconds, then twice as long each time, up to a quarter of an hour.
    static func retryDelay(after failures: Int) -> TimeInterval {
        min(900, 15 * pow(2, Double(min(max(0, failures), 10))))
    }

    /// Whether another try is on the clock.
    var isRetrying: Bool { retryTask != nil }

    private func scheduleRetry() {
        guard retryTask == nil, let rider = session.user?.id else { return }
        guard persistence.pendingUploads(for: rider).contains(where: { !heldBack.contains($0.id) }) else { return }
        let delay = Self.retryDelay(after: retries)
        retries += 1
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            await self.resumePendingUploads()
        }
    }

    // MARK: Summary polling (spec §40)

    func pollSummary(rideId: UUID, maxAttempts: Int = 40) async {
        guard !isPolling else { return }
        isPolling = true
        pollTimedOut = false
        defer { isPolling = false }
        var lastFailure: String?
        let rider = session.user?.id
        for _ in 0..<maxAttempts {
            // Signed out while it was being counted: the summary is theirs, not the next rider's.
            guard session.user?.id == rider else { return }
            do {
                if let summary = try await api.rideSummary(id: rideId) {
                    latestSummary = summary
                    onSummary?(summary)
                    clearPending()
                    await session.refreshCharacter()
                    if !summary.levelUps.isEmpty { analytics.track(.levelUp, properties: ["rideId": rideId.uuidString]) }
                    if summary.newCells > 0 { analytics.track(.newAreaExplored, properties: ["cells": String(summary.newCells)]) }
                    return
                }
            } catch {
                // "Not ready yet" is a nil summary; an error (offline, or a response that no
                // longer decodes) is logged once per distinct message so it cannot hide.
                let message = String(describing: error)
                if message != lastFailure {
                    lastFailure = message
                    AppLog.sync.error("summary_poll_failed ride=\(rideId.uuidString, privacy: .public) error=\(message, privacy: .public)")
                }
            }
            try? await Task.sleep(for: .seconds(3))
        }
        AppLog.sync.warning("summary_poll_timeout ride=\(rideId.uuidString, privacy: .public)")
        pollTimedOut = true
    }

    // MARK: The ride just ended

    /// A ride has ended: remember it, and show what the phone knows while the server counts.
    func beginReckoning(_ reckoning: PendingReckoning) {
        pending = reckoning
        holdingHidden = false
        pollTimedOut = false
        savePending()
    }

    /// The app has been opened again with a ride still waiting for its summary.
    func resumeReckoning() async {
        guard let pending, latestSummary == nil else { return }
        if let rideId = pending.rideId {
            await pollSummary(rideId: rideId)
        } else {
            // The ride itself has not reached the server yet; sending it starts the asking.
            await resumePendingUploads()
        }
    }

    /// The summary has been read (or the wait given up on): nothing is pending.
    func dismissReckoning() {
        latestSummary = nil
        clearPending()
    }

    /// The account is gone: so is everything still waiting to be sent to it.
    func forgetAll(of userId: UUID?) {
        persistence.removeAll(for: userId)
        signedOut()
    }

    /// The rider has signed out. What they have not sent waits, with their name on it.
    func signedOut() {
        retryTask?.cancel()
        retryTask = nil
        retries = 0
        pendingCount = 0
        dismissReckoning()
    }

    private func clearPending() {
        pending = nil
        holdingHidden = false
        if let pendingURL { try? FileManager.default.removeItem(at: pendingURL) }
    }

    private func savePending() {
        guard let pendingURL, let pending, let data = try? JSONCoding.encode(pending) else { return }
        try? FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: pendingURL, options: .atomic)
    }
}

/// Asks iOS for the time to finish something the rider would miss, with the phone locked
/// or the app left behind.
@MainActor
enum BackgroundWork {
    @discardableResult
    static func run<T>(_ name: String, _ work: () async -> T) async -> T {
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: name) { end() }
        defer { end() }
        return await work()
    }
}
