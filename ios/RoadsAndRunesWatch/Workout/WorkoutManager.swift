import Foundation
import HealthKit
import Observation

/// Runs the workout session on the Watch — cycling, running or walking, as the
/// phone says — so heart rate streams and the workout continues while the
/// phone is locked or disconnected.
@MainActor
@Observable
final class WorkoutManager: NSObject {
    private(set) var heartRate: Int?
    private(set) var isRunning = false
    private(set) var isAuthorized = false

    @ObservationIgnored var onHeartRate: ((Int) -> Void)?

    private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [
            HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceWalkingRunning),
        ]
        let read: Set<HKObjectType> = [
            HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceWalkingRunning),
        ]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
            isAuthorized = true
        } catch {
            isAuthorized = false
        }
    }

    var startedAt: Date? { session?.startDate }

    func startIfNeeded(activity: String? = nil) {
        let configuration = HKWorkoutConfiguration()
        switch activity {
        case "RUN": configuration.activityType = .running
        case "WALK": configuration.activityType = .walking
        default: configuration.activityType = .cycling
        }
        configuration.locationType = .outdoor
        start(configuration)
    }

    func start(_ configuration: HKWorkoutConfiguration) {
        guard session == nil, HKHealthStore.isHealthDataAvailable() else { return }
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            follow(session, builder)
            let start = Date()
            session.startActivity(with: start)
            builder.beginCollection(withStart: start) { _, _ in }
            isRunning = true
        } catch {
            session = nil
            builder = nil
        }
    }

    /// The workout that was running when the app closed, taken up again.
    func recover() async {
        guard session == nil, let session = try? await store.recoverActiveWorkoutSession() else { return }
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        follow(session, builder)
        isRunning = session.state == .running
    }

    private func follow(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
    }

    func pause() {
        session?.pause()
    }

    func resume() {
        guard let session, session.state == .paused else { return }
        session.resume()
    }

    /// `keeping: false` leaves no workout in Health: the phone is saving the same journey.
    func end(keeping: Bool) {
        guard let session, let builder else { return }
        session.end()
        if keeping {
            builder.endCollection(withEnd: Date()) { _, _ in
                builder.finishWorkout { _, _ in }
            }
        } else {
            builder.discardWorkout()
        }
        self.session = nil
        self.builder = nil
        isRunning = false
    }

    private func process(statistics: HKStatistics?) {
        guard let statistics, statistics.quantityType == HKQuantityType(.heartRate) else { return }
        let unit = HKUnit.count().unitDivided(by: .minute())
        guard let value = statistics.mostRecentQuantity()?.doubleValue(for: unit) else { return }
        let bpm = Int(value.rounded())
        heartRate = bpm
        onHeartRate?(bpm)
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            self.isRunning = toState == .running
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.isRunning = false
            // Gone, so that the next word of the journey can start another.
            guard self.session === workoutSession else { return }
            self.session = nil
            self.builder = nil
        }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let statistics: [HKStatistics] = collectedTypes.compactMap { type in
            guard let quantityType = type as? HKQuantityType else { return nil }
            return workoutBuilder.statistics(for: quantityType)
        }
        Task { @MainActor in
            for item in statistics {
                self.process(statistics: item)
            }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
