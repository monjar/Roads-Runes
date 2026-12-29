import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A creature on the World map, on a page of its own (0.14.0): its picture, its health,
/// what hurts it, and one button that plans the way there.
struct EncounterPage: View {
    let object: WorldObject
    var distanceMeters: Double?
    let units: Units
    /// How much of the ground round it is new to the player, once known.
    var groundRound: WorldViewModel.GroundRound?
    let onPlan: () -> Void
    let onClose: () -> Void

    var body: some View {
        HeroPage(face: .creature(object.monster?.sigil), hint: .creature, closes: true, closeId: "encounter.close", onClose: onClose) {
            VStack(alignment: .leading, spacing: 6) {
                if object.isBounty { Eyebrow(text: "Today's bounty, worth double", color: Theme.Colors.terracottaDeep) }
                Text(object.shownName).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let flavour = object.monster?.flavour {
                    Text(flavour).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let place { Text(place).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.inkSoft) }
            }
            if let monster = object.monster { fight(monster) }
        } actions: {
            Button("Plan a route to defeat it", action: onPlan)
                .buttonStyle(.primary)
                .accessibilityIdentifier("encounter.plan")
            // A promise to go out for it (0.7.3), mornings for today and evenings for tomorrow.
            PledgeButton(kind: .creature, targetId: object.id, targetName: object.name, mark: .of(object))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("encounterCard")
    }

    /// "At Stave Hill, 350 m away".
    private var place: String? {
        var parts: [String] = []
        if let anchor = object.anchorName { parts.append("At \(anchor)") }
        if let distanceMeters { parts.append("\(UnitFormatter(units: units).distance(meters: distanceMeters)) away") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func fight(_ monster: MonsterInfo) -> some View {
        if let holdMax = monster.holdMax, holdMax > 0 {
            let left = monster.holdLeft ?? holdMax
            VStack(alignment: .leading, spacing: 7) {
                ProgressTrack(fraction: Double(left) / Double(holdMax), height: 10, label: "Health")
                HStack {
                    Text("Health \(left) / \(holdMax)")
                    Spacer()
                    if left < holdMax { Text("Weakened") }
                }
                .font(Theme.Typography.text(13)).foregroundStyle(Theme.Colors.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("encounter.hold")
        }
        FactList(facts: facts(monster), tiles: true)
        // A variant says what it changes; a creature back for a second go says so (0.7.2).
        if let variant = monster.variant, let text = variant.text, !text.isEmpty {
            line(.sparkles, text).accessibilityIdentifier("encounter.variantText")
        }
        if let grudge = monster.grudge {
            line(.crossedSwords, grudge.line ?? "It got away twice. Now it's back, and grumpier.").accessibilityIdentifier("encounter.grudge")
        }
        if !monster.foughtByEffort, !monster.killMethods.isEmpty {
            Text(monster.killMethods.count > 1 ? "To defeat it, pass close by and do one of these" : "To defeat it, pass close by and do this")
                .font(Theme.Typography.bodyStrong).foregroundStyle(Theme.Colors.ink)
            ForEach(Array(monster.killMethods.enumerated()), id: \.offset) { _, method in line(EncounterCard.icon(for: method.method), method.hint) }
        }
        if let rune = EncounterCard.runeName(monster.rune), let action = LoreCopy.shapeAction(monster.roadForm) {
            Text("\(rune) is its rune. \(action) near it to use it.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("encounter.rune")
        }
        if let days = monster.unpassedDays, days >= 30 { line(.hourglass, "You haven't been here in \(days) days.") }
    }

    private func facts(_ monster: MonsterInfo) -> [Fact] {
        var facts: [Fact] = []
        if monster.foughtByEffort {
            if let wants = monster.wants, !wants.isEmpty { facts.append(Fact(icon: .sword, label: "Weak to", value: LoreCopy.kinds(wants), spot: "encounter.wants")) }
            if let minds = monster.minds, !minds.isEmpty { facts.append(Fact(icon: .resist, label: "Resists", value: LoreCopy.kinds(minds), spot: "encounter.minds")) }
        }
        facts.append(Fact(icon: .coins, label: "Reward", value: LoreCopy.purse(object.rewardAC)))
        if let groundRound, groundRound.of > 0 {
            facts.append(Fact(icon: .treasureMap, label: "New tiles round it", value: "\(groundRound.unread) of \(groundRound.of)", spot: "encounter.ground"))
        }
        let days = max(0, Int(object.expiresAt.timeIntervalSinceNow / 86_400))
        facts.append(Fact(icon: .hourglass, label: "Leaves", value: days == 0 ? "Today" : "In \(days) day\(days == 1 ? "" : "s")"))
        return facts
    }

    private func line(_ icon: GameIcon, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RowIcon(icon, size: 28)
            Text(text).font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
        .accessibilityElement(children: .combine)
    }
}
