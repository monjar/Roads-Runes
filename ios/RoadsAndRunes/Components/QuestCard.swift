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
        HStack(spacing: 12) {
            // The quest's class, as the same crest the character wears.
            ClassEmblem(characterClass: quest.characterClass, size: compact ? 44 : 56)
            VStack(alignment: .leading, spacing: 3) {
                Eyebrow(text: quest.title, color: ClassStyle.textColor(quest.characterClass)).lineLimit(1)
                Text(quest.sentence)
                    .font(compact ? Theme.Typography.cardTitle : Theme.Typography.voice(17, relativeTo: .title3))
                    .foregroundStyle(Theme.Colors.ink)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                Text(facts).font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.muted).lineLimit(1)
                if let reward = quest.rewards.rewardItems.first {
                    QuestItemRewardLine(item: reward)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Colors.muted)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
    }

    private var facts: String {
        switch quest.status {
        case .active: return "\(quest.facts(units: units)) · in progress"
        case .completed: return "\(quest.facts(units: units)) · done"
        default: return quest.facts(units: units)
        }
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
                if showsHow, !done, let how = objective.how {
                    Text(how)
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).lineLimit(1)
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
            return "\(f.distance(meters: objective.progress.current)) of \(f.distance(meters: objective.progress.target))"
        case .reachElevation, .completeClimb:
            return "\(Int(objective.progress.current)) of \(Int(objective.progress.target)) m"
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

/// The quest in hand as the big ink card: what it asks, how far, what it pays, and
/// one Start button. A tap anywhere else opens its page.
struct CurrentQuestCard: View {
    let quest: Quest
    let units: Units
    var canStart = true
    let onStart: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Your quest · \(quest.title)", color: ClassStyle.lightColor(quest.characterClass)).lineLimit(1)
                    HStack(alignment: .top, spacing: 10) {
                        Text(quest.sentence).font(Theme.Typography.title).foregroundStyle(Theme.Colors.cream)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Colors.cream.opacity(0.6))
                            .padding(.top, 6)
                    }
                    Text(facts).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.line)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("currentQuest.open")
            // The pill is the label: styled from outside, only the word itself took taps.
            Button(action: onStart) {
                Text("Start quest")
                    .font(Theme.Typography.buttonSmall)
                    .foregroundStyle(Theme.Colors.cream)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Theme.Colors.terracotta, in: Capsule())
            }
            .buttonStyle(.pressable)
            .disabled(!canStart)
            .accessibilityIdentifier("currentQuest.start")
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack(alignment: .topTrailing) {
                Theme.Colors.ink
                RingPattern(color: Theme.Colors.cream, opacity: 0.08, step: 10).frame(width: 200, height: 200).offset(x: 40, y: -40)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        )
    }

    /// "12 km · 40 coins · 1 of 3 done", once something is.
    private var facts: String {
        let goals = quest.requiredObjectives
        let done = goals.filter { $0.status == .completed }.count
        let base = quest.facts(units: units)
        return done > 0 && goals.count > 1 ? "\(base) · \(done) of \(goals.count) done" : base
    }
}
