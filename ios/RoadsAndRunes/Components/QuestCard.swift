import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A quest in a list (0.11.0): what it asks, in one plain sentence, how far it is
/// and what it pays. Its title is the small line above; its story waits on its page.
struct QuestCard: View {
    let quest: Quest
    var compact = false
    let units: Units

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            // The quest's class, as the same crest the character wears; Lanternlight's list is words alone.
            if Skin.current != .lanternlight { ClassEmblem(characterClass: quest.characterClass, size: compact ? 38 : 44) }
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(text: quest.title, color: eyebrow).lineLimit(1)
                Text(quest.sentence)
                    .font(Theme.Typography.voice(compact ? 16.5 : 18, relativeTo: .title3))
                    .foregroundStyle(Theme.Colors.ink)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                Text(facts).font(Theme.Typography.text(13.5)).foregroundStyle(Theme.Colors.muted).lineLimit(1)
                if let reward = quest.rewards.rewardItems.first {
                    QuestItemRewardLine(item: reward)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }

    private var eyebrow: Color {
        switch Skin.current {
        case .today: return ClassStyle.textColor(quest.characterClass)
        case .lanternlight, .tabletop: return Theme.Colors.terracottaDeep
        case .clear: return Theme.Colors.muted
        }
    }

    private var facts: String {
        switch quest.status {
        case .active: return "\(quest.facts(units: units)), in progress"
        case .completed: return "\(quest.facts(units: units)), done"
        default: return quest.facts(units: units)
        }
    }
}

/// Tabletop's quest in a list: a playing card, laid down a little crooked.
struct QuestPlayingCard: View {
    let quest: Quest
    let units: Units
    let index: Int

    var body: some View {
        let ink = index.isMultiple(of: 2) ? Color(hex: 0x1F7F43) : Color(hex: 0x1F5FBF)
        VStack(alignment: .leading, spacing: 6) {
            Text(quest.title).font(Theme.Typography.text(12.5, .bold, relativeTo: .caption)).foregroundStyle(ink).lineLimit(2)
            Text(quest.sentence).font(Theme.Typography.voice(16, relativeTo: .headline)).foregroundStyle(Theme.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 14)
            Text(quest.facts(units: units)).font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ink, lineWidth: 2.5).padding(6))
        .panel(radius: 18)
        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -1.5 : 1.5))
        .contentShape(Rectangle())
    }
}

/// The item a quest gives when it is done (0.7.2), with its mark: "Reward: Pedlar's Road-book · Rare".
struct QuestItemRewardLine: View {
    let item: QuestRewardItem

    var body: some View {
        HStack(spacing: 6) {
            MarkView(.of(item)).frame(width: 20, height: 20)
            Text("Reward: \(item.name)").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.ink).lineLimit(1)
            RarityTag(rarity: item.rarity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quest.itemReward")
    }
}

/// Who put the notice up, and one of their lines (docs/WORLD.md): "By the pond.
/// Not there at lamp-lighting." — Nell Foss. Never more than one name per card.
struct PosterLine: View {
    let poster: QuestPoster

    var body: some View {
        (Text("\u{201C}\(poster.line)\u{201D} ").italic().foregroundStyle(Theme.Colors.inkSoft)
            + Text(poster.name).font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.muted))
            .font(Theme.Typography.caption)
            .lineLimit(2)
            .accessibilityIdentifier("quest.poster")
    }
}

/// Objective as a numbered diamond (design 10a). Exploration objectives use
/// terracotta, optional ones a dashed outline, completed ones a check.
struct ObjectiveRow: View {
    let objective: Objective
    var distanceMeters: Double? = nil
    let units: Units
    var index: Int? = nil
    var accent: Color = Theme.Colors.sage
    /// With a line on how to do it, where there is time to read one.
    var showsHow = false

    private var done: Bool { objective.status == .completed }

    var body: some View {
        HStack(spacing: 12) {
            DiamondMarker(
                color: isExploration ? Theme.Colors.terracotta : accent,
                label: index.map(String.init),
                dashed: !objective.required && !done,
                done: done
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(objective.title)
                    .font(Theme.Typography.text(14, showsHow ? .semibold : .regular))
                    .foregroundStyle(done ? Theme.Colors.muted : Theme.Colors.ink)
                    .strikethrough(done, color: Theme.Colors.muted)
                    .lineLimit(2)
                if showsHow, !done, let how = objective.how(units) {
                    Text(how)
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(Theme.Typography.text(14, .semibold)).foregroundStyle(done ? Theme.Colors.muted : Theme.Colors.value).lineLimit(1)
            }
            if objective.provisional == true {
                IconShape(.hourglass).foregroundStyle(Theme.Colors.muted).frame(width: 12, height: 12)
            }
        }
    }

    private var isExploration: Bool {
        switch objective.objectiveType {
        case .exploreDistance, .exploreNewRoads: return true
        default: return false
        }
    }

    private var trailing: String? {
        if done { return objective.provisional == true ? "pending" : "done" }
        if let progress = progressText { return progress }
        if let distanceMeters { return UnitFormatter(units: units).distance(meters: distanceMeters) }
        if !objective.required { return "optional" }
        if objective.objectiveType == .visitPOI, objective.discoveryId != nil, objective.latitude == nil { return "hidden" }
        return nil
    }

    private var progressText: String? {
        guard objective.progress.target > 1, objective.status != .completed else { return nil }
        let f = UnitFormatter(units: units)
        switch objective.objectiveType {
        case .completeDistance, .exploreNewRoads, .exploreDistance:
            return "\(f.distance(meters: objective.progress.current)) of \(f.distanceGoal(meters: objective.progress.target))"
        case .reachElevation, .completeClimb:
            return "\(f.elevation(meters: objective.progress.current)) of \(f.elevationGoal(meters: objective.progress.target))"
        case .rideDuration:
            return "\(Int(objective.progress.current)) of \(Int(objective.progress.target)) min"
        case .sustainSpeed:
            // Pace, in the rider's own units.
            let factor = units == .imperial ? 0.621371 : 1
            let label = units == .imperial ? "mph" : "km/h"
            return String(format: "%.1f of %.0f %@", objective.progress.current * factor, objective.progress.target * factor, label)
        default:
            return "\(Int(objective.progress.current)) of \(Int(objective.progress.target))"
        }
    }
}

/// The quest at the top of the board, the one in hand or the first new one: what it
/// asks, how far, what it pays, and one Start button. A tap anywhere else opens its page.
/// An ink card today, straight on the page in Lanternlight and Clear, a white card on Tabletop.
struct FeaturedQuestCard: View {
    let quest: Quest
    /// "Your quest" over the one already taken up.
    var held = false
    let units: Units
    var canStart = true
    var openId = "currentQuest.open"
    var startId = "currentQuest.start"
    let onStart: () -> Void
    let onOpen: () -> Void

    private var onInk: Bool { Skin.current == .today }
    private var eyebrow: Color {
        switch Skin.current {
        case .today: return ClassStyle.lightColor(quest.characterClass)
        case .lanternlight, .tabletop: return Theme.Colors.terracottaDeep
        case .clear: return Theme.Colors.muted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: held ? "Your quest: \(quest.title)" : quest.title, color: eyebrow)
                        .lineLimit(1)
                    Text(quest.sentence).font(Theme.Typography.title).foregroundStyle(onInk ? Theme.Colors.cream : Theme.Colors.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(facts).font(Theme.Typography.text(15)).foregroundStyle(onInk ? Theme.Colors.line : Theme.Colors.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier(openId)
            Button("Start quest", action: onStart)
                .buttonStyle(.primary)
                .disabled(!canStart)
                .accessibilityIdentifier(startId)
        }
        .modifier(FeaturedGround())
    }

    /// "12 km, 40 coins, 1 of 3 done", once something is.
    private var facts: String {
        let goals = quest.requiredObjectives
        let done = goals.filter { $0.status == .completed }.count
        let base = quest.facts(units: units)
        return done > 0 && goals.count > 1 ? "\(base), \(done) of \(goals.count) done" : base
    }
}

private struct FeaturedGround: ViewModifier {
    func body(content: Content) -> some View {
        switch Skin.current {
        case .today:
            content.padding(.vertical, 24).padding(.horizontal, 24)
                .background(
                    Theme.Colors.ink.overlay(alignment: .topTrailing) {
                        RingPattern(color: Theme.Colors.cream, opacity: 0.07, step: 11).frame(width: 520, height: 520).offset(x: 180, y: -170)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                )
        case .lanternlight, .clear:
            content.padding(.vertical, 6)
        case .tabletop:
            content.padding(20).panel(radius: 26)
        }
    }
}
