import RoadsAndRunesCore
import SwiftUI

/// Pause / resume / end (design 7a, screens 6–7). Every tap target is a
/// full-width or half-width pill; End asks once.
struct ControlsScreen: View {
    @Environment(WatchContainer.self) private var container
    @Environment(RideStore.self) private var store
    @State private var confirmingEnd = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 6) {
                if confirmingEnd {
                    endPrompt
                } else {
                    Text(store.isPaused ? "PAUSED" : LoreCopy.going(store.activity).uppercased())
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(store.isPaused ? WatchTheme.secondary : WatchTheme.heading)
                    Text(store.formatter.duration(seconds: store.elapsedSeconds(at: context.date)))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    // It never paused itself (0.9.2): a long stop is asked about instead.
                    Text(store.isPaused ? "Starts again when you move" : "Pause here when you stop")
                        .font(.system(size: 12))
                        .foregroundStyle(WatchTheme.tertiary)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Button {
                            container.send(store.isPaused ? .resume : .pause)
                        } label: {
                            Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 20, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .background(WatchTheme.main, in: Capsule())
                        .foregroundStyle(WatchTheme.onMain)
                        .accessibilityLabel(store.isPaused ? "Resume \(store.journey)" : "Pause \(store.journey)")
                        Button {
                            confirmingEnd = true
                        } label: {
                            Text("End \(store.journey)")
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .background(WatchTheme.surface, in: Capsule())
                        .foregroundStyle(WatchTheme.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 4)
            .padding(.top, 4)
        }
    }

    private var endPrompt: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("End \(store.journey)?")
                .font(.system(size: 20, weight: .semibold))
            Text("\(store.formatter.distance(meters: store.update?.distanceMeters ?? 0))")
                .font(.system(size: 14))
                .foregroundStyle(WatchTheme.secondary)
            Spacer(minLength: 0)
            Button {
                container.send(.end)
                confirmingEnd = false
            } label: {
                Text("Save \(store.journey)")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(WatchTheme.end, in: Capsule())
            .foregroundStyle(WatchTheme.onEnd)
            Button {
                confirmingEnd = false
            } label: {
                Text("Keep going")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(WatchTheme.surface, in: Capsule())
            .foregroundStyle(WatchTheme.words)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
