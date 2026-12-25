import Foundation
import Network
import Observation
import RoadsAndRunesCore
import SwiftData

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

    private struct Envelope: Codable {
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
    private var sending: PersistentIdentifier?

    var latestSummary: AdventureSummary?
    /// Called once for each summary that arrives, however late (the app reopened
    /// offline, the phone was locked): the Watch's Journey's end hangs off it.
    @ObservationIgnored var onSummary: ((AdventureSummary) -> Void)?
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
        var whole = completion
        let queued = persistence.pendingUploads().filter { $0.rideClientId == rideClientId }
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
        // Kept before it is sent: the ride screen's own copy is already gone, and the
        // server can take seconds to wake. The app may be closed in those seconds.
        let envelope = Envelope(rideId: rideId, completion: whole, create: create)
        guard let payload = try? JSONCoding.encode(envelope) else {
            await perform(kind: .rideComplete, rideClientId: rideClientId, envelope: envelope)
            return
        }
        let kept = persistence.enqueue(kind: Kind.rideComplete.rawValue, rideClientId: rideClientId, payload: payload)
        folded.forEach(persistence.remove)
        sending = kept.persistentModelID
        do {
            try await send(kind: .rideComplete, envelope: envelope, rideClientId: rideClientId)
            persistence.remove(kept)
        } catch {
            AppLog.sync.warning("upload_deferred kind=rideComplete error=\(error.localizedDescription, privacy: .public)")
        }
        sending = nil
        pendingCount = persistence.pendingUploads().count
    }

    @discardableResult
    private func perform(kind: Kind, rideClientId: UUID, envelope: Envelope) async -> Bool {
        do {
            try await send(kind: kind, envelope: envelope, rideClientId: rideClientId)
            return true
        } catch {
            AppLog.sync.warning("upload_deferred kind=\(kind.rawValue, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
            if let data = try? JSONCoding.encode(envelope) {
                persistence.enqueue(kind: kind.rawValue, rideClientId: rideClientId, payload: data)
                pendingCount = persistence.pendingUploads().count
            }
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
            guard var completion = envelope.completion else { throw APIError.invalidURL }
            let rideId = try await serverRideId(for: envelope, completion: completion, rideClientId: rideClientId)
            while completion.points.count > Self.pointsWithCompletion {
                let batch = Array(completion.points.prefix(Self.pointsWithCompletion))
                _ = try await api.uploadRidePoints(id: rideId, RidePointsBatch(points: batch))
                completion.points.removeFirst(batch.count)
            }
            _ = try await api.completeRide(id: rideId, completion)
            analytics.track(.rideCompleted, properties: ["rideId": rideId.uuidString])
            if pending != nil, pending?.rideId == nil {
                pending?.rideId = rideId
                savePending()
            }
            Task { await self.pollSummary(rideId: rideId) }
        }
    }

    /// The server's id for a ride it may never have heard of. A ride begun with no signal
    /// used to be queued with no id: every replay failed, and after fifty it was deleted.
    /// Creating is idempotent on the phone's own id, so asking twice makes one ride.
    private func serverRideId(for envelope: Envelope, completion: RideComplete, rideClientId: UUID?) async throws -> UUID {
        if let rideId = envelope.rideId { return rideId }
        if let create = envelope.create { return try await api.createRide(create).id }
        // Queued by a build before 0.9.3: what the end of the ride says about its start.
        guard let rideClientId else { throw APIError.invalidURL }
        let startedAt = completion.points.first?.timestamp ?? completion.endedAt.addingTimeInterval(-Double(completion.durationSeconds))
        return try await api.createRide(RideCreate(clientRideId: rideClientId, startedAt: startedAt)).id
    }

    // MARK: Replay

    /// A queued upload is given up on only when it can do no good: a ride is never
    /// dropped for failing often, only when the server says it has no such ride.
    private func isHopeless(_ upload: PendingUpload, kind: Kind, error: Error) -> Bool {
        guard upload.attempts > 50 else { return false }
        return kind != .rideComplete || (error as? APIError)?.isNotFound == true
    }

    func resumePendingUploads() async {
        guard !replaying else { return }
        replaying = true
        defer { replaying = false }
        for upload in persistence.pendingUploads() where upload.persistentModelID != sending {
            guard let kind = Kind(rawValue: upload.kind), let envelope = try? JSONCoding.decode(Envelope.self, from: upload.payload) else {
                persistence.remove(upload)
                continue
            }
            do {
                try await send(kind: kind, envelope: envelope, rideClientId: upload.rideClientId)
                persistence.remove(upload)
            } catch {
                upload.attempts += 1
                upload.lastError = error.localizedDescription
                persistence.save()
                if isHopeless(upload, kind: kind, error: error) {
                    AppLog.sync.error("upload_dropped kind=\(kind.rawValue, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
                    persistence.remove(upload)
                }
                if let apiError = error as? APIError, case .network = apiError { break }  // still offline; try later
            }
        }
        pendingCount = persistence.pendingUploads().count
    }

    // MARK: Summary polling (spec §40)

    func pollSummary(rideId: UUID, maxAttempts: Int = 40) async {
        guard !isPolling else { return }
        isPolling = true
        pollTimedOut = false
        defer { isPolling = false }
        var lastFailure: String?
        for _ in 0..<maxAttempts {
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
    func forgetAll() {
        persistence.removeAll()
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
