import Foundation

/// What the Quests tab shows (0.11.0): the quest in hand, up to three new ones and
/// one story step, each quest once. It used to list a quest under "nearby", "for
/// Wizards" and "for anyone" at the same time (docs/BUGS.md, Q5).
public struct QuestBoard: Equatable, Sendable {
    /// The quest being ridden, or the last one taken up.
    public var current: Quest?
    /// New quests, the board's first three.
    public var fresh: [Quest]
    /// The rest of the new ones, for a rider who asks for more.
    public var spare: [Quest]
    /// The one story step on show; the festival's first, because it ends.
    public var story: Quest?
    /// Quests taken up and set aside, and story steps not on show.
    public var waiting: [Quest]
    public var party: [Quest]

    public static let freshLimit = 3

    public init(active: [Quest], available: [Quest], festival: Set<UUID> = []) {
        var seen: Set<UUID> = []
        func once(_ quests: [Quest]) -> [Quest] { quests.filter { seen.insert($0.id).inserted } }

        let inHand = once(active.filter { $0.status == .active } + active.filter { $0.status != .active })
        let offered = once(available)
        current = inHand.first
        party = offered.filter { $0.partyId != nil }
        let board = offered.filter { $0.partyId == nil }
        let steps = board.filter { $0.storyQuestId != nil }
        story = steps.first { festival.contains($0.id) } ?? steps.first
        let new = board.filter { $0.storyQuestId == nil }
        fresh = Array(new.prefix(Self.freshLimit))
        spare = Array(new.dropFirst(Self.freshLimit))
        waiting = Array(inHand.dropFirst()) + steps.filter { [story] in $0.id != story?.id }
    }
}

public extension Quest {
    /// What it asks, in one plain sentence. A server from before 0.11.0 sends none:
    /// its first goal says it. A sealed quest never names its goal here.
    var sentence: String {
        if SealedQuest.isSealed(self) {
            return SealedQuest.isOpen(self, routeFraction: nil) ? SealedQuest.goal(of: self)?.title ?? title
                : "Follow the route. \(SealedQuest.shutLine)"
        }
        if let summary = narrative.summary, !summary.isEmpty { return summary }
        let goals = objectives.sorted { $0.order < $1.order }
        return (goals.first { $0.required } ?? goals.first)?.title ?? title
    }

    /// "12 km · 40 coins": how far, and what it pays.
    func facts(units: Units) -> String {
        let far = UnitFormatter(units: units).distance(meters: recommendedDistanceKm * 1000)
        guard let coins = rewards.ac, coins > 0 else { return "\(far) · \(rewards.xp ?? baseXP) XP" }
        return "\(far) · \(coins) \(coins == 1 ? "coin" : "coins")"
    }
}
