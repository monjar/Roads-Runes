import Foundation
import RoadsAndRunesCore
import SwiftData

/// Thin wrapper over the SwiftData container. All access is on the main actor.
@MainActor
final class PersistenceService {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    /// The store would not open and everything is in memory only: gone when the app closes.
    private(set) var isTemporary = false
    /// For a test: a phone with no room left.
    var failsToSave = false

    init(inMemory: Bool = false) {
        let schema = Schema([LocalActiveRide.self, LocalRidePoint.self, PendingUpload.self, CachedQuest.self])
        let directory = AppContainer.storageDirectory()
        // Not there yet the first time the app is opened.
        if !inMemory { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let url = directory.appendingPathComponent("local.store")
        let configuration = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            : ModelConfiguration(schema: schema, url: url)
        if let stored = try? ModelContainer(for: schema, configurations: [configuration]) {
            container = stored
        } else {
            // A corrupt store must not brick the app; fall back to memory and log.
            AppLog.sync.error("swiftdata_container_failed; using in-memory store")
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            guard let fallback = try? ModelContainer(for: schema, configurations: [memory]) else {
                fatalError("SwiftData in-memory container could not be created")
            }
            container = fallback
            isTemporary = true
        }
    }

    /// Whether it is on the phone's storage now. What could not be written stays in memory
    /// and is tried again with the next save.
    @discardableResult
    func save() -> Bool {
        if failsToSave { return false }
        do {
            try context.save()
            return !isTemporary
        } catch {
            AppLog.sync.error("swiftdata_save_failed \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Rides

    func upsertActiveRide(clientRideId: UUID, serverRideId: UUID?, questId: UUID?, routeId: UUID?, bikeId: UUID?, startedAt: Date, state: NavigationState) {
        if let existing = activeRide(clientRideId: clientRideId) {
            existing.serverRideId = serverRideId ?? existing.serverRideId
            existing.navigationState = state.rawValue
        } else {
            let ride = LocalActiveRide(
                clientRideId: clientRideId, serverRideId: serverRideId, questId: questId, routeId: routeId, bikeId: bikeId,
                startedAt: startedAt, navigationState: state.rawValue
            )
            context.insert(ride)
        }
        save()
    }

    func activeRide(clientRideId: UUID) -> LocalActiveRide? {
        let descriptor = FetchDescriptor<LocalActiveRide>(predicate: #Predicate { $0.clientRideId == clientRideId })
        return try? context.fetch(descriptor).first
    }

    func deleteActiveRide(clientRideId: UUID) {
        if let ride = activeRide(clientRideId: clientRideId) { context.delete(ride) }
        for point in points(rideClientId: clientRideId) { context.delete(point) }
        save()
    }

    func append(fix: LocationFix, rideClientId: UUID, sequence: Int) {
        let point = LocalRidePoint(
            rideClientId: rideClientId, sequence: sequence, latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
            timestamp: fix.timestamp, altitude: fix.altitude, horizontalAccuracy: fix.horizontalAccuracy, speed: fix.speed, heartRate: fix.heartRate
        )
        context.insert(point)
    }

    func points(rideClientId: UUID, onlyPending: Bool = false) -> [LocalRidePoint] {
        var descriptor = FetchDescriptor<LocalRidePoint>(
            predicate: onlyPending ? #Predicate { $0.rideClientId == rideClientId && $0.uploaded == false } : #Predicate { $0.rideClientId == rideClientId },
            sortBy: [SortDescriptor(\.sequence)]
        )
        descriptor.fetchLimit = 50_000
        return (try? context.fetch(descriptor)) ?? []
    }

    func pointCount(rideClientId: UUID) -> Int {
        (try? context.fetchCount(FetchDescriptor<LocalRidePoint>(predicate: #Predicate { $0.rideClientId == rideClientId }))) ?? 0
    }

    /// The server has these fixes: the end of the ride need not carry them again.
    func markUploaded(_ points: [RidePoint], rideClientId: UUID) {
        let sent = Set(points.map(\.timestamp))
        for point in self.points(rideClientId: rideClientId, onlyPending: true) where sent.contains(point.timestamp) {
            point.uploaded = true
        }
        save()
    }

    // MARK: Pending uploads

    @discardableResult
    func enqueue(kind: String, rideClientId: UUID?, payload: Data, userId: UUID? = nil) -> PendingUpload {
        let upload = PendingUpload(kind: kind, rideClientId: rideClientId, payload: payload, userId: userId)
        context.insert(upload)
        save()
        return upload
    }

    /// What waits to be sent for this rider, with what an older build queued for nobody by name.
    func pendingUploads(for userId: UUID?) -> [PendingUpload] {
        pendingUploads().filter { $0.userId == nil || $0.userId == userId }
    }

    /// What was queued before uploads had a name on them is this rider's.
    func claimUnnamedUploads(for userId: UUID) {
        let unnamed = pendingUploads().filter { $0.userId == nil }
        guard !unnamed.isEmpty else { return }
        unnamed.forEach { $0.userId = userId }
        save()
    }

    func pendingUploads() -> [PendingUpload] {
        let descriptor = FetchDescriptor<PendingUpload>(sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func remove(_ upload: PendingUpload) {
        context.delete(upload)
        save()
    }

    /// Every ride, point, upload and quest of this rider's kept on this phone. A ride
    /// somebody else has yet to send stays for them.
    func removeAll(for userId: UUID?) {
        do {
            try context.delete(model: LocalActiveRide.self)
            try context.delete(model: LocalRidePoint.self)
        } catch { AppLog.sync.error("swiftdata_remove_all_failed \(error.localizedDescription, privacy: .public)") }
        pendingUploads(for: userId).forEach(context.delete)
        removeCachedQuests()
    }

    func removeCachedQuests() {
        do {
            try context.delete(model: CachedQuest.self)
        } catch { AppLog.sync.error("swiftdata_remove_quests_failed \(error.localizedDescription, privacy: .public)") }
        save()
    }

    // MARK: Quest cache

    func cache(quests: [Quest]) {
        for quest in quests {
            guard let data = try? JSONCoding.encode(quest) else { continue }
            let id = quest.id
            if let existing = try? context.fetch(FetchDescriptor<CachedQuest>(predicate: #Predicate { $0.id == id })).first {
                existing.json = data
                existing.fetchedAt = Date()
            } else {
                context.insert(CachedQuest(id: quest.id, json: data))
            }
        }
        save()
    }

    func cachedQuests() -> [Quest] {
        let rows = (try? context.fetch(FetchDescriptor<CachedQuest>(sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)]))) ?? []
        return rows.compactMap { try? JSONCoding.decode(Quest.self, from: $0.json) }
    }
}
