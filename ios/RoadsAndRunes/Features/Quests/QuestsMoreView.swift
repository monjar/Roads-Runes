import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Everything on the quest board that is not today's few cards (0.11.0): other ways to
/// ride, what runs this week, the story so far, and the quests set aside or finished.
/// A part with nothing in it is not shown.
struct QuestsMoreView: View {
    @Environment(AppContainer.self) private var container
    let model: QuestsViewModel
    @State private var selectedQuest: Quest?
    @State private var showingStory = false
    @State private var showingRunes = false
    @State private var showingSeason = false
    @State private var pickingTime = true
    @State private var openedClue: TreasureClue?
    @State private var planningCustom = false
    @State private var bountyDestination: Place?

    private var riding: Bool { container.rideRecorder.isActive }

    var body: some View {
        let board = model.board
        InnerPage(title: "More quests", hint: .moreQuests, backId: "questsMore.back") {
            VStack(spacing: 0) {
                if let bounty = model.bounty {
                    way("Today's bounty", bountyLine(bounty), icon: .wanted, value: "Double", id: "bounty") { bountyDestination = WorldViewModel.place(for: bounty) }
                }
                // Pick a time, the board picks the way (0.7.3): planned by the quick start.
                way("Surprise quest", "You find out the goal halfway. Pick a time.", icon: .mystery, id: "sealed") { withAnimation(.snappy) { pickingTime.toggle() } }
                if pickingTime { SealedTimes { minutes in QuickStartCoordinator.shared.handle(.sealed(minutes: minutes), autoStart: false) } }
                if container.session.character?.sheet?.inscribed != nil {
                    way("Rune rides", "Ride a rune's shape", icon: .runeStone, id: "quests.runeRides") { showingRunes = true }
                }
                // A treasure map's clue (0.8.0): kept here, never a marker on the map.
                ForEach(container.legends.clues) { clue in
                    way("Treasure map", "Follow the clue", icon: .treasureMap, id: "treasureClue") { openedClue = clue }
                }
                if container.session.isEnabled("story_quests") {
                    way("Your story", "How far you've come", icon: .openBook, id: "quests.story") { showingStory = true }
                }
                // The festival's arc (0.9.0), while its window is open.
                if let season = model.seasonArc {
                    way(SeasonCopy.name(season.season) ?? season.title, festivalLine(season), icon: .named(SeasonCopy.icon(season.season), or: .sparkles), id: "seasonArc") { showingSeason = true }
                }
                way("Go somewhere new", "Say what you feel like and plan your own", icon: .compass, id: "customAdventure") { planningCustom = true }
            }
            .rowGroup()
            if let notice = model.weekNotice { WeekNoticeCard(notice: notice) }
            section("Your other quests", board.waiting)
            section("Party", board.party)
            section("Finished", model.completed)
        }
        .navigationDestination(item: $selectedQuest) { quest in QuestDetailView(quest: quest) }
        .navigationDestination(isPresented: $showingRunes) { RunesScreen() }
        .navigationDestination(isPresented: $showingStory) {
            StoryArcsView(onOpenQuest: { questId in
                showingStory = false
                open(questId)
            })
        }
        .navigationDestination(isPresented: $showingSeason) {
            if let season = model.seasonArc {
                InnerPage(title: SeasonCopy.name(season.season) ?? season.title, hint: .festival, detail: season.description, corner: .named(SeasonCopy.icon(season.season), or: .sparkles)) {
                    ArcSteps(arc: season) { questId in
                        showingSeason = false
                        open(questId)
                    }
                }
            }
        }
        .sheet(item: $openedClue) { TreasureClueSheet(clue: $0) }
        .fullScreenCover(isPresented: $planningCustom) { PathfinderView() }
        .fullScreenCover(item: $bountyDestination) { place in PathfinderView(.place(place)) }
        .onChange(of: selectedQuest) { _, quest in
            if quest == nil { Task { await model.load() } }
        }
    }

    private func way(_ title: String, _ detail: String, icon: GameIcon, value: String? = nil, id: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            if Skin.current != .tabletop || id != (model.bounty == nil ? "sealed" : "bounty") { RowRule() }
            Button(action: action) { InfoRow(icon: icon, title: title, detail: detail, value: value, chevron: id != "sealed") }
                .buttonStyle(.pressable)
                .disabled(riding && ["bounty", "sealed", "customAdventure"].contains(id))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(id)
        }
    }

    /// "Fen Troll, 350 m".
    private func bountyLine(_ bounty: WorldObject) -> String {
        let name = bounty.name.capitalizedFirst
        guard let here = container.location.lastFix?.coordinate else { return name }
        return "\(name), \(UnitFormatter(units: model.units).distance(meters: GeoMath.distance(here, bounty.coordinate)))"
    }

    private func festivalLine(_ arc: StoryArc) -> String {
        "\(arc.completedCount) of \(arc.quests.count) done" + (arc.endsAt.map { ". \(SeasonCopy.ends($0))" } ?? "")
    }

    private func open(_ questId: UUID) {
        if let quest = model.all.first(where: { $0.id == questId }) { selectedQuest = quest }
    }

    @ViewBuilder
    private func section(_ title: String, _ quests: [Quest]) -> some View {
        if !quests.isEmpty {
            SectionHeader(title: title, subtitle: "\(quests.count)")
            VStack(spacing: 0) {
                ForEach(quests) { quest in
                    if quest.id != quests.first?.id || Skin.current != .tabletop { RowRule() }
                    Button { selectedQuest = quest } label: { QuestCard(quest: quest, compact: true, units: model.units) }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("moreQuestRow")
                }
            }
            .rowGroup()
        }
    }
}
