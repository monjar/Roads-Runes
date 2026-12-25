import RoadsAndRunesCore
import SwiftUI

/// Today's bounty on the Quests tab: one creature, double coins, here for about a day.
struct BountyCard: View {
    let bounty: WorldObject
    var distanceMeters: Double?
    let units: Units
    let onPlan: () -> Void

    private var formatter: UnitFormatter { UnitFormatter(units: units) }

    var body: some View {
        Button(action: onPlan) {
            HStack(spacing: 14) {
                EncounterGlyph(object: bounty, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: "Today's bounty", color: Theme.Colors.terracottaDeep)
                    // An elder is "the Drake of the Back Lane": a capital, and room for all of it.
                    Text(bounty.name.prefix(1).uppercased() + bounty.name.dropFirst())
                        .font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                        .multilineTextAlignment(.leading).lineLimit(2)
                    Text(facts).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.Colors.muted)
            }
            .padding(16)
            .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.Colors.gold.opacity(0.7), lineWidth: 1.5))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("bounty")
    }

    private var facts: String {
        var parts: [String] = []
        if let anchor = bounty.anchorName { parts.append("at \(anchor)") }
        if let distanceMeters { parts.append(formatter.distance(meters: distanceMeters)) }
        parts.append(LoreCopy.purse(bounty.rewardAC))
        if let monster = bounty.monster, monster.foughtByEffort, let wants = monster.wants {
            parts.append(LoreCopy.weakTo(wants))
        } else if let first = bounty.monster?.killMethods.first {
            parts.append(first.hint)
        }
        return parts.joined(separator: " · ")
    }
}
