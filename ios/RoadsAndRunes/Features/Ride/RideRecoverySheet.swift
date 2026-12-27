import RoadsAndRunesCore
import SwiftUI

/// Spec §72: an unfinished ride, run or walk. Resume / Save / Discard.
struct RideRecoverySheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dynamicTypeSize) private var type
    let state: ActiveRideState
    @State private var confirmingDiscard = false

    /// "ride", "run" or "walk", as it was started.
    private var journey: String { LoreCopy.journey(state.activity.flatMap(Activity.init(rawValue:))) }

    var body: some View {
        let formatter = UnitFormatter(units: container.session.units)
        ScrollView(showsIndicators: false) {
        VStack(spacing: Theme.Spacing.lg) {
            SheetHandle()
            ZStack {
                Circle().fill(Theme.Colors.surface)
                Image(systemName: "arrow.counterclockwise").font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.Colors.terracotta)
            }
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)
            Text("You have an unfinished \(journey)").font(Theme.Typography.title).foregroundStyle(Theme.Colors.ink).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Started \(state.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(formatter.distance(meters: state.stats.distanceMeters)) · \(formatter.duration(seconds: state.stats.elapsedSeconds))")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).multilineTextAlignment(.center)
            VStack(spacing: Theme.Spacing.sm) {
                Button("Resume \(journey)") { Task { await container.rideRecorder.resumeRecovered() } }.buttonStyle(.primary)
                Button("Save \(journey)") { Task { await container.rideRecorder.finishRecovered() } }.buttonStyle(.secondaryWide)
                Button { confirmingDiscard = true } label: {
                    Text("Discard \(journey)").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.terracottaDeep)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("recovery.discard")
            }
        }
        .padding(Theme.Spacing.lg)
        }
        .scrollBounceBehavior(.basedOnSize)
        .alert("Discard this \(journey)?", isPresented: $confirmingDiscard) {
            Button("Discard \(journey)", role: .destructive) { container.rideRecorder.discardRecovered() }
            Button("Keep \(journey)", role: .cancel) {}
        } message: {
            Text("\(formatter.distance(meters: state.stats.distanceMeters)) will be gone for good, and what it earned with it.")
        }
        // Half of a small phone hid Save and Discard.
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(480), .large])
        .presentationBackground { PageGround() }
        .interactiveDismissDisabled()
    }
}
