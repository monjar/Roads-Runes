import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// "How do you mostly get around?" — the third onboarding step. Runs and walks
/// count as much as rides; the answer only sets the default, and any outing can
/// be planned differently. A rider goes on to set up a bike; feet skip it.
struct ActivitySetupView: View {
    @Environment(AppContainer.self) private var container
    let onDone: (Activity) -> Void
    @State private var selected: Activity = .ride
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        OnboardingPage(title: "How do you mostly get around?", detail: "Runs and walks count as much as rides. You can change it for any journey.") {
            ForEach([Activity.ride, .run, .walk], id: \.self) { activity in
                Button {
                    withAnimation(.snappy) { selected = activity }
                } label: {
                    ActivityCard(activity: activity, selected: selected == activity)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(selected == activity ? .isSelected : [])
                .accessibilityIdentifier("onboarding.activity.\(activity.rawValue.lowercased())")
            }
        } actions: {
            if failed { ErrorLine(text: "That wasn't saved. Check your signal, then try again.") }
            Button(saving ? "Saving…" : "Continue") {
                saving = true
                failed = false
                Task {
                    let kept = await container.session.setDefaultActivity(selected)
                    saving = false
                    if kept { onDone(selected) } else { failed = true }
                }
            }
            .buttonStyle(.primary)
            .disabled(saving)
            .accessibilityIdentifier("onboarding.activity.continue")
            // No signal must not end the way in: a ride is what everything assumes anyway.
            if failed { Button("Do this later") { onDone(selected) }.buttonStyle(.quiet) }
        }
    }
}

struct ActivityCard: View {
    let activity: Activity
    let selected: Bool

    private var words: (icon: GameIcon, tone: IconTone, title: String, line: String) {
        switch activity {
        case .run: return (.run, .teal, "Running", "Run-sized quests, with creatures on the way.")
        case .walk: return (.hiking, .wood, "Walking", "Short loops, parks and places worth a wander.")
        default: return (.cycling, .green, "By bike", "The whole map, with routes that suit your bike.")
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            if Skin.current == .today {
                IconShape(words.icon).fill(Theme.Colors.ink).padding(11).frame(width: 52, height: 52)
                    .background(Circle().fill(Theme.Colors.cream))
                    .overlay(Circle().strokeBorder(Theme.Colors.ink, lineWidth: 1.5))
            } else {
                RowIcon(words.icon, tone: words.tone, size: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(words.title).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                Text(words.line).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.Colors.value).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 26, selected: selected)
        .contentShape(Rectangle())
    }
}
