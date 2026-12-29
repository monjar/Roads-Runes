import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A surprise quest's lengths (0.7.3; `sealed` in the code): 20, 40 or 90 minutes. You find
/// out the goal halfway; each plans at once and opens the route card with Start.
struct SealedTimes: View {
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SealedQuest.minuteChoices, id: \.self) { minutes in
                Button("\(minutes) min") { onPick(minutes) }
                    .buttonStyle(.surfacePill)
                    .accessibilityLabel("Surprise quest, \(minutes) minutes")
                    .accessibilityIdentifier("sealed.\(minutes)")
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 48)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sealedQuestCard")
    }
}

/// A sealed quest's objective as a card may show it: what was done once it is
/// done, else that the goal opens halfway. Away from a ride there is no halfway.
enum SealedQuestCopy {
    static func shown(_ objective: Objective, in quest: Quest, routeFraction: Double? = nil) -> Objective {
        guard SealedQuest.isSealed(quest) else { return objective }
        var shown = objective
        if SealedQuest.isOpen(quest, routeFraction: routeFraction), let goal = SealedQuest.goal(of: quest) {
            shown.title = goal.title
        } else if objective.required {
            shown.title = SealedQuest.shutLine
        }
        return shown
    }
}
