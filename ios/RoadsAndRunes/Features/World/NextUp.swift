import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// What to do next, in one sentence and one button, on the World map
/// (docs/ROADMAP.md, 0.7.1). A new player used to land on a map of unexplained
/// marks with nothing saying where to start. The first that applies wins.
enum NextUp: Equatable {
    /// Nothing earned yet: go out once.
    case firstRide
    /// A chest or a rune stone close enough to take now.
    case inReach(WorldObject)
    /// Skill points waiting and a skill that can be learned.
    case skillPoints(Int)
    /// The legend awake (0.8.0), when it is in reach: it outranks a creature.
    case legend(Legend, meters: Double)
    /// The nearest creature worth riding to.
    case creature(WorldObject, meters: Double)
    /// The nearest chest worth riding to.
    case treasure(WorldObject, meters: Double)
    /// Nothing near: the quest board has something.
    case quests

    /// How far a creature or a chest may be and still be "next".
    static let nearMeters: Double = 3000
    /// How far a legend may be and still be in reach: it lives 2–8 km from where you start.
    static let legendReachMeters: Double = 8000

    static func choose(
        character: Character?,
        objects: [WorldObject],
        position: Coordinate?,
        legend: Legend? = nil,
        inReach: (WorldObject) -> Bool
    ) -> NextUp {
        if let character, character.overallXP == 0 { return .firstRide }
        let live = objects.filter { $0.status == .spawned }
        if let reachable = live.first(where: { $0.kind != .monster && inReach($0) }) {
            return .inReach(reachable)
        }
        if let character, character.unspentAbilityPoints > 0, character.abilities.contains(where: \.canUnlock) {
            return .skillPoints(character.unspentAbilityPoints)
        }
        guard let position else { return .quests }
        let near = live
            .map { (object: $0, meters: GeoMath.distance(position, $0.coordinate)) }
            .filter { $0.meters <= nearMeters }
            .sorted { $0.meters < $1.meters }
        // The bounty first, then the legend in reach, then the nearest creature, then the nearest chest.
        if let bounty = near.first(where: { $0.object.isBounty }) {
            return .creature(bounty.object, meters: bounty.meters)
        }
        if let legend, legend.isAwake {
            let meters = GeoMath.distance(position, legend.coordinate)
            if meters <= legendReachMeters { return .legend(legend, meters: meters) }
        }
        if let creature = near.first(where: { $0.object.kind == .monster }) {
            return .creature(creature.object, meters: creature.meters)
        }
        if let chest = near.first(where: { $0.object.kind == .chest }) {
            return .treasure(chest.object, meters: chest.meters)
        }
        return .quests
    }
}

/// The card for `NextUp`: what it is, how far and what it is worth, and one button.
struct NextUpCard: View {
    let next: NextUp
    let units: Units
    let activity: Activity
    /// Today's pledge, as a row under the card's line (0.7.3).
    var pledge: Pledge? = nil
    /// The creature's or chest's own card: what it takes, before going out for it.
    var onLook: (() -> Void)?
    let onAction: () -> Void

    private var formatter: UnitFormatter { UnitFormatter(units: units) }

    @Environment(\.dynamicTypeSize) private var type
    /// Lanternlight's stands straight on the map; the others are cards.
    private var bare: Bool { Skin.current == .lanternlight }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            main
            if let pledge {
                RowRule()
                PledgeRow(pledge: pledge)
            }
        }
        .modifier(NextUpGround(bare: bare))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nextUp")
    }

    private var main: some View {
        HStack(spacing: 12) {
            if let onLook {
                Button(action: onLook) { about.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows what it takes")
                    .accessibilityIdentifier("nextUp.look")
            } else {
                about
            }
            Button(action: onAction) { Text(button) }
                .buttonStyle(.go)
                .accessibilityIdentifier("nextUp.action")
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: bare ? 2 : 3) {
            if bare { Text(detail).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.terracottaDeep).lineLimit(2) }
            Text(title)
                .font(Theme.Typography.voice(bare ? 31 : 21, relativeTo: .title2)).foregroundStyle(Theme.Colors.ink)
                .lineLimit(bare || type.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
            if !bare { Text(detail).font(Theme.Typography.text(13.5)).foregroundStyle(Theme.Colors.muted).lineLimit(2) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch next {
        case .firstRide: return "Your first \(activity.noun)"
        case .inReach(let object): return "\(object.name) is in reach"
        case .skillPoints(let count): return count == 1 ? "A skill point to spend" : "\(count) skill points to spend"
        case .creature(let object, _), .treasure(let object, _): return object.name
        case .legend(let legend, _): return legend.name
        case .quests: return "Find a quest"
        }
    }

    private var detail: String {
        switch next {
        case .firstRide: return "Plan one and see what's out there."
        case .inReach(let object):
            return object.kind == .chest ? "Open it for \(LoreCopy.purse(object.rewardAC))." : "Pick it up."
        case .skillPoints: return "Learn a new skill on your character."
        // How far, and the one thing to know about it.
        case .creature(let object, let meters):
            return "\(formatter.distance(meters: meters)), \(object.isBounty ? "worth double today" : "ride near it to defeat it")"
        case .treasure(let object, let meters):
            return "\(formatter.distance(meters: meters)), \(LoreCopy.purse(object.rewardAC)) inside"
        case .legend(let legend, let meters):
            return "A legend, \(formatter.distance(meters: meters)). \(legend.phaseLine)"
        case .quests: return "The board has quests near you."
        }
    }

    private var button: String {
        switch next {
        case .firstRide: return "Plan"
        case .inReach(let object): return object.kind == .chest ? "Open" : "Pick up"
        case .skillPoints: return "Learn"
        case .creature, .treasure, .legend: return "Go"
        case .quests: return "Quests"
        }
    }
}

private struct NextUpGround: ViewModifier {
    let bare: Bool

    func body(content: Content) -> some View {
        if bare {
            content.padding(.horizontal, 6).padding(.bottom, 10)
        } else {
            content
                .padding(.vertical, 14)
                .padding(.leading, 20)
                .padding(.trailing, 14)
                .floating(in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(26), style: .continuous))
        }
    }
}
