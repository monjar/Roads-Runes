import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The campaign and the trade's own arcs, and where the player stands in each
/// (docs/ROADMAP.md, Appendix E).
///
/// The campaign comes first, act by act and chapter by chapter, in order; then the
/// trade's arcs, live first. Locked chapters are shown rather than hidden, because
/// what is coming is the reason to come back.
@MainActor
@Observable
final class StoryArcsModel {
    private(set) var arcs: [StoryArc] = []
    private(set) var loaded = false
    var error: String?
    private let container: AppContainer

    init(container: AppContainer) { self.container = container }

    func load() async {
        do {
            arcs = try await container.api.storyArcs()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// The campaign's acts, each with its chapters in order.
    var acts: [(number: Int, title: String?, chapters: [StoryArc])] {
        let campaign = arcs.filter(\.isCampaign)
        let numbers = Array(Set(campaign.map { $0.act ?? 1 })).sorted()
        return numbers.map { number in
            let chapters = campaign.filter { ($0.act ?? 1) == number }.sorted { ($0.chapter ?? 0, $0.title) < ($1.chapter ?? 0, $1.title) }
            return (number, chapters.first?.actTitle, chapters)
        }
    }

    /// The trade's own arcs (and any arc from a server before tracks): whatever is
    /// live, then what can be started, then what is still locked.
    var ordered: [StoryArc] {
        arcs.filter { !$0.isCampaign && !$0.isSeason }.sorted { a, b in
            (rank(a), a.minLevel, a.title) < (rank(b), b.minLevel, b.title)
        }
    }

    /// The festivals' arcs (0.9.0), while their windows are open.
    var seasons: [StoryArc] { arcs.filter(\.isSeason) }

    func title(of slug: String?) -> String? { arcs.first { $0.slug == slug }?.title }

    private func rank(_ arc: StoryArc) -> Int {
        if arc.quests.contains(where: { $0.state == .open }) { return 0 }
        if arc.isComplete { return 3 }
        return arc.unlocked ? 1 : 2
    }
}

struct StoryArcsView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: StoryArcsModel?
    var onOpenQuest: (UUID) -> Void = { _ in }

    var body: some View {
        InnerPage(title: "Your story", hint: .story, corner: .openBook) {
            if let model {
                if let error = model.error { ErrorLine(text: error) }
                if model.loaded, model.arcs.isEmpty {
                    EmptyState(icon: .openBook, title: "No story yet", message: "Story quests show up here when they're ready for you.")
                }
                ForEach(model.seasons) { arc in ArcPart(arc: arc, over: SeasonCopy.name(arc.season) ?? "Festival", onOpenQuest: onOpenQuest) }
                ForEach(model.acts, id: \.number) { act in
                    let open = act.chapters.filter(\.unlocked)
                    ForEach(open) { arc in
                        ArcPart(arc: arc, over: "Act \(LoreCopy.roman(act.number))\(act.title.map { ", \($0)" } ?? "")", onOpenQuest: onOpenQuest)
                            .accessibilityIdentifier("story.act")
                    }
                    locked(act.chapters.filter { !$0.unlocked }, model)
                }
                ForEach(model.ordered.filter(\.unlocked)) { arc in
                    ArcPart(arc: arc, over: arc.characterClass.map { "For \(ClassStyle.name($0))s" } ?? "For anyone", onOpenQuest: onOpenQuest)
                }
                locked(model.ordered.filter { !$0.unlocked }, model)
                if !model.arcs.isEmpty {
                    Text("Finish each step to open the next. They wait for you and never run out.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .task {
            if model == nil { model = StoryArcsModel(container: container) }
            await model?.load()
        }
        .refreshable { await model?.load() }
    }

    /// What is coming is shown, dim: it is the reason to come back.
    @ViewBuilder
    private func locked(_ arcs: [StoryArc], _ model: StoryArcsModel) -> some View {
        if !arcs.isEmpty {
            RowList(arcs) { arc in
                InfoRow(icon: .hourglass, title: arc.title, detail: reason(arc, after: model.title(of: arc.after)), dim: true)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private func reason(_ arc: StoryArc, after: String?) -> String {
        if let after { return "Opens after \(after)" }
        guard let characterClass = arc.characterClass else { return "Opens at level \(arc.minLevel)" }
        return "Opens at \(LoreCopy.classLevel(ClassStyle.name(characterClass), arc.minLevel))"
    }
}

/// One chapter: what it is part of, its name and how far along, its line, its steps.
private struct ArcPart: View {
    let arc: StoryArc
    let over: String
    let onOpenQuest: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(text: over, color: Theme.Colors.value)
                SectionHeader(title: arc.title, subtitle: arc.isComplete ? "Finished" : "\(arc.completedCount) of \(arc.quests.count)")
                Text(arc.description).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            ArcSteps(arc: arc, onOpenQuest: onOpenQuest)
        }
        .accessibilityElement(children: .contain)
    }
}

/// An arc's quests, one row each, and what finishing it pays.
struct ArcSteps: View {
    let arc: StoryArc
    let onOpenQuest: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowList(arc.quests) { step in
                if step.state == .open, let questId = step.questId {
                    Button { onOpenQuest(questId) } label: { InfoRow(icon: .scroll, title: step.title, detail: "Ready to ride", chevron: true) }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("story.openQuest")
                } else {
                    InfoRow(icon: step.state == .completed ? .trophy : step.state == .ready ? .scroll : .hourglass, title: step.title, detail: detail(step),
                            dim: step.state != .completed && step.state != .ready)
                        .accessibilityElement(children: .combine)
                }
            }
            if !arc.isComplete, let reward = LoreCopy.arcReward(arc.reward) {
                Text(reward).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A step that is waiting keeps its words: knowing what is coming is the point.
    private func detail(_ step: StoryStep) -> String {
        switch step.state {
        case .completed: return "Finished"
        case .waiting: return step.waitingReason ?? "Waiting for a good spot near you."
        default: return step.description
        }
    }
}
