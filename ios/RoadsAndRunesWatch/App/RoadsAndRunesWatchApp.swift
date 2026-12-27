import HealthKit
import SwiftUI
import WatchKit

/// The app's one container, here because the phone can open the app with a journey
/// before there is a screen.
@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    let container = WatchContainer()

    /// A journey was started on the phone.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        container.phoneStartedJourney(workoutConfiguration)
    }

    /// The app closed in the middle of a workout and is open again.
    func handleActiveWorkoutRecovery() {
        Task { await container.workout.recover() }
    }
}

@main
struct RoadsAndRunesWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(delegate.container)
                .environment(delegate.container.store)
        }
    }
}
